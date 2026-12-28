#import "MoonlightNeuralCoach.h"
#import "NeuralCadence.h"
#import "NeuralHybridPolicy.h"
#import "NeuralLatestFramePolicy.h"
#import "NeuralModelAccess.h"
#import "NeuralOverlayMath.h"
#import "NeuralM2Protocol.h"
#import <CommonCrypto/CommonHMAC.h>
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <sys/socket.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#import <ImageIO/ImageIO.h>
#import <CoreImage/CoreImage.h>
#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ReplayKit/ReplayKit.h>
#import <Vision/Vision.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <string.h>
#import <stdlib.h>

enum { NeuralGridWidth = 32, NeuralGridHeight = 18, NeuralGridCount = 576 };
typedef NS_ENUM(NSUInteger, NeuralCaptureState) {
    NeuralIdle, NeuralStarting, NeuralRunning, NeuralStopping
};

// Preview is optional, grayscale and at most 320 pixels on its longest side.
static UIImage *NeuralMakePreview(const uint8_t *base, size_t width, size_t height, size_t stride, BOOL bgra) {
    size_t maxSide = MAX(width,height);
    size_t w = MAX((size_t)1, width*MIN((size_t)320,maxSide)/maxSide);
    size_t h = MAX((size_t)1, height*MIN((size_t)320,maxSide)/maxSide);
    NSMutableData *data = [NSMutableData dataWithLength:w*h];
    uint8_t *destination = data.mutableBytes;
    for (size_t y=0; y<h; y++) {
        const uint8_t *row=base+((2*y+1)*height/(2*h))*stride;
        for (size_t x=0; x<w; x++) {
            const uint8_t *p=row+((2*x+1)*width/(2*w))*(bgra?4:1);
            destination[y*w+x]=bgra?(uint8_t)((29*p[0]+150*p[1]+77*p[2])>>8):p[0];
        }
    }
    CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGColorSpaceRef space=CGColorSpaceCreateDeviceGray();
    CGImageRef image=(space && provider)?CGImageCreate(w,h,8,8,w,space,kCGImageAlphaNone,provider,NULL,false,kCGRenderingIntentDefault):NULL;
    UIImage *preview=image?[UIImage imageWithCGImage:image]:nil;
    if (image) CGImageRelease(image);
    if (provider) CGDataProviderRelease(provider);
    if (space) CGColorSpaceRelease(space);
    return preview;
}

// Downsample luminance without holding onto full-resolution images.
static BOOL NeuralReadGrid(CVPixelBufferRef buffer, uint8_t grid[NeuralGridCount], UIImage **thumbnail) {
    OSType format = CVPixelBufferGetPixelFormatType(buffer);
    BOOL bgra = format == kCVPixelFormatType_32BGRA;
    BOOL nv12 = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
                format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    if (!bgra && !nv12) return NO;
    if (CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return NO;
    const uint8_t *base = bgra ? CVPixelBufferGetBaseAddress(buffer) : CVPixelBufferGetBaseAddressOfPlane(buffer, 0);
    size_t width = bgra ? CVPixelBufferGetWidth(buffer) : CVPixelBufferGetWidthOfPlane(buffer, 0);
    size_t height = bgra ? CVPixelBufferGetHeight(buffer) : CVPixelBufferGetHeightOfPlane(buffer, 0);
    size_t stride = bgra ? CVPixelBufferGetBytesPerRow(buffer) : CVPixelBufferGetBytesPerRowOfPlane(buffer, 0);
    BOOL valid = base && width && height && width <= stride / (bgra ? 4 : 1);
    if (valid) {
        for (size_t y = 0; y < NeuralGridHeight; y++) {
            const uint8_t *row = base + ((2*y+1)*height/(2*NeuralGridHeight))*stride;
            for (size_t x = 0; x < NeuralGridWidth; x++) {
                size_t px = (2*x+1)*width/(2*NeuralGridWidth);
                const uint8_t *p = row + px*(bgra ? 4 : 1);
                grid[y*NeuralGridWidth+x] = bgra ? (uint8_t)((29*p[0]+150*p[1]+77*p[2]) >> 8) : p[0];
            }
        }
    }
    if (valid && thumbnail) *thumbnail = NeuralMakePreview(base,width,height,stride,bgra);
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    return valid;
}

static NSUInteger NeuralEffectiveFPS(NSUInteger target) {
    NSProcessInfo *info = NSProcessInfo.processInfo;
    if (@available(iOS 11.0, *)) {
        if (info.thermalState == NSProcessInfoThermalStateCritical) return 0;
    }
    return info.lowPowerModeEnabled ? MIN(target, 15) : target;
}

// ReplayKit may attach an EXIF orientation. If absent, use the buffer as
// delivered; the overlay below rejects an aspect-ratio mismatch.
static CGImagePropertyOrientation NeuralSampleOrientation(CMSampleBufferRef sample) {
    CFTypeRef value = CMGetAttachment(sample, (__bridge CFStringRef)RPVideoSampleOrientationKey, NULL);
    if (value && CFGetTypeID(value) == CFNumberGetTypeID()) {
        NSInteger orientation = [(__bridge NSNumber *)value integerValue];
        if (orientation >= 1 && orientation <= 8) return (CGImagePropertyOrientation)orientation;
    }
    return kCGImagePropertyOrientationUp;
}

static double NeuralPreferencePercent(NSString *key,double fallback) {
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    return [defaults objectForKey:key]?[defaults doubleForKey:key]:fallback;
}
static NeuralOverlayRect NeuralMathRect(CGRect r) {
    return (NeuralOverlayRect){r.origin.x,r.origin.y,r.size.width,r.size.height};
}

// Store only coordinates and labels, never captured pixels or raw observations.
@interface NeuralDetectedObject : NSObject
@property(nonatomic) CGRect boundingBox;
@property(nonatomic,copy) NSString *label;
@property(nonatomic) float confidence;
@property(nonatomic) BOOL visionEstimate;
@end
@implementation NeuralDetectedObject
@end


/* Read-only experimental display tracker. The serial worker owns the
 * Vision requests; bounds and time limits prevent indefinite estimates. */
@interface NeuralVisionBatch : NSObject
@property(nonatomic,strong) VNSequenceRequestHandler *handler;
@property(nonatomic,copy) NSArray<VNTrackObjectRequest *> *requests;
@property(nonatomic,copy) NSArray<NSString *> *labels;
@property(nonatomic) double seedTime;
@property(nonatomic) double lastTime;
@property(nonatomic) double refreshLimit;
@property(nonatomic) unsigned stableFrames;
@property(nonatomic) CGSize imageSize;
@property(nonatomic) CGRect roi;
@end
@implementation NeuralVisionBatch
@end

static BOOL NeuralVisionValidBox(CGRect box, CGRect roi) {
    return isfinite(box.origin.x) && isfinite(box.origin.y) &&
        isfinite(box.size.width) && isfinite(box.size.height) &&
        box.size.width>0 && box.size.height>0 && CGRectContainsRect(roi,box);
}

static NeuralVisionBatch *NeuralVisionSeed(NSArray<NeuralDetectedObject *> *objects,
        CVPixelBufferRef buffer, CGRect roi, CGSize size, double frame) {
    // Limit work rather than silently tracking just a subset of the objects.
    if (!objects.count || objects.count>4) return nil;
    NSMutableArray *requests=[NSMutableArray array];
    NSMutableArray *labels=[NSMutableArray array];
    for (NeuralDetectedObject *object in objects) {
        if (object.confidence<.5f || !NeuralVisionValidBox(object.boundingBox,roi)) return nil;
        VNDetectedObjectObservation *seed=[VNDetectedObjectObservation observationWithBoundingBox:object.boundingBox];
        VNTrackObjectRequest *request=[[VNTrackObjectRequest alloc] initWithDetectedObjectObservation:seed];
        request.trackingLevel=VNRequestTrackingLevelFast;
        [requests addObject:request];
        [labels addObject:object.label ?: @"objet"];
    }
    NeuralVisionBatch *batch=[NeuralVisionBatch new];
    batch.handler=[VNSequenceRequestHandler new];
    batch.requests=requests;
    batch.labels=labels;
    batch.seedTime=batch.lastTime=frame;
    batch.refreshLimit=.10;
    batch.imageSize=size;
    batch.roi=roi;
    // Initialize each tracker on the same full-resolution frame used by YOLO.
    if (![batch.handler performRequests:batch.requests onCVPixelBuffer:buffer error:NULL]) return nil;
    for (VNTrackObjectRequest *request in batch.requests) {
        VNDetectedObjectObservation *result=(VNDetectedObjectObservation *)request.results.firstObject;
        if (![result isKindOfClass:VNDetectedObjectObservation.class] ||
            !isfinite(result.confidence) || result.confidence<.5f ||
            !NeuralVisionValidBox(result.boundingBox,roi)) return nil;
        request.inputObservation=result;
    }
    return batch;
}

static NSArray<NeuralDetectedObject *> *NeuralVisionAdvance(NeuralVisionBatch *batch,
        CVPixelBufferRef buffer, double frame, BOOL adaptive) {
    if (![batch.handler performRequests:batch.requests onCVPixelBuffer:buffer error:NULL]) return nil;
    NSMutableArray *objects=[NSMutableArray array];
    double minimumConfidence=1;
    BOOL geometryStable=YES;
    for (NSUInteger i=0;i<batch.requests.count;i++) {
        VNTrackObjectRequest *request=batch.requests[i];
        VNDetectedObjectObservation *result=(VNDetectedObjectObservation *)request.results.firstObject;
        if (![result isKindOfClass:VNDetectedObjectObservation.class] ||
            !isfinite(result.confidence) || result.confidence<.5f ||
            !NeuralVisionValidBox(result.boundingBox,batch.roi)) return nil;
        if (adaptive) {
            minimumConfidence=MIN(minimumConfidence,result.confidence);
            CGRect previous=request.inputObservation.boundingBox;
            double previousArea=previous.size.width*previous.size.height;
            double ratio=previousArea>0?result.boundingBox.size.width*result.boundingBox.size.height/previousArea:0;
            if (!isfinite(ratio) || ratio<.75 || ratio>1.33) geometryStable=NO;
        }
        request.inputObservation=result;
        NeuralDetectedObject *object=[NeuralDetectedObject new];
        object.boundingBox=result.boundingBox;
        object.confidence=result.confidence;
        object.label=batch.labels[i];
        object.visionEstimate=YES;
        [objects addObject:object];
    }
    if (adaptive) {
        if (minimumConfidence<.65) return nil;
        if (minimumConfidence>=.80 && geometryStable) batch.stableFrames=MIN(2u,batch.stableFrames+1);
        else batch.stableFrames=0;
        batch.refreshLimit=NeuralHybridAdaptiveLimit(minimumConfidence,geometryStable,batch.stableFrames);
    }
    batch.lastTime=frame;
    return [objects copy];
}

@interface NeuralDetectionOverlay : UIView
@property (nonatomic) CGSize imageSize;
@property (nonatomic) CGRect imageRect;
@property (nonatomic, copy) NSArray<NeuralDetectedObject *> *observations;
@property (nonatomic, copy) NSString *status;
@property (nonatomic) CGRect roi;
@property (nonatomic, strong) NeuralDetectedObject *trackedObject;
@property (nonatomic, strong) NeuralDetectedObject *waitingObject;
@property (nonatomic) CGRect trackedRect;
@property (nonatomic) CGRect forecastRect;
- (BOOL)isAlignedWithImageSize:(CGSize)imageSize imageRect:(CGRect)imageRect;
@end

@implementation NeuralDetectionOverlay
- (BOOL)isAlignedWithImageSize:(CGSize)imageSize imageRect:(CGRect)imageRect {
    if (CGRectIsEmpty(imageRect)) imageRect=self.bounds;
    // Direct frames are projected into the actual video rectangle. Refuse
    // partially visible, zoomed or rotated content instead of guessing.
    UIWindow *window = self.window;
    CGRect windowRect = window ? [self convertRect:self.bounds toView:window] : CGRectZero;
    CGRect windowBounds = window ? window.bounds : CGRectZero;
    BOOL fullScreen = window && fabs(windowRect.origin.x - windowBounds.origin.x) <= 2 &&
        fabs(windowRect.origin.y - windowBounds.origin.y) <= 2 &&
        fabs(windowRect.size.width - windowBounds.size.width) <= 2 &&
        fabs(windowRect.size.height - windowBounds.size.height) <= 2;
    return fullScreen && CGRectContainsRect(CGRectInset(self.bounds,-1,-1),imageRect) &&
        NeuralOverlayAspectMatches(imageSize.width,imageSize.height,imageRect.size.width,imageRect.size.height);
}
- (void)drawRect:(CGRect)dirtyRect {
    CGContextRef context=UIGraphicsGetCurrentContext();
    if (!context) return;
    CGFloat width=self.bounds.size.width,height=self.bounds.size.height;
    CGRect imageRect=CGRectIsEmpty(self.imageRect)?self.bounds:self.imageRect;
    BOOL aligned=[self isAlignedWithImageSize:self.imageSize imageRect:imageRect];
    UIColor *green = [UIColor colorWithRed:.25 green:1 blue:.58 alpha:1];
    NSDictionary *labelAttributes = @{NSFontAttributeName:[UIFont boldSystemFontOfSize:11],
                                      NSForegroundColorAttributeName:UIColor.whiteColor};
    if (aligned) {
        NeuralOverlayRect region;
        if (NeuralOverlayProjectInRect(NeuralMathRect(self.roi),NeuralMathRect(imageRect),&region)) {
            CGContextSaveGState(context);
            [[UIColor colorWithRed:.25 green:.75 blue:1 alpha:1] setStroke];
            CGFloat dashes[]={6,4};
            CGContextSetLineDash(context,0,dashes,2);
            CGContextSetLineWidth(context,2.0);
            CGFloat diameter=MIN(region.width,region.height);
            CGRect circle=CGRectMake(region.x+(region.width-diameter)/2,region.y+(region.height-diameter)/2,diameter,diameter);
            CGContextStrokeEllipseInRect(context,CGRectInset(circle,1,1));
            CGContextRestoreGState(context);
        }
        for (NeuralDetectedObject *object in self.observations) {
            // A retained last-known box is shown separately as a dashed wait,
            // not re-presented as a fresh model detection.
            if (object==self.waitingObject) continue;
            BOOL tracked=object==self.trackedObject;
            CGContextSaveGState(context);
            [(tracked?[UIColor colorWithRed:1 green:.67 blue:.15 alpha:1]:(object.visionEstimate?[UIColor colorWithRed:.35 green:.74 blue:1 alpha:1]:green)) setStroke];
            if (object.visionEstimate) { CGFloat dashes[]={4,3}; CGContextSetLineDash(context,0,dashes,2); }
            CGContextSetLineWidth(context,tracked?3.0:1.5);
            CGRect box = tracked && !CGRectIsEmpty(self.trackedRect)?self.trackedRect:object.boundingBox;
            NeuralOverlayRect rect;
            if (!NeuralOverlayProjectInRect(NeuralMathRect(box),NeuralMathRect(imageRect),&rect)) { CGContextRestoreGState(context); continue; }
            CGRect projected = CGRectMake(rect.x,rect.y,rect.width,rect.height);
            CGContextStrokeRect(context, projected);
            CGContextRestoreGState(context);
            NSString *text = [NSString stringWithFormat:@"%@%@ %.0f%%", object.visionEstimate?@"Vision · ":@"", object.label ?: @"objet", object.confidence*100.0];
            CGSize size = [text sizeWithAttributes:labelAttributes];
            CGFloat labelWidth = MIN(size.width + 8, width);
            CGFloat x = MIN(MAX(0,rect.x),MAX(0,width-labelWidth));
            CGFloat y = MAX(0,rect.y-size.height-4);
            [[UIColor colorWithWhite:0 alpha:.75] setFill];
            CGContextFillRect(context, CGRectMake(x,y,labelWidth,size.height+4));
            [text drawInRect:CGRectMake(x+4,y+2,MAX(0,labelWidth-8),size.height) withAttributes:labelAttributes];
        }
        if (!CGRectIsEmpty(self.forecastRect)) {
            NeuralOverlayRect rect;
            if (NeuralOverlayProjectInRect(NeuralMathRect(self.forecastRect),NeuralMathRect(imageRect),&rect)) {
                CGContextSaveGState(context);
                [[UIColor colorWithRed:.75 green:.55 blue:1 alpha:.9] setStroke];
                CGFloat dashes[]={3,4};
                CGContextSetLineDash(context,0,dashes,2);
                CGContextSetLineWidth(context,2.0);
                CGContextStrokeRect(context,CGRectMake(rect.x,rect.y,rect.width,rect.height));
                CGContextRestoreGState(context);
                [@"Prévision" drawAtPoint:CGPointMake(rect.x,MAX(0,rect.y-14)) withAttributes:labelAttributes];
            }
        }
        if (self.waitingObject && !CGRectIsEmpty(self.trackedRect)) {
            NeuralOverlayRect rect;
            if (NeuralOverlayProjectInRect(NeuralMathRect(self.trackedRect),NeuralMathRect(imageRect),&rect)) {
                CGContextSaveGState(context);
                [[UIColor colorWithRed:1 green:.67 blue:.15 alpha:.8] setStroke];
                CGFloat dashes[]={5,4};
                CGContextSetLineDash(context,0,dashes,2);
                CGContextSetLineWidth(context,2.0);
                CGContextStrokeRect(context,CGRectMake(rect.x,rect.y,rect.width,rect.height));
                CGContextRestoreGState(context);
                NSString *waiting=@"Attente";
                CGSize size=[waiting sizeWithAttributes:labelAttributes];
                CGFloat x=MIN(MAX(0,rect.x),MAX(0,width-size.width-8));
                CGFloat y=MAX(0,rect.y-size.height-4);
                [[UIColor colorWithWhite:0 alpha:.75] setFill];
                CGContextFillRect(context,CGRectMake(x,y,size.width+8,size.height+4));
                [waiting drawAtPoint:CGPointMake(x+4,y+2) withAttributes:labelAttributes];
            }
        }
    }
    NSString *status = self.status ?: @"Neural";
    if (self.imageSize.width > 0 && !aligned) status = [status stringByAppendingString:@" • cadrage incompatible"];
    UIEdgeInsets safe = self.safeAreaInsets;
    CGFloat x = safe.left + 8, y = safe.top + 6;
    CGFloat available = MAX(0,width-x-safe.right-8);
    CGSize size = [status sizeWithAttributes:labelAttributes];
    CGFloat statusWidth = MIN(available,size.width+12);
    if (statusWidth > 12) {
        [[UIColor colorWithWhite:0 alpha:.7] setFill];
        CGContextFillRect(context,CGRectMake(x,y,statusWidth,size.height+8));
        [status drawInRect:CGRectMake(x+6,y+4,statusWidth-12,size.height) withAttributes:labelAttributes];
    }
}
@end

// One outbound private-LAN connection. All socket operations run on a worker;
// the only main-thread events are verified M2 transitions and disconnects.
@interface NeuralM2Session : NSObject
@property(nonatomic,copy) NSString *host;
@property(nonatomic,copy) NSData *key;
@property(nonatomic,copy) NSArray<NSNumber *> *triggerKeys;
@property(nonatomic) uint8_t recoilKey;
@property(atomic) double lastVerified;
@property(nonatomic,copy) void (^stateChanged)(BOOL connected,uint8_t buttons,double eventTime);
@property(atomic) BOOL cancelled;
@property(atomic,copy) NSString *submittedPIN;
@property(nonatomic,copy) void (^requestPIN)(void);
@property(nonatomic,copy) void (^verifiedPIN)(void);
@property(nonatomic,copy) void (^pairingFinished)(NSData *key);
- (void)run;
- (void)runPairing;
@end

static BOOL NeuralM2WaitFD(int fd,short events,double deadline,NeuralM2Session *session) {
    while (!session.cancelled) {
        double remaining=deadline-CACurrentMediaTime();
        if (remaining<=0) return NO;
        struct pollfd descriptor={.fd=fd,.events=events,.revents=0};
        int r=poll(&descriptor,1,(int)MIN(100.0,ceil(remaining*1000)));
        if (r<0 && errno==EINTR) continue;
        if (r<=0) { if (r==0) continue; return NO; }
        // A short probe response may be readable together with FIN.
        if (descriptor.revents&events) return YES;
        if (descriptor.revents&(POLLERR|POLLHUP|POLLNVAL)) return NO;
    }
    return NO;
}
static BOOL NeuralM2Transfer(int fd,void *buffer,size_t length,BOOL sending,double timeout,NeuralM2Session *session) {
    double deadline=CACurrentMediaTime()+timeout;
    size_t offset=0;
    while (offset<length && !session.cancelled) {
        if (!NeuralM2WaitFD(fd,sending?POLLOUT:POLLIN,deadline,session)) return NO;
        ssize_t n=sending?send(fd,(uint8_t *)buffer+offset,length-offset,0):
                          recv(fd,(uint8_t *)buffer+offset,length-offset,0);
        if (n<0 && (errno==EINTR || errno==EAGAIN || errno==EWOULDBLOCK)) continue;
        if (n<=0) return NO;
        offset+=(size_t)n;
    }
    return offset==length && !session.cancelled;
}
static int NeuralM2Connect(NeuralM2Session *session) {
    struct sockaddr_in address={0};
    address.sin_len=sizeof(address);
    address.sin_family=AF_INET;
    address.sin_port=htons(NeuralM2Port);
    if (inet_pton(AF_INET,session.host.UTF8String,&address.sin_addr)!=1 ||
        !NeuralM2PrivateIPv4(ntohl(address.sin_addr.s_addr))) return -1;
    int fd=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);
    if (fd<0) return -1;
    int flags=fcntl(fd,F_GETFL,0), one=1;
    if (flags<0 || fcntl(fd,F_SETFL,flags|O_NONBLOCK)<0 ||
        setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one))<0) {
        close(fd); return -1;
    }
    setsockopt(fd,IPPROTO_TCP,TCP_NODELAY,&one,sizeof(one));
    int r=connect(fd,(struct sockaddr *)&address,sizeof(address));
    if (r<0) {
        if (errno!=EINPROGRESS || !NeuralM2WaitFD(fd,POLLOUT,CACurrentMediaTime()+1.0,session)) {
            close(fd); return -1;
        }
        int error=0; socklen_t len=sizeof(error);
        if (getsockopt(fd,SOL_SOCKET,SO_ERROR,&error,&len)<0 || error) {
            close(fd); return -1;
        }
    }
    return fd;
}

// Keychain entries are scoped to the paired GameStream server certificate.
// The PC keeps only a process-local key, never a long-lived credential.
static NSDictionary *NeuralSessionQuery(NSData *cert) {
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(cert.bytes,(CC_LONG)cert.length,digest);
    NSString *account=[[NSData dataWithBytes:digest length:sizeof(digest)] base64EncodedStringWithOptions:0];
    return @{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService:@"MoonlightNeural.SunshineSession.v1",
             (__bridge id)kSecAttrAccount:account};
}
static NSData *NeuralLoadSession(NSDictionary *query) {
    NSMutableDictionary *lookup=[query mutableCopy];
    lookup[(__bridge id)kSecReturnData]=@YES;
    CFTypeRef data=NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)lookup,&data)!=errSecSuccess) return nil;
    return CFBridgingRelease(data);
}
static void NeuralSaveSession(NSDictionary *query,NSData *key) {
    if (!query) return;
    SecItemDelete((__bridge CFDictionaryRef)query);
    if (!key) return;
    NSMutableDictionary *entry=[query mutableCopy];
    entry[(__bridge id)kSecAttrAccessible]=(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
    entry[(__bridge id)kSecValueData]=key;
    SecItemAdd((__bridge CFDictionaryRef)entry,NULL);
}
static NSString *NeuralLANAddress(NSString *host) {
    struct addrinfo hints={0}, *addresses=NULL;
    hints.ai_family=AF_INET;
    hints.ai_socktype=SOCK_STREAM;
    if (!host.length || getaddrinfo(host.UTF8String,NULL,&hints,&addresses)!=0) return nil;
    NSString *result=nil;
    for (struct addrinfo *info=addresses;info;info=info->ai_next) {
        struct in_addr ip=((struct sockaddr_in *)info->ai_addr)->sin_addr;
        char buf[INET_ADDRSTRLEN];
        if (NeuralM2PrivateIPv4(ntohl(ip.s_addr)) && inet_ntop(AF_INET,&ip,buf,sizeof(buf))) {
            result=[NSString stringWithUTF8String:buf]; break;
        }
    }
    freeaddrinfo(addresses);
    return result;
}

static NSData *NeuralM2PairKey(const uint8_t server[81],const uint8_t client[81],SecKeyRef local) {
    if (server[0]!=4) return nil;
    NSDictionary *attributes=@{(__bridge id)kSecAttrKeyType:(__bridge id)kSecAttrKeyTypeECSECPrimeRandom,
                               (__bridge id)kSecAttrKeyClass:(__bridge id)kSecAttrKeyClassPublic,
                               (__bridge id)kSecAttrKeySizeInBits:@256};
    NSData *point=[NSData dataWithBytes:server length:65];
    SecKeyRef peer=SecKeyCreateWithData((__bridge CFDataRef)point,(__bridge CFDictionaryRef)attributes,NULL);
    if (!peer) return nil;
    CFDataRef raw=SecKeyCopyKeyExchangeResult(local,kSecKeyAlgorithmECDHKeyExchangeStandard,peer,
                                               (__bridge CFDictionaryRef)@{},NULL);
    CFRelease(peer);
    if (!raw) return nil;
    uint8_t digest[32], key[32], transcript[167];
    if (CFDataGetLength(raw)!=32) { CFRelease(raw); return nil; }
    CC_SHA256(CFDataGetBytePtr(raw),32,digest);
    CFRelease(raw);
    memcpy(transcript,"M2KEY",5);
    memcpy(transcript+5,server,81);
    memcpy(transcript+86,client,81);
    CCHmac(kCCHmacAlgSHA256,digest,sizeof(digest),transcript,sizeof(transcript),key);
    NSData *result=[NSData dataWithBytes:key length:sizeof(key)];
    memset(digest,0,sizeof(digest)); memset(key,0,sizeof(key));
    return result;
}
static void NeuralM2Commit(const char *role,const uint8_t reveal[81],uint8_t out[32]) {
    uint8_t message[86];
    memcpy(message,role,5);
    memcpy(message+5,reveal,81);
    CC_SHA256(message,sizeof(message),out);
}
static void NeuralM2PairTag(NSData *key,const char *label,uint8_t out[32]) {
    CCHmac(kCCHmacAlgSHA256,key.bytes,key.length,label,strlen(label),out);
}
@implementation NeuralM2Session
- (NSData *)performPairing:(int)fd {
    NSDictionary *attributes=@{(__bridge id)kSecAttrKeyType:(__bridge id)kSecAttrKeyTypeECSECPrimeRandom,
                               (__bridge id)kSecAttrKeySizeInBits:@256};
    SecKeyRef local=SecKeyCreateRandomKey((__bridge CFDictionaryRef)attributes,NULL);
    if (!local) return nil;
    SecKeyRef publicKey=SecKeyCopyPublicKey(local);
    CFDataRef point=publicKey?SecKeyCopyExternalRepresentation(publicKey,NULL):NULL;
    if (publicKey) CFRelease(publicKey);
    uint8_t client[81],server[81],commit[32],clientCommit[32],expected[32],mode='P';
    BOOL ok=point && CFDataGetLength(point)==65 && CFDataGetBytePtr(point)[0]==4;
    if (ok) memcpy(client,CFDataGetBytePtr(point),65);
    if (point) CFRelease(point);
    arc4random_buf(client+65,16);
    if (ok) {
        NeuralM2Commit("M2PI1",client,clientCommit);
        ok=NeuralM2Transfer(fd,&mode,1,YES,.5,self) &&
           NeuralM2Transfer(fd,commit,sizeof(commit),NO,2,self) &&
           NeuralM2Transfer(fd,clientCommit,sizeof(clientCommit),YES,.5,self) &&
           NeuralM2Transfer(fd,server,sizeof(server),NO,2,self);
        if (ok) {
            NeuralM2Commit("M2PH1",server,expected);
            ok=NeuralM2TagEqual(commit,expected,sizeof(expected)) &&
               NeuralM2Transfer(fd,client,sizeof(client),YES,.5,self);
        }
    }
    NSData *key=ok?NeuralM2PairKey(server,client,local):nil;
    CFRelease(local);
    if (!key || self.cancelled) return nil;
    NeuralM2PairTag(key,"M2PIN1",expected);
    NSString *pin=[NSString stringWithFormat:@"%04u",NeuralM2PIN(expected)];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.cancelled && self.requestPIN) self.requestPIN();
    });
    double deadline=CACurrentMediaTime()+58;
    while (!self.cancelled && !self.submittedPIN && CACurrentMediaTime()<deadline)
        [NSThread sleepForTimeInterval:.05];
    NSString *submitted=self.submittedPIN;
    if (self.cancelled || !NeuralM2ValidPIN(submitted.UTF8String) || ![pin isEqualToString:submitted]) return nil;
    NeuralM2PairTag(key,"M2PAIRCLIENT1",expected);
    if (!NeuralM2Transfer(fd,expected,sizeof(expected),YES,.5,self)) return nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.cancelled && self.verifiedPIN) self.verifiedPIN();
    });
    uint8_t proof[32];
    NeuralM2PairTag(key,"M2PAIRHOST1",expected);
    if (!NeuralM2Transfer(fd,proof,sizeof(proof),NO,60,self) ||
        !NeuralM2TagEqual(proof,expected,sizeof(proof))) return nil;
    NeuralM2PairTag(key,"M2PAIRACK1",expected);
    if (!NeuralM2Transfer(fd,expected,sizeof(expected),YES,.5,self)) return nil;
    return key;
}
- (void)runPairing {
    @autoreleasepool {
        int fd=NeuralM2Connect(self);
        NSData *key=fd>=0?[self performPairing:fd]:nil;
        if (fd>=0) close(fd);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.cancelled && self.pairingFinished) self.pairingFinished(key);
        });
    }
}

- (void)publishConnected:(BOOL)connected buttons:(uint8_t)buttons {
    double time=CACurrentMediaTime();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.cancelled && self.stateChanged) self.stateChanged(connected,buttons,time);
    });
}
- (void)run {
    while (!self.cancelled) {
        @autoreleasepool {
            int fd=NeuralM2Connect(self);
            BOOL verified=NO; uint8_t previous=0;
            if (fd>=0) {
                NSData *key=self.key;
                uint8_t server[NeuralM2NonceSize], reply[NeuralM2ListClientPacketSize+1], auth[NeuralM2ListAuthMessageSize+1];
                uint8_t keys[NeuralM2MaxTriggerKeys]={0};
                NSUInteger count=self.triggerKeys.count;
                for (NSUInteger i=0;i<MIN(count,(NSUInteger)NeuralM2MaxTriggerKeys);i++)
                    keys[i]=self.triggerKeys[i].unsignedCharValue;
                uint8_t mode=self.recoilKey?'R':count>1?'L':(keys[0]==2?'S':'K');
                BOOL ok=count<=NeuralM2MaxTriggerKeys && (count?NeuralM2ValidTriggerList(keys):mode=='R') &&
                    NeuralM2Transfer(fd,&mode,1,YES,.5,self) && NeuralM2Transfer(fd,server,sizeof(server),NO,1.5,self);
                if (ok) {
                    arc4random_buf(reply,NeuralM2NonceSize);
                    if (mode=='R') {
                        memcpy(reply+16,keys,NeuralM2MaxTriggerKeys);
                        reply[16+NeuralM2MaxTriggerKeys]=self.recoilKey;
                        memcpy(auth,"M2R1",4);
                        memcpy(auth+4,server,16);
                        memcpy(auth+20,reply,16+NeuralM2MaxTriggerKeys+1);
                        CCHmac(kCCHmacAlgSHA256,key.bytes,key.length,auth,sizeof(auth),reply+16+NeuralM2MaxTriggerKeys+1);
                        ok=NeuralM2Transfer(fd,reply,sizeof(reply),YES,.5,self);
                    } else if (mode=='L') {
                        memcpy(reply+NeuralM2NonceSize,keys,NeuralM2MaxTriggerKeys);
                        NeuralM2ListAuthMessage(server,reply,keys,auth);
                        CCHmac(kCCHmacAlgSHA256,key.bytes,key.length,auth,NeuralM2ListAuthMessageSize,reply+NeuralM2NonceSize+NeuralM2MaxTriggerKeys);
                        ok=NeuralM2Transfer(fd,reply,NeuralM2ListClientPacketSize,YES,.5,self);
                    } else if (mode=='K') {
                        reply[NeuralM2NonceSize]=keys[0];
                        NeuralM2KeyAuthMessage(server,reply,keys[0],auth);
                        CCHmac(kCCHmacAlgSHA256,key.bytes,key.length,auth,NeuralM2KeyAuthMessageSize,reply+NeuralM2NonceSize+1);
                        ok=NeuralM2Transfer(fd,reply,NeuralM2KeyClientPacketSize,YES,.5,self);
                    } else {
                        NeuralM2AuthMessage(server,reply,auth);
                        CCHmac(kCCHmacAlgSHA256,key.bytes,key.length,auth,NeuralM2AuthMessageSize,reply+NeuralM2NonceSize);
                        ok=NeuralM2Transfer(fd,reply,NeuralM2ClientPacketSize,YES,.5,self);
                    }
                }
                uint64_t lastSequence=0;
                while (ok && !self.cancelled) {
                    uint8_t packet[NeuralM2StatePacketSize], message[NeuralM2StateMessageSize], expected[NeuralM2TagSize];
                    // Missing heartbeat is a disconnect, never a latched hold.
                    if (!NeuralM2Transfer(fd,packet,sizeof(packet),NO,.35,self)) break;
                    NeuralM2StateMessage(server,reply,packet,message);
                    CCHmac(kCCHmacAlgSHA256,key.bytes,key.length,message,sizeof(message),expected);
                    uint64_t sequence=0; uint8_t buttons=0;
                    if (!NeuralM2TagEqual(expected,packet+9,sizeof(expected)) ||
                        !NeuralM2ParseButtons(packet,lastSequence,mode=='R',&sequence,&buttons)) break;
                    self.lastVerified=CACurrentMediaTime();
                    lastSequence=sequence;
                    if (!verified || previous!=buttons) {
                        [self publishConnected:YES buttons:buttons];
                        previous=buttons;
                    }
                    verified=YES;
                }
                close(fd);
            }
            if (verified) [self publishConnected:NO buttons:0];
        }
        // Throttle reconnections; cancellation is checked throughout the wait.
        for (int i=0;i<10 && !self.cancelled;i++) [NSThread sleepForTimeInterval:.1];
    }
}
@end

@interface MoonlightNeuralCoach ()
- (BOOL)startCaptureWithTargetFPS:(NSUInteger)fps modelURL:(NSURL *)modelURL hybrid:(BOOL)hybrid adaptive:(BOOL)adaptive latest:(BOOL)latest;
- (void)acceptBuffer:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation direct:(BOOL)direct imageRect:(CGRect)imageRect sourceTime:(double)sourceTime;
- (void)submitBuffer:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation direct:(BOOL)direct imageRect:(CGRect)imageRect sourceTime:(double)sourceTime pending:(BOOL)pending expectedGeneration:(NSUInteger)expectedGeneration arrived:(double)arrived;
- (void)clearLatestFrameLocked;
- (void)refreshDetectionOverlay;
- (void)resetVisualForecast;
- (void)updateDetectionOverlayTimer;
- (void)updateM2Bridge;
- (void)stopM2Bridge;
- (void)trackingReleased;
- (void)loseTracking;
- (BOOL)beginTrackingWithM2:(BOOL)m2;
@end

static NSArray<NSNumber *> *NeuralValidatedPCKeys(id keys) {
    if (![keys isKindOfClass:NSArray.class] || [keys count]>NeuralM2MaxTriggerKeys) return nil;
    NSMutableSet<NSNumber *> *unique=[NSMutableSet set];
    for (id value in keys) {
        if (![value isKindOfClass:NSNumber.class]) return nil;
        double number=[value doubleValue];
        if (number<1 || number>255 || floor(number)!=number || !NeuralM2ValidTriggerKey((unsigned)number)) return nil;
        [unique addObject:@((unsigned)number)];
    }
    if (unique.count!=[keys count]) return nil;
    return [[unique allObjects] sortedArrayUsingSelector:@selector(compare:)];
}

@implementation MoonlightNeuralCoach {
    dispatch_queue_t _analysisQueue;
    // Main-thread state.
    NeuralCaptureState _state;
    BOOL _wanted;
    NSString *_error;
    BOOL _decodedVideoAvailable, _directRequestedForSession;
    NSString *_decodedVideoReason;
    NeuralDetectionOverlay *_detectionOverlay;
    NSTimer *_detectionOverlayTimer;
    UIButton *_trackingButton;
    BOOL (^_cursorHandler)(CGPoint, BOOL, BOOL);
    // Main-thread state. No tracking is armed by default or on resume.
    BOOL _trackingEnabled, _trackingRelative, _trackingHeld, _trackingLost;
    double _trackingStart, _lastTrackingFrame;
    NeuralDetectedObject *_lockedObject;
    NeuralTrackContinuity _trackingContinuity;
    NeuralAntiShake _antiShake;
    NeuralOneEuro _cameraFilter;
    NeuralDrive _drive;
    NSTimer *_driveTimer;
    CGSize _driveSize;
    CGRect _driveRect, _driveROI;
    CGRect _trackingDisplayRect;
    // Forecast history uses measured boxes only.
    NeuralDetectedObject *_forecastPrevious;
    double _forecastFrame, _forecastHorizon;
    CGSize _forecastSize;
    CGRect _forecastImageRect, _forecastROI, _forecastRect;
    // Main-thread bridge configuration and exclusive hold ownership.
    NSString *_m2Host;
    NSData *_m2Key;
    NeuralM2Session *_m2Session, *_m2PairSession, *_sunshineProbe;
    NSDictionary *_sunshineQuery;
    NSString *_sunshineAddress;
    BOOL _m2Connected, _trackingOwnerM2;
    NeuralM2Trigger _m2Trigger, _recoilTrigger;
    NSTimer *_recoilTimer;
    double _recoilLast, _recoilResidual;
    // Protected by @synchronized(self): capture gates and statistics.
    BOOL _accepting, _paused, _busy, _hasPrevious, _usingDecodedVideo;
    double _detectorEndToEndSum, _detectorLastEndToEnd;
    NSUInteger _detectorStaleDrops;
    NSUInteger _generation, _target, _received, _processed, _busyDrops, _unsupported, _ocrCount, _ocrRuns;
    NSUInteger _darkFrames;
    NeuralCadence _cadence;
    NSUInteger _cadenceDrops;
    BOOL _previewEnabled;
    NSUInteger _previewEpoch;
    UIImage *_previewImage;
    double _lastPreview;
    VNFeaturePrintObservation *_previousFeature;
    double _lastFeature, _lastFeatureResult, _featureDistanceSum, _featureDuration;
    NSUInteger _featureRuns, _featurePairs, _featureErrors;
    double _lastOCR, _lastReceived, _lastProcessed;
    double _receivedDuration, _processedDuration, _elapsedProcessing, _motionSum;
    NSUInteger _receivedIntervals, _processedIntervals;
    NSUInteger _motionSamples;
    uint8_t _previous[NeuralGridCount];
    // Protected by the same capture lock. The request itself is used only
    // by the single serial analysis worker, and the model is loaded lazily.
    BOOL _detectionMode, _detectorLoadFailed, _hybridMode, _hybridAdaptive, _hybridLatest;
    // Capture lock: at most one retained decoder image waits for analysis.
    CVPixelBufferRef _latestBuffer;
    CGRect _latestImageRect;
    double _latestSourceTime, _latestArrival, _latestLastSubmitted;
    NSUInteger _latestGeneration, _latestQueued, _latestReplaced, _latestConsumed, _latestExpired;
    double _latestWaitSum, _latestWaitMax;
    NeuralVisionBatch *_hybridBatch;
    NSUInteger _hybridRuns, _hybridErrors, _hybridSeeds, _hybridExtendedFrames;
    double _hybridLastLimit;
    double _hybridDuration, _hybridSeedDuration;
    double _hybridVisualAgeSum, _hybridVisualAgeMax;
    NSUInteger _hybridVisualAgeCount;
    BOOL _hybridLastWasVision;
    NSURL *_detectorURL;
    NSString *_detectorName, *_detectorError;
    VNCoreMLRequest *_detectorRequest;
    NSArray<NeuralDetectedObject *> *_detectorObservations;
    CGSize _detectorImageSize, _detectorInputSize;
    double _circleDiameter;
    CGRect _detectorAppliedROI, _detectorImageRect;
    double _detectorLastFrame, _detectorLastSuccess, _detectorIntervalSum, _detectorDuration, _detectorLastMS;
    NSUInteger _detectorRuns, _detectorErrors, _detectorIntervals, _detectorCount;

}

- (instancetype)init {
    if ((self = [super init])) {
        _analysisQueue = dispatch_queue_create("com.moonlight.neural.analysis", DISPATCH_QUEUE_SERIAL);
        _target = 30;
        _directRequestedForSession=[NSUserDefaults.standardUserDefaults boolForKey:@"NeuralDirectDecoder"];
    }
    return self;
}

- (void)attachDetectionOverlayToView:(UIView *)view {
    NSAssert(NSThread.isMainThread, @"Overlay lifecycle must run on main thread");
    [_detectionOverlay removeFromSuperview];
    _detectionOverlay = [[NeuralDetectionOverlay alloc] initWithFrame:view.bounds];
    _detectionOverlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _detectionOverlay.backgroundColor = UIColor.clearColor;
    _detectionOverlay.opaque = NO;
    _detectionOverlay.contentMode = UIViewContentModeRedraw;
    _detectionOverlay.userInteractionEnabled = NO;
    _detectionOverlay.accessibilityElementsHidden = YES;
    _detectionOverlay.hidden = YES;
    [view addSubview:_detectionOverlay];
    [_trackingButton removeFromSuperview];
    _trackingButton=[UIButton buttonWithType:UIButtonTypeSystem];
    _trackingButton.translatesAutoresizingMaskIntoConstraints=NO;
    _trackingButton.backgroundColor=[UIColor colorWithWhite:.12 alpha:.88];
    _trackingButton.layer.cornerRadius=9;
    _trackingButton.layer.borderWidth=1;
    _trackingButton.layer.borderColor=UIColor.whiteColor.CGColor;
    _trackingButton.tintColor=UIColor.whiteColor;
    _trackingButton.titleLabel.font=[UIFont boldSystemFontOfSize:14];
    [_trackingButton setTitle:@"Suivre" forState:UIControlStateNormal];
    _trackingButton.accessibilityHint=@"Maintenir pour suivre un objet du bureau distant";
    _trackingButton.hidden=YES;
    [_trackingButton addTarget:self action:@selector(trackingPressed) forControlEvents:UIControlEventTouchDown];
    [_trackingButton addTarget:self action:@selector(trackingTouchReleased) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
    [view addSubview:_trackingButton];
    [NSLayoutConstraint activateConstraints:@[
        [_trackingButton.topAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.topAnchor constant:8],
        [_trackingButton.trailingAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.trailingAnchor constant:-12],
        [_trackingButton.widthAnchor constraintEqualToConstant:108],
        [_trackingButton.heightAnchor constraintEqualToConstant:44]
    ]];
    [self updateDetectionOverlayTimer];
}

- (void)setCursorHandler:(BOOL (^)(CGPoint, BOOL, BOOL))handler {
    NSAssert(NSThread.isMainThread,@"Cursor callback must be configured on main thread");
    _cursorHandler=[handler copy];
}
- (void)setTrackingEnabled:(BOOL)enabled relative:(BOOL)relative {
    NSAssert(NSThread.isMainThread,@"Tracking must be configured on main thread");
    [self stopM2Bridge];
    [self trackingReleased];
    [self resetVisualForecast];
    // The hybrid experiment is strictly visual, never a cursor source.
    @synchronized(self) { if (_hybridMode) enabled=NO; }
    _trackingEnabled=enabled;
    _trackingRelative=enabled && relative;
    _trackingButton.accessibilityHint=_trackingRelative?@"Maintenir pour suivre un objet dans la démo 3D plein écran":@"Maintenir pour suivre un objet du bureau distant";
    [self updateDetectionOverlayTimer];
}
- (void)cancelSunshineProbe {
    _sunshineProbe.cancelled=YES;
    _sunshineProbe=nil;
}

- (void)resumeSunshineHost:(NSString *)host certificate:(NSData *)certificate
                 needsPIN:(void (^)(NSString *address))needsPIN {
    if (!host.length || !certificate.length || _m2PairSession || _sunshineProbe || _m2Key) return;
    NeuralM2Session *probe=[NeuralM2Session new];
    _sunshineProbe=probe;
    _sunshineQuery=NeuralSessionQuery(certificate);
    NSDictionary *query=_sunshineQuery;
    __weak MoonlightNeuralCoach *weakSelf=self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
        probe.host=NeuralLANAddress(host);
        NSData *saved=NeuralLoadSession(query);
        BOOL found=NO, resumed=NO;
        for (int i=0;probe.host && !probe.cancelled && i<10;i++) {
            int fd=NeuralM2Connect(probe);
            if (fd<0) { [NSThread sleepForTimeInterval:.55]; continue; }
            uint8_t request[33]={'I'}, reply[36];
            arc4random_buf(request+1,32);
            found=NeuralM2Transfer(fd,request,sizeof(request),YES,.5,probe) &&
                  NeuralM2Transfer(fd,reply,sizeof(reply),NO,2,probe) && !memcmp(reply,"M2A1",4);
            close(fd);
            if (found && saved.length==NeuralM2PairKeySize) {
                uint8_t message[41], expected[32];
                memcpy(message,"M2RESUME1",9);
                memcpy(message+9,request+1,32);
                CCHmac(kCCHmacAlgSHA256,saved.bytes,saved.length,message,sizeof(message),expected);
                resumed=NeuralM2TagEqual(expected,reply+4,sizeof(expected));
            }
            break;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            MoonlightNeuralCoach *coach=weakSelf;
            if (!coach || coach->_sunshineProbe!=probe || probe.cancelled) return;
            coach->_sunshineProbe=nil;
            if (!found || coach->_paused || coach->_m2PairSession || coach->_m2Key) return;
            coach->_sunshineAddress=probe.host;
            if (resumed) {
                coach->_m2Host=probe.host;
                coach->_m2Key=saved;
                [coach updateM2Bridge];
            } else {
                needsPIN(probe.host);
            }
        });
    });
}

- (BOOL)beginM2PairingHost:(NSString *)host
               requestPIN:(void (^)(void))requestPIN
              verifiedPIN:(void (^)(void))verifiedPIN
               completion:(void (^)(BOOL,NSString *))completion {
    NSAssert(NSThread.isMainThread,@"Pairing must be configured on main thread");
    host=[host stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    struct in_addr address;
    if (!host.length || inet_pton(AF_INET,host.UTF8String,&address)!=1 ||
        !NeuralM2PrivateIPv4(ntohl(address.s_addr))) return NO;
    [self clearM2Bridge];
    NeuralM2Session *session=[NeuralM2Session new];
    session.host=host;
    session.requestPIN=requestPIN;
    session.verifiedPIN=verifiedPIN;
    _m2PairSession=session;
    __weak MoonlightNeuralCoach *weakSelf=self;
    __weak NeuralM2Session *weakSession=session;
    session.pairingFinished=^(NSData *key) {
        MoonlightNeuralCoach *coach=weakSelf;
        NeuralM2Session *active=weakSession;
        if (!coach || !active || coach->_m2PairSession!=active) return;
        coach->_m2PairSession=nil;
        BOOL success=key.length==NeuralM2PairKeySize;
        if (success) {
            coach->_m2Host=[active.host copy];
            coach->_m2Key=key;
            if ([active.host isEqualToString:coach->_sunshineAddress])
                NeuralSaveSession(coach->_sunshineQuery,key);
            [coach updateM2Bridge];
        }
        if (completion) completion(success,success?@"Compagnon PC associé pour cette session.":@"Association interrompue, PIN incorrect ou validation PC expirée. Réessaie.");
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{ [session runPairing]; });
    return YES;
}
- (void)submitM2PairingPIN:(NSString *)pin {
    NSAssert(NSThread.isMainThread,@"Pairing must run on main thread");
    _m2PairSession.submittedPIN=pin?:@"";
}
- (void)cancelM2Pairing {
    _m2PairSession.cancelled=YES;
    _m2PairSession=nil;
}
- (void)clearM2Bridge {
    NSAssert(NSThread.isMainThread,@"Pairing must be cleared on main thread");
    [self cancelSunshineProbe];
    [self cancelM2Pairing];
    [self stopM2Bridge];
    NeuralSaveSession(_sunshineQuery,nil);
    _m2Host=nil;
    _m2Key=nil;
}
- (BOOL)isM2BridgeConfigured { return _m2Host!=nil && _m2Key.length==NeuralM2PairKeySize; }
- (NSString *)m2BridgeHost { return _m2Host; }
+ (NSUInteger)pcFollowKeyLimit { return NeuralM2MaxTriggerKeys; }
- (NSArray<NSNumber *> *)pcFollowKeys {
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    id saved=[defaults objectForKey:@"NeuralPCFollowKeys"];
    if (saved) return NeuralValidatedPCKeys(saved) ?: @[];
    NSInteger old=[defaults integerForKey:@"NeuralPCFollowKey"];
    return old>=1 && old<=255 && NeuralM2ValidTriggerKey((unsigned)old)?@[@(old)]:@[@2];
}
+ (NSString *)pcFollowLabelForKey:(NSUInteger)key {
    switch (key) {
        case 1:return @"M1 · clic gauche";
        case 2:return @"M2 · clic droit";
        case 4:return @"M3 · molette";
        case 5:return @"M4 · latéral";
        case 6:return @"M5 · latéral";
        case 0xa0:return @"Maj gauche";
        case 0xa1:return @"Maj droite";
        case 0xa2:return @"Ctrl gauche";
        case 0xa3:return @"Ctrl droite";
        case 0xa4:return @"Alt gauche";
        case 0xa5:return @"Alt droite";
        default:if (key>=0x70 && key<=0x7b)
            return [NSString stringWithFormat:@"F%lu",(unsigned long)(key-0x70+1)];
    }
    return @"M2 · clic droit";
}
- (NSString *)pcFollowKeyLabel {
    NSMutableArray<NSString *> *labels=[NSMutableArray array];
    for (NSNumber *key in [self pcFollowKeys])
        [labels addObject:[MoonlightNeuralCoach pcFollowLabelForKey:key.unsignedIntegerValue]];
    return labels.count?[labels componentsJoinedByString:@" / "]:@"Aucune · tactile uniquement";
}
- (BOOL)setPCFollowKeys:(NSArray<NSNumber *> *)keys {
    NSAssert(NSThread.isMainThread,@"Shortcuts must be configured on main thread");
    NSArray<NSNumber *> *valid=NeuralValidatedPCKeys(keys);
    if (!valid) return NO;
    if ([valid isEqualToArray:[self pcFollowKeys]]) return YES;
    [self stopM2Bridge];
    [NSUserDefaults.standardUserDefaults setObject:valid forKey:@"NeuralPCFollowKeys"];
    [self updateM2Bridge];
    return YES;
}
- (void)stopRecoil {
    [_recoilTimer invalidate];
    _recoilTimer=nil;
    _recoilResidual=0;
}

- (void)startRecoil {
    [self stopRecoil];
    double rate=NeuralPreferencePercent(@"NeuralRecoilRate",120);
    if (!rate || !isfinite(rate) || !self.recoilHandler) return;
    _recoilLast=CACurrentMediaTime();
    __weak MoonlightNeuralCoach *weakSelf=self;
    _recoilTimer=[NSTimer timerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *timer) {
        MoonlightNeuralCoach *coach=weakSelf;
        if (!coach) { [timer invalidate]; return; }
        double now=CACurrentMediaTime();
        if (!coach->_m2Connected || !coach->_recoilTrigger.held || coach->_paused ||
            !coach.recoilHandler || now-coach->_m2Session.lastVerified>.16) {
            [coach stopRecoil];
            return;
        }
        int dy=NeuralRecoilStep(&coach->_recoilResidual,rate,now-coach->_recoilLast);
        coach->_recoilLast=now;
        if (!coach.recoilHandler((short)dy)) [coach stopRecoil];
    }];
    [NSRunLoop.mainRunLoop addTimer:_recoilTimer forMode:NSRunLoopCommonModes];
}

- (void)stopM2Bridge {
    [self stopRecoil];
    _m2Session.cancelled=YES;
    _m2Session=nil;
    _m2Connected=NO;
    _m2Trigger=(NeuralM2Trigger){0};
    _recoilTrigger=(NeuralM2Trigger){0};
    if (_trackingOwnerM2) [self trackingReleased];
}
- (void)updateM2Bridge {
    NSAssert(NSThread.isMainThread,@"Bridge lifecycle must run on main thread");
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    NSInteger binding=[prefs objectForKey:@"NeuralRecoilKey"]?[prefs integerForKey:@"NeuralRecoilKey"]:1;
    BOOL dual=[prefs boolForKey:@"NeuralRecoilEnabled"] &&
        binding>0 && binding<=255 && NeuralM2ValidTriggerKey((unsigned)binding);
    BOOL follow=_trackingEnabled && _wanted && _state==NeuralRunning && _accepting;
    NSArray<NSNumber *> *keys=follow ? [self pcFollowKeys] : @[];
    BOOL allowed=[self isM2BridgeConfigured] && (keys.count || dual) && !_paused &&
        UIApplication.sharedApplication.applicationState==UIApplicationStateActive;
    if (!allowed) { [self stopM2Bridge]; return; }
    uint8_t recoilKey=dual?(uint8_t)binding:0;
    if (_m2Session && _m2Session.recoilKey==recoilKey && [_m2Session.triggerKeys isEqualToArray:keys]) return;
    [self stopM2Bridge];
    NeuralM2Session *session=[NeuralM2Session new];
    session.host=_m2Host;
    session.key=_m2Key;
    session.triggerKeys=keys;
    session.recoilKey=recoilKey;
    _m2Session=session;
    __weak MoonlightNeuralCoach *weakSelf=self;
    __weak NeuralM2Session *weakSession=session;
    session.stateChanged=^(BOOL connected,uint8_t buttons,double eventTime) {
        MoonlightNeuralCoach *coach=weakSelf;
        NeuralM2Session *active=weakSession;
        if (!coach || !active || coach->_m2Session!=active) return;
        coach->_m2Connected=connected;
        NeuralM2Action recoil=NeuralM2TriggerUpdate(&coach->_recoilTrigger,connected,(buttons&2)!=0);
        if (!connected || recoil==NeuralM2End) [coach stopRecoil];
        else if (recoil==NeuralM2Begin && CACurrentMediaTime()-eventTime<=.16) [coach startRecoil];
        NeuralM2Action action=NeuralM2TriggerUpdate(&coach->_m2Trigger,connected,(buttons&1)!=0);
        if (!connected || action==NeuralM2End) {
            if (coach->_trackingOwnerM2) [coach trackingReleased];
        } else if (action==NeuralM2Begin && CACurrentMediaTime()-eventTime<=.3) {
            [coach beginTrackingWithM2:YES];
        }
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{ [session run]; });
}
- (void)trackingPressed { [self beginTrackingWithM2:NO]; }
- (void)trackingTouchReleased { if (!_trackingOwnerM2) [self trackingReleased]; }
- (BOOL)beginTrackingWithM2:(BOOL)m2 {
    if (_trackingHeld || !_trackingEnabled || !_wanted || _state!=NeuralRunning || !_cursorHandler ||
        UIApplication.sharedApplication.applicationState!=UIApplicationStateActive) return NO;
    @synchronized (self) { if (_paused || !_accepting) return NO; }
    [self resetVisualForecast];
    _trackingOwnerM2=m2;
    _trackingHeld=YES;
    _trackingLost=NO;
    _trackingStart=CACurrentMediaTime();
    _lastTrackingFrame=0;
    _lockedObject=nil;
    _trackingContinuity=(NeuralTrackContinuity){0};
    _antiShake=(NeuralAntiShake){0};
    _trackingDisplayRect=CGRectZero;
    [_trackingButton setTitle:@"Attente" forState:UIControlStateNormal];
    _trackingButton.backgroundColor=[UIColor colorWithRed:.12 green:.43 blue:.75 alpha:.93];
    return YES;
}
- (void)stopDrive {
    [_driveTimer invalidate];
    _driveTimer=nil;
    _drive=(NeuralDrive){0};
    _forecastRect=CGRectZero;
}

- (void)driveTick {
    double now=CACurrentMediaTime();
    NeuralRelativeDelta d;
    if (!_trackingHeld || !_trackingRelative || _trackingLost || _paused || !_wanted ||
        !_trackingContinuity.confirmed || _state!=NeuralRunning ||
        (_trackingOwnerM2 && (!_m2Connected || now-_m2Session.lastVerified>.16)) ||
        ![_detectionOverlay isAlignedWithImageSize:_driveSize imageRect:_driveRect] ||
        !NeuralDriveTick(&_drive,now,&d)) {
        [self stopDrive];
        return;
    }
    if (!self.driveHandler || !self.driveHandler((short)d.x,(short)d.y)) {
        [self loseTracking];
        return;
    }
    NeuralRecordMove(&_drive,now,d);
}

- (void)beginDriveTimer {
    if (_driveTimer) return;
    __weak MoonlightNeuralCoach *weakSelf=self;
    _driveTimer=[NSTimer timerWithTimeInterval:1.0/120 repeats:YES block:^(NSTimer *timer) {
        MoonlightNeuralCoach *coach=weakSelf;
        if (coach) [coach driveTick];
        else [timer invalidate];
    }];
    [NSRunLoop.mainRunLoop addTimer:_driveTimer forMode:NSRunLoopCommonModes];
}

- (void)trackingReleased {
    [self stopDrive];
    if (_trackingRelative) [self resetVisualForecast];
    _trackingOwnerM2=NO;
    _trackingHeld=NO;
    _trackingLost=NO;
    _lockedObject=nil;
    _trackingContinuity=(NeuralTrackContinuity){0};
    _antiShake=(NeuralAntiShake){0};
    _trackingDisplayRect=CGRectZero;
    _lastTrackingFrame=0;
    [_trackingButton setTitle:@"Suivre" forState:UIControlStateNormal];
    _trackingButton.backgroundColor=[UIColor colorWithWhite:.12 alpha:.88];
}
// A failed destination or connection is a hard stop, unlike an empty
// detection frame. The user must release the hold before retrying.
- (void)loseTracking {
    [self stopDrive];
    if (_trackingRelative) [self resetVisualForecast];
    _trackingLost=YES;
    _lockedObject=nil;
    _trackingContinuity=(NeuralTrackContinuity){0};
    _antiShake=(NeuralAntiShake){0};
    _trackingDisplayRect=CGRectZero;
    [_trackingButton setTitle:@"Arrêt" forState:UIControlStateNormal];
}
- (void)waitForTrackingAtTime:(double)now {
    [self stopDrive];
    if (_trackingRelative) [self resetVisualForecast];
    // Short gaps retain a matchable identity and the last display rectangle,
    // but send absolutely no mouse events. After a longer gap the same
    // held button waits for a new valid object near the region center.
    _antiShake=(NeuralAntiShake){0};
    NeuralTrackingMiss(&_trackingContinuity,now,.7);
    if (!_trackingContinuity.hasLock) {
        _lockedObject=nil;
        _trackingDisplayRect=CGRectZero;
    }
    [_trackingButton setTitle:@"Attente" forState:UIControlStateNormal];
}
- (CGRect)visualForecastWithObjects:(NSArray<NeuralDetectedObject *> *)observations
                             frame:(double)frame imageSize:(CGSize)imageSize imageRect:(CGRect)imageRect roi:(CGRect)roi hybrid:(BOOL)hybrid {
    double ms=NeuralPreferencePercent(@"NeuralVisualForecastMS",50);
    double now=CACurrentMediaTime();
    if (_trackingEnabled || hybrid || !isfinite(ms) || ms<=0 ||
        observations.count!=1 || !NeuralTrackingFrameFresh(now,frame) ||
        now-frame>.15 || ![_detectionOverlay isAlignedWithImageSize:imageSize imageRect:imageRect]) {
        [self resetVisualForecast];
        return CGRectZero;
    }
    NeuralDetectedObject *object=observations.firstObject;
    if (object.visionEstimate || !isfinite(object.confidence) || object.confidence<.5 ||
        !NeuralVisualBoxValid(NeuralMathRect(object.boundingBox))) {
        [self resetVisualForecast];
        return CGRectZero;
    }
    if (!CGSizeEqualToSize(_forecastSize,imageSize) || !CGRectEqualToRect(_forecastImageRect,imageRect) ||
        !CGRectEqualToRect(_forecastROI,roi) || _forecastHorizon!=ms)
        [self resetVisualForecast];
    if (frame==_forecastFrame) return _forecastRect;
    _forecastRect=CGRectZero;
    double horizon=ms;
    NeuralOverlayRect future;
    if (_forecastPrevious && [object.label isEqualToString:_forecastPrevious.label] &&
        NeuralVisualProjectBox(NeuralMathRect(_forecastPrevious.boundingBox),NeuralMathRect(object.boundingBox),
                               frame-_forecastFrame,horizon,&future))
        _forecastRect=CGRectMake(future.x,future.y,future.width,future.height);
    _forecastPrevious=object;
    _forecastFrame=frame;
    _forecastHorizon=ms;
    _forecastSize=imageSize;
    _forecastImageRect=imageRect;
    _forecastROI=roi;
    return _forecastRect;
}

// Update the command once per fresh measurement. The relative timer integrates it between samples.
// There is no click or synthetic button press. Relative movement is a separate opt-in mode.
- (void)updateTrackingWithObjects:(NSArray<NeuralDetectedObject *> *)objects
                             frame:(double)frame imageSize:(CGSize)imageSize imageRect:(CGRect)imageRect roi:(CGRect)roi {
    if (!_trackingEnabled || !_trackingHeld || _trackingLost) return;
    if (UIApplication.sharedApplication.applicationState!=UIApplicationStateActive) {
        [self trackingReleased];
        return;
    }
    double now=CACurrentMediaTime();
    if (!NeuralTrackingFrameFresh(now,frame) ||
        ![_detectionOverlay isAlignedWithImageSize:imageSize imageRect:imageRect]) {
        [self waitForTrackingAtTime:now];
        return;
    }
    if (frame<_trackingStart || frame<=_lastTrackingFrame) return;
    // Expire only an old association, never the active physical hold.
    if (_trackingContinuity.hasLock && now-_trackingContinuity.lastSeen>.7)
        [self waitForTrackingAtTime:now];
    _lastTrackingFrame=frame;
    NeuralDetectedObject *candidate=nil;
    double best=INFINITY;
    for (NeuralDetectedObject *object in objects) {
        NeuralOverlayRect r=NeuralMathRect(object.boundingBox);
        NeuralOverlayRect reference=NeuralMathRect(_lockedObject?_lockedObject.boundingBox:roi);
        if (_lockedObject && (![object.label isEqualToString:_lockedObject.label] ||
                              !NeuralRectCanContinue(reference,r))) continue;
        double distance=NeuralRectCenterDistanceSquared(reference,r);
        if (!_lockedObject) {
            // Initial nearest center is measured in screen pixels, not in
            // independently normalized axes (important on a wide display).
            double dx=(r.x+r.width/2-reference.x-reference.width/2)*imageSize.width;
            double dy=(r.y+r.height/2-reference.y-reference.height/2)*imageSize.height;
            distance=dx*dx+dy*dy;
        }
        // Prefer overlap with the existing lock, otherwise use ROI center.
        double score=_lockedObject?distance+0.05*(1.0-NeuralRectIoU(reference,r)):distance;
        if (score<best) { best=score; candidate=object; }
    }
    if (!candidate) {
        [self waitForTrackingAtTime:now];
        return;
    }
    CGRect box=candidate.boundingBox;
    BOOL resetMotion=!_trackingContinuity.confirmed;
    if (_trackingRelative && _trackingContinuity.confirmed) {
        if (frame-_trackingContinuity.lastSeen>.15 && !_antiShake.pendingFrame) {
            _antiShake=(NeuralAntiShake){0};
            resetMotion=YES;
        } else {
            NeuralMotionDecision decision=NeuralCheckMotion(&_antiShake,
                NeuralMathRect(_lockedObject.boundingBox),NeuralMathRect(box),frame);
            if (decision!=NeuralPredict) {
                [self resetVisualForecast];
                if (decision==NeuralSkipMotion) {
                    [self stopDrive];
                    _cameraFilter=(NeuralOneEuro){0};
                    return;
                }
                resetMotion=YES;
            }
        }
    }
    double ms=_trackingRelative ? NeuralPreferencePercent(@"NeuralVisualForecastMS",50) : 0;
    BOOL continuous=_trackingRelative && isfinite(ms) && ms>0;
    if (!continuous && _driveTimer) resetMotion=YES;
    NeuralOverlayRect raw=NeuralMathRect(box);
    if (!NeuralVisualBoxValid(raw) || (_trackingRelative && now-frame>.15)) {
        [self waitForTrackingAtTime:now];
        return;
    }
    if (continuous && (!CGSizeEqualToSize(_driveSize,imageSize) ||
        !CGRectEqualToRect(_driveRect,imageRect) || !CGRectEqualToRect(_driveROI,roi))) resetMotion=YES;
    NeuralOverlayRect target=_trackingRelative ? NeuralFilterTarget(&_cameraFilter,raw,frame,resetMotion) : raw;
    if (continuous) {
        if (resetMotion) [self stopDrive];
        _driveSize=imageSize; _driveRect=imageRect; _driveROI=roi;
        BOOL reliable=!candidate.visionEstimate && isfinite(candidate.confidence) && candidate.confidence>=.5;
        NeuralDriveSample(&_drive,raw,target,frame,now,ms,
            NeuralPreferencePercent(@"NeuralRelativeMaxStep",16),
            NeuralPreferencePercent(@"NeuralRelativeGain",200)/100,
            NeuralPreferencePercent(@"NeuralRelativeSmoothing",50)/100,
            NeuralPreferencePercent(@"NeuralCameraCounts",1000),
            NeuralPreferencePercent(@"NeuralCameraDelay",35)/1000,reliable);
        // The outline is a preview only. Screen edges never disable the velocity term.
        _forecastRect=CGRectZero;
        if (hypot(_drive.vx,_drive.vy)>.001) {
            double lead=NeuralClamp(ms,0,150)/1000;
            _forecastRect=CGRectMake(NeuralClamp(raw.x+_drive.vx*lead,0,1-raw.width),
                                     NeuralClamp(raw.y-_drive.vy*lead,0,1-raw.height),raw.width,raw.height);
        }
        [self beginDriveTimer];
    } else {
        [self stopDrive];
        if (_trackingRelative) target=NeuralBrakeVerticalTarget(raw,target);
        CGRect content=CGRectIsEmpty(imageRect)?_detectionOverlay.bounds:imageRect;
        CGPoint point=CGPointMake(content.origin.x+(target.x+target.width/2)*content.size.width,
                                 content.origin.y+(1.0-(target.y+target.height/2))*content.size.height);
        CGPoint inParent=[_detectionOverlay convertPoint:point toView:_detectionOverlay.superview];
        if (!_cursorHandler || !_cursorHandler(inParent,_trackingRelative,resetMotion)) { [self loseTracking]; return; }
    }
    // Keep the lock and smoothed display anchored to the measurement.
    NeuralOverlayRect blended=NeuralRectBlend(NeuralMathRect(_trackingDisplayRect),NeuralMathRect(box),.65);
    _trackingDisplayRect=CGRectMake(blended.x,blended.y,blended.width,blended.height);
    _lockedObject=candidate;
    NeuralTrackingConfirm(&_trackingContinuity,frame);
    [_trackingButton setTitle:@"Relâcher" forState:UIControlStateNormal];
}

- (void)resetVisualForecast {
    _forecastPrevious=nil;
    _forecastFrame=0;
    _forecastHorizon=0;
    _forecastRect=CGRectZero;
}


// Poll only the latest finished result on the main thread: no queued UI
// update per video frame, and no touches are intercepted by this overlay.
- (void)refreshDetectionOverlay {
    NSAssert(NSThread.isMainThread, @"Overlay must render on main thread");
    if (!_detectionOverlay) return;
    NSArray *observations = @[];
    CGSize imageSize = CGSizeZero;
    NSString *status = nil;
    CGRect roi=CGRectZero, imageRect=CGRectZero;
    double frame=0;
    @synchronized (self) {
        if (!_detectionMode || !_wanted || _paused || _state == NeuralIdle || _state == NeuralStopping) {
            _detectionOverlay.hidden = YES;
            _detectionOverlay.observations = @[];
            _detectionOverlay.trackedObject=nil;
            _detectionOverlay.waitingObject=nil;
            _detectionOverlay.trackedRect=CGRectZero;
            _detectionOverlay.forecastRect=CGRectZero;
            [self resetVisualForecast];
            _trackingButton.hidden=YES;
            [self trackingReleased];
            return;
        }
        roi=_detectorAppliedROI;
        imageSize=_detectorImageSize;
        imageRect=_detectorImageRect;
        if (_state == NeuralStarting) status = @"Neural • autorisation iOS";
        else if (!NeuralEffectiveFPS(_target)) status = @"Neural • température critique";
        else if (_detectorError) status = @"Neural • erreur Core ML (voir diagnostic)";
        else if (!_detectorLastSuccess || CACurrentMediaTime()-_detectorLastSuccess > (_hybridMode?.20:.5)) status = @"Neural • attente d’images";
        else {
            observations = _detectorObservations ?: @[];
            frame=_detectorLastSuccess;
            double fps = _detectorIntervalSum > 0 ? _detectorIntervals/_detectorIntervalSum : 0;
            status = [NSString stringWithFormat:@"Neural %@ • %.1f i/s • %.1f ms • %lu obj.",
                      _usingDecodedVideo?@"Direct":@"ReplayKit",fps,_detectorLastMS,(unsigned long)_detectorCount];
            if (_hybridMode) {
                double visualFPS=_processedDuration>0?_processedIntervals/_processedDuration:0;
                status=[NSString stringWithFormat:@"Hybride%@ • YOLO %.1f i/s • visuel %.1f i/s • %@ • %lu obj.",_hybridLatest?@" dernière image":(_hybridAdaptive?@" adaptatif":@""),fps,visualFPS,_hybridLastWasVision?@"Vision":@"YOLO",(unsigned long)_detectorCount];
            }
        }
    }
    _trackingButton.hidden=!_trackingEnabled || _state!=NeuralRunning || !_cursorHandler;
    BOOL hybrid; @synchronized(self) { hybrid=_hybridMode; }
    if (!hybrid) [self updateTrackingWithObjects:observations frame:frame imageSize:imageSize imageRect:imageRect roi:roi];
    NeuralDetectedObject *confirmed=_trackingContinuity.confirmed?_lockedObject:nil;
    NeuralDetectedObject *waiting=_trackingContinuity.hasLock && !_trackingContinuity.confirmed?_lockedObject:nil;
    if (_trackingHeld && !_trackingLost) {
        status=[status stringByAppendingString:confirmed?@" • suivi":@" • attente"];
    }
    if (_trackingEnabled && _m2Session) {
        NSString *pc=_m2Connected ? @"PC prêt" : @"PC en attente";
        if (_recoilTimer.isValid)
            pc=@"Recul actif";
        status=[NSString stringWithFormat:@"%@ • %@",pc,status];
    }
    CGRect forecast=(_trackingRelative && !hybrid) ? _forecastRect :
        [self visualForecastWithObjects:observations frame:frame imageSize:imageSize imageRect:imageRect roi:roi hybrid:hybrid];
    if (!CGRectIsEmpty(forecast)) status=[status stringByAppendingString:(_trackingRelative ? @" • suivi prédictif" : @" • prévision visuelle")];
    if (_driveTimer && confirmed)
        status=[NSString stringWithFormat:@"X %+.0f Y %+.0f u/s • %@",_drive.rateX,_drive.rateY,status];
    BOOL redraw = _detectionOverlay.hidden || _detectionOverlay.observations != observations ||
                  !CGRectEqualToRect(_detectionOverlay.forecastRect,forecast) ||
                  _detectionOverlay.trackedObject!=confirmed || _detectionOverlay.waitingObject!=waiting ||
                  !CGRectEqualToRect(_detectionOverlay.trackedRect,_trackingDisplayRect) ||
                  !CGRectEqualToRect(_detectionOverlay.roi,roi) ||
                  !CGSizeEqualToSize(_detectionOverlay.imageSize,imageSize) ||
                  !CGRectEqualToRect(_detectionOverlay.imageRect,imageRect) ||
                  ![_detectionOverlay.status isEqualToString:status];
    if (redraw) {
        _detectionOverlay.observations = observations;
        _detectionOverlay.trackedObject=confirmed;
        _detectionOverlay.waitingObject=waiting;
        _detectionOverlay.trackedRect=_trackingDisplayRect;
        _detectionOverlay.forecastRect=forecast;
        _detectionOverlay.roi=roi;
        _detectionOverlay.imageSize = imageSize;
        _detectionOverlay.imageRect = imageRect;
        _detectionOverlay.status = status;
        _detectionOverlay.hidden = NO;
        [_detectionOverlay setNeedsDisplay];
    }
}

- (void)updateDetectionOverlayTimer {
    NSAssert(NSThread.isMainThread, @"Overlay lifecycle must run on main thread");
    [self updateM2Bridge];
    BOOL shouldRun;
    @synchronized (self) {
        shouldRun = _detectionOverlay && _detectionMode && _wanted && !_paused &&
                    _state != NeuralIdle && _state != NeuralStopping;
    }
    if (!shouldRun) {
        [_detectionOverlayTimer invalidate];
        _detectionOverlayTimer = nil;
        _detectionOverlay.hidden = YES;
        _detectionOverlay.observations = @[];
        _detectionOverlay.trackedObject=nil;
        _detectionOverlay.waitingObject=nil;
        _detectionOverlay.trackedRect=CGRectZero;
        _detectionOverlay.forecastRect=CGRectZero;
        [self resetVisualForecast];
        _trackingButton.hidden=YES;
        [self trackingReleased];
        return;
    }
    double interval=_target>=60?1.0/60.0:1.0/30.0;
    if (_detectionOverlayTimer && fabs(_detectionOverlayTimer.timeInterval-interval)>.001) {
        [_detectionOverlayTimer invalidate];
        _detectionOverlayTimer=nil;
    }
    if (!_detectionOverlayTimer) {
        __weak MoonlightNeuralCoach *weakSelf = self;
        _detectionOverlayTimer = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *timer) {
            MoonlightNeuralCoach *coach = weakSelf;
            if (coach) [coach refreshDetectionOverlay];
            else [timer invalidate];
        }];
        [NSRunLoop.mainRunLoop addTimer:_detectionOverlayTimer forMode:NSRunLoopCommonModes];
    }
    [_detectionOverlay.superview bringSubviewToFront:_detectionOverlay];
    [_trackingButton.superview bringSubviewToFront:_trackingButton];
    [self refreshDetectionOverlay];
}

// Caller holds the capture lock. Release the sole pending decoder buffer.
- (void)clearLatestFrameLocked {
    if (_latestBuffer) CVPixelBufferRelease(_latestBuffer);
    _latestBuffer=NULL;
    _latestSourceTime=_latestArrival=0;
    _latestLastSubmitted=0;
}

// Must be called under the capture lock. Preserve the legacy diagnostics
// independently of the live model; changing mode discards old detections.
- (void)resetDetectorWithURL:(NSURL *)url {
    _detectionMode = url != nil;
    _hybridBatch=nil;
    _hybridRuns=_hybridErrors=_hybridSeeds=_hybridExtendedFrames=0;
    _latestQueued=_latestReplaced=_latestConsumed=_latestExpired=0;
    _latestWaitSum=_latestWaitMax=0;
    _hybridLastLimit=.10;
    _hybridDuration=_hybridSeedDuration=0;
    _hybridVisualAgeSum=_hybridVisualAgeMax=0;
    _hybridVisualAgeCount=0;
    _hybridLastWasVision=NO;
    _detectorURL = url;
    _detectorName = url ? NeuralCurrentModelName() : nil;
    _detectorRequest = nil;
    _detectorLoadFailed = NO;
    _detectorError = nil;
    _detectorObservations = nil;
    _detectorImageSize = CGSizeZero;
    _detectorInputSize=CGSizeZero;
    _detectorImageRect=CGRectZero;
    _detectorEndToEndSum=_detectorLastEndToEnd=0;
    _detectorStaleDrops=0;
    _circleDiameter=NeuralPreferencePercent(@"NeuralCircleDiameter",60);
    _detectorAppliedROI=CGRectZero;
    _detectorLastFrame = _detectorLastSuccess = _detectorIntervalSum = _detectorDuration = _detectorLastMS = 0;
    _detectorRuns = _detectorErrors = _detectorIntervals = _detectorCount = 0;
}

- (void)setPaused:(BOOL)paused {
    NSAssert(NSThread.isMainThread, @"Neural lifecycle must run on main thread");
    if (paused) {
        [self cancelSunshineProbe];
        [self cancelM2Pairing];
        [self trackingReleased];
    }
    @synchronized (self) {
        if (_paused != paused) {
            _paused = paused;
            if (!paused) {
                _circleDiameter=NeuralPreferencePercent(@"NeuralCircleDiameter",60);
                _detectorAppliedROI=CGRectZero;
            }
            _hasPrevious = NO;
            // Preserve session totals, but exclude menu time from the cadence.
            _cadence = (NeuralCadence){0};
            _lastReceived = _lastProcessed = 0;
            _previousFeature = nil;
            _lastFeature = _lastFeatureResult = 0;
            // Do not publish an in-flight sample across a pause/resume boundary.
            _generation++;
            [self clearLatestFrameLocked];
            _hybridBatch=nil;
            _detectorObservations = nil;
            _detectorLastFrame = _detectorLastSuccess = 0;
        }
    }
    [self updateDetectionOverlayTimer];
}

- (BOOL)isPreviewEnabled {
    @synchronized (self) { return _previewEnabled; }
}
- (void)setPreviewEnabled:(BOOL)enabled {
    @synchronized (self) {
        _previewEnabled = enabled;
        _previewEpoch++;
        _previewImage = nil;
        _lastPreview = 0;
    }
}
- (UIImage *)previewImage {
    @synchronized (self) { return _previewEnabled ? _previewImage : nil; }
}

- (void)setDecodedVideoAvailable:(BOOL)available reason:(NSString *)reason {
    NSAssert(NSThread.isMainThread,@"Decoder lifecycle must run on main thread");
    _decodedVideoAvailable=available;
    _decodedVideoReason=[reason copy];
    // On a decoder fallback the current source is no longer valid. Stop
    // analysis and release any hold. The user can explicitly restart with ReplayKit.
    BOOL wasDirect;
    @synchronized(self) { wasDirect=_usingDecodedVideo; }
    if (!available && wasDirect && _wanted) {
        [self stop];
        _error=[NSString stringWithFormat:@"Flux direct interrompu : %@. Reconnecte le stream ou choisis ReplayKit explicitement.",reason];
    }
}
- (void)acceptDecodedVideoFrame:(CVPixelBufferRef)buffer videoRect:(CGRect)videoRect sourceTime:(double)sourceTime {
    NSAssert(NSThread.isMainThread,@"Decoded frames must be delivered on main thread");
    if (!buffer || !_decodedVideoAvailable || !_detectionOverlay.superview) return;
    CGRect rect=[_detectionOverlay convertRect:videoRect fromView:_detectionOverlay.superview];
    CGSize dimensions=CGSizeMake(CVPixelBufferGetWidth(buffer),CVPixelBufferGetHeight(buffer));
    if (CGRectIsEmpty(videoRect) || CGRectIsEmpty(rect) || ![_detectionOverlay isAlignedWithImageSize:dimensions imageRect:rect]) {
        @synchronized(self) {
            if (_usingDecodedVideo) {
                _generation++;
                [self clearLatestFrameLocked];
                _hybridBatch=nil;
                _detectorObservations=nil;
                _detectorLastSuccess=0;
            }
        }
        return;
    }
    [self acceptBuffer:buffer orientation:kCGImagePropertyOrientationUp direct:YES imageRect:rect sourceTime:sourceTime];
}
- (void)startWithTargetFPS:(NSUInteger)fps {
    [self setTrackingEnabled:NO relative:NO];
    [self startCaptureWithTargetFPS:fps modelURL:nil hybrid:NO adaptive:NO latest:NO];
}

- (BOOL)startDetectionWithTargetFPS:(NSUInteger)fps {
    NSAssert(NSThread.isMainThread, @"Neural lifecycle must run on main thread");
    [self setTrackingEnabled:NO relative:NO];
    NSURL *url = NeuralCurrentModelURL();
    if (!url) {
        _error=@"Importe un modèle Core ML dans Neural Studio.";
        return NO;
    }
    return [self startCaptureWithTargetFPS:fps modelURL:url hybrid:NO adaptive:NO latest:NO];
}

- (BOOL)startHybridDetectionAdaptive:(BOOL)adaptive latest:(BOOL)latest {
    NSAssert(NSThread.isMainThread, @"Neural lifecycle must run on main thread");
    [self setTrackingEnabled:NO relative:NO];
    BOOL runningReplayKit;
    @synchronized(self) { runningReplayKit=_state==NeuralRunning && !_usingDecodedVideo; }
    if (!_decodedVideoAvailable || runningReplayKit) {
        _error=@"Le mode hybride exige le décodeur direct. Active-le, reconnecte le flux et arrête ReplayKit.";
        return NO;
    }
    NSURL *url=NeuralCurrentModelURL();
    if (!url) { _error=@"Importe un modèle Core ML dans Neural Studio."; return NO; }
    return [self startCaptureWithTargetFPS:60 modelURL:url hybrid:YES adaptive:adaptive latest:latest];
}

- (NSString *)captureError { return _error; }

- (BOOL)startFollowingRelative:(BOOL)relative {
    NSAssert(NSThread.isMainThread, @"Neural lifecycle must run on main thread");
    [self setTrackingEnabled:NO relative:NO];
    BOOL runningReplayKit;
    @synchronized(self) { runningReplayKit=_state==NeuralRunning && !_usingDecodedVideo; }
    NSUInteger target=NeuralFollowTargetFPS(_directRequestedForSession,_decodedVideoAvailable,runningReplayKit);
    if (!target) {
        _error=[NSString stringWithFormat:@"Suivi direct indisponible : %@. Arrête l’analyse si ReplayKit est actif, puis réessaie. Sinon reconnecte le stream ou désactive le décodeur direct pour utiliser ReplayKit.",_decodedVideoReason?:@"en attente du décodeur"];
        return NO;
    }
    if (![self startDetectionWithTargetFPS:target]) return NO;
    [self setTrackingEnabled:YES relative:relative];
    return YES;
}

- (BOOL)startCaptureWithTargetFPS:(NSUInteger)fps modelURL:(NSURL *)modelURL hybrid:(BOOL)hybrid adaptive:(BOOL)adaptive latest:(BOOL)latest {
    NSAssert(NSThread.isMainThread, @"Neural lifecycle must run on main thread");
    fps = fps >= 60 ? 60 : (fps <= 15 ? 15 : 30);
    if (_state == NeuralRunning) {
        if (!_wanted) return NO; // A failed stop must be retried before starting again.
        _error=nil;
        @synchronized (self) {
            _target = fps;
            _paused = NO;
            _cadence = (NeuralCadence){0};
            _generation++;
            [self clearLatestFrameLocked];
            _hasPrevious = NO;
            _previousFeature = nil;
            _lastFeature = _lastFeatureResult = _lastOCR = 0;
            _lastReceived = _lastProcessed = 0;
            if (hybrid || _hybridMode) {
                _receivedDuration=_processedDuration=_elapsedProcessing=0;
                _receivedIntervals=_processedIntervals=0;
                _received=_processed=_cadenceDrops=_busyDrops=_unsupported=0;
                _darkFrames=_ocrRuns=_ocrCount=_motionSamples=0;
                _motionSum=0;
            }
            [self resetDetectorWithURL:modelURL];
            _hybridMode=hybrid;
            _hybridAdaptive=hybrid && adaptive && !latest;
            _hybridLatest=hybrid && latest;
        }
        [self updateDetectionOverlayTimer];
        return YES;
    }
    if (_state != NeuralIdle) return NO;
    BOOL direct=_decodedVideoAvailable;
    RPScreenRecorder *recorder = RPScreenRecorder.sharedRecorder;
    _error = nil;
    if (!direct && (!recorder.available || recorder.recording)) {
        _error = @"Capture indisponible ou déjà utilisée par une autre fonction.";
        return NO;
    }
    @synchronized (self) {
        _generation++;
        [self clearLatestFrameLocked];
        [self resetDetectorWithURL:modelURL];
        _hybridMode=hybrid;
        _hybridAdaptive=hybrid && adaptive && !latest;
        _hybridLatest=hybrid && latest;
        _target = fps;
        _usingDecodedVideo=direct;
        _accepting = NO;
        _paused = NO;
        _hasPrevious = NO;
        _cadence = (NeuralCadence){0};
        _cadenceDrops = 0;
        _previewEpoch++;
        _previewImage = nil;
        _lastPreview = 0;
        _previousFeature = nil;
        _lastFeature = _lastFeatureResult = _featureDistanceSum = _featureDuration = 0;
        _featureRuns = _featurePairs = _featureErrors = 0;
        _lastOCR = _lastReceived = _lastProcessed = 0;
        _receivedDuration = _processedDuration = 0;
        _receivedIntervals = _processedIntervals = 0;
        _received = _processed = _busyDrops = _unsupported = _darkFrames = _ocrRuns = _ocrCount = _motionSamples = 0;
        _elapsedProcessing = _motionSum = 0;
    }
    _wanted = YES;
    if (direct) {
        _state=NeuralRunning;
        @synchronized(self) { _accepting=YES; }
        [self updateDetectionOverlayTimer];
        return YES;
    }
    _state = NeuralStarting;
    [self updateDetectionOverlayTimer];
    recorder.microphoneEnabled = NO;
    __weak MoonlightNeuralCoach *weakSelf = self;
    [recorder startCaptureWithHandler:^(CMSampleBufferRef sample, RPSampleBufferType type, NSError *error) {
        MoonlightNeuralCoach *coach = weakSelf;
        if (!coach) return;
        if (error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (coach->_state == NeuralStarting || coach->_state == NeuralRunning) {
                    coach->_error = error.localizedDescription;
                    [coach stop];
                }
            });
            return;
        }
        if (type == RPSampleBufferTypeVideo && sample) [coach acceptSample:sample];
    } completionHandler:^(NSError *error) {
        // Retain self until we can release a capture even if the stream ended during consent.
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) {
                self->_state = NeuralIdle;
                self->_wanted = NO;
                self->_error = error.localizedDescription;
                [self updateDetectionOverlayTimer];
                return;
            }
            self->_state = NeuralRunning;
            if (!self->_wanted) { [self stop]; return; }
            @synchronized (self) { self->_accepting = YES; }
            [self updateDetectionOverlayTimer];
        });
    }];
    return YES;
}

- (void)stop {
    NSAssert(NSThread.isMainThread, @"Neural lifecycle must run on main thread");
    [self cancelSunshineProbe];
    [self cancelM2Pairing];
    [self stopM2Bridge];
    @synchronized(self) { _paused=YES; }
    _wanted = NO;
    _trackingEnabled=NO;
    _trackingRelative=NO;
    [self trackingReleased];
    @synchronized (self) {
        _accepting = NO;
        _generation++;
        [self clearLatestFrameLocked];
        _hasPrevious = NO;
        _previousFeature = nil;
        _previewEnabled = NO;
        _previewEpoch++;
        _previewImage = nil;
        _detectorRequest = nil;
        _hybridMode=NO;
        _hybridAdaptive=NO;
        _hybridLatest=NO;
        _hybridBatch=nil;
        _detectorURL = nil;
        _detectorObservations = nil;
        _detectorLastFrame = _detectorLastSuccess = 0;
    }
    BOOL wasDirect;
    @synchronized(self) { wasDirect=_usingDecodedVideo; _usingDecodedVideo=NO; }
    if (wasDirect) {
        _state=NeuralIdle;
        [self updateDetectionOverlayTimer];
        return;
    }
    [self updateDetectionOverlayTimer];
    if (_state != NeuralRunning) return; // A pending start will stop on completion.
    _state = NeuralStopping;
    [RPScreenRecorder.sharedRecorder stopCaptureWithHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_state = (error && RPScreenRecorder.sharedRecorder.recording) ? NeuralRunning : NeuralIdle;
            if (error) self->_error = error.localizedDescription;
        });
    }];
}

- (void)acceptSample:(CMSampleBufferRef)sample {
    CVPixelBufferRef buffer=CMSampleBufferGetImageBuffer(sample);
    if (buffer) [self acceptBuffer:buffer orientation:NeuralSampleOrientation(sample) direct:NO imageRect:CGRectZero sourceTime:CACurrentMediaTime()];
}
- (void)acceptBuffer:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation direct:(BOOL)direct imageRect:(CGRect)imageRect sourceTime:(double)sourceTime {
    [self submitBuffer:buffer orientation:orientation direct:direct imageRect:imageRect sourceTime:sourceTime pending:NO expectedGeneration:0 arrived:0];
}
- (void)submitBuffer:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)orientation direct:(BOOL)direct imageRect:(CGRect)imageRect sourceTime:(double)sourceTime pending:(BOOL)pending expectedGeneration:(NSUInteger)expectedGeneration arrived:(double)arrived {
    if (!buffer) return;
    double now=CACurrentMediaTime();
    NSUInteger generation, previewEpoch;
    BOOL doOCR, doPreview, doFeature;
    VNFeaturePrintObservation *previousFeature = nil;
    NSURL *detectorURL = nil;
    VNCoreMLRequest *detectorRequest = nil;
    BOOL detectorLoadFailed = NO, hybrid=NO, adaptive=NO;
    NeuralVisionBatch *hybridBatch=nil;
    double diameterPercent=60;
    @synchronized (self) {
        if (!_accepting || _paused || direct!=_usingDecodedVideo) return;
        if (pending && (!_hybridLatest || expectedGeneration!=_generation)) return;
        if (pending && _busy) { _busyDrops++; _latestExpired++; return; } // A newer live frame won the race.
        if (!isfinite(sourceTime) || sourceTime>now || now-sourceTime>.35) { _detectorStaleDrops++; return; }
        NSUInteger effective = NeuralEffectiveFPS(_target);
        if (!effective) {
            _cadence = (NeuralCadence){0};
            _generation++;
            [self clearLatestFrameLocked];
            _hybridBatch=nil;
            _previousFeature = nil;
            _hasPrevious = NO;
            _detectorObservations = nil;
            _detectorLastFrame = _detectorLastSuccess = 0;
            return;
        }
        if (!pending) {
            if (_lastReceived && now - _lastReceived <= 1.0) {
                _receivedDuration += now - _lastReceived;
                _receivedIntervals++;
            }
            _received++;
            _lastReceived = now;
            // Do not advance the cadence for a frame that has not entered the worker.
            if (_hybridLatest && direct && effective==60 && _busy) {
                if (NeuralLatestFrameShouldReplace(now,sourceTime,_latestLastSubmitted,_latestBuffer?_latestSourceTime:0)) {
                    if (_latestBuffer) {
                        CVPixelBufferRelease(_latestBuffer);
                        _latestReplaced++;
                        _busyDrops++;
                    }
                    _latestBuffer=CVPixelBufferRetain(buffer);
                    _latestImageRect=imageRect;
                    _latestSourceTime=sourceTime;
                    _latestArrival=now;
                    _latestGeneration=_generation;
                    _latestQueued++;
                } else { _busyDrops++; _latestExpired++; }
                return;
            }
        }
        if (_hybridLatest && !NeuralLatestFrameFresh(now,sourceTime,_latestLastSubmitted)) {
            _latestExpired++;
            _detectorStaleDrops++;
            return;
        }
        if (pending && effective!=60) { _latestExpired++; return; }
        if (!NeuralCadenceAccept(&_cadence,now,(unsigned int)effective)) { _cadenceDrops++; return; }
        if (_busy) { _busyDrops++; return; }
        if (_hybridLatest) {
            _latestLastSubmitted=sourceTime;
            if (pending) {
                _latestConsumed++;
                double wait=MAX(0,now-arrived);
                _latestWaitSum+=wait;
                _latestWaitMax=MAX(_latestWaitMax,wait);
            }
        }
        _busy = YES;
        generation = _generation;
        doPreview = _previewEnabled && now - _lastPreview >= 1.0;
        previewEpoch = _previewEpoch;
        if (doPreview) _lastPreview = now;
        // The pretrained visual descriptor is intentionally sampled at 2 Hz
        // (1 Hz in the reduced-power mode), independent of the fast pixel analysis.
        detectorURL = _detectorURL;
        detectorRequest = _detectorRequest;
        detectorLoadFailed = _detectorLoadFailed;
        diameterPercent=_circleDiameter;
        hybrid=_hybridMode && direct;
        adaptive=hybrid && _hybridAdaptive;
        hybridBatch=_hybridBatch;
        doFeature = !_detectionMode && now - _lastFeature >= (effective <= 15 ? 1.0 : 0.5);
        if (doFeature) {
            _lastFeature = now;
            if (now - _lastFeatureResult <= 2.0) previousFeature = _previousFeature;
        }
        // Avoid scheduling both Vision requests on the same captured frame.
        doOCR = !_detectionMode && !doFeature && now - _lastOCR >= 1.0;
        if (doOCR) _lastOCR = now;
        CVPixelBufferRetain(buffer);
    }
    dispatch_async(_analysisQueue, ^{
        @autoreleasepool {
            double begin = CACurrentMediaTime();
            uint8_t grid[NeuralGridCount];
            UIImage *thumbnail = nil;
            // Detection needs no CPU pixel lock or luminance grid unless
            // the optional preview was explicitly requested. Vision reads NV12 directly.
            BOOL needsGrid=!detectorURL || doPreview;
            BOOL valid=needsGrid && NeuralReadGrid(buffer,grid,doPreview?&thumbnail:NULL);
            VNFeaturePrintObservation *feature = nil;
            float distance = 0;
            BOOL compared = NO;
            double featureTime = 0;
            if (valid && doFeature) {
                double started = CACurrentMediaTime();
                VNGenerateImageFeaturePrintRequest *request = [[VNGenerateImageFeaturePrintRequest alloc] init];
                VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCVPixelBuffer:buffer options:@{}];
                if ([handler performRequests:@[request] error:NULL]) {
                    id observation = request.results.firstObject;
                    if ([observation isKindOfClass:VNFeaturePrintObservation.class]) feature = observation;
                }
                if (feature && previousFeature) {
                    compared = [feature computeDistance:&distance toFeaturePrintObservation:previousFeature error:NULL] && isfinite(distance);
                }
                featureTime = CACurrentMediaTime() - started;
            }
            NSUInteger textBlocks = 0;
            BOOL ocrOK = NO;
            if (valid && doOCR) {
                if (@available(iOS 13.0, *)) {
                    VNRecognizeTextRequest *request = [[VNRecognizeTextRequest alloc] init];
                    request.recognitionLevel = VNRequestTextRecognitionLevelFast;
                    request.usesLanguageCorrection = NO;
                    request.minimumTextHeight = 0.025;
                    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCVPixelBuffer:buffer options:@{}];
                    ocrOK = [handler performRequests:@[request] error:NULL];
                    if (ocrOK) textBlocks = request.results.count;
                    // Text and image observations are never exported or retained.
                }
            }
            VNCoreMLRequest *request = detectorRequest;
            NSError *detectorError = nil;
            BOOL detectorPerformed = NO, detectorOK = NO, loadFailed = NO;
            NSArray<NeuralDetectedObject *> *objects = nil;
            BOOL rotated=orientation>=kCGImagePropertyOrientationLeftMirrored;
            double width=CVPixelBufferGetWidth(buffer), height=CVPixelBufferGetHeight(buffer);
            NeuralOverlayRect circle=NeuralCircleBounds(rotated?height:width,rotated?width:height,diameterPercent);
            CGRect detectorROI=CGRectMake(circle.x,circle.y,circle.width,circle.height);
            CGRect appliedROI=detectorROI;
            NSUInteger objectCount = 0;
            double detectorTime = 0;
            CGSize imageSize = CGSizeZero, inputSize=CGSizeZero;
            BOOL visionAttempt=NO, visionOK=NO, seedAttempt=NO;
            double visionTime=0, seedTime=0;
            NeuralVisionBatch *nextBatch=nil;
            CGSize rawSize=CGSizeMake(CVPixelBufferGetWidth(buffer),CVPixelBufferGetHeight(buffer));
            // Fixed mode refreshes after 100 ms; the adaptive variant can
            // extend a confident sequence to at most 200 ms. No gap bridging.
            if (hybrid && hybridBatch && CGSizeEqualToSize(rawSize,hybridBatch.imageSize) &&
                NeuralHybridMayTrackWithLimit(hybridBatch.seedTime,hybridBatch.lastTime,sourceTime,adaptive?hybridBatch.refreshLimit:.10)) {
                visionAttempt=YES;
                double started=CACurrentMediaTime();
                objects=NeuralVisionAdvance(hybridBatch,buffer,sourceTime,adaptive);
                visionTime=CACurrentMediaTime()-started;
                visionOK=objects!=nil;
                if (visionOK) {
                    nextBatch=hybridBatch;
                    imageSize=rawSize;
                    appliedROI=hybridBatch.roi;
                    objectCount=objects.count;
                }
            }
            if (!visionAttempt && detectorURL && !detectorLoadFailed) {
                if (!request) {
                    VNCoreMLModel *model = NeuralLoadCoreMLWithInputSize(detectorURL,&inputSize,&detectorError);
                    if (model) request = NeuralObjectRequest(model);
                    if (!request) loadFailed = YES;
                }
                if (request) {
                    detectorPerformed = YES;
                    double started = CACurrentMediaTime();
                    VNImageRequestHandler *handler=nil;
                    if (CGRectEqualToRect(detectorROI,CGRectMake(0,0,1,1))) {
                        handler=[[VNImageRequestHandler alloc] initWithCVPixelBuffer:buffer orientation:orientation options:@{}];
                    } else {
                        // Explicit crop before Vision, rather than filtering full-screen detections.
                        CIImage *oriented=[[CIImage imageWithCVPixelBuffer:buffer] imageByApplyingCGOrientation:orientation];
                        CGRect extent=oriented.extent;
                        CGRect desired=CGRectMake(extent.origin.x+detectorROI.origin.x*extent.size.width,
                            extent.origin.y+detectorROI.origin.y*extent.size.height,detectorROI.size.width*extent.size.width,
                            detectorROI.size.height*extent.size.height);
                        CGRect crop=CGRectIntersection(extent,CGRectIntegral(desired));
                        if (!CGRectIsNull(crop) && !CGRectIsEmpty(crop) && extent.size.width>0 && extent.size.height>0) {
                            appliedROI=CGRectMake((crop.origin.x-extent.origin.x)/extent.size.width,
                                (crop.origin.y-extent.origin.y)/extent.size.height,crop.size.width/extent.size.width,
                                crop.size.height/extent.size.height);
                            CIImage *image=[[oriented imageByCroppingToRect:crop] imageByApplyingTransform:
                                CGAffineTransformMakeTranslation(-crop.origin.x,-crop.origin.y)];
                            handler=[[VNImageRequestHandler alloc] initWithCIImage:image orientation:kCGImagePropertyOrientationUp options:@{}];
                        }
                    }
                    detectorOK=handler && [handler performRequests:@[request] error:&detectorError];
                    detectorTime = CACurrentMediaTime()-started;
                    if (detectorOK) {
                        NSMutableArray *accepted = [NSMutableArray array];
                        for (id result in request.results) {
                            if (![result isKindOfClass:VNRecognizedObjectObservation.class]) {
                                detectorOK = NO;
                                detectorError = [NSError errorWithDomain:@"MoonlightNeural" code:1
                                    userInfo:@{NSLocalizedDescriptionKey:@"Le modèle ne produit pas de détections Vision compatibles."}];
                                break;
                            }
                            VNRecognizedObjectObservation *object = result;
                            VNClassificationObservation *label = object.labels.firstObject;
                            NeuralOverlayRect mapped;
                            if (!label || !isfinite(label.confidence) ||
                                !NeuralROIMapRect(NeuralMathRect(appliedROI),NeuralMathRect(object.boundingBox),&mapped) ||
                                !NeuralCircleContainsCenter(circle,mapped)) continue;
                            objectCount++;
                            if (accepted.count<64) {
                                NeuralDetectedObject *item=[NeuralDetectedObject new];
                                item.boundingBox=CGRectMake(mapped.x,mapped.y,mapped.width,mapped.height);
                                item.label=label.identifier ?: @"objet";
                                item.confidence=label.confidence;
                                [accepted addObject:item];
                            }
                        }
                        if (detectorOK) objects = [accepted copy];
                    }
                    size_t w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer);
                    BOOL swapped = orientation >= kCGImagePropertyOrientationLeftMirrored;
                    imageSize = swapped ? CGSizeMake(h,w) : CGSizeMake(w,h);
                    if (hybrid && detectorOK && objectCount>0 && objectCount<=4) {
                        seedAttempt=YES;
                        double seedStart=CACurrentMediaTime();
                        nextBatch=NeuralVisionSeed(objects,buffer,appliedROI,imageSize,sourceTime);
                        seedTime=CACurrentMediaTime()-seedStart;
                    }
                }
            }
            CVPixelBufferRelease(buffer);
            double end = CACurrentMediaTime();
            CVPixelBufferRef next=NULL;
            CGRect nextRect=CGRectZero;
            double nextSource=0, nextArrival=0;
            NSUInteger nextGeneration=0;
            @synchronized (self) {
                if (generation == self->_generation && self->_accepting && !self->_paused) {
                    if (hybrid) {
                        self->_hybridBatch=nextBatch;
                        self->_hybridLastLimit=nextBatch?nextBatch.refreshLimit:0;
                        if (detectorOK || visionOK) {
                            double age=MAX(0,end-sourceTime);
                            self->_hybridVisualAgeSum+=age;
                            self->_hybridVisualAgeMax=MAX(self->_hybridVisualAgeMax,age);
                            self->_hybridVisualAgeCount++;
                        }
                        if (adaptive && visionOK && sourceTime-nextBatch.seedTime>=.10) self->_hybridExtendedFrames++;
                        if (seedAttempt) { self->_hybridSeeds++; self->_hybridSeedDuration+=seedTime; }
                        if (visionAttempt) { self->_hybridDuration+=visionTime; if (visionOK) self->_hybridRuns++; else self->_hybridErrors++; }
                    }
                    if (visionAttempt) {
                        if (visionOK) {
                            self->_detectorLastSuccess=sourceTime;
                            self->_detectorObservations=objects;
                            self->_detectorCount=objectCount;
                            self->_detectorImageSize=imageSize;
                            self->_detectorImageRect=imageRect;
                            self->_detectorAppliedROI=detectorROI;
                            self->_hybridLastWasVision=YES;
                        } else {
                            self->_detectorObservations=nil;
                            self->_detectorLastSuccess=0;
                        }
                    }
                    if (!visionAttempt && detectorURL && !detectorLoadFailed) {
                        self->_detectorRequest = request;
                        self->_detectorLoadFailed = loadFailed;
                        if (inputSize.width>0 && inputSize.height>0) self->_detectorInputSize=inputSize;
                        if (detectorOK) {
                            if (self->_detectorLastFrame && now-self->_detectorLastFrame <= 1.0) {
                                self->_detectorIntervalSum += now-self->_detectorLastFrame;
                                self->_detectorIntervals++;
                            }
                            self->_detectorLastFrame = now;
                            self->_detectorLastSuccess = sourceTime;
                            self->_detectorImageRect=imageRect;
                            self->_detectorLastEndToEnd=(end-sourceTime)*1000.0;
                            self->_detectorEndToEndSum+=self->_detectorLastEndToEnd;
                            self->_detectorRuns++;
                            self->_hybridLastWasVision=NO;
                            self->_detectorDuration += detectorTime;
                            self->_detectorLastMS = detectorTime*1000.0;
                            self->_detectorCount = objectCount;
                            self->_detectorObservations = objects;
                            self->_detectorImageSize = imageSize;
                            self->_detectorAppliedROI=detectorROI;
                            self->_detectorError = nil;
                        } else if (detectorPerformed || loadFailed) {
                            self->_detectorErrors++;
                            self->_detectorError = detectorError.localizedDescription ?: @"Impossible de charger ou exécuter le modèle Core ML.";
                            self->_detectorObservations = nil;
                            self->_detectorLastFrame = self->_detectorLastSuccess = 0;
                        }
                    }
                    if (detectorURL?(detectorOK || visionOK):valid) {
                        if (self->_lastProcessed && now - self->_lastProcessed <= 1.0) {
                            self->_processedDuration += now - self->_lastProcessed;
                            self->_processedIntervals++;
                        }
                        self->_processed++;
                        self->_lastProcessed = now;
                        self->_elapsedProcessing += end - begin;
                        if (valid) {
                        unsigned int brightness = 0, difference = 0;
                        for (NSUInteger i = 0; i < NeuralGridCount; i++) {
                            brightness += grid[i];
                            if (self->_hasPrevious) difference += abs((int)grid[i] - (int)self->_previous[i]);
                        }
                        if (brightness < 8 * NeuralGridCount) self->_darkFrames++;
                        if (self->_hasPrevious) {
                            self->_motionSum += (double)difference / (255.0 * NeuralGridCount) * 100.0;
                            self->_motionSamples++;
                        }
                        memcpy(self->_previous, grid, sizeof(grid));
                        self->_hasPrevious = YES;
                        }
                        if (ocrOK) { self->_ocrCount = textBlocks; self->_ocrRuns++; }
                        if (doPreview && thumbnail && self->_previewEnabled && previewEpoch == self->_previewEpoch) {
                            self->_previewImage = thumbnail;
                        }
                        if (doFeature) {
                            self->_featureDuration += featureTime;
                            if (feature) {
                                self->_featureRuns++;
                                self->_previousFeature = feature;
                                self->_lastFeatureResult = now;
                                if (compared) {
                                    self->_featurePairs++;
                                    self->_featureDistanceSum += distance;
                                }
                            } else self->_featureErrors++;
                        }
                    } else if (needsGrid && !valid) self->_unsupported++;
                }
                self->_busy = NO;
                // Transfer ownership of the pending slot before unlocking.
                // A main-thread arrival may win; submitBuffer checks the busy
                // flag and generation again and never queues a drained frame.
                if (self->_latestBuffer) {
                    next=self->_latestBuffer;
                    nextRect=self->_latestImageRect;
                    nextSource=self->_latestSourceTime;
                    nextArrival=self->_latestArrival;
                    nextGeneration=self->_latestGeneration;
                    self->_latestBuffer=NULL;
                    self->_latestSourceTime=self->_latestArrival=0;
                }
            }
            if (next) {
                [self submitBuffer:next orientation:kCGImagePropertyOrientationUp direct:YES imageRect:nextRect sourceTime:nextSource pending:YES expectedGeneration:nextGeneration arrived:nextArrival];
                CVPixelBufferRelease(next);
            }
        }
    });
}

- (void)dealloc {
    if (_latestBuffer) CVPixelBufferRelease(_latestBuffer);
    _sunshineProbe.cancelled=YES;
    _m2PairSession.cancelled=YES;
    _m2Session.cancelled=YES;
}
- (NSString *)report {
    NSAssert(NSThread.isMainThread, @"Neural report must run on main thread");
    @synchronized (self) {
        NSString *status = @[@"Arrêté", @"Autorisation iOS en cours", @"Actif", @"Arrêt en cours"][_state];
        if (_state == NeuralRunning && !_wanted) status = @"Capture à arrêter (réessayer Arrêter l’analyse)";
        double receivedFPS = _receivedDuration > 0 ? _receivedIntervals/_receivedDuration : 0;
        double processedFPS = _processedDuration > 0 ? _processedIntervals/_processedDuration : 0;
        double latency = _processed ? 1000.0*_elapsedProcessing/_processed : 0;
        NSUInteger effective = NeuralEffectiveFPS(_target);
        NSMutableString *report = [NSMutableString stringWithFormat:
            @"%@ • cible %lu i/s • plafond actuel %lu i/s", status, (unsigned long)_target, (unsigned long)effective];
        [report appendFormat:@"\nMode actuel : %@", !_wanted?@"arrêté":(_hybridMode?(_hybridLatest?@"Hybride fixe · dernière image":(_hybridAdaptive?@"Hybride adaptatif YOLO + Vision":@"Hybride YOLO + Vision")):(_detectionMode?@"Détection YOLO":@"Analyse vidéo"))];
        NSString *source=_wanted?(_usingDecodedVideo?@"VideoToolbox direct":@"ReplayKit"):@"analyse arrêtée";
        [report appendFormat:@"\nSource : %@ • décodeur : %@",source,_decodedVideoReason?:(_directRequestedForSession?@"direct en attente":@"standard")];
        if (_error) [report appendFormat:@"\nCapture : %@", _error];
        if (_received > 1) {
            [report appendFormat:@"\nCapture %.1f i/s • analysées %.1f i/s\nTraitement moyen %.1f ms • %lu images analysées\nImages écartées : cadence %lu • analyse occupée %lu • formats non gérés %lu",
                receivedFPS, processedFPS, latency, (unsigned long)_processed, (unsigned long)_cadenceDrops, (unsigned long)_busyDrops, (unsigned long)_unsupported];
            if (_motionSamples) [report appendFormat:@"\nVariation visuelle moyenne : %.2f %% (ni précision ni visée)", _motionSum/_motionSamples];
            if (!_detectionMode && _ocrRuns) [report appendFormat:@"\nVision OCR : %lu blocs de texte (dernière analyse)", (unsigned long)_ocrCount];
            if (!_detectionMode && (_featureRuns || _featureErrors)) {
                [report appendFormat:@"\nIA Vision — empreintes : %lu • erreurs : %lu\nTemps moyen du modèle : %.1f ms",
                    (unsigned long)_featureRuns,(unsigned long)_featureErrors,
                    1000.0*_featureDuration/(_featureRuns+_featureErrors)];
                if (_featurePairs) [report appendFormat:@"\nDistance visuelle IA moyenne : %.4f • %lu comparaisons (pas un score de visée)",_featureDistanceSum/_featurePairs,(unsigned long)_featurePairs];
            } else if (!_detectionMode) [report appendString:@"\nIA Vision : en attente d’images."];
            if (!_detectionMode && _featureRuns > 0) [report appendString:@"\nConseil entraînement : compare des sessions du même exercice et du même décor ; les changements de scène ne mesurent pas la précision."];
            if (_processed > 0 && _darkFrames > _processed * 0.9) [report appendString:@"\nImage souvent sombre : vérifier que le flux vidéo est bien capturé."];
            if (_processedIntervals > 1 && processedFPS < effective * 0.7 && effective > 0) [report appendString:_detectionMode ? @"\nConseil : essayer la détection à 15 i/s si le flux perd en fluidité." : @"\nConseil : essayer le mode 30 i/s si le flux perd en fluidité."];
        } else [report appendString:@"\nJoue quelques secondes, puis rouvre ce menu pour obtenir les mesures."];
        if (!effective) [report appendString:@"\nAnalyse suspendue : température critique."];
        else if (effective < _target) [report appendString:@"\nCadence réduite : économie d’énergie."];
        if (_detectionMode) {
            double fps = _detectorIntervalSum > 0 ? _detectorIntervals/_detectorIntervalSum : 0;
            double mean = _detectorRuns ? _detectorDuration*1000.0/_detectorRuns : 0;
            [report appendFormat:@"\n\nDétection Core ML : %@\n%.1f inférences réussies/s • moyenne %.1f ms • dernière %.1f ms\n%lu inférences réussies • %lu erreurs • %lu objets (dernière image)",
                _detectorName ?: @"Modèle importé",fps,mean,_detectorLastMS,
                (unsigned long)_detectorRuns,(unsigned long)_detectorErrors,(unsigned long)_detectorCount];
            if (_hybridMode) {
                if (_hybridVisualAgeCount) [report appendFormat:@"\nÂge des images visuelles en fin de calcul : moyenne %.1f ms • max %.1f ms.",1000.0*_hybridVisualAgeSum/_hybridVisualAgeCount,1000.0*_hybridVisualAgeMax];
                if (_hybridLatest) [report appendFormat:@"\nDernière image : %lu mises en attente • %lu remplacées • %lu traitées • %lu refusées/périmées. Attente moyenne %.1f ms • max %.1f ms.",(unsigned long)_latestQueued,(unsigned long)_latestReplaced,(unsigned long)_latestConsumed,(unsigned long)_latestExpired,_latestConsumed?1000.0*_latestWaitSum/_latestConsumed:0,1000.0*_latestWaitMax];
                if (!_hybridSeeds) [report appendString:@"\nVision : aucune initialisation tentée (attente de 1 à 4 objets détectés)."];
                NSUInteger attempts=_hybridRuns+_hybridErrors;
                if (_hybridAdaptive) [report appendFormat:@"\nAdaptatif : dernier plafond %.0f ms • %lu images Vision au-delà de 100 ms.",1000.0*_hybridLastLimit,(unsigned long)_hybridExtendedFrames];
                [report appendFormat:@"\nHybride (lecture seule) : %.1f images visuelles/s • Vision %lu réussites, %lu échecs • moyenne %.1f ms\nInitialisations Vision : %lu • moyenne %.1f ms. Vert = YOLO, bleu pointillé = Vision.",processedFPS,(unsigned long)_hybridRuns,(unsigned long)_hybridErrors,attempts?1000.0*_hybridDuration/attempts:0,(unsigned long)_hybridSeeds,_hybridSeeds?1000.0*_hybridSeedDuration/_hybridSeeds:0];
            }
            if (_detectorInputSize.width>0 && _detectorInputSize.height>0)
                [report appendFormat:@"\nEntrée Core ML : %.0f × %.0f",_detectorInputSize.width,_detectorInputSize.height];
            [report appendFormat:@"\nImage source : %.0f × %.0f • fin d’inférence depuis réception : %.1f ms (moy.) • dernière %.1f ms • images périmées %lu",
                _detectorImageSize.width,_detectorImageSize.height,_detectorRuns?_detectorEndToEndSum/_detectorRuns:0,_detectorLastEndToEnd,(unsigned long)_detectorStaleDrops];
            if (_detectorError) [report appendFormat:@"\nErreur Core ML : %@",_detectorError];
            [report appendFormat:@"\nZone circulaire · diamètre %.0f %% du petit côté",_circleDiameter];
            [report appendString:_trackingEnabled?(_trackingRelative?@"\nTest caméra relative : seulement pendant le maintien de Suivre.":@"\nTest curseur absolu : seulement pendant le maintien de Suivre."):@"\nMode détection : aucune commande automatique."];
            if ([self isM2BridgeConfigured]) [report appendFormat:@"\nRaccourci PC : %@ · %@ (%@).", [self pcFollowKeyLabel],_m2Host,[self pcFollowKeys].count==0?@"désactivé":(_m2Connected?@"connecté":@"en attente")];
        } else [report appendString:@"\nIA locale pré-entraînée (similarité visuelle). Aucun score de visée ni commande automatique."];
        return report;
    }
}
@end
