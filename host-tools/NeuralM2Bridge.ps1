# Private-LAN companion for your own Moonlight session. No input injection,
# hooks, mouse movement, text-key capture, driver installation or port mapping.
# Up to six explicitly selected non-text shortcuts are polled only in an authenticated session.
# Optional R mode sends the aggregate follow state and one selected recoil modifier.
[CmdletBinding()]
param(
    [string]$BindAddress,
    [ValidateSet('Manual','Setup','Start','Stop','Session')][string]$Action='Manual',
    [int]$InterfaceIndex=0,
    [string]$SessionId
)
$ErrorActionPreference = 'Stop'
# Sunshine runs Do and Undo as the same interactive Windows user.
$sessionDir=Join-Path $env:LOCALAPPDATA 'MoonlightNeural'
$marker=Join-Path $sessionDir 'sunshine.active'
if ($Action -eq 'Setup') {
    $choices=@(Get-NetIPAddress -AddressFamily IPv4 -AddressState Preferred |
        Where-Object { $_.IPAddress -match '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' })
    if (!$choices.Count) { throw 'No private IPv4 interface.' }
    if ($choices.Count -eq 1) { $InterfaceIndex=$choices[0].InterfaceIndex }
    elseif (!$InterfaceIndex) {
        $choices | Format-Table InterfaceIndex,InterfaceAlias,IPAddress -AutoSize
        $InterfaceIndex=[int](Read-Host 'InterfaceIndex of the network used by Moonlight')
    }
    if ($InterfaceIndex -notin $choices.InterfaceIndex) { throw 'Invalid interface.' }
    $base='powershell.exe -NoProfile -File "'+$PSCommandPath+'" -Action '
    Write-Host "Sunshine - Command Preparations (non-elevated)"
    Write-Host ("Do   : "+$base+"Start -InterfaceIndex "+$InterfaceIndex)
    Write-Host ("Undo : "+$base+"Stop")
    exit 0
}
if ($Action -eq 'Start' -or $Action -eq 'Stop') {
    try {
        # A per-user marker contains only a random run id, never a pairing key.
        # Removing it signals the companion even across Windows logon sessions.
        if ([IO.File]::Exists($marker)) {
            $previous=[IO.File]::ReadAllText($marker)
            [IO.File]::Delete($marker)
            if ($previous -match '^[a-f0-9]{32}$') {
                $ack=Join-Path $sessionDir ($previous+'.running')
                for ($i=0;$i -lt 40 -and [IO.File]::Exists($ack);$i++) {
                    Start-Sleep -Milliseconds 100
                }
            }
        }
        if ($Action -eq 'Start') {
            [void][IO.Directory]::CreateDirectory($sessionDir)
            $SessionId=[Guid]::NewGuid().ToString('N')
            [IO.File]::WriteAllText($marker,$SessionId)
            $arguments='-NoProfile -File "'+$PSCommandPath+'" -Action Session -InterfaceIndex '+$InterfaceIndex+' -SessionId '+$SessionId
            Start-Process -FilePath "$PSHOME\powershell.exe" -ArgumentList $arguments -WindowStyle Normal
        }
    } catch { Write-Warning $_.Exception.Message }
    exit 0
}
$sessionStop=$Action -eq 'Session'
if ($sessionStop) {
    if ($SessionId -notmatch '^[a-f0-9]{32}$' -or [IO.File]::ReadAllText($marker) -ne $SessionId) { exit 0 }
    $ack=Join-Path $sessionDir ($SessionId+'.running')
    try { $Host.UI.RawUI.WindowTitle='Moonlight Neural - Sunshine session' } catch { Write-Verbose 'No interactive window title' }
    $lan=@(Get-NetIPAddress -AddressFamily IPv4 -AddressState Preferred |
        Where-Object { (!$InterfaceIndex -or $_.InterfaceIndex -eq $InterfaceIndex) -and
                       $_.IPAddress -match '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' })
    if ($lan.Count -ne 1) { throw 'Select one private IPv4 interface with -Action Setup.' }
    $BindAddress=$lan[0].IPAddress
}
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
    public static bool ValidTriggerKey(int key) {
        return key==1 || key==2 || key==4 || key==5 || key==6 ||
               (key>=0x70 && key<=0x7b) || (key>=0xa0 && key<=0xa5);
    }
    public static string TriggerName(int key) {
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
        if (!ValidTriggerKey(key)) throw new IOException("Unsupported shortcut.");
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
    public static bool AnyTriggerDown(int[] keys) {
        bool pressed=false;
        foreach (int key in keys) pressed |= TriggerDown(key);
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
    // Undo must also work while a pairing read or a console prompt is pending.
    public static void WatchSession(string marker,string id,string ack,TcpListener listener) {
        File.WriteAllText(ack,id);
        var thread=new System.Threading.Thread(new System.Threading.ThreadStart(delegate {
            try {
                while (File.Exists(marker) && File.ReadAllText(marker)==id)
                    System.Threading.Thread.Sleep(100);
            } catch (IOException) { }
              catch (UnauthorizedAccessException) { }
            try { listener.Stop(); File.Delete(ack); }
            finally { Environment.Exit(0); }
        }));
        thread.IsBackground=true;
        thread.Start();
    }
    public static void ResumeProbe(NetworkStream stream,byte[] key) {
        byte[] nonce=ReadExact(stream,32);
        byte[] proof=key==null ? new byte[32] : Tag(key,Join(ASCII("M2RESUME1"),nonce));
        Write(stream,Join(ASCII("M2A1"),proof));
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
        public int RecoilKey;
    }
    public static StateSession Authenticate(NetworkStream stream,byte[] key,int mode) {
        bool dual=mode==82;
        bool multi=mode==76;
        bool custom=mode==75;
        if (!dual && !multi && !custom && mode!=83) throw new IOException("Unknown shortcut mode.");
        byte[] server=RandomBytes(16);
        stream.Write(server,0,server.Length);
        int keyBytes=dual?MaxTriggerKeys+1:multi?MaxTriggerKeys:(custom?1:0);
        byte[] reply=ReadExact(stream,48+keyBytes);
        byte[] nonces=new byte[32];
        Buffer.BlockCopy(server,0,nonces,0,16);
        Buffer.BlockCopy(reply,0,nonces,16,16);
        byte[] selected=new byte[MaxTriggerKeys];
        if (keyBytes>0) Buffer.BlockCopy(reply,16,selected,0,Math.Min(keyBytes,MaxTriggerKeys));
        else selected[0]=2;
        int recoil=dual?reply[16+MaxTriggerKeys]:0;
        bool valid=ValidTriggerList(selected) || (dual && Array.TrueForAll(selected,delegate(byte b){return b==0;}));
        byte[] message=dual?Join(ASCII("M2R1"),nonces,selected,new byte[]{(byte)recoil}):multi?Join(ASCII("M2L1"),nonces,selected):
            (custom?Join(ASCII("M2K1"),nonces,new byte[]{selected[0]}):Join(ASCII("M2C1"),nonces));
        byte[] provided=new byte[32];
        Buffer.BlockCopy(reply,16+keyBytes,provided,0,32);
        if (!Equal(Tag(key,message),provided) || !valid || (dual && !ValidTriggerKey(recoil))) throw new IOException("Authentication failed or unsupported shortcuts.");
        int count=0;
        while (count<selected.Length && selected[count]!=0) count++;
        int[] triggers=new int[count];
        for (int i=0;i<count;i++) triggers[i]=selected[i];
        return new StateSession { Nonces=nonces,TriggerKeys=triggers,RecoilKey=recoil };
    }
    public static void SendState(NetworkStream stream,byte[] key,byte[] nonces,long sequence,int state) {
        byte[] packet=new byte[41];
        ulong value=(ulong)sequence;
        for (int i=7;i>=0;i--) { packet[i]=(byte)(value & 255); value>>=8; }
        packet[8]=(byte)state;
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
    if ($sessionStop -and (![IO.File]::Exists($marker) -or [IO.File]::ReadAllText($marker) -ne $SessionId)) { exit 0 }
    $listener.Start(1)
    if ($sessionStop) { [NeuralM2Host]::WatchSession($marker,$SessionId,$ack,$listener) }
    Write-Host "Moonlight Neural PC shortcuts 3D recoil - private LAN only"
    Write-Host "PC IPv4 : $BindAddress"
    if ($sessionStop) { Write-Host "Waiting for Moonlight. The PIN will appear here." }
    else { Write-Host "Enter this IP on your iPhone to request pairing; a four-digit PIN will appear here." }
    Write-Host "Keep this window open; Ctrl+C stops the companion."
    Write-Host "Up to six selected mouse/function/modifier keys are polled during follow. Optional recoil uses one additional selected shortcut. No text keys."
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
            if ($mode -eq 73 -and $sessionStop) {
                [NeuralM2Host]::ResumeProbe($stream,$key)
                continue
            }
            if ($mode -eq 80) {
                $pair=[NeuralM2Host]::BeginPair($stream)
                Write-Host ""
                Write-Host "PIN : $($pair.Pin)"
                Write-Host "Enter this PIN on your iPhone within 60 seconds."
                [NeuralM2Host]::VerifyPairClient($stream,$pair.Key)
                Write-Host "Only if YOUR iPhone says PIN correct: press Y to approve its access to the combined state of up to six selected mouse/function/modifier keys and one optional recoil shortcut during follow, or N to refuse (55 seconds)."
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
            if (($mode -ne 82 -and $mode -ne 83 -and $mode -ne 75 -and $mode -ne 76) -or $null -eq $key) { throw 'Pairing required.' }
            $session=[NeuralM2Host]::Authenticate($stream,$key,$mode)
            Write-Host "iPhone authenticated. Follow shortcuts: $([NeuralM2Host]::TriggerNames($session.TriggerKeys))"
            if ($session.RecoilKey) {
                Write-Host "Recoil shortcut: $([NeuralM2Host]::TriggerName($session.RecoilKey))"
            }
            [long]$sequence=0
            $previous=-1
            $clock=[Diagnostics.Stopwatch]::StartNew()
            [long]$lastSent=-50
            while ($true) {
                $pressed=[NeuralM2Host]::AnyTriggerDown($session.TriggerKeys)
                $state=[int]$pressed
                if ($session.RecoilKey -and [NeuralM2Host]::TriggerDown($session.RecoilKey)) {
                    $state=$state -bor 2
                }
                $now=$clock.ElapsedMilliseconds
                if ($state -ne $previous -or $now-$lastSent -ge 50) {
                    $sequence++
                    [NeuralM2Host]::SendState($stream,$key,$session.Nonces,$sequence,$state)
                    if ($session.RecoilKey -and $previous -ne $state) {
                        Write-Host "Follow $pressed / Recoil $([bool]($state -band 2))"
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
    if ($sessionStop) { [IO.File]::Delete($ack) }
    if ($null -ne $key) { [Array]::Clear($key,0,$key.Length) }
}
