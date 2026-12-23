# Private-LAN companion for your own Moonlight session. No input injection,
# hooks, mouse movement, keyboard capture, driver installation or port mapping.
[CmdletBinding()]
param([string]$BindAddress)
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
    public static bool RightDown() {
        // High bit only; read state without suppressing or injecting input.
        return (GetAsyncKeyState(0x02) & 0x8000) != 0;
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
    public static byte[] Authenticate(NetworkStream stream,byte[] key) {
        byte[] server=RandomBytes(16);
        stream.Write(server,0,server.Length);
        byte[] reply=ReadExact(stream,48);
        byte[] nonces=new byte[32];
        Buffer.BlockCopy(server,0,nonces,0,16);
        Buffer.BlockCopy(reply,0,nonces,16,16);
        byte[] message=new byte[36];
        message[0]=77; message[1]=50; message[2]=67; message[3]=49; // M2C1
        Buffer.BlockCopy(nonces,0,message,4,32);
        byte[] provided=new byte[32];
        Buffer.BlockCopy(reply,16,provided,0,32);
        if (!Equal(Tag(key,message),provided)) throw new IOException("Pairing failed.");
        return nonces;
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
    Write-Host "Moonlight Neural M2 PC - private LAN only"
    Write-Host "PC IPv4 : $BindAddress"
    Write-Host "Enter this IP on your iPhone to request pairing; a four-digit PIN will appear here."
    Write-Host "Keep this window open; Ctrl+C stops the companion."
    Write-Host "Only M2 state is read; normal Windows input is unchanged."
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
                Write-Host "Only if YOUR iPhone says PIN correct: press Y to confirm, N to refuse (55 seconds)."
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
            if ($mode -ne 83 -or $null -eq $key) { throw 'Pairing required.' }
            $session=[NeuralM2Host]::Authenticate($stream,$key)
            Write-Host "iPhone authenticated."
            [long]$sequence=0
            $previous=-1
            $clock=[Diagnostics.Stopwatch]::StartNew()
            [long]$lastSent=-50
            while ($true) {
                $pressed=[NeuralM2Host]::RightDown()
                $state=[int]$pressed
                $now=$clock.ElapsedMilliseconds
                if ($state -ne $previous -or $now-$lastSent -ge 50) {
                    $sequence++
                    [NeuralM2Host]::SendState($stream,$key,$session,$sequence,$pressed)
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
