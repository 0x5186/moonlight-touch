// Included exactly once by MoonlightNeuralCoach.m. No extra SDK/linker dependencies.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <poll.h>
#include <sys/socket.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <sys/time.h>
#include "NeuralDashboardPolicy.h"

@interface NeuralPerformanceDashboard : NSObject
@property(nonatomic,copy,readonly) NSString *address;
- (BOOL)start;
- (void)stop;
- (void)publish:(NSDictionary *)snapshot;
@end

// The PC page is a diagnostic display only. It does not send input or alter
// inference settings. The schematic is sampled at 1 Hz, not a live game overlay.
static NSString *NeuralDashboardHTML(void) {
    return @"<!doctype html><html lang='fr'><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><title>Neural Performance</title>"
    @"<style>:root{color-scheme:dark;font:16px system-ui;color:#e9edf4;background:#10141c}*{box-sizing:border-box}body{max-width:980px;margin:32px auto;padding:0 20px}header{display:flex;align-items:center;justify-content:space-between;gap:12px}h1{font-size:26px;margin:0}p{color:#a7b3c4;line-height:1.55}.metrics{display:grid;grid-template-columns:repeat(auto-fit,minmax(145px,1fr));gap:12px;margin:24px 0}.metric,section{background:#1b2330;border:1px solid #303d4e;border-radius:12px;padding:16px}.metric small{display:block;color:#a7b3c4}.metric strong{display:block;font-size:28px;margin-top:8px;font-variant-numeric:tabular-nums}button{background:#8ee4b5;border:0;border-radius:9px;color:#10271d;padding:11px 16px;font-weight:650;cursor:pointer}canvas{display:block;background:#101722;width:100%;height:auto;border-radius:8px}#state{font-size:14px;color:#84e2a8}#detail{white-space:pre-wrap;font-size:13px}</style></head>"
    @"<body><header><div><h1>Neural Performance</h1><p id='state' role='status'>Connexion en cours…</p></div><button id='toggle' aria-pressed='true'>Mettre en pause</button></header>"
    @"<div class='metrics'><div class='metric'><small>Capture (IPS)</small><strong id='capture'>—</strong></div><div class='metric'><small>YOLO (IPS)</small><strong id='fps'>—</strong></div><div class='metric'><small>Inférence (ms)</small><strong id='ms'>—</strong></div><div class='metric'><small>Réception → fin (ms)</small><strong id='age'>—</strong></div></div>"
    @"<section><h2>Aperçu des détections · échantillon</h2><canvas id='view' width='800' height='450' aria-label='Rectangles diagnostiques de la scène, sans vidéo'></canvas><p>Schéma normalisé, actualisé une fois par seconde. Aucun flux vidéo, aucune commande de souris. Le bouton met uniquement en pause cet affichage.</p><p id='detail'>En attente des mesures.</p></section>"
    @"<script>const q=s=>document.getElementById(s),c=q('view'),ctx=c.getContext('2d');let active=true,controller=null,pollTimer=null;function clear(){ctx.clearRect(0,0,c.width,c.height);ctx.strokeStyle='#344153';for(let i=1;i<4;i++){ctx.beginPath();ctx.moveTo(i*c.width/4,0);ctx.lineTo(i*c.width/4,c.height);ctx.stroke();ctx.beginPath();ctx.moveTo(0,i*c.height/4);ctx.lineTo(c.width,i*c.height/4);ctx.stroke()}}"
    @"function num(v){return typeof v==='number'&&Number.isFinite(v)?v.toFixed(1):'—'}function render(s){q('state').textContent=s.status||'En attente';for(const k of ['capture','fps','ms','age'])q(k).textContent=num(s[k]);q('detail').textContent='Rendu : '+(s.presentation?'visible':'désactivé')+' · images traitées : '+(s.runs||0)+' · écartées : '+(s.drops||0)+' · erreurs : '+(s.errors||0);clear();if(!Array.isArray(s.boxes))return;ctx.strokeStyle='#7ee2ab';ctx.lineWidth=2;for(const b of s.boxes){if(!Array.isArray(b)||b.length!==4||!b.every(Number.isFinite))continue;ctx.strokeRect(b[0]*c.width,(1-b[1]-b[3])*c.height,b[2]*c.width,b[3]*c.height)}}"
    @"async function poll(){if(!active||controller)return;controller=new AbortController();let timeout=setTimeout(()=>controller&&controller.abort(),1500);try{const r=await fetch('snapshot',{cache:'no-store',signal:controller.signal});if(!r.ok)throw Error();const s=await r.json();if(active)render(s)}catch(e){if(active){clear();q('state').textContent='Session indisponible · vérifier l’iPhone';q('detail').textContent='En attente des mesures.';for(const k of ['capture','fps','ms','age'])q(k).textContent='—'}}finally{clearTimeout(timeout);controller=null;if(active){clearTimeout(pollTimer);pollTimer=setTimeout(poll,1000)}}}"
    @"q('toggle').onclick=()=>{active=!active;clearTimeout(pollTimer);q('toggle').textContent=active?'Mettre en pause':'Reprendre l’aperçu';q('toggle').setAttribute('aria-pressed',String(active));if(active){if(!controller)poll()}else{if(controller)controller.abort();clear();q('state').textContent='Aperçu en pause'}};clear();poll();</script></body></html>";
}

@implementation NeuralPerformanceDashboard {
    dispatch_source_t _listener;
    BOOL _active;
    NSData *_snapshot;
    NSString *_token;
    uint32_t _localAddress, _netmask;
    NSString *_address;
}
@synthesize address=_address;

static BOOL NeuralDashboardWiFi(struct in_addr *ip, struct in_addr *mask) {
    struct ifaddrs *list=NULL;
    if (getifaddrs(&list)!=0) return NO;
    BOOL found=NO;
    for (struct ifaddrs *it=list;it;it=it->ifa_next) {
        if (!it->ifa_addr || !it->ifa_netmask || it->ifa_addr->sa_family!=AF_INET ||
            !it->ifa_name || strcmp(it->ifa_name,"en0")!=0 || !(it->ifa_flags & IFF_UP)) continue;
        struct in_addr candidate=((struct sockaddr_in *)it->ifa_addr)->sin_addr;
        if (!NeuralDashboardPrivateIPv4(ntohl(candidate.s_addr))) continue;
        *ip=candidate; *mask=((struct sockaddr_in *)it->ifa_netmask)->sin_addr; found=YES; break;
    }
    freeifaddrs(list);
    return found;
}

static void NeuralDashboardRespond(int fd, int code, NSString *mime, NSData *body) {
    NSString *reason=code==200?@"OK":@"Not Found";
    NSString *header=[NSString stringWithFormat:@"HTTP/1.1 %d %@\r\nContent-Type: %@\r\nContent-Length: %lu\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'\r\n\r\n",code,reason,mime,(unsigned long)body.length];
    NSMutableData *response=[[header dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
    [response appendData:body];
    size_t sent=0;
    while (sent<response.length) {
        ssize_t n=send(fd,(const uint8_t *)response.bytes+sent,response.length-sent,0);
        if (n<=0) break;
        sent+=(size_t)n;
    }
}

- (void)handleClient:(int)fd peer:(uint32_t)peer {
    if (!NeuralDashboardSamePrivateSubnet(_localAddress,peer,_netmask)) return;
    int one=1;
    setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one));
    // Accepted sockets are forced to blocking with bounded timeouts. One
    // small header and one response; no uploads, persistent sockets or actions.
    int flags=fcntl(fd,F_GETFL,0);
    if (flags<0 || fcntl(fd,F_SETFL,flags & ~O_NONBLOCK)<0) return;
    struct timeval timeout={0,300000};
    setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));
    setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
    char request[2049]={0}; size_t used=0;
    // Absolute header budget: a slow client cannot monopolize the worker.
    for (int attempt=0;attempt<4 && used<sizeof(request)-1;attempt++) {
        ssize_t n=recv(fd,request+used,sizeof(request)-1-used,0);
        if (n<=0) return;
        used+=(size_t)n; request[used]=0;
        if (strstr(request,"\r\n\r\n")) break;
    }
    if (!strstr(request,"\r\n\r\n")) return;
    char method[8]={0},path[128]={0},version[12]={0};
    if (sscanf(request,"%7s %127s %11s",method,path,version)!=3 || (strcmp(version,"HTTP/1.1")&&strcmp(version,"HTTP/1.0"))) return;
    NeuralDashboardRoute route; NSData *snapshot;
    @synchronized(self) {
        if (!_active) return;
        route=NeuralDashboardRouteForRequest(method,path,_token.UTF8String);
        snapshot=_snapshot;
    }
    if (route==NeuralDashboardPage) NeuralDashboardRespond(fd,200,@"text/html; charset=utf-8",[NeuralDashboardHTML() dataUsingEncoding:NSUTF8StringEncoding]);
    else if (route==NeuralDashboardSnapshot) NeuralDashboardRespond(fd,200,@"application/json",snapshot?:[NSData dataWithBytes:"{}" length:2]);
    else NeuralDashboardRespond(fd,404,@"text/plain",[NSData data]);
}

- (BOOL)start {
    [self stop];
    struct in_addr ip={0},mask={0};
    if (!NeuralDashboardWiFi(&ip,&mask)) return NO;
    uint8_t secret[16];
    if (SecRandomCopyBytes(kSecRandomDefault,sizeof(secret),secret)!=errSecSuccess) return NO;
    NSMutableString *token=[NSMutableString stringWithCapacity:32];
    for (NSUInteger i=0;i<sizeof(secret);i++) [token appendFormat:@"%02x",(unsigned)secret[i]];
    int fd=socket(AF_INET,SOCK_STREAM,0);
    if (fd<0) return NO;
    int one=1; setsockopt(fd,SOL_SOCKET,SO_REUSEADDR,&one,sizeof(one));
    struct sockaddr_in bindAddress={0}; bindAddress.sin_len=sizeof(bindAddress); bindAddress.sin_family=AF_INET; bindAddress.sin_addr=ip;
    // OS-selected port avoids conflicts with Sunshine and previously closed sessions.
    bindAddress.sin_port=0;
    socklen_t addressLength=sizeof(bindAddress);
    int flags=fcntl(fd,F_GETFL,0);
    if (flags<0 || fcntl(fd,F_SETFL,flags|O_NONBLOCK)<0 || bind(fd,(struct sockaddr *)&bindAddress,sizeof(bindAddress))!=0 || listen(fd,4)!=0 || getsockname(fd,(struct sockaddr *)&bindAddress,&addressLength)!=0) {close(fd);return NO;}
    char host[INET_ADDRSTRLEN];
    if (!inet_ntop(AF_INET,&ip,host,sizeof(host))) {close(fd);return NO;}
    _localAddress=ntohl(ip.s_addr); _netmask=ntohl(mask.s_addr);
    @synchronized(self) {
        _token=[token copy]; _active=YES; _snapshot=nil;
        _address=[NSString stringWithFormat:@"http://%s:%u/%@/",host,(unsigned)ntohs(bindAddress.sin_port),token];
    }
    dispatch_queue_t queue=dispatch_queue_create("com.moonlight.neural.dashboard",DISPATCH_QUEUE_SERIAL);
    dispatch_source_t source=dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,(uintptr_t)fd,0,queue);
    if (!source) {close(fd);[self stop];return NO;}
    _listener=source;
    __weak NeuralPerformanceDashboard *weakSelf=self;
    dispatch_source_set_event_handler(source,^{
        @autoreleasepool {
            NeuralPerformanceDashboard *strongSelf=weakSelf;
            if (!strongSelf) return;
            struct sockaddr_in peer={0}; socklen_t length=sizeof(peer);
            int client=accept(fd,(struct sockaddr *)&peer,&length);
            if (client<0) return;
            [strongSelf handleClient:client peer:ntohl(peer.sin_addr.s_addr)];
            close(client);
        }
    });
    dispatch_source_set_cancel_handler(source,^{close(fd);});
    dispatch_resume(source);
    return YES;
}
- (void)publish:(NSDictionary *)snapshot {
    NSData *encoded=[NSJSONSerialization dataWithJSONObject:snapshot options:0 error:NULL];
    if (!encoded) return;
    @synchronized(self) { if (_active) _snapshot=encoded; }
}
- (void)stop {
    @synchronized(self) { _active=NO; _snapshot=nil; _token=nil; _address=nil; }
    if (_listener) {dispatch_source_cancel(_listener);_listener=nil;}
}
- (void)dealloc { [self stop]; }
@end
