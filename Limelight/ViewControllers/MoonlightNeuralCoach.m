#import "MoonlightNeuralCoach.h"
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

// Downsample only luminance, without holding onto full-resolution images.
static BOOL NeuralReadGrid(CVPixelBufferRef buffer, uint8_t grid[NeuralGridCount]) {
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
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    return valid;
}

static NSUInteger NeuralEffectiveFPS(NSUInteger target) {
    NSProcessInfo *info = NSProcessInfo.processInfo;
    if (@available(iOS 11.0, *)) {
        if (info.thermalState == NSProcessInfoThermalStateCritical) return 0;
        if (info.thermalState == NSProcessInfoThermalStateSerious) return MIN(target, 15);
    }
    return info.lowPowerModeEnabled ? MIN(target, 15) : target;
}

@implementation MoonlightNeuralCoach {
    dispatch_queue_t _analysisQueue;
    // Main-thread state.
    NeuralCaptureState _state;
    BOOL _wanted;
    NSString *_error;
    // Protected by @synchronized(self): capture gates and statistics.
    BOOL _accepting, _paused, _busy, _hasPrevious;
    NSUInteger _generation, _target, _received, _processed, _busyDrops, _unsupported, _ocrCount, _ocrRuns;
    NSUInteger _darkFrames;
    double _lastAccepted, _lastOCR, _lastReceived, _lastProcessed;
    double _receivedDuration, _processedDuration, _elapsedProcessing, _motionSum;
    NSUInteger _receivedIntervals, _processedIntervals;
    NSUInteger _motionSamples;
    uint8_t _previous[NeuralGridCount];
}

- (instancetype)init {
    if ((self = [super init])) {
        _analysisQueue = dispatch_queue_create("com.moonlight.neural.analysis", DISPATCH_QUEUE_SERIAL);
        _target = 30;
    }
    return self;
}

- (void)setPaused:(BOOL)paused {
    @synchronized (self) {
        if (_paused != paused) {
            _paused = paused;
            _hasPrevious = NO;
            // Preserve session totals, but exclude menu time from the cadence.
            _lastAccepted = _lastReceived = _lastProcessed = 0;
            // Do not publish an in-flight sample across a pause/resume boundary.
            _generation++;
        }
    }
}

- (void)startWithTargetFPS:(NSUInteger)fps {
    NSAssert(NSThread.isMainThread, @"Neural lifecycle must run on main thread");
    fps = fps >= 60 ? 60 : 30;
    if (_state == NeuralRunning) {
        if (!_wanted) return; // A failed stop must be retried before starting again.
        @synchronized (self) { _target = fps; _lastAccepted = 0; }
        return;
    }
    if (_state != NeuralIdle) return;
    RPScreenRecorder *recorder = RPScreenRecorder.sharedRecorder;
    _error = nil;
    if (!recorder.available || recorder.recording) {
        _error = @"Capture indisponible ou déjà utilisée par une autre fonction.";
        return;
    }
    @synchronized (self) {
        _generation++;
        _target = fps;
        _accepting = NO;
        _paused = NO;
        _hasPrevious = NO;
        _lastAccepted = _lastOCR = _lastReceived = _lastProcessed = 0;
        _receivedDuration = _processedDuration = 0;
        _receivedIntervals = _processedIntervals = 0;
        _received = _processed = _busyDrops = _unsupported = _darkFrames = _ocrRuns = _ocrCount = _motionSamples = 0;
        _elapsedProcessing = _motionSum = 0;
    }
    _wanted = YES;
    _state = NeuralStarting;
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
                return;
            }
            self->_state = NeuralRunning;
            if (!self->_wanted) { [self stop]; return; }
            @synchronized (self) { self->_accepting = YES; }
        });
    }];
}

- (void)stop {
    NSAssert(NSThread.isMainThread, @"Neural lifecycle must run on main thread");
    _wanted = NO;
    @synchronized (self) {
        _accepting = NO;
        _generation++;
        _hasPrevious = NO;
    }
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
    CVPixelBufferRef buffer = CMSampleBufferGetImageBuffer(sample);
    if (!buffer) return;
    double now = CACurrentMediaTime();
    NSUInteger generation;
    BOOL doOCR;
    @synchronized (self) {
        if (!_accepting || _paused) return;
        NSUInteger effective = NeuralEffectiveFPS(_target);
        if (!effective) return;
        if (_lastReceived && now - _lastReceived <= 1.0) {
            _receivedDuration += now - _lastReceived;
            _receivedIntervals++;
        }
        _received++;
        _lastReceived = now;
        // A small tolerance avoids losing every second frame due to capture-clock jitter.
        if (_lastAccepted && now - _lastAccepted < 1.0/effective - 0.001) return;
        if (_busy) { _busyDrops++; return; }
        _busy = YES;
        _lastAccepted = now;
        generation = _generation;
        doOCR = now - _lastOCR >= 1.0;
        if (doOCR) _lastOCR = now;
        CVPixelBufferRetain(buffer);
    }
    dispatch_async(_analysisQueue, ^{
        @autoreleasepool {
            double begin = CACurrentMediaTime();
            uint8_t grid[NeuralGridCount];
            BOOL valid = NeuralReadGrid(buffer, grid);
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
            CVPixelBufferRelease(buffer);
            double end = CACurrentMediaTime();
            @synchronized (self) {
                if (generation == self->_generation && self->_accepting && !self->_paused) {
                    if (valid) {
                        if (self->_lastProcessed && now - self->_lastProcessed <= 1.0) {
                            self->_processedDuration += now - self->_lastProcessed;
                            self->_processedIntervals++;
                        }
                        self->_processed++;
                        self->_lastProcessed = now;
                        self->_elapsedProcessing += end - begin;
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
                        if (ocrOK) { self->_ocrCount = textBlocks; self->_ocrRuns++; }
                    } else self->_unsupported++;
                }
                self->_busy = NO;
            }
        }
    });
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
        if (_error) [report appendFormat:@"\nCapture : %@", _error];
        if (_received > 1) {
            [report appendFormat:@"\nCapture %.1f i/s • analysées %.1f i/s\nTraitement moyen %.1f ms • %lu images analysées\nRejets (analyse occupée) : %lu • formats non gérés : %lu",
                receivedFPS, processedFPS, latency, (unsigned long)_processed, (unsigned long)_busyDrops, (unsigned long)_unsupported];
            if (_motionSamples) [report appendFormat:@"\nVariation visuelle moyenne : %.2f %% (ni précision ni visée)", _motionSum/_motionSamples];
            if (_ocrRuns) [report appendFormat:@"\nVision : %lu blocs de texte (dernière analyse)", (unsigned long)_ocrCount];
            if (_processed > 0 && _darkFrames > _processed * 0.9) [report appendString:@"\nImage souvent sombre : vérifier que le flux vidéo est bien capturé."];
            if (_processedIntervals > 1 && processedFPS < effective * 0.7 && effective > 0) [report appendString:@"\nConseil : essayer le mode 30 i/s si le flux perd en fluidité."];
        } else [report appendString:@"\nJoue quelques secondes, puis rouvre ce menu pour obtenir les mesures."];
        if (!effective) [report appendString:@"\nAnalyse suspendue : température critique."];
        else if (effective < _target) [report appendString:@"\nCadence réduite : température ou économie d’énergie."];
        [report appendString:@"\nAnalyse locale uniquement. Aucun score de visée ni commande automatique."];
        return report;
    }
}
@end
