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

Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;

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
    public static string Hex(byte[] data) {
        return BitConverter.ToString(data).Replace("-", "");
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
    private static byte[] ReadExact(NetworkStream stream,int count) {
        byte[] data = new byte[count];
        int offset=0;
        // Bound the entire read, not only individual socket reads.
        var timer=System.Diagnostics.Stopwatch.StartNew();
        while (offset<count) {
            int remaining=1500-(int)timer.ElapsedMilliseconds;
            if (remaining<=0) throw new IOException("Handshake timed out.");
            stream.ReadTimeout=remaining;
            int n=stream.Read(data,offset,count-offset);
            if (n<=0) throw new IOException("Disconnected.");
            offset+=n;
        }
        return data;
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

$key=[NeuralM2Host]::RandomBytes(16)
$listener=[Net.Sockets.TcpListener]::new($address,48090)
try {
    $listener.Start(1)
    Write-Host "Moonlight Neural M2 PC - private LAN only"
    Write-Host "PC IPv4 : $BindAddress"
    Write-Host "Pairing code : $([NeuralM2Host]::Hex($key))"
    Write-Host "Enter both values on your iPhone. Do not share the code."
    Write-Host "Keep this window open; Ctrl+C stops the companion."
    Write-Host "Only M2 state is read; normal Windows input is unchanged."
    while ($true) {
        if (-not $listener.Pending()) { Start-Sleep -Milliseconds 50; continue }
        $client=$listener.AcceptTcpClient()
        try {
            $client.NoDelay=$true
            $client.SendTimeout=300
            $stream=$client.GetStream()
            $stream.WriteTimeout=300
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
            $client.Close()
        }
    }
} finally {
    $listener.Stop()
    [Array]::Clear($key,0,$key.Length)
}
