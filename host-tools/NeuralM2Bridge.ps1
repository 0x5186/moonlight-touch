# Private-LAN companion for your own Moonlight session. No input injection,
# hooks, mouse movement, text-key capture, driver installation or port mapping.
# Up to six explicitly selected non-text shortcuts are polled only in an authenticated session.
# Transmit one aggregated OR state, never the individual key states.
[CmdletBinding()]
param([string]$BindAddress, [ValidateRange(-1,3)][int]$ControllerIndex=-1)
$ErrorActionPreference = 'Stop'
if (-not $BindAddress) {
    Get-NetIPAddress -AddressFamily IPv4 -AddressState Preferred |
        Where-Object { $_.IPAddress -match '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' } |
        Format-Table InterfaceAlias,IPAddress -AutoSize
    $BindAddress = Read-Host 'Enter the private IPv4 address of your PC (Wi-Fi or Ethernet)'
}
$address = [Net.IPAddress]::Parse($BindAddress)
$bytes = $address.GetAddressBytes()
if ($bytes.Length -ne 4 -or -not ($bytes[0] -eq 10 -or
    ($bytes[0] -eq 172 -and $bytes[1] -ge 16 -and $bytes[1] -le 31) -or
    ($bytes[0] -eq 192 -and $bytes[1] -eq 168))) {
    throw 'Only an explicit private IPv4 address is allowed.'
}

Add-Type -ReferencedAssemblies 'System.dll','System.Core.dll' -TypeDefinition @'
using System;
using System.IO;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

public static class NeuralM2Host {
    [DllImport("user32.dll")]
    private static extern short GetAsyncKeyState(int key);
    [StructLayout(LayoutKind.Sequential)]
    private struct PadState {
        public uint Packet;
        public ushort Buttons;
        public byte Left, Right;
        public short LX, LY, RX, RY;
    }
    [DllImport("xinput1_4.dll", ExactSpelling=true)]
    private static extern uint XInputGetState(uint index, out PadState state);
    private static readonly int[] PadMasks={
        0x1000,0x2000,0x4000,0x8000,0x0200,0x0100,0,0,
        1,2,4,8,0x10,0x20,0x40,0x80
    };
    private static readonly string[] PadNames={"A","B","X","Y","RB","LB","LT","RT",
        "Up","Down","Left","Right","Menu","View","LS","RS"};
    private static bool IsPad(int key) { return key>=0xc3 && key<=0xd2; }
    public static bool ValidTriggerKey(int key) {
        return IsPad(key) || key==1 || key==2 || key==4 || key==5 || key==6 ||
               (key>=0x70 && key<=0x7b) || (key>=0xa0 && key<=0xa5);
    }
    public static string TriggerName(int key) {
        if (IsPad(key)) return "Pad "+PadNames[key-0xc3];
        switch (key) {
            case 1:return "M1";
            case 2:return "M2";
            case 4:return "M3";
            case 5:return "M4";
            case 6:return "M5";
            case 0xa0:return "Left Shift";
            case 0xa1:return "Right Shift";
            case 0xa2:return "Left Ctrl";
            case 0xa3:return "Right Ctrl";
            case 0xa4:return "Left Alt";
            case 0xa5:return "Right Alt";
            default:if (key>=0x70 && key<=0x7b) return "F"+(key-0x70+1);
                throw new IOException("Unsupported shortcut.");
        }
    }
    public static bool TriggerDown(int key) {
        // High bit only; never enumerate keys, capture typed text or suppress input.
        if (IsPad(key) || !ValidTriggerKey(key)) throw new IOException("Unsupported shortcut.");
        return (GetAsyncKeyState(key) & 0x8000) != 0;
    }
    public const int MaxTriggerKeys=6;
    public static bool ValidTriggerList(byte[] keys) {
        if (keys==null || keys.Length!=MaxTriggerKeys || keys[0]==0) return false;
        int previous=0;
        bool ended=false;
        foreach (byte value in keys) {
            if (value==0) { ended=true; continue; }
            if (ended || value<=previous || !ValidTriggerKey(value)) return false;
            previous=value;
        }
        return true;
    }
    public static int ActiveSlots { get; private set; }
    private static readonly System.Diagnostics.Stopwatch scan=System.Diagnostics.Stopwatch.StartNew();
    private static long nextScan;
    public static bool AnyTriggerDown(int[] keys, int index) {
        bool pressed=false, needsPad=false;
        foreach (int key in keys) {
            if (IsPad(key)) needsPad=true;
            else pressed |= TriggerDown(key);
        }
        if (!needsPad) { ActiveSlots=0; return pressed; }
        // Avoid querying absent devices on every 10 ms tick.
        bool probe=scan.ElapsedMilliseconds>=nextScan;
        if (probe) nextScan=scan.ElapsedMilliseconds+1000;
        for (int slot=0;slot<4;slot++) {
            if (index>=0 && slot!=index) continue;
            int bit=1<<slot;
            if (!probe && (ActiveSlots & bit)==0) continue;
            PadState pad;
            if (XInputGetState((uint)slot,out pad)!=0) {
                ActiveSlots &= ~bit;
                continue;
            }
            ActiveSlots |= bit;
            foreach (int key in keys) {
                if (!IsPad(key)) continue;
                if (key==0xc9) pressed |= pad.Left>30;
                else if (key==0xca) pressed |= pad.Right>30;
                else pressed |= (pad.Buttons & PadMasks[key-0xc3])!=0;
            }
        }
        return pressed;
    }
    public static string TriggerNames(int[] keys) {
        return String.Join(" / ",Array.ConvertAll(keys,delegate(int key) { return TriggerName(key); }));
    }
    public static byte[] RandomBytes(int count) {
        byte[] result = new byte[count];
        using (var rng = RandomNumberGenerator.Create()) rng.GetBytes(result);
        return result;
    }
    private static byte[] Tag(byte[] key, byte[] message) {
        using (var hmac = new HMACSHA256(key)) return hmac.ComputeHash(message);
    }
    private static bool Equal(byte[] a, byte[] b) {
        if (a.Length != b.Length) return false;
        int difference = 0;
        for (int i=0;i<a.Length;i++) difference |= a[i] ^ b[i];
        return difference == 0;
    }
    private static byte[] ReadExact(NetworkStream stream,int count,int timeout=1500) {
        byte[] data = new byte[count];
        int offset=0;
        // Bound the entire read, not only individual socket reads.
        var timer=System.Diagnostics.Stopwatch.StartNew();
        while (offset<count) {
            int remaining=timeout-(int)timer.ElapsedMilliseconds;
            if (remaining<=0) throw new IOException("Handshake timed out.");
            stream.ReadTimeout=remaining;
            int n=stream.Read(data,offset,count-offset);
            if (n<=0) throw new IOException("Disconnected.");
            offset+=n;
        }
        return data;
    }
    private static byte[] Join(params byte[][] pieces) {
        int length=0;
        foreach (byte[] part in pieces) length+=part.Length;
        byte[] result=new byte[length];
        int offset=0;
        foreach (byte[] part in pieces) {
            Buffer.BlockCopy(part,0,result,offset,part.Length);
            offset+=part.Length;
        }
        return result;
    }
    private static byte[] ASCII(string text) { return Encoding.ASCII.GetBytes(text); }
    private static byte[] Hash(byte[] bytes) {
        using (var sha=SHA256.Create()) return sha.ComputeHash(bytes);
    }
    private static void Write(NetworkStream stream,byte[] bytes) {
        stream.Write(bytes,0,bytes.Length);
    }
    public sealed class PairResult {
        public byte[] Key;
        public string Pin;
    }
    public static int ReadMode(NetworkStream stream) { return ReadExact(stream,1)[0]; }
    // Both endpoints commit before learning the other's public point.
    // The four-digit comparison code authenticates the ephemeral key agreement
    // with an explicit human approval, not a low-entropy HMAC key.
    public static PairResult BeginPair(NetworkStream stream) {
        using (var local=new ECDiffieHellmanCng(256)) {
            local.KeyDerivationFunction=ECDiffieHellmanKeyDerivationFunction.Hash;
            local.HashAlgorithm=CngAlgorithm.Sha256;
            byte[] blob;
            using (var pub=local.PublicKey) blob=pub.ToByteArray();
            if (blob.Length!=72 || blob[0]!=0x45 || blob[1]!=0x43 ||
                blob[2]!=0x4b || blob[3]!=0x31 || blob[4]!=32)
                throw new IOException("Unexpected P-256 public key format.");
            byte[] server=new byte[81];
            server[0]=4; // X9.63 uncompressed point
            Buffer.BlockCopy(blob,8,server,1,64);
            Buffer.BlockCopy(RandomBytes(16),0,server,65,16);
            Write(stream,Hash(Join(ASCII("M2PH1"),server)));
            byte[] clientCommit=ReadExact(stream,32);
            Write(stream,server);
            byte[] client=ReadExact(stream,81);
            if (client[0]!=4 || !Equal(clientCommit,Hash(Join(ASCII("M2PI1"),client))))
                throw new IOException("Invalid pairing commitment.");
            byte[] peerBlob=new byte[72];
            Buffer.BlockCopy(blob,0,peerBlob,0,8);
            Buffer.BlockCopy(client,1,peerBlob,8,64);
            byte[] shared;
            using (var peer=CngKey.Import(peerBlob,CngKeyBlobFormat.EccPublicBlob))
                shared=local.DeriveKeyMaterial(peer);
            byte[] key=Tag(shared,Join(ASCII("M2KEY"),server,client));
            Array.Clear(shared,0,shared.Length);
            byte[] tag=Tag(key,ASCII("M2PIN1"));
            uint number=((uint)tag[0]<<24)|((uint)tag[1]<<16)|((uint)tag[2]<<8)|tag[3];
            return new PairResult { Key=key, Pin=(number%10000).ToString("D4") };
        }
    }
    public static void VerifyPairClient(NetworkStream stream,byte[] key) {
        if (!Equal(ReadExact(stream,32,60000),Tag(key,ASCII("M2PAIRCLIENT1"))))
            throw new IOException("iPhone pairing proof failed.");
    }
    public static void FinishPair(NetworkStream stream,byte[] key) {
        Write(stream,Tag(key,ASCII("M2PAIRHOST1")));
        if (!Equal(ReadExact(stream,32),Tag(key,ASCII("M2PAIRACK1"))))
            throw new IOException("iPhone did not acknowledge pairing.");
    }
    public sealed class StateSession {
        public byte[] Nonces;
        public int[] TriggerKeys;
    }
    public static StateSession Authenticate(NetworkStream stream,byte[] key,int mode) {
        bool multi=mode==76;
        bool custom=mode==75;
        if (!multi && !custom && mode!=83) throw new IOException("Unknown shortcut mode.");
        byte[] server=RandomBytes(16);
        stream.Write(server,0,server.Length);
        int keyBytes=multi?MaxTriggerKeys:(custom?1:0);
        byte[] reply=ReadExact(stream,48+keyBytes);
        byte[] nonces=new byte[32];
        Buffer.BlockCopy(server,0,nonces,0,16);
        Buffer.BlockCopy(reply,0,nonces,16,16);
        byte[] selected=new byte[MaxTriggerKeys];
        if (keyBytes>0) Buffer.BlockCopy(reply,16,selected,0,keyBytes);
        else selected[0]=2;
        byte[] message=multi?Join(ASCII("M2L1"),nonces,selected):
            (custom?Join(ASCII("M2K1"),nonces,new byte[]{selected[0]}):Join(ASCII("M2C1"),nonces));
        byte[] provided=new byte[32];
        Buffer.BlockCopy(reply,16+keyBytes,provided,0,32);
        if (!Equal(Tag(key,message),provided) || !ValidTriggerList(selected)) throw new IOException("Authentication failed or unsupported shortcuts.");
        int count=0;
        while (count<selected.Length && selected[count]!=0) count++;
        int[] triggers=new int[count];
        for (int i=0;i<count;i++) triggers[i]=selected[i];
        return new StateSession { Nonces=nonces,TriggerKeys=triggers };
    }
    public static void SendState(NetworkStream stream,byte[] key,byte[] nonces,long sequence,bool pressed) {
        byte[] packet=new byte[41];
        ulong value=(ulong)sequence;
        for (int i=7;i>=0;i--) { packet[i]=(byte)(value & 255); value>>=8; }
        packet[8]=(byte)(pressed?1:0);
        byte[] message=new byte[45];
        message[0]=77; message[1]=50; message[2]=83; message[3]=49; // M2S1
        Buffer.BlockCopy(nonces,0,message,4,32);
        Buffer.BlockCopy(packet,0,message,36,9);
        Buffer.BlockCopy(Tag(key,message),0,packet,9,32);
        stream.Write(packet,0,packet.Length);
    }
}
'@

$key=$null
$listener=[Net.Sockets.TcpListener]::new($address,48090)
try {
    $listener.Start(1)
    Write-Host "Moonlight Neural PC shortcuts - XInput auto - private LAN only"
    Write-Host "PC IPv4 : $BindAddress"
    Write-Host "Enter this IP on your iPhone to request pairing; a four-digit PIN will appear here."
    Write-Host "Keep this window open; Ctrl+C stops the companion."
    Write-Host "Up to six selected mouse, function, modifier or XInput buttons are polled during follow. Only their combined pressed state is sent; no text keys."
    Write-Host "Normal Windows input is unchanged."
    while ($true) {
        if (-not $listener.Pending()) { Start-Sleep -Milliseconds 50; continue }
        $client=$listener.AcceptTcpClient()
        $pair=$null
        try {
            $client.NoDelay=$true
            $client.SendTimeout=300
            $stream=$client.GetStream()
            $stream.WriteTimeout=300
            $mode=[NeuralM2Host]::ReadMode($stream)
            if ($mode -eq 80) {
                $pair=[NeuralM2Host]::BeginPair($stream)
                Write-Host ""
                Write-Host "PIN : $($pair.Pin)"
                Write-Host "Enter this PIN on your iPhone within 60 seconds."
                [NeuralM2Host]::VerifyPairClient($stream,$pair.Key)
                Write-Host "Only if YOUR iPhone says PIN correct: press Y to approve its access to the combined state of up to six selected mouse, function, modifier or XInput buttons during follow, or N to refuse (55 seconds)."
                $approved=$false
                $approvalClock=[Diagnostics.Stopwatch]::StartNew()
                while ($approvalClock.ElapsedMilliseconds -lt 55000) {
                    if ($client.Client.Poll(0,[Net.Sockets.SelectMode]::SelectRead) -and $client.Available -eq 0) { break }
                    if ([Console]::KeyAvailable) {
                        $letter=[Console]::ReadKey($true).KeyChar
                        if ($letter -match '^[yo]$') { $approved=$true; break }
                        if ($letter -match '^[n]$') { break }
                    }
                    Start-Sleep -Milliseconds 50
                }
                if (-not $approved) {
                    Write-Host "Pairing refused."
                    continue
                }
                [NeuralM2Host]::FinishPair($stream,$pair.Key)
                if ($null -ne $key) { [Array]::Clear($key,0,$key.Length) }
                $key=$pair.Key
                $pair=$null
                Write-Host "iPhone paired. Keep this window open."
                continue
            }
            if (($mode -ne 83 -and $mode -ne 75 -and $mode -ne 76) -or $null -eq $key) { throw 'Pairing required.' }
            $session=[NeuralM2Host]::Authenticate($stream,$key,$mode)
            Write-Host "iPhone authenticated. XInput index $ControllerIndex (-1 = auto). Follow shortcuts: $([NeuralM2Host]::TriggerNames($session.TriggerKeys))"
            [long]$sequence=0
            $previous=-1
            $lastSlots=-1
            $usesPad=@($session.TriggerKeys | Where-Object { $_ -ge 195 }).Count -gt 0
            $clock=[Diagnostics.Stopwatch]::StartNew()
            [long]$lastSent=-50
            while ($true) {
                $pressed=[NeuralM2Host]::AnyTriggerDown($session.TriggerKeys,$ControllerIndex)
                $state=[int]$pressed
                $slots=[NeuralM2Host]::ActiveSlots
                if ($usesPad -and $slots -ne $lastSlots) {
                    $lastSlots=$slots
                    $indices=@(0..3 | Where-Object { $slots -band (1 -shl $_) })
                    if ($slots) { Write-Host "XInput connected: $($indices -join ', ')" }
                    else { Write-Host "No XInput controller detected. Retrying..." }
                }
                $now=$clock.ElapsedMilliseconds
                if ($state -ne $previous -or $now-$lastSent -ge 50) {
                    $sequence++
                    [NeuralM2Host]::SendState($stream,$key,$session.Nonces,$sequence,$pressed)
                    if ($state -ne $previous) {
                        if ($pressed) { Write-Host "Follow DOWN" } else { Write-Host "Follow UP" }
                    }
                    $previous=$state
                    $lastSent=$now
                }
                Start-Sleep -Milliseconds 10
            }
        } catch {
            Write-Host "Connection ended or authentication failed. Waiting for iPhone."
        } finally {
            if ($null -ne $pair) { [Array]::Clear($pair.Key,0,$pair.Key.Length) }
            $client.Close()
            Start-Sleep -Milliseconds 250
        }
    }
} finally {
    $listener.Stop()
    if ($null -ne $key) { [Array]::Clear($key,0,$key.Length) }
}
