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
- (BOOL)startForHostIPv4:(NSString *)host;
- (void)stop;
- (void)publish:(NSDictionary *)snapshot;
@end

// The PC page is a diagnostic display only. It does not send input or alter
// inference settings. The schematic is sampled at 1 Hz, not a live game overlay.
static NSString *NeuralDashboardHTML(void) {
    return
    @"<!doctype html>\n"
    @"<html lang=\"fr\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><title>Neural Performance</title>\n"
    @"<style>\n"
    @":root{color-scheme:dark;font:15px system-ui,sans-serif;color:#e9edf4;background:#10141c;--panel:#1b2330;--border:#303d4e;--muted:#a7b3c4;--accent:#8ee4b5}*{box-sizing:border-box}body{max-width:1180px;margin:32px auto;padding:0 20px}header,.section-title,.actions{display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap}h1{font-size:26px;margin:0}h2{font-size:18px;margin:0 0 12px}p{color:var(--muted);line-height:1.55;margin:10px 0}.metrics{display:grid;grid-template-columns:repeat(auto-fit,minmax(145px,1fr));gap:12px;margin:24px 0}.metric,section{background:var(--panel);border:1px solid var(--border);border-radius:12px;padding:16px;min-width:0}.metric small{display:block;color:var(--muted)}.metric strong{display:block;font-size:28px;margin-top:8px;font-variant-numeric:tabular-nums}button{background:var(--accent);border:1px solid transparent;border-radius:8px;color:#10271d;padding:10px 14px;font-weight:650;cursor:pointer;font:inherit;font-weight:600}button.secondary{color:#e9edf4;background:#243244;border-color:#48566a}button:disabled{opacity:.5;cursor:default}button:focus-visible,canvas:focus-visible{outline:2px solid #93c5fd;outline-offset:3px}canvas{display:block;background:#101722;width:100%;height:auto;border-radius:8px;border:1px solid var(--border);cursor:default;touch-action:none}.workspace{display:grid;grid-template-columns:minmax(0,1.9fr) minmax(245px,1fr);gap:14px}.section-title h2{margin:0}.section-title{margin-bottom:14px}#state{font-size:14px;color:#84e2a8}#detail,#followStatus,#shortcutHint{font-size:13px;white-space:pre-wrap}#followStatus{color:#bce6cf;min-height:2em}.key-list{display:flex;flex-direction:column;gap:8px;margin:14px 0}.key-row{display:flex;align-items:center;justify-content:space-between;background:#111923;border:1px solid var(--border);border-radius:8px;padding:7px 10px;gap:8px}.key-row span{overflow-wrap:anywhere}.key-row button{padding:4px 9px;font-size:13px}.tip{font-size:13px}.toolbar{display:flex;gap:8px;flex-wrap:wrap}.muted{color:var(--muted)}@media(max-width:780px){.workspace{grid-template-columns:1fr}}@media(max-width:480px){body{padding:0 12px;margin:16px auto}section{padding:12px}.metrics{grid-template-columns:repeat(2,minmax(0,1fr))}}\n"
    @"</style></head>\n"
    @"<body><header><div><h1>Neural Performance</h1><p id=\"state\" role=\"status\">Connexion en cours…</p></div><button id=\"toggle\" class=\"secondary\" aria-pressed=\"true\">Mettre en pause</button></header>\n"
    @"<div class=\"metrics\"><div class=\"metric\"><small>Capture (IPS)</small><strong id=\"capture\">—</strong></div><div class=\"metric\"><small>YOLO (IPS)</small><strong id=\"fps\">—</strong></div><div class=\"metric\"><small>Inférence (ms)</small><strong id=\"ms\">—</strong></div><div class=\"metric\"><small>Réception → fin (ms)</small><strong id=\"age\">—</strong></div></div>\n"
    @"<div class=\"workspace\">\n"
    @"<section><div class=\"section-title\"><h2>Aperçu des détections</h2><button id=\"follow\" aria-pressed=\"false\" disabled>Suivre visuellement</button></div><canvas id=\"view\" tabindex=\"0\" width=\"800\" height=\"450\" aria-label=\"Schéma diagnostique interactif ; cliquer sur un rectangle pour le sélectionner\"></canvas><p id=\"followStatus\" role=\"status\">En attente des détections.</p><p id=\"detail\">En attente des mesures.</p><p class=\"tip\">Aperçu schématique à 1 IPS, sans vidéo. Le marqueur reste dans cette page : il ne déplace ni la souris Windows ni une caméra externe.</p></section>\n"
    @"<section><h2>Raccourcis du suivi visuel</h2><p class=\"tip\">Maintiens l'une des touches configurées avec la page au premier plan. Les boutons de souris sont actifs sur l'aperçu.</p><div id=\"keyList\" class=\"key-list\" aria-label=\"Touches configurées\"></div><div class=\"toolbar\"><button id=\"assign\" class=\"secondary\" aria-pressed=\"false\">Ajouter une touche</button><button id=\"reset\" class=\"secondary\">Réinitialiser</button></div><p id=\"shortcutHint\" role=\"status\">Jusqu'à six raccourcis par session. Échap annule l'association.</p><p class=\"tip\">Aucun script Windows pour ces raccourcis. Les réglages sont conservés dans cet onglet pour l'adresse courante.</p></section>\n"
    @"</div>\n"
    @"<script>\n"
    @"'use strict';\n"
    @"const q=id=>document.getElementById(id), canvas=q('view'), ctx=canvas.getContext('2d');\n"
    @"const storageKey='neural-visual-shortcuts-v1', MAX_KEYS=6;\n"
    @"const defaultBindings=()=>[{id:'mouse:2',label:'M2 · clic droit'}];\n"
    @"const mouseLabels=['M1 · clic gauche','M3 · molette','M2 · clic droit','M4','M5'];\n"
    @"let bindings=defaultBindings(), live=true, controller=null, pollTimer=null, assigning=false;\n"
    @"let boxes=[], selected=null, manual=false, held=new Set(), connected=false, lost=false;\n"
    @"try {const saved=JSON.parse(sessionStorage.getItem(storageKey)||'null');if(Array.isArray(saved)){const seen=new Set();bindings=saved.filter(x=>x&&typeof x.id==='string'&&typeof x.label==='string'&&x.label.length<=48&&/^(mouse:[0-4]|key:[A-Za-z0-9]+)$/.test(x.id)&&!seen.has(x.id)&&seen.add(x.id)).slice(0,MAX_KEYS)}} catch (_) {}\n"
    @"function saveBindings(){try{sessionStorage.setItem(storageKey,JSON.stringify(bindings))}catch(_) {}}\n"
    @"function num(v){return typeof v==='number'&&Number.isFinite(v)?v.toFixed(1):'—'}\n"
    @"function isFollowing(){return live&&connected&&!!selected&&(manual||held.size>0)}\n"
    @"function validBox(b){return Array.isArray(b)&&b.length===4&&b.every(Number.isFinite)&&b[0]>=0&&b[1]>=0&&b[2]>0&&b[3]>0&&b[0]+b[2]<=1.00001&&b[1]+b[3]<=1.00001}\n"
    @"function overlap(a,b){const w=Math.max(0,Math.min(a[0]+a[2],b[0]+b[2])-Math.max(a[0],b[0]));const h=Math.max(0,Math.min(a[1]+a[3],b[1]+b[3])-Math.max(a[1],b[1]));const intersection=w*h;return intersection/(a[2]*a[3]+b[2]*b[3]-intersection)}\n"
    @"function maintainSelection(next){if(!selected)return;const candidates=next.filter(b=>overlap(selected,b)>=.45);if(candidates.length===1){selected=candidates[0]}else{selected=null;manual=false;held.clear();lost=true}}\n"
    @"function updateFollowUI(){const on=isFollowing();q('follow').textContent=manual?'Arrêter le suivi visuel':'Suivre visuellement';q('follow').setAttribute('aria-pressed',String(on));q('follow').disabled=!live||!connected||!selected;\n"
    @" q('followStatus').textContent=!live?'Aperçu en pause.':!connected?'En attente des détections.':lost?'Sélection perdue : clique à nouveau sur un rectangle.':!selected?(boxes.length?'Clique sur un rectangle pour le sélectionner.':'Aucun objet dans cet échantillon.'):on?'Suivi visuel actif dans cet aperçu.':'Objet sélectionné · maintiens une touche ou appuie sur Suivre.'}\n"
    @"function draw(){ctx.clearRect(0,0,canvas.width,canvas.height);ctx.strokeStyle='#344153';ctx.lineWidth=1;for(let i=1;i<4;i++){ctx.beginPath();ctx.moveTo(i*canvas.width/4,0);ctx.lineTo(i*canvas.width/4,canvas.height);ctx.stroke();ctx.beginPath();ctx.moveTo(0,i*canvas.height/4);ctx.lineTo(canvas.width,i*canvas.height/4);ctx.stroke()}\n"
    @" if(live&&connected){for(const b of boxes){const x=b[0]*canvas.width,y=(1-b[1]-b[3])*canvas.height,w=b[2]*canvas.width,h=b[3]*canvas.height;ctx.strokeStyle=b===selected?'#93c5fd':'#7ee2ab';ctx.lineWidth=b===selected?3:2;ctx.strokeRect(x,y,w,h)}if(isFollowing()){const x=(selected[0]+selected[2]/2)*canvas.width,y=(1-selected[1]-selected[3]/2)*canvas.height;ctx.beginPath();ctx.arc(x,y,5,0,2*Math.PI);ctx.fillStyle='#93c5fd';ctx.fill();ctx.strokeStyle='#101722';ctx.lineWidth=2;ctx.stroke()}}\n"
    @" updateFollowUI()}\n"
    @"function resetSelection(){selected=null;manual=false;held.clear();lost=false}\n"
    @"function clearLive(){boxes=[];connected=false;resetSelection();draw()}\n"
    @"function render(s){q('state').textContent=s.status||'En attente';for(const k of ['capture','fps','ms','age'])q(k).textContent=num(s[k]);q('detail').textContent='Rendu : '+(s.presentation?'visible':'désactivé')+' · images traitées : '+(s.runs||0)+' · écartées : '+(s.drops||0)+' · erreurs : '+(s.errors||0);const next=Array.isArray(s.boxes)?s.boxes.filter(validBox).slice(0,16):[];connected=true;maintainSelection(next);boxes=next;draw()}\n"
    @"function renderBindings(){const list=q('keyList');list.replaceChildren();if(!bindings.length){const empty=document.createElement('span');empty.className='muted';empty.textContent='Aucun raccourci configuré.';list.append(empty)}for(const b of bindings){const row=document.createElement('div');row.className='key-row';const label=document.createElement('span');label.textContent=b.label;const remove=document.createElement('button');remove.type='button';remove.className='secondary';remove.textContent='Retirer';remove.setAttribute('aria-label','Retirer '+b.label);remove.onclick=()=>{bindings=bindings.filter(x=>x.id!==b.id);held.delete(b.id);saveBindings();renderBindings();draw()};row.append(label,remove);list.append(row)}q('assign').disabled=!assigning&&bindings.length>=MAX_KEYS;q('assign').textContent=assigning?'Annuler':'Ajouter une touche';q('assign').setAttribute('aria-pressed',String(assigning));}\n"
    @"function stopAssign(message){assigning=false;q('shortcutHint').textContent=message||'Jusqu’à six raccourcis par session. Échap annule l’association.';renderBindings()}\n"
    @"function addBinding(id,label){if(!assigning)return;const duplicate=bindings.some(b=>b.id===id);if(!duplicate&&bindings.length<MAX_KEYS){bindings.push({id,label});saveBindings()}stopAssign(duplicate?'Cette touche est déjà configurée.':'Raccourci ajouté : '+label);canvas.focus({preventScroll:true})}\n"
    @"function allowedKey(e){return /^(Key[A-Z]|Digit[0-9]|Numpad[0-9]|Arrow(Up|Down|Left|Right)|Space|Shift(Left|Right))$/.test(e.code)&&!e.ctrlKey&&!e.metaKey&&!e.altKey}\n"
    @"function isEditing(e){return e.target&&(/^(INPUT|TEXTAREA|SELECT|BUTTON)$/.test(e.target.tagName)||e.target.isContentEditable)}\n"
    @"function bound(id){return bindings.some(b=>b.id===id)}\n"
    @"function stopHeld(){held.clear();manual=false;draw()}\n"
    @"q('assign').onclick=()=>{if(assigning){stopAssign('Association annulée.');return}if(bindings.length>=MAX_KEYS)return;assigning=true;stopHeld();q('shortcutHint').textContent='Appuie sur une touche ou clique DANS l’aperçu avec le bouton de souris à associer. Échap pour annuler.';renderBindings()};\n"
    @"q('reset').onclick=()=>{assigning=false;bindings=defaultBindings();stopHeld();saveBindings();stopAssign('Raccourcis réinitialisés : M2 par défaut.')};\n"
    @"document.addEventListener('keydown',e=>{if(assigning){if(e.code==='Escape'){e.preventDefault();stopAssign('Association annulée.');return}if(!allowedKey(e)||e.repeat)return;e.preventDefault();e.stopPropagation();addBinding('key:'+e.code,e.code.startsWith('Key')?e.key.toUpperCase():e.code==='Space'?'Espace':e.code);return}if(!allowedKey(e)||isEditing(e))return;const id='key:'+e.code;if(bound(id)&&selected&&live&&connected){e.preventDefault();held.add(id);draw()}});\n"
    @"document.addEventListener('keyup',e=>{if(held.delete('key:'+e.code))draw()});\n"
    @"canvas.addEventListener('mousedown',e=>{if(e.button<0||e.button>4)return;const id='mouse:'+e.button;if(assigning){e.preventDefault();addBinding(id,mouseLabels[e.button]);return}if(e.button===0&&live&&connected){const r=canvas.getBoundingClientRect();const x=(e.clientX-r.left)/r.width,y=1-(e.clientY-r.top)/r.height;const matches=boxes.filter(b=>x>=b[0]&&x<=b[0]+b[2]&&y>=b[1]&&y<=b[1]+b[3]);matches.sort((a,b)=>a[2]*a[3]-b[2]*b[3]);const choice=matches[0]||null;if(choice!==selected){selected=choice;manual=false;lost=false;held.clear()}canvas.focus({preventScroll:true})}if(bound(id)&&selected&&live&&connected){e.preventDefault();held.add(id)}draw()});\n"
    @"window.addEventListener('mouseup',e=>{if(held.delete('mouse:'+e.button))draw()});window.addEventListener('pointercancel',stopHeld);window.addEventListener('blur',stopHeld);document.addEventListener('visibilitychange',()=>{if(document.hidden)stopHeld()});\n"
    @"canvas.addEventListener('contextmenu',e=>{if(assigning||bound('mouse:2'))e.preventDefault()});\n"
    @"q('follow').onclick=()=>{if(!selected||!live||!connected)return;manual=!manual;draw();canvas.focus({preventScroll:true})};\n"
    @"async function poll(){if(!live||controller)return;controller=new AbortController();let timeout=setTimeout(()=>controller&&controller.abort(),1500);try{const r=await fetch(location.pathname.replace(/\\/?$/,'/')+'snapshot',{cache:'no-store',signal:controller.signal});if(!r.ok)throw Error();const s=await r.json();if(live)render(s)}catch(e){if(live){clearLive();q('state').textContent='Session indisponible · vérifier l’iPhone';q('detail').textContent='En attente des mesures.';for(const k of ['capture','fps','ms','age'])q(k).textContent='—'}}finally{clearTimeout(timeout);controller=null;if(live){clearTimeout(pollTimer);pollTimer=setTimeout(poll,1000)}}}\n"
    @"q('toggle').onclick=()=>{live=!live;clearTimeout(pollTimer);q('toggle').textContent=live?'Mettre en pause':'Reprendre l’aperçu';q('toggle').setAttribute('aria-pressed',String(live));if(live){if(!controller)poll()}else{if(controller)controller.abort();clearLive();q('state').textContent='Aperçu en pause'}};\n"
    @"renderBindings();draw();poll();\n"
    @"</script></body></html>\n";
}

@implementation NeuralPerformanceDashboard {
    dispatch_source_t _listener;
    BOOL _active;
    NSData *_snapshot;
    NSString *_code, *_authority;
    uint32_t _localAddress, _netmask, _allowedHost;
    NSUInteger _invalidAttempts;
    NSTimeInterval _attemptWindow, _blockedUntil;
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
    // Refuse all devices except the selected streaming PC before reading data.
    if (!NeuralDashboardAllowedPeer(_localAddress,peer,_netmask,_allowedHost)) return;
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
    // Require the numeric address and port in Host. This prevents a different
    // browser origin (including a re-bound DNS name) from accessing snapshots.
    NSString *headerText=[[NSString alloc] initWithBytes:request length:used encoding:NSISOLatin1StringEncoding];
    NSString *hostHeader=nil;
    for (NSString *line in [headerText componentsSeparatedByString:@"\r\n"]) {
        if (line.length==0) break;
        NSRange colon=[line rangeOfString:@":"];
        if (colon.location==NSNotFound || ![[line substringToIndex:colon.location].lowercaseString isEqualToString:@"host"]) continue;
        if (hostHeader) return; // Ambiguous duplicate Host header.
        hostHeader=[[line substringFromIndex:colon.location+1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    }
    NeuralDashboardRoute route; NSData *snapshot;
    @synchronized(self) {
        if (!_active || ![hostHeader isEqualToString:_authority]) return;
        NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
        if (now<_blockedUntil) return;
        route=NeuralDashboardRouteForRequest(method,path,_code.UTF8String);
        // Browsers often request /favicon.ico; it is not a code attempt.
        if (route==NeuralDashboardDenied && strcmp(path,"/favicon.ico")!=0) {
            if (now-_attemptWindow>=30) { _attemptWindow=now; _invalidAttempts=0; }
            if (++_invalidAttempts>=8) { _blockedUntil=now+10; _invalidAttempts=0; _attemptWindow=now; }
        }
        snapshot=_snapshot;
    }
    if (route==NeuralDashboardPage) NeuralDashboardRespond(fd,200,@"text/html; charset=utf-8",[NeuralDashboardHTML() dataUsingEncoding:NSUTF8StringEncoding]);
    else if (route==NeuralDashboardSnapshot) NeuralDashboardRespond(fd,200,@"application/json",snapshot?:[NSData dataWithBytes:"{}" length:2]);
    else NeuralDashboardRespond(fd,404,@"text/plain",[NSData data]);
}

- (BOOL)startForHostIPv4:(NSString *)host {
    [self stop];
    struct in_addr ip={0},mask={0},peer={0};
    if (!NeuralDashboardWiFi(&ip,&mask) || !host.length || inet_pton(AF_INET,host.UTF8String,&peer)!=1 ||
        !NeuralDashboardAllowedPeer(ntohl(ip.s_addr),ntohl(peer.s_addr),ntohl(mask.s_addr),ntohl(peer.s_addr))) return NO;
    // Four unambiguous lowercase letters/digits, with uniform sampling.
    static const char alphabet[]="23456789abcdefghjklmnpqrstuvwxyz";
    uint8_t randomBytes[NEURAL_DASHBOARD_CODE_LENGTH];
    if (SecRandomCopyBytes(kSecRandomDefault,sizeof(randomBytes),randomBytes)!=errSecSuccess) return NO;
    char characters[NEURAL_DASHBOARD_CODE_LENGTH+1]={0};
    for (NSUInteger i=0;i<sizeof(randomBytes);i++) characters[i]=alphabet[randomBytes[i]&31u];
    NSString *code=[NSString stringWithUTF8String:characters];
    int fd=socket(AF_INET,SOCK_STREAM,0);
    if (fd<0) return NO;
    int one=1; setsockopt(fd,SOL_SOCKET,SO_REUSEADDR,&one,sizeof(one));
    struct sockaddr_in bindAddress={0}; bindAddress.sin_len=sizeof(bindAddress); bindAddress.sin_family=AF_INET; bindAddress.sin_addr=ip;
    // OS-selected port avoids conflicts with Sunshine and previously closed sessions.
    bindAddress.sin_port=0;
    socklen_t addressLength=sizeof(bindAddress);
    int flags=fcntl(fd,F_GETFL,0);
    if (flags<0 || fcntl(fd,F_SETFL,flags|O_NONBLOCK)<0 || bind(fd,(struct sockaddr *)&bindAddress,sizeof(bindAddress))!=0 || listen(fd,4)!=0 || getsockname(fd,(struct sockaddr *)&bindAddress,&addressLength)!=0) {close(fd);return NO;}
    char localHost[INET_ADDRSTRLEN];
    if (!inet_ntop(AF_INET,&ip,localHost,sizeof(localHost))) {close(fd);return NO;}
    _localAddress=ntohl(ip.s_addr); _netmask=ntohl(mask.s_addr); _allowedHost=ntohl(peer.s_addr);
    @synchronized(self) {
        _code=[code copy]; _active=YES; _snapshot=nil;
        _invalidAttempts=0; _attemptWindow=NSProcessInfo.processInfo.systemUptime; _blockedUntil=0;
        _authority=[NSString stringWithFormat:@"%s:%u",localHost,(unsigned)ntohs(bindAddress.sin_port)];
        _address=[NSString stringWithFormat:@"http://%@/%@/",_authority,_code];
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
    @synchronized(self) { _active=NO; _snapshot=nil; _code=nil; _authority=nil; _address=nil; }
    if (_listener) {dispatch_source_cancel(_listener);_listener=nil;}
}
- (void)dealloc { [self stop]; }
@end
