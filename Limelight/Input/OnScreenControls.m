//
//  OnScreenControls.m
//  Moonlight
//
//  Created by Diego Waxemberg on 12/28/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "OnScreenControls.h"
#import "StreamView.h"
#import "ControllerSupport.h"
#import "Controller.h"
#include "Limelight.h"
#include <math.h>
#include <float.h>
#import <QuartzCore/QuartzCore.h>
#include <TargetConditionals.h>

#define UPDATE_BUTTON(x, y) (buttonFlags = \
(y) ? (buttonFlags | (x)) : (buttonFlags & ~(x)))

typedef struct {
    double h,v,smooth,dose,adsH,adsV,adsSmooth,adsDose,noise,reference,curve,limit,minimum,idle,threshold;
    double fireGain,fireVertical,fireDose,fireSmooth,bias,adaptive,axisLock,stopAssist,microGain,midGain,fastGain,fireMicroGain,fireMidGain,fireFastGain,adsMicroGain,adsMidGain,adsFastGain;
    BOOL invertX,invertY,customCurve,coalesced;
} TouchFPSConfig;

// A short history of real touch displacements. No predicted positions or target data.
#define TOUCH_AIM_HISTORY 12
typedef struct { CGPoint delta; double duration; } TouchAimSample;

static double TouchClamp(double x,double low,double high) { return fmax(low,fmin(high,x)); }
static double TouchRamp(double x) { x=TouchClamp(x,0,1); return x*x*(3-2*x); }
static double TouchCurveGain(double speed,double threshold,double low,double mid,double high) {
    double t=speed/threshold;
    if (t<=1) return low+(mid-low)*TouchRamp(t);
    return mid+(high-mid)*TouchRamp((t-1)/1.5);
}

@interface OnScreenControls ()
- (void)updateControls;
- (void)hudCancel;
- (void)resetRelativeAim;
- (void)loadFPSConfig;
- (void)processAimPoint:(CGPoint)p timestamp:(NSTimeInterval)timestamp;
- (void)clearAimHistory;
- (void)stopAimOutputClock;
- (BOOL)publishAimOutputAt:(CFTimeInterval)now;
- (void)aimOutputFrame:(CADisplayLink *)link;
- (void)refreshTouchConfiguration;
- (void)updateInputDebug:(double)speed turn:(double)turn x:(double)x y:(double)y timestamp:(NSTimeInterval)timestamp;
- (void)resetPadMoveCenter;
- (void)releaseTouchInputs;
- (BOOL)isMNKMode;
- (void)setMNKMode:(BOOL)enabled;
- (void)beginHUDEditing;
- (NSString *)hudLayoutKey;
- (NSString *)mnkBindingNameForSlot:(NSString *)slot;
- (NSArray<NSString *> *)mnkBindingKeysForSlot:(NSString *)slot;
- (NSArray<NSString *> *)mnkValidatedKeys:(id)value;
- (BOOL)setMNKBindings:(NSArray<NSString *> *)keys forSlot:(NSString *)slot;
- (BOOL)addMNKButtonForKeys:(NSArray<NSString *> *)keys;
- (void)clearMNKLabels;
- (void)drawMNKLabels;
- (NSArray<NSString *> *)mnkSlots;
- (NSDictionary<NSString *, NSNumber *> *)mnkKeyCodes;
- (void)syncMNKExtraLayers;
- (NSArray<NSString *> *)padSlots;
- (NSArray<NSString *> *)padAvailableKeys;
- (NSArray<NSString *> *)padBindingKeysForSlot:(NSString *)slot;
- (NSString *)padBindingNameForSlot:(NSString *)slot;
- (BOOL)setPadBindings:(NSArray<NSString *> *)keys forSlot:(NSString *)slot;
- (BOOL)addPadButtonForKeys:(NSArray<NSString *> *)keys;
- (BOOL)removePadButton:(NSString *)slot;
- (void)resetPadBindings;
- (void)syncPadExtraLayers;
- (void)drawPadLabels;
- (void)clearPadLabels;
- (void)refreshPadButtons;
- (void)padClaimAim:(UITouch *)touch origin:(CGPoint)origin previousSample:(BOOL)previousSample;
- (BOOL)padFullTouchDown:(NSSet *)touches;
- (BOOL)padIsAimTriggerTouch:(UITouch *)touch;
- (UITouch *)padPreferredAimTrigger;
- (BOOL)padFullTouchUp:(NSSet *)touches;
@end

@implementation OnScreenControls {
    CALayer* _aButton;
    CALayer* _bButton;
    CALayer* _xButton;
    CALayer* _yButton;
    CALayer* _upButton;
    CALayer* _downButton;
    CALayer* _leftButton;
    CALayer* _rightButton;
    CALayer* _leftStickBackground;
    CALayer* _leftStick;
    CALayer* _rightStickBackground;
    CALayer* _rightStick;
    CALayer* _startButton;
    CALayer* _selectButton;
    CALayer* _r1Button;
    CALayer* _r2Button;
    CALayer* _r3Button;
    CALayer* _l1Button;
    CALayer* _l2Button;
    CALayer* _l3Button;
    
    UITouch* _aTouch;
    UITouch* _bTouch;
    UITouch* _xTouch;
    UITouch* _yTouch;
    UITouch* _dpadTouch;
    UITouch* _lsTouch;
    UITouch* _rsTouch;
    CGPoint _rsAnchor;
    CGPoint _aimPrevious;
    NSTimeInterval _aimTimestamp;
    CGPoint _aimFiltered;
    CGPoint _aimVelocity;
    BOOL _aimVelocityValid;
    TouchAimSample _aimHistory[TOUCH_AIM_HISTORY];
    NSUInteger _aimHistoryNext, _aimHistoryCount;
    double _aimFastDuration;
    CGPoint _aimTarget, _aimOutput;
    CFTimeInterval _aimOutputTime;
    CADisplayLink *_aimOutputClock;
    NSTimer *_aimIdleTimer;
    TouchFPSConfig _fps;
    UIEvent *_aimMoveEvent;
    NSTimeInterval _lastDebugAt, _lastDebugSample;
    double _debugHz;
    UILabel *_inputDebug;
    BOOL _aimWasADS, _aimWasFire, _padAutoSprint;
    CGPoint _padMoveHome;
    BOOL _padMoveFloating;
#if !TARGET_OS_TV
    UISelectionFeedbackGenerator *_padFeedback;
#endif
    NSMapTable<UITouch *, NSString *> *_padTouches;
    NSMutableOrderedSet<UITouch *> *_padFreeAimTouches;
    NSMutableDictionary<NSString *, CALayer *> *_padExtraLayers;
    NSMutableSet<NSString *> *_padLatched;
    int _padFlags;
    BOOL _padStickClick;
    BOOL _padADS, _padFire;

    UITouch* _startTouch;
    UITouch* _selectTouch;
    UITouch* _r1Touch;
    UITouch* _r2Touch;
    UITouch* _r3Touch;
    UITouch* _l1Touch;
    UITouch* _l2Touch;
    UITouch* _l3Touch;
    
    NSDate* l3TouchStart;
    
    BOOL l3Set;
    BOOL r3Set;
    
    BOOL _iPad;
    CGRect _controlArea;
    UIView* _view;
    OnScreenControlsLevel _level;
    BOOL _visible;
    
    ControllerSupport *_controllerSupport;
    Controller *_controller;
    NSMutableArray* _deadTouches;
    BOOL _swapABXY;
    UIView *_hudEditor;
    NSMutableDictionary *_hudDraft;
    NSString *_hudSelected;
#if !TARGET_OS_TV
    UISlider *_hudSize;
    UISlider *_hudOpacity;
    UISlider *_hudHitbox;
    UISlider *_hudPriority;
#endif
    NSMutableDictionary *_hudPreviews;
    BOOL _mnkMode;
    NSMapTable<UITouch *, NSArray<NSNumber *> *> *_mnkButtons;
    NSMutableDictionary<NSNumber *, NSNumber *> *_mnkHeld;
    NSSet<NSNumber *> *_mnkDirections;
    UITouch *_mnkMoveTouch;
    UITouch *_mnkAimTouch;
    CGPoint _mnkPrevious;
    CGPoint _mnkRemainder;
    NSMutableOrderedSet<UITouch *> *_mnkFreeAimTouches;
    NSMutableDictionary<NSString *, CALayer *> *_mnkExtraLayers;
}

static const float EDGE_WIDTH = .05;

//static const float BUTTON_SIZE = 50;
static const float BUTTON_DIST = 20;
static float BUTTON_CENTER_X;
static float BUTTON_CENTER_Y;

static const float D_PAD_DIST = 10;
static float D_PAD_CENTER_X;
static float D_PAD_CENTER_Y;

static const float DEAD_ZONE_PADDING = 15;

static const double STICK_CLICK_RATE = 100;
static const float STICK_DEAD_ZONE = .1;
static float STICK_INNER_SIZE;
static float STICK_OUTER_SIZE;
static float LS_CENTER_X;
static float LS_CENTER_Y;
static float RS_CENTER_X;
static float RS_CENTER_Y;

static float START_X;
static float START_Y;

static float SELECT_X;
static float SELECT_Y;

static float R1_X;
static float R1_Y;
static float R2_X;
static float R2_Y;
static float R3_X;
static float R3_Y;
static float L1_X;
static float L1_Y;
static float L2_X;
static float L2_Y;
static float L3_X;
static float L3_Y;

- (id) initWithView:(UIView*)view controllerSup:(ControllerSupport*)controllerSupport streamConfig:(StreamConfiguration*)streamConfig {
    self = [self init];
    _view = view;
    _controllerSupport = controllerSupport;
    _controller = [controllerSupport getOscController];
    _deadTouches = [[NSMutableArray alloc] init];
    _mnkButtons = [NSMapTable strongToStrongObjectsMapTable];
    _mnkHeld = [NSMutableDictionary dictionary];
    _mnkDirections = [NSSet set];
    _mnkFreeAimTouches = [NSMutableOrderedSet orderedSet];
    _mnkExtraLayers = [NSMutableDictionary dictionary];
    _padTouches = [NSMapTable strongToStrongObjectsMapTable];
    _padFreeAimTouches = [NSMutableOrderedSet orderedSet];
    _padExtraLayers = [NSMutableDictionary dictionary];
    _padLatched = [NSMutableSet set];
    [self loadFPSConfig];
    _swapABXY = streamConfig.swapABXYButtons;
    
    _iPad = ([UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad);
    _controlArea = CGRectMake(0, 0, _view.frame.size.width, _view.frame.size.height);
    if (_iPad)
    {
        // Cut down the control area on an iPad so the controls are more reachable
        _controlArea.size.height = _view.frame.size.height / 2.0;
        _controlArea.origin.y = _view.frame.size.height - _controlArea.size.height;
    }
    else
    {
        _controlArea.origin.x = _controlArea.size.width * EDGE_WIDTH;
        _controlArea.size.width -= _controlArea.origin.x * 2;
    }
    
    _aButton = [CALayer layer];
    _bButton = [CALayer layer];
    _xButton = [CALayer layer];
    _yButton = [CALayer layer];
    _upButton = [CALayer layer];
    _downButton = [CALayer layer];
    _leftButton = [CALayer layer];
    _rightButton = [CALayer layer];
    _l1Button = [CALayer layer];
    _r1Button = [CALayer layer];
    _l2Button = [CALayer layer];
    _r2Button = [CALayer layer];
    _l3Button = [CALayer layer];
    _r3Button = [CALayer layer];
    _startButton = [CALayer layer];
    _selectButton = [CALayer layer];
    _leftStickBackground = [CALayer layer];
    _rightStickBackground = [CALayer layer];
    _leftStick = [CALayer layer];
    _rightStick = [CALayer layer];
    
    return self;
}

- (void) show {
    _visible = YES;
        
    [self updateControls];
}

- (void) setLevel:(OnScreenControlsLevel)level {
    if (_level != level && (_mnkMode || _level == OnScreenControlsLevelFull)) {
        [self releaseTouchInputs];
        if (level != OnScreenControlsLevelFull) {
            [self hudCancel];
            _mnkMode = NO;
        }
    }
    _level = level;
    
    // Only update controls if we're showing, otherwise
    // show will do it for us.
    if (_visible) {
        [self updateControls];
    }
}

- (OnScreenControlsLevel) getLevel {
    return _level;
}


- (NSString *)hudLayoutKey {
    return _mnkMode ? @"MoonlightTouchMNKHUD1" : @"MoonlightTouchHUD1";
}

- (NSDictionary *)hudButtons {
    NSMutableDictionary *buttons = [@{@"A":_aButton,@"B":_bButton,@"X":_xButton,@"Y":_yButton,
      @"Up":_upButton,@"Down":_downButton,@"Left":_leftButton,@"Right":_rightButton,
      @"Start":_startButton,@"Select":_selectButton,@"LB":_l1Button,@"RB":_r1Button,
      @"LT":_l2Button,@"RT":_r2Button,@"L3":_l3Button,@"R3":_r3Button,@"LS":_leftStickBackground} mutableCopy];
    if (_mnkMode) [buttons addEntriesFromDictionary:_mnkExtraLayers];
    else [buttons addEntriesFromDictionary:_padExtraLayers];
    return buttons;
}
- (void)applyHUDLayout {
    NSDictionary *saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:[self hudLayoutKey]];
    CGSize size = _view.bounds.size;
    if (size.width <= 0 || size.height <= 0) return;
    NSDictionary *buttons = [self hudButtons];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (NSString *key in buttons) {
        CALayer *layer = buttons[key]; NSDictionary *entry = saved[key];
        layer.opacity = entry ? [entry[@"opacity"] floatValue] : 1;
        if (!entry || !layer.superlayer) continue;
        layer.bounds = CGRectMake(0,0,[entry[@"w"] doubleValue]*size.width,[entry[@"h"] doubleValue]*size.height);
        layer.position = CGPointMake([entry[@"x"] doubleValue]*size.width,[entry[@"y"] doubleValue]*size.height);
    }
    if (_leftStickBackground.superlayer) {
        UIImage *outer = [UIImage imageNamed:@"StickOuter"];
        UIImage *inner = [UIImage imageNamed:@"StickInner"];
        CGFloat scale = _leftStickBackground.bounds.size.width / MAX(1, outer.size.width);
        _leftStick.bounds = CGRectMake(0,0,inner.size.width*scale,inner.size.height*scale);
        _leftStick.position = _leftStickBackground.position;
        _leftStick.opacity = _leftStickBackground.opacity;
    }
    [CATransaction commit];
}
#if !TARGET_OS_TV
- (void)beginHUDEditing {
    if (_hudEditor || _level != OnScreenControlsLevelFull) return;
    [self releaseTouchInputs];
    _hudDraft = [NSMutableDictionary dictionary]; _hudPreviews = [NSMutableDictionary dictionary];
    _hudEditor = [[UIView alloc] initWithFrame:_view.bounds];
    _hudEditor.backgroundColor = [UIColor colorWithWhite:0 alpha:0.65];
    [_view addSubview:_hudEditor];
    CGSize size = _hudEditor.bounds.size;
    NSDictionary *buttons = [self hudButtons];
    NSDictionary *saved=[[NSUserDefaults standardUserDefaults] dictionaryForKey:[self hudLayoutKey]];
    for (NSString *key in buttons) {
        CALayer *layer = buttons[key]; if (!layer.superlayer) continue;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = layer.frame; b.accessibilityIdentifier = key;
        [b setTitle:(![key isEqualToString:@"LS"] ? (_mnkMode ? [self mnkBindingNameForSlot:key] : [self padBindingNameForSlot:key]) : key) forState:UIControlStateNormal]; [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        b.titleLabel.adjustsFontSizeToFitWidth=YES; b.titleLabel.minimumScaleFactor=0.4;
        b.backgroundColor = [UIColor colorWithWhite:0.3 alpha:0.8]; b.layer.borderWidth = 1; b.layer.borderColor = UIColor.whiteColor.CGColor;
        [b addTarget:self action:@selector(hudSelect:) forControlEvents:UIControlEventTouchUpInside];
        [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(hudDrag:)]];
        [_hudEditor addSubview:b]; _hudPreviews[key] = b;
        _hudDraft[key] = [@{@"x":@(b.center.x/size.width),@"y":@(b.center.y/size.height),@"w":@(b.bounds.size.width/size.width),@"h":@(b.bounds.size.height/size.height),@"opacity":@(layer.opacity),@"hitbox":saved[key][@"hitbox"] ?: @0,@"priority":saved[key][@"priority"] ?: @0} mutableCopy];
    }
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(size.width/2-180, 8, 360, 112)]; bar.backgroundColor = UIColor.darkGrayColor; [_hudEditor addSubview:bar];
    NSArray *titles = @[@"Save",@"Cancel",@"Reset"]; NSArray *actions = @[@"hudSave",@"hudCancel",@"hudReset"];
    for (NSInteger i=0;i<3;i++) { UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem]; b.frame=CGRectMake(i*120,0,120,32); [b setTitle:titles[i] forState:UIControlStateNormal]; [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal]; [b addTarget:self action:NSSelectorFromString(actions[i]) forControlEvents:UIControlEventTouchUpInside]; [bar addSubview:b]; }
    _hudSize=[[UISlider alloc] initWithFrame:CGRectMake(45,35,125,35)]; _hudSize.minimumValue=24; _hudSize.maximumValue=240; _hudSize.accessibilityLabel=@"Size";
    _hudOpacity=[[UISlider alloc] initWithFrame:CGRectMake(225,35,125,35)]; _hudOpacity.minimumValue=0.05; _hudOpacity.maximumValue=1; _hudOpacity.accessibilityLabel=@"Opacity";
    _hudHitbox=[[UISlider alloc] initWithFrame:CGRectMake(45,71,125,35)]; _hudHitbox.minimumValue=0; _hudHitbox.maximumValue=32; _hudHitbox.accessibilityLabel=@"Hitbox padding";
    _hudPriority=[[UISlider alloc] initWithFrame:CGRectMake(225,71,125,35)]; _hudPriority.minimumValue=0; _hudPriority.maximumValue=10; _hudPriority.accessibilityLabel=@"Touch priority";
    for (UISlider *slider in @[_hudSize,_hudOpacity,_hudHitbox,_hudPriority]) { [bar addSubview:slider]; [slider addTarget:self action:@selector(hudAdjust:) forControlEvents:UIControlEventValueChanged]; slider.enabled=NO; }
    NSArray *labels=@[@"Size",@"Alpha",@"Hitbox",@"Priority"];
    for (NSInteger i=0;i<4;i++) { UILabel *label=[[UILabel alloc] initWithFrame:CGRectMake((i%2)*180+4,35+(i/2)*36,43,35)]; label.text=labels[i]; label.font=[UIFont systemFontOfSize:10]; label.textColor=UIColor.whiteColor; [bar addSubview:label]; }
}
- (void)hudSelect:(UIButton *)b {
    _hudSelected=b.accessibilityIdentifier; _hudSize.enabled=YES; _hudOpacity.enabled=YES;
    _hudSize.value=b.bounds.size.width; _hudOpacity.value=[_hudDraft[_hudSelected][@"opacity"] floatValue];
    _hudHitbox.enabled=_hudPriority.enabled=!_mnkMode && ![_hudSelected isEqualToString:@"LS"];
    _hudHitbox.value=[_hudDraft[_hudSelected][@"hitbox"] floatValue]; _hudPriority.value=[_hudDraft[_hudSelected][@"priority"] floatValue];
    for (UIButton *preview in _hudPreviews.allValues) preview.layer.borderColor=(preview==b?UIColor.cyanColor:UIColor.whiteColor).CGColor;
}
- (void)hudRecord:(UIButton *)b {
    CGSize s=_hudEditor.bounds.size; NSMutableDictionary *e=_hudDraft[b.accessibilityIdentifier];
    e[@"x"]=@(b.center.x/s.width); e[@"y"]=@(b.center.y/s.height); e[@"w"]=@(b.bounds.size.width/s.width); e[@"h"]=@(b.bounds.size.height/s.height);
}
- (void)hudDrag:(UIPanGestureRecognizer *)g {
    UIButton *b=(UIButton *)g.view; [self hudSelect:b]; CGPoint d=[g translationInView:_hudEditor]; CGSize s=_hudEditor.bounds.size;
    b.center=CGPointMake(MAX(b.bounds.size.width/2,MIN(s.width-b.bounds.size.width/2,b.center.x+d.x)),MAX(b.bounds.size.height/2,MIN(s.height-b.bounds.size.height/2,b.center.y+d.y)));
    [g setTranslation:CGPointZero inView:_hudEditor]; [self hudRecord:b];
}
- (void)hudAdjust:(UISlider *)slider {
    UIButton *b=_hudPreviews[_hudSelected]; if (!b) return;
    if (slider==_hudSize) { CGFloat ratio=b.bounds.size.height/MAX(1,b.bounds.size.width); b.bounds=CGRectMake(0,0,slider.value,slider.value*ratio); [self hudRecord:b]; }
    else if (slider==_hudHitbox) { _hudDraft[_hudSelected][@"hitbox"]=@(roundf(slider.value)); }
    else if (slider==_hudPriority) { _hudDraft[_hudSelected][@"priority"]=@(roundf(slider.value)); }
    else { _hudDraft[_hudSelected][@"opacity"]=@(slider.value); b.backgroundColor=[UIColor colorWithWhite:0.3 alpha:MAX(0.2,slider.value)]; }
}
- (void)hudCancel { [_hudEditor removeFromSuperview]; _hudEditor=nil; _hudDraft=nil; _hudPreviews=nil; _hudSelected=nil; _hudSize=nil; _hudOpacity=nil; _hudHitbox=nil; _hudPriority=nil; }
- (void)hudSave { [[NSUserDefaults standardUserDefaults] setObject:_hudDraft forKey:[self hudLayoutKey]]; [self hudCancel]; [self updateControls]; }
- (void)hudReset { [[NSUserDefaults standardUserDefaults] removeObjectForKey:[self hudLayoutKey]]; [self hudCancel]; [self updateControls]; [self beginHUDEditing]; }
#else
// Touch-only HUD editing is not exposed on Apple TV; keep shared callers valid.
- (void)beginHUDEditing {}
- (void)hudCancel {}
#endif

- (void) updateControls {
    [self clearMNKLabels];
    [self clearPadLabels];
    switch (_level) {
        case OnScreenControlsLevelOff:
            [self hideButtons];
            [self hideBumpers];
            [self hideTriggers];
            [self hideStartSelect];
            [self hideSticks];
            [self hideL3R3];
            break;
        case OnScreenControlsLevelAutoGCGamepad:
            // GCGamepad is missing triggers, both analog sticks,
            // and the select button
            [self setupGamepadControls];
            
            [self hideButtons];
            [self hideBumpers];
            [self hideL3R3];
            [self drawTriggers];
            [self drawStartSelect];
            [self drawSticks];
            break;
        case OnScreenControlsLevelAutoGCExtendedGamepad:
            // GCExtendedGamepad is missing R3, L3, and select
            [self setupExtendedGamepadControls];
            
            [self hideButtons];
            [self hideBumpers];
            [self hideTriggers];
            [self drawStartSelect];
            [self hideSticks];
            [self drawL3R3];
            break;
        case OnScreenControlsLevelAutoGCExtendedGamepadWithStickButtons:
            // This variant of GCExtendedGamepad has L3 and R3 but
            // is still missing Select
            [self setupExtendedGamepadControls];
            
            [self hideButtons];
            [self hideBumpers];
            [self hideTriggers];
            [self hideL3R3];
            [self drawStartSelect];
            [self hideSticks];
            break;
        case OnScreenControlsLevelSimple:
            [self setupSimpleControls];
            
            [self hideTriggers];
            [self hideL3R3];
            [self hideBumpers];
            [self hideSticks];
            [self drawStartSelect];
            [self drawButtons];
            break;
        case OnScreenControlsLevelFull:
            [self setupComplexControls];
            
            [self drawButtons];
            [self drawStartSelect];
            [self drawBumpers];
            [self drawTriggers];
            [self drawSticks];
            [self hideL3R3]; // Full controls don't need these they have the sticks
            break;
        default:
            Log(LOG_W, @"Unknown on-screen controls level: %d", (int)_level);
            break;
    }
    [self syncMNKExtraLayers];
    [self syncPadExtraLayers];
    [self applyHUDLayout];
    _padMoveHome=_leftStickBackground.position;
    if (_mnkMode || _level!=OnScreenControlsLevelFull) { [_inputDebug removeFromSuperview]; _inputDebug=nil; }
    if (_mnkMode && _level == OnScreenControlsLevelFull) [self drawMNKLabels];
    else if (_level == OnScreenControlsLevelFull) [self drawPadLabels];
}

// For GCExtendedGamepad controls we move start, select, L3, and R3 to the button
- (void) setupExtendedGamepadControls {
    // Start with the default complex layout
    [self setupComplexControls];
    
    START_X = _controlArea.size.width * .95 + _controlArea.origin.x;
    START_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    SELECT_X = _controlArea.size.width * .05 + _controlArea.origin.x;
    SELECT_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    
    L3_Y = _controlArea.size.height * .85 + _controlArea.origin.y;
    R3_Y = _controlArea.size.height * .85 + _controlArea.origin.y;
    
    if (_iPad) {
        L3_X = _controlArea.size.width * .15 + _controlArea.origin.x;
        R3_X = _controlArea.size.width * .85 + _controlArea.origin.x;
    }
    else {
        L3_X = _controlArea.size.width * .25 + _controlArea.origin.x;
        R3_X = _controlArea.size.width * .75 + _controlArea.origin.x;
    }
}

// For GCGamepad controls we move triggers, start, and select
// to sit right above the analog sticks
- (void) setupGamepadControls {
    // Start with the default complex layout
    [self setupComplexControls];
    
    L2_Y = _controlArea.size.height * .75 + _controlArea.origin.y;
    L2_X = _controlArea.size.width * .05 + _controlArea.origin.x;
    
    R2_Y = _controlArea.size.height * .75 + _controlArea.origin.y;
    R2_X = _controlArea.size.width * .95 + _controlArea.origin.x;
    
    START_X = _controlArea.size.width * .95 + _controlArea.origin.x;
    START_Y = _controlArea.size.height * .95 + _controlArea.origin.y;
    SELECT_X = _controlArea.size.width * .05 + _controlArea.origin.x;
    SELECT_Y = _controlArea.size.height * .95 + _controlArea.origin.y;
    
    if (_iPad) {
        // The analog sticks are kept closer to the sides on iPad
        LS_CENTER_X = _controlArea.size.width * .15 + _controlArea.origin.x;
        RS_CENTER_X = _controlArea.size.width * .85 + _controlArea.origin.x;
    }
}

// For simple controls we move the triggers and buttons to the bottom
- (void) setupSimpleControls {
    // Start with the default complex layout
    [self setupComplexControls];
    
    START_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    SELECT_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    
    L2_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    L2_X = _controlArea.size.width * .1 + _controlArea.origin.x;

    R2_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    R2_X = _controlArea.size.width * .9 + _controlArea.origin.x;
    
    if (_iPad) {
        // Lower the D-pad and buttons on iPad
        D_PAD_CENTER_Y = _controlArea.size.height * .75 + _controlArea.origin.y;
        BUTTON_CENTER_Y = _controlArea.size.height * .75 + _controlArea.origin.y;
        
        // Move Start and Select closer to sides
        SELECT_X = _controlArea.size.width * .2 + _controlArea.origin.x;
        START_X = _controlArea.size.width * .8 + _controlArea.origin.x;
    }
    else {
        SELECT_X = _controlArea.size.width * .4 + _controlArea.origin.x;
        START_X = _controlArea.size.width * .6 + _controlArea.origin.x;
    }
}

- (void) setupComplexControls
{
    D_PAD_CENTER_X = _controlArea.size.width * .1 + _controlArea.origin.x;
    D_PAD_CENTER_Y = _controlArea.size.height * .60 + _controlArea.origin.y;
    BUTTON_CENTER_X = _controlArea.size.width * .9 + _controlArea.origin.x;
    BUTTON_CENTER_Y = _controlArea.size.height * .60 + _controlArea.origin.y;
    
    if (_iPad)
    {
        // The analog sticks are kept closer to the sides on iPad
        LS_CENTER_X = _controlArea.size.width * .22 + _controlArea.origin.x;
        LS_CENTER_Y = _controlArea.size.height * .80 + _controlArea.origin.y;
        RS_CENTER_X = _controlArea.size.width * .77 + _controlArea.origin.x;
        RS_CENTER_Y = _controlArea.size.height * .80 + _controlArea.origin.y;
    }
    else
    {
        LS_CENTER_X = _controlArea.size.width * .35 + _controlArea.origin.x;
        LS_CENTER_Y = _controlArea.size.height * .75 + _controlArea.origin.y;
        RS_CENTER_X = _controlArea.size.width * .65 + _controlArea.origin.x;
        RS_CENTER_Y = _controlArea.size.height * .75 + _controlArea.origin.y;
    }
    
    START_X = _controlArea.size.width * .9 + _controlArea.origin.x;
    START_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    SELECT_X = _controlArea.size.width * .1 + _controlArea.origin.x;
    SELECT_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    
    L1_Y = _controlArea.size.height * .27 + _controlArea.origin.y;
    L2_Y = _controlArea.size.height * .1 + _controlArea.origin.y;
    R1_Y = _controlArea.size.height * .27 + _controlArea.origin.y;
    R2_Y = _controlArea.size.height * .1 + _controlArea.origin.y;
    
    if (_iPad) {
        // Move L/R buttons closer to the side on iPad
        L1_X = _controlArea.size.width * .05 + _controlArea.origin.x;
        L2_X = _controlArea.size.width * .05 + _controlArea.origin.x;
        R1_X = _controlArea.size.width * .95 + _controlArea.origin.x;
        R2_X = _controlArea.size.width * .95 + _controlArea.origin.x;
    }
    else {
        L1_X = _controlArea.size.width * .1 + _controlArea.origin.x;
        L2_X = _controlArea.size.width * .1 + _controlArea.origin.x;
        R1_X = _controlArea.size.width * .9 + _controlArea.origin.x;
        R2_X = _controlArea.size.width * .9 + _controlArea.origin.x;
    }
}

- (void) drawButtons {
    UIImage* aButtonImage = [UIImage imageNamed:@"AButton"];
    UIImage* bButtonImage = [UIImage imageNamed:@"BButton"];
    UIImage* xButtonImage = [UIImage imageNamed:@"XButton"];
    UIImage* yButtonImage = [UIImage imageNamed:@"YButton"];
    
    CGRect aButtonFrame = CGRectMake(BUTTON_CENTER_X - aButtonImage.size.width / 2, BUTTON_CENTER_Y + BUTTON_DIST, aButtonImage.size.width, aButtonImage.size.height);
    CGRect bButtonFrame = CGRectMake(BUTTON_CENTER_X + BUTTON_DIST, BUTTON_CENTER_Y - bButtonImage.size.height / 2, bButtonImage.size.width, bButtonImage.size.height);
    CGRect xButtonFrame = CGRectMake(BUTTON_CENTER_X - BUTTON_DIST - xButtonImage.size.width, BUTTON_CENTER_Y - xButtonImage.size.height/ 2, xButtonImage.size.width, xButtonImage.size.height);
    CGRect yButtonFrame = CGRectMake(BUTTON_CENTER_X - yButtonImage.size.width / 2, BUTTON_CENTER_Y - BUTTON_DIST - yButtonImage.size.height, yButtonImage.size.width, yButtonImage.size.height);
    
    // create A button
    _aButton.contents = (id) aButtonImage.CGImage;
    _aButton.frame = _swapABXY ? bButtonFrame : aButtonFrame;
    [_view.layer addSublayer:_aButton];
    
    // create B button
    _bButton.frame = _swapABXY ? aButtonFrame : bButtonFrame;
    _bButton.contents = (id) bButtonImage.CGImage;
    [_view.layer addSublayer:_bButton];
    
    // create X Button
    _xButton.frame = _swapABXY ? yButtonFrame : xButtonFrame;
    _xButton.contents = (id) xButtonImage.CGImage;
    [_view.layer addSublayer:_xButton];
    
    // create Y Button
    _yButton.frame = _swapABXY ? xButtonFrame : yButtonFrame;
    _yButton.contents = (id) yButtonImage.CGImage;
    [_view.layer addSublayer:_yButton];
    
    // create Down button
    UIImage* downButtonImage = [UIImage imageNamed:@"DownButton"];
    _downButton.frame = CGRectMake(D_PAD_CENTER_X - downButtonImage.size.width / 2, D_PAD_CENTER_Y + D_PAD_DIST, downButtonImage.size.width, downButtonImage.size.height);
    _downButton.contents = (id) downButtonImage.CGImage;
    [_view.layer addSublayer:_downButton];
    
    // create Right button
    UIImage* rightButtonImage = [UIImage imageNamed:@"RightButton"];
    _rightButton.frame = CGRectMake(D_PAD_CENTER_X + D_PAD_DIST, D_PAD_CENTER_Y - rightButtonImage.size.height / 2, rightButtonImage.size.width, rightButtonImage.size.height);
    _rightButton.contents = (id) rightButtonImage.CGImage;
    [_view.layer addSublayer:_rightButton];
    
    // create Up button
    UIImage* upButtonImage = [UIImage imageNamed:@"UpButton"];
    _upButton.frame = CGRectMake(D_PAD_CENTER_X - upButtonImage.size.width / 2, D_PAD_CENTER_Y - D_PAD_DIST - upButtonImage.size.height, upButtonImage.size.width, upButtonImage.size.height);
    _upButton.contents = (id) upButtonImage.CGImage;
    [_view.layer addSublayer:_upButton];
    
    // create Left button
    UIImage* leftButtonImage = [UIImage imageNamed:@"LeftButton"];
    _leftButton.frame = CGRectMake(D_PAD_CENTER_X - D_PAD_DIST - leftButtonImage.size.width, D_PAD_CENTER_Y - leftButtonImage.size.height / 2, leftButtonImage.size.width, leftButtonImage.size.height);
    _leftButton.contents = (id) leftButtonImage.CGImage;
    [_view.layer addSublayer:_leftButton];
}

- (void) drawStartSelect {
    // create Start button
    UIImage* startButtonImage = [UIImage imageNamed:@"StartButton"];
    _startButton.frame = CGRectMake(START_X - startButtonImage.size.width / 2, START_Y - startButtonImage.size.height / 2, startButtonImage.size.width, startButtonImage.size.height);
    _startButton.contents = (id) startButtonImage.CGImage;
    [_view.layer addSublayer:_startButton];
    
    // create Select button
    UIImage* selectButtonImage = [UIImage imageNamed:@"SelectButton"];
    _selectButton.frame = CGRectMake(SELECT_X - selectButtonImage.size.width / 2, SELECT_Y - selectButtonImage.size.height / 2, selectButtonImage.size.width, selectButtonImage.size.height);
    _selectButton.contents = (id) selectButtonImage.CGImage;
    [_view.layer addSublayer:_selectButton];
}

- (void) drawBumpers {
    // create L1 button
    UIImage* l1ButtonImage = [UIImage imageNamed:@"L1"];
    _l1Button.frame = CGRectMake(L1_X - l1ButtonImage.size.width / 2, L1_Y - l1ButtonImage.size.height / 2, l1ButtonImage.size.width, l1ButtonImage.size.height);
    _l1Button.contents = (id) l1ButtonImage.CGImage;
    [_view.layer addSublayer:_l1Button];
    
    // create R1 button
    UIImage* r1ButtonImage = [UIImage imageNamed:@"R1"];
    _r1Button.frame = CGRectMake(R1_X - r1ButtonImage.size.width / 2, R1_Y - r1ButtonImage.size.height / 2, r1ButtonImage.size.width, r1ButtonImage.size.height);
    _r1Button.contents = (id) r1ButtonImage.CGImage;
    [_view.layer addSublayer:_r1Button];
}

- (void) drawTriggers {
    // create L2 button
    UIImage* l2ButtonImage = [UIImage imageNamed:@"L2"];
    _l2Button.frame = CGRectMake(L2_X - l2ButtonImage.size.width / 2, L2_Y - l2ButtonImage.size.height / 2, l2ButtonImage.size.width, l2ButtonImage.size.height);
    _l2Button.contents = (id) l2ButtonImage.CGImage;
    [_view.layer addSublayer:_l2Button];
    
    // create R2 button
    UIImage* r2ButtonImage = [UIImage imageNamed:@"R2"];
    _r2Button.frame = CGRectMake(R2_X - r2ButtonImage.size.width / 2, R2_Y - r2ButtonImage.size.height / 2, r2ButtonImage.size.width, r2ButtonImage.size.height);
    _r2Button.contents = (id) r2ButtonImage.CGImage;
    [_view.layer addSublayer:_r2Button];
}

- (void) drawSticks {
    // create left analog stick
    UIImage* leftStickBgImage = [UIImage imageNamed:@"StickOuter"];
    _leftStickBackground.frame = CGRectMake(LS_CENTER_X - leftStickBgImage.size.width / 2, LS_CENTER_Y - leftStickBgImage.size.height / 2, leftStickBgImage.size.width, leftStickBgImage.size.height);
    _leftStickBackground.contents = (id) leftStickBgImage.CGImage;
    [_view.layer addSublayer:_leftStickBackground];
    
    UIImage* leftStickImage = [UIImage imageNamed:@"StickInner"];
    _leftStick.frame = CGRectMake(LS_CENTER_X - leftStickImage.size.width / 2, LS_CENTER_Y - leftStickImage.size.height / 2, leftStickImage.size.width, leftStickImage.size.height);
    _leftStick.contents = (id) leftStickImage.CGImage;
    [_view.layer addSublayer:_leftStick];
    
    // create right analog stick
    UIImage* rightStickBgImage = [UIImage imageNamed:@"StickOuter"];
    _rightStickBackground.frame = CGRectMake(RS_CENTER_X - rightStickBgImage.size.width / 2, RS_CENTER_Y - rightStickBgImage.size.height / 2, rightStickBgImage.size.width, rightStickBgImage.size.height);
    _rightStickBackground.contents = (id) rightStickBgImage.CGImage;
    [_view.layer addSublayer:_rightStickBackground];
    
    UIImage* rightStickImage = [UIImage imageNamed:@"StickInner"];
    _rightStick.frame = CGRectMake(RS_CENTER_X - rightStickImage.size.width / 2, RS_CENTER_Y - rightStickImage.size.height / 2, rightStickImage.size.width, rightStickImage.size.height);
    _rightStick.contents = (id) rightStickImage.CGImage;
    [_view.layer addSublayer:_rightStick];
    _rightStick.hidden = YES;
    _rightStickBackground.hidden = YES;
    
    STICK_INNER_SIZE = rightStickImage.size.width;
    STICK_OUTER_SIZE = rightStickBgImage.size.width;
}

- (void) drawL3R3 {
    UIImage* l3ButtonImage = [UIImage imageNamed:@"L3"];
    _l3Button.frame = CGRectMake(L3_X - l3ButtonImage.size.width / 2, L3_Y - l3ButtonImage.size.height / 2, l3ButtonImage.size.width, l3ButtonImage.size.height);
    _l3Button.contents = (id) l3ButtonImage.CGImage;
    _l3Button.cornerRadius = l3ButtonImage.size.width / 2;
    _l3Button.borderColor = [UIColor colorWithRed:15.f/255 green:160.f/255 blue:40.f/255 alpha:1.f].CGColor;
    [_view.layer addSublayer:_l3Button];
    
    UIImage* r3ButtonImage = [UIImage imageNamed:@"R3"];
    _r3Button.frame = CGRectMake(R3_X - r3ButtonImage.size.width / 2, R3_Y - r3ButtonImage.size.height / 2, r3ButtonImage.size.width, r3ButtonImage.size.height);
    _r3Button.contents = (id) r3ButtonImage.CGImage;
    _r3Button.cornerRadius = r3ButtonImage.size.width / 2;
    _r3Button.borderColor = [UIColor colorWithRed:15.f/255 green:160.f/255 blue:40.f/255 alpha:1.f].CGColor;
    [_view.layer addSublayer:_r3Button];
}

- (void) hideButtons {
    [_aButton removeFromSuperlayer];
    [_bButton removeFromSuperlayer];
    [_xButton removeFromSuperlayer];
    [_yButton removeFromSuperlayer];
    [_upButton removeFromSuperlayer];
    [_downButton removeFromSuperlayer];
    [_leftButton removeFromSuperlayer];
    [_rightButton removeFromSuperlayer];
}

- (void) hideStartSelect {
    [_startButton removeFromSuperlayer];
    [_selectButton removeFromSuperlayer];
}

- (void) hideBumpers {
    [_l1Button removeFromSuperlayer];
    [_r1Button removeFromSuperlayer];
}

- (void) hideTriggers {
    [_l2Button removeFromSuperlayer];
    [_r2Button removeFromSuperlayer];
}

- (void) hideSticks {
    [_leftStickBackground removeFromSuperlayer];
    [_rightStickBackground removeFromSuperlayer];
    [_leftStick removeFromSuperlayer];
    [_rightStick removeFromSuperlayer];
}

- (void) hideL3R3 {
    [_l3Button removeFromSuperlayer];
    [_r3Button removeFromSuperlayer];
}



static double TouchSetting(NSString *key, double fallback, double minimum, double maximum) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    double v = [d objectForKey:key] ? [d doubleForKey:key] : fallback;
    return isfinite(v) ? fmax(minimum, fmin(maximum, v)) : fallback;
}

- (void)loadFPSConfig {
    TouchFPSConfig c={0};
    c.h=TouchSetting(@"TouchAimH",60,0,250); c.v=TouchSetting(@"TouchAimV",40,0,250);
    c.smooth=TouchSetting(@"TouchAimSmooth",15,0,95); c.dose=TouchSetting(@"TouchAimTurnDose",70,0,100)/100;
    double ads=TouchSetting(@"TouchAimADS",30,0,100)/100;
    c.adsH=TouchSetting(@"TouchAimADSH",c.h*ads,0,250); c.adsV=TouchSetting(@"TouchAimADSV",c.v*ads,0,250);
    c.adsSmooth=TouchSetting(@"TouchAimADSSmooth",c.smooth,0,95); c.adsDose=TouchSetting(@"TouchAimADSTurnDose",0,0,100)/100;
    c.noise=TouchSetting(@"TouchAimNoise",0,0,100); c.reference=TouchSetting(@"TouchAimReference",600,100,2000);
    c.curve=TouchSetting(@"TouchAimCurve",100,25,300)/100; c.limit=TouchSetting(@"TouchAimMax",100,1,100)/100;
    c.minimum=fmin(c.limit,TouchSetting(@"TouchAimMin",0,0,40)/100); c.idle=TouchSetting(@"TouchAimIdleMs",35,16,100)/1000;
    c.threshold=TouchSetting(@"TouchAimTurnThreshold",350,50,1500);
    c.fireGain=TouchSetting(@"TouchAimFireGain",100,0,250)/100;
    c.fireVertical=TouchSetting(@"TouchFPSFireVertical",100,0,200)/100;
    c.fireDose=TouchSetting(@"TouchFPSFireTurn",20,0,100)/100;
    c.fireSmooth=TouchSetting(@"TouchFPSFireSmooth",30,0,95);
    c.bias=TouchSetting(@"TouchAimRecoilBias",0,-50,50)/100;
    c.adaptive=TouchSetting(@"TouchFPSAdaptive",65,0,100)/100;
    c.axisLock=TouchSetting(@"TouchFPSAxisLock",30,0,100)/100;
    c.stopAssist=TouchSetting(@"TouchFPSStopAssist",70,0,100)/100;
    c.microGain=TouchSetting(@"TouchFPSMicro",80,0,200)/100; c.midGain=TouchSetting(@"TouchFPSMid",100,0,200)/100; c.fastGain=TouchSetting(@"TouchFPSFast",100,0,200)/100;
    c.adsMicroGain=TouchSetting(@"TouchFPSADSMicro",80,0,200)/100; c.adsMidGain=TouchSetting(@"TouchFPSADSMid",100,0,200)/100; c.adsFastGain=TouchSetting(@"TouchFPSADSFast",100,0,200)/100;
    c.fireMicroGain=TouchSetting(@"TouchFPSFireMicro",75,0,200)/100; c.fireMidGain=TouchSetting(@"TouchFPSFireMid",90,0,200)/100; c.fireFastGain=TouchSetting(@"TouchFPSFireFast",100,0,200)/100;
    c.invertX=TouchSetting(@"TouchAimInvertX",0,0,1)>0; c.invertY=TouchSetting(@"TouchAimInvertY",0,0,1)>0;
    c.customCurve=TouchSetting(@"TouchFPSCustomCurve",0,0,1)>0; c.coalesced=TouchSetting(@"TouchFPSCoalesced",1,0,1)>0;
    _fps=c;
}
- (void)refreshTouchConfiguration {
    [self releaseTouchInputs];
    [self loadFPSConfig];
    if (_visible) [self updateControls];
    if (!TouchSetting(@"TouchFPSDebug",0,0,1)) { [_inputDebug removeFromSuperview]; _inputDebug=nil; }
}
- (void)resetPadMoveCenter {
    if (_padMoveFloating) {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        _leftStickBackground.position=_padMoveHome; _leftStick.position=_padMoveHome;
        [CATransaction commit];
    }
    _padMoveFloating=NO;
}
- (void)updateInputDebug:(double)speed turn:(double)turn x:(double)x y:(double)y timestamp:(NSTimeInterval)timestamp {
    if (_level!=OnScreenControlsLevelFull || _mnkMode) return;
    if (_lastDebugSample>0 && timestamp>_lastDebugSample) {
        double hz=1/(timestamp-_lastDebugSample);
        if (hz<1000) _debugHz=_debugHz>0?0.8*_debugHz+0.2*hz:hz;
    }
    _lastDebugSample=timestamp;
    if (timestamp-_lastDebugAt<0.125) return;
    _lastDebugAt=timestamp;
    if (!TouchSetting(@"TouchFPSDebug",0,0,1)) { [_inputDebug removeFromSuperview]; _inputDebug=nil; return; }
    if (!_inputDebug) {
        _inputDebug=[[UILabel alloc] initWithFrame:CGRectMake(0,0,248,72)];
        _inputDebug.center=CGPointMake(CGRectGetMidX(_view.bounds),52);
        _inputDebug.backgroundColor=[UIColor colorWithWhite:0 alpha:0.65]; _inputDebug.textColor=UIColor.whiteColor;
        _inputDebug.font=[UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightRegular];
        _inputDebug.numberOfLines=4; _inputDebug.textAlignment=NSTextAlignmentCenter; _inputDebug.userInteractionEnabled=NO;
        [_view addSubview:_inputDebug];
    }
    NSUInteger count=_padTouches.count+_padFreeAimTouches.count+(_lsTouch?1:0);
    _inputDebug.text=[NSString stringWithFormat:@"Samples ~%.0f Hz | %lu fingers\nSwipe %.0f pt/s | boost %.0f%%\nRight stick X %+.2f  Y %+.2f\n%@%@",_debugHz,(unsigned long)count,speed,turn*100,x,-y,_padADS?@"ADS ":@"",_padFire?@"RT":@""];
}

- (NSArray<NSString *> *)padAvailableKeys {
    return @[@"A",@"B",@"X",@"Y",@"LB",@"RB",@"LT",@"RT",@"L3",@"R3",@"Up",@"Down",@"Left",@"Right",@"Start",@"Select"];
}
- (NSArray<NSString *> *)padValidatedKeys:(id)value {
    NSMutableOrderedSet *result = [NSMutableOrderedSet orderedSet];
    if ([value isKindOfClass:NSArray.class]) {
        for (id key in value) if ([key isKindOfClass:NSString.class] && [[self padAvailableKeys] containsObject:key]) [result addObject:key];
    }
    return result.array;
}
- (NSArray<NSString *> *)padSlots {
    NSMutableArray *slots = [@[@"A",@"B",@"X",@"Y",@"LT",@"RT",@"LB",@"RB",@"Up",@"Down",@"Left",@"Right",@"Start",@"Select"] mutableCopy];
    NSDictionary *saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"MoonlightTouchPadBindings1"];
    for (NSUInteger i=1;i<=8;i++) {
        NSString *slot=[NSString stringWithFormat:@"Extra %lu",(unsigned long)i];
        if ([self padValidatedKeys:saved[slot]].count) [slots addObject:slot];
    }
    return slots;
}
- (NSArray<NSString *> *)padBindingKeysForSlot:(NSString *)slot {
    NSArray *keys=[self padValidatedKeys:[NSUserDefaults.standardUserDefaults dictionaryForKey:@"MoonlightTouchPadBindings1"][slot]];
    return keys.count ? keys : ([[self padAvailableKeys] containsObject:slot] ? @[slot] : @[]);
}
- (NSString *)padBindingNameForSlot:(NSString *)slot {
    return [[self padBindingKeysForSlot:slot] componentsJoinedByString:@" + "];
}
- (BOOL)setPadBindings:(NSArray<NSString *> *)keys forSlot:(NSString *)slot {
    NSArray *valid=[self padValidatedKeys:keys];
    if (_mnkMode || _level != OnScreenControlsLevelFull || !valid.count || ![[self padSlots] containsObject:slot]) return NO;
    [self releaseTouchInputs];
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *map=[[d dictionaryForKey:@"MoonlightTouchPadBindings1"] mutableCopy] ?: [NSMutableDictionary dictionary];
    map[slot]=valid; [d setObject:map forKey:@"MoonlightTouchPadBindings1"];
    if (_visible) [self updateControls];
    return YES;
}
- (BOOL)addPadButtonForKeys:(NSArray<NSString *> *)keys {
    NSArray *valid=[self padValidatedKeys:keys];
    if (_mnkMode || _level != OnScreenControlsLevelFull || !valid.count) return NO;
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *map=[[d dictionaryForKey:@"MoonlightTouchPadBindings1"] mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSUInteger i=1;i<=8;i++) {
        NSString *slot=[NSString stringWithFormat:@"Extra %lu",(unsigned long)i];
        if ([self padValidatedKeys:map[slot]].count) continue;
        [self releaseTouchInputs]; map[slot]=valid; [d setObject:map forKey:@"MoonlightTouchPadBindings1"];
        if (_visible) [self updateControls];
        return YES;
    }
    return NO;
}
- (BOOL)removePadButton:(NSString *)slot {
    if (_mnkMode || ![slot hasPrefix:@"Extra "] || ![[self padSlots] containsObject:slot]) return NO;
    [self releaseTouchInputs];
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *map=[[d dictionaryForKey:@"MoonlightTouchPadBindings1"] mutableCopy];
    [map removeObjectForKey:slot]; [d setObject:map forKey:@"MoonlightTouchPadBindings1"];
    NSMutableDictionary *layout=[[d dictionaryForKey:[self hudLayoutKey]] mutableCopy];
    if (layout) { [layout removeObjectForKey:slot]; [d setObject:layout forKey:[self hudLayoutKey]]; }
    if (_visible) [self updateControls];
    return YES;
}
- (void)resetPadBindings {
    [self releaseTouchInputs];
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *layout=[[d dictionaryForKey:@"MoonlightTouchHUD1"] mutableCopy];
    for (NSString *slot in [layout.allKeys copy]) if ([slot hasPrefix:@"Extra "]) [layout removeObjectForKey:slot];
    if (layout) [d setObject:layout forKey:@"MoonlightTouchHUD1"];
    [d removeObjectForKey:@"MoonlightTouchPadBindings1"];
    if (_visible) [self updateControls];
}
- (void)syncPadExtraLayers {
    for (CALayer *layer in _padExtraLayers.allValues) [layer removeFromSuperlayer];
    [_padExtraLayers removeAllObjects];
    if (_mnkMode || _level != OnScreenControlsLevelFull) return;
    CGSize size=_view.bounds.size;
    if (size.width<=0 || size.height<=0) return;
    CGFloat side=MIN(48,MIN(size.width,size.height)*0.14);
    NSUInteger index=0;
    for (NSString *slot in [self padSlots]) {
        if (![slot hasPrefix:@"Extra "]) continue;
        CALayer *layer=[CALayer layer]; layer.bounds=CGRectMake(0,0,side,side);
        layer.position=CGPointMake(size.width*(0.39+0.075*(index%4)),size.height*(0.22+0.15*(index/4)));
        _padExtraLayers[slot]=layer; [_view.layer addSublayer:layer]; index++;
    }
}
- (void)clearPadLabels {
    for (CALayer *layer in [self hudButtons].allValues) {
        for (CALayer *sub in [layer.sublayers copy]) {
            if ([sub.name isEqualToString:@"MoonlightPadLabel"]) {
                [sub removeFromSuperlayer]; layer.backgroundColor=nil; layer.borderColor=nil; layer.borderWidth=0; layer.cornerRadius=0;
            }
        }
    }
}
- (void)drawPadLabels {
    NSDictionary *buttons=[self hudButtons];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (NSString *slot in [self padSlots]) {
        CALayer *layer=buttons[slot]; if (!layer.superlayer) continue;
        NSString *name=[self padBindingNameForSlot:slot];
        if ([name isEqualToString:slot]) continue;
        layer.contents=nil; layer.backgroundColor=[UIColor colorWithWhite:0 alpha:0.35].CGColor;
        layer.borderColor=UIColor.whiteColor.CGColor; layer.borderWidth=1;
        layer.cornerRadius=MIN(layer.bounds.size.width,layer.bounds.size.height)/3;
        CATextLayer *label=[CATextLayer layer]; label.name=@"MoonlightPadLabel";
        label.string=name; label.fontSize=MAX(5,MIN(15,layer.bounds.size.width/MAX(2.0,name.length*0.65)));
        label.alignmentMode=kCAAlignmentCenter; label.foregroundColor=UIColor.whiteColor.CGColor;
        label.contentsScale=UIScreen.mainScreen.scale;
        label.frame=CGRectMake(0,(layer.bounds.size.height-label.fontSize*1.35)/2,layer.bounds.size.width,label.fontSize*1.35);
        [layer addSublayer:label];
    }
    [CATransaction commit];
}
- (BOOL)padIsDpad:(NSString *)slot {
    return [@[@"Up",@"Down",@"Left",@"Right"] containsObject:slot ?: @""];
}
- (NSString *)padSlotAtPoint:(CGPoint)p dpadOnly:(BOOL)dpadOnly {
    NSDictionary *buttons=[self hudButtons];
    NSArray *slots=[self padSlots];
    NSDictionary *layout=[NSUserDefaults.standardUserDefaults dictionaryForKey:[self hudLayoutKey]];
    CGFloat global=TouchSetting(@"TouchFPSHitbox",4,0,24);
    NSString *best=nil; double bestScore=-DBL_MAX;
    for (NSString *slot in [slots reverseObjectEnumerator]) {
        if (dpadOnly && ![self padIsDpad:slot]) continue;
        CALayer *layer=buttons[slot]; if (!layer.superlayer) continue;
        CGFloat pad=global+TouchClamp([layout[slot][@"hitbox"] doubleValue],0,32);
        if (!CGRectContainsPoint(CGRectInset(layer.frame,-pad,-pad),p)) continue;
        // Exact visible hits outrank padded edges unless the user explicitly
        // changes priority. Nearest center breaks ties; extras retain order.
        double priority=TouchClamp([layout[slot][@"priority"] doubleValue],0,10);
        double distance=hypot(p.x-layer.position.x,p.y-layer.position.y);
        double score=priority*10000+(CGRectContainsPoint(layer.frame,p)?1000:0)-distance;
        if (score>bestScore) { best=slot; bestScore=score; }
    }
    return best;
}
- (BOOL)padSlotLatches:(NSString *)slot {
    return [slot isEqualToString:@"LT"] && [NSUserDefaults.standardUserDefaults boolForKey:@"TouchPadToggleADS"];
}
- (void)refreshPadButtons {
    NSDictionary *flags=@{@"A":@(A_FLAG),@"B":@(B_FLAG),@"X":@(X_FLAG),@"Y":@(Y_FLAG),
        @"LB":@(LB_FLAG),@"RB":@(RB_FLAG),@"L3":@(LS_CLK_FLAG),@"R3":@(RS_CLK_FLAG),
        @"Up":@(UP_FLAG),@"Down":@(DOWN_FLAG),@"Left":@(LEFT_FLAG),@"Right":@(RIGHT_FLAG),
        @"Start":@(PLAY_FLAG),@"Select":@(BACK_FLAG)};
    NSMutableSet *slots=[_padLatched mutableCopy];
    for (NSString *slot in _padTouches.objectEnumerator) if (![self padSlotLatches:slot]) [slots addObject:slot];
    int next=(_padStickClick || _padAutoSprint) ? LS_CLK_FLAG : 0;
    BOOL ads=NO, fire=NO;
    for (NSString *slot in slots) for (NSString *key in [self padBindingKeysForSlot:slot]) {
        next |= [flags[key] intValue];
        if ([key isEqualToString:@"LT"]) ads=YES;
        if ([key isEqualToString:@"RT"]) fire=YES;
    }
    int released=_padFlags & ~next, pressed=next & ~_padFlags;
    if (released) [_controllerSupport clearButtonFlag:_controller flags:released];
    if (pressed) [_controllerSupport setButtonFlag:_controller flags:pressed];
    _padFlags=next; _padADS=ads; _padFire=fire;
    unsigned char left=ads ? (unsigned char)lround(255*TouchSetting(@"TouchPadLTStrength",100,1,100)/100) : 0;
    unsigned char right=fire ? (unsigned char)lround(255*TouchSetting(@"TouchPadRTStrength",100,1,100)/100) : 0;
    [_controllerSupport updateTriggers:_controller left:left right:right];
}

// MNK uses standard Moonlight remote input APIs, with simultaneous bindings per button.
- (NSArray<NSString *> *)mnkSlots {
    NSMutableArray *slots = [@[@"A",@"B",@"X",@"Y",@"LT",@"RT",@"LB",@"RB",@"Up",@"Down",@"Left",@"Right",@"Start",@"Select"] mutableCopy];
    NSDictionary *saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"MoonlightTouchMNKBindings1"];
    for (NSUInteger i=1; i<=8; i++) {
        NSString *slot=[NSString stringWithFormat:@"Extra %lu",(unsigned long)i];
        if ([self mnkValidatedKeys:saved[slot]].count) [slots addObject:slot];
    }
    return slots;
}
- (void)syncMNKExtraLayers {
    for (CALayer *layer in _mnkExtraLayers.allValues) [layer removeFromSuperlayer];
    [_mnkExtraLayers removeAllObjects];
    if (!_mnkMode || _level != OnScreenControlsLevelFull) return;
    CGSize size=_view.bounds.size;
    if (size.width<=0 || size.height<=0) return;
    CGFloat side=MIN(48,MIN(size.width,size.height)*0.14);
    NSUInteger index=0;
    for (NSString *slot in [self mnkSlots]) {
        if (![slot hasPrefix:@"Extra "]) continue;
        CALayer *layer=[CALayer layer];
        layer.bounds=CGRectMake(0,0,side,side);
        layer.position=CGPointMake(size.width*(0.39+0.075*(index%4)),size.height*(0.22+0.15*(index/4)));
        _mnkExtraLayers[slot]=layer;
        [_view.layer addSublayer:layer];
        index++;
    }
}
- (NSDictionary<NSString *, NSNumber *> *)mnkKeyCodes {
    static NSDictionary *cached;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
    NSMutableDictionary *codes = [@{@"Space":@32,@"Shift":@16,@"Ctrl":@17,@"Alt":@18,
      @"Tab":@9,@"Esc":@27,@"Enter":@13,@"Backspace":@8,
      @"Up Arrow":@38,@"Down Arrow":@40,@"Left Arrow":@37,@"Right Arrow":@39,
      @"Mouse Left":@(-1),@"Mouse Right":@(-2),@"Mouse Middle":@(-3),
      @"Wheel Up":@(-4),@"Wheel Down":@(-5)} mutableCopy];
    for (int k=65;k<=90;k++) codes[[NSString stringWithFormat:@"%c",k]]=@(k);
    for (int k=48;k<=57;k++) codes[[NSString stringWithFormat:@"%c",k]]=@(k);
    for (int i=1;i<=12;i++) codes[[NSString stringWithFormat:@"F%d",i]]=@(111+i);
    cached=[codes copy];
    });
    return cached;
}
- (NSArray<NSString *> *)mnkAvailableKeys {
    return [[[self mnkKeyCodes] allKeys] sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}
// Legacy saves use a single string; new saves use an ordered array of unique keys.
- (NSArray<NSString *> *)mnkValidatedKeys:(id)value {
    NSArray *raw = [value isKindOfClass:NSString.class] ? @[value] :
                   ([value isKindOfClass:NSArray.class] ? value : @[]);
    NSMutableOrderedSet<NSString *> *keys=[NSMutableOrderedSet orderedSet];
    NSDictionary *codes=[self mnkKeyCodes];
    for (id key in raw) {
        if ([key isKindOfClass:NSString.class] && codes[key]) [keys addObject:key];
    }
    return [keys.array copy];
}
- (NSArray<NSString *> *)mnkBindingKeysForSlot:(NSString *)slot {
    NSDictionary *defaults = @{@"A":@"Space",@"B":@"Ctrl",@"X":@"R",@"Y":@"E",@"LT":@"Mouse Right",@"RT":@"Mouse Left",@"LB":@"Q",@"RB":@"F",@"Up":@"1",@"Down":@"2",@"Left":@"3",@"Right":@"4",@"Start":@"Esc",@"Select":@"Tab"};
    id saved = [[NSUserDefaults.standardUserDefaults dictionaryForKey:@"MoonlightTouchMNKBindings1"] objectForKey:slot];
    NSArray *keys=[self mnkValidatedKeys:saved];
    return keys.count ? keys : [self mnkValidatedKeys:defaults[slot]];
}
- (NSString *)mnkBindingNameForSlot:(NSString *)slot {
    return [[self mnkBindingKeysForSlot:slot] componentsJoinedByString:@" + "];
}
- (BOOL)setMNKBindings:(NSArray<NSString *> *)keys forSlot:(NSString *)slot {
    NSArray *valid=[self mnkValidatedKeys:keys];
    if (!_mnkMode || ![[self mnkSlots] containsObject:slot] || !valid.count) return NO;
    [self releaseTouchInputs];
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *map=[[d dictionaryForKey:@"MoonlightTouchMNKBindings1"] mutableCopy] ?: [NSMutableDictionary dictionary];
    map[slot]=valid;
    [d setObject:map forKey:@"MoonlightTouchMNKBindings1"];
    if (_visible) [self updateControls];
    return YES;
}
- (BOOL)setMNKBinding:(NSString *)key forSlot:(NSString *)slot {
    return key ? [self setMNKBindings:@[key] forSlot:slot] : NO;
}
- (BOOL)addMNKButtonForKeys:(NSArray<NSString *> *)keys {
    NSArray *valid=[self mnkValidatedKeys:keys];
    if (!_mnkMode || !valid.count) return NO;
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *map=[[d dictionaryForKey:@"MoonlightTouchMNKBindings1"] mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSUInteger i=1; i<=8; i++) {
        NSString *slot=[NSString stringWithFormat:@"Extra %lu",(unsigned long)i];
        if ([self mnkValidatedKeys:map[slot]].count) continue;
        [self releaseTouchInputs];
        map[slot]=valid;
        [d setObject:map forKey:@"MoonlightTouchMNKBindings1"];
        if (_visible) [self updateControls];
        return YES;
    }
    return NO;
}
- (BOOL)addMNKButtonForKey:(NSString *)key {
    return key ? [self addMNKButtonForKeys:@[key]] : NO;
}
- (BOOL)removeMNKButton:(NSString *)slot {
    if (!_mnkMode || ![slot hasPrefix:@"Extra "] || ![[self mnkSlots] containsObject:slot]) return NO;
    [self releaseTouchInputs];
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *map=[[d dictionaryForKey:@"MoonlightTouchMNKBindings1"] mutableCopy];
    [map removeObjectForKey:slot];
    [d setObject:map forKey:@"MoonlightTouchMNKBindings1"];
    NSMutableDictionary *layout=[[d dictionaryForKey:[self hudLayoutKey]] mutableCopy];
    if (layout) { [layout removeObjectForKey:slot]; [d setObject:layout forKey:[self hudLayoutKey]]; }
    if (_visible) [self updateControls];
    return YES;
}
- (void)resetMNKBindings {
    [self releaseTouchInputs];
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *layout=[[d dictionaryForKey:@"MoonlightTouchMNKHUD1"] mutableCopy];
    for (NSString *slot in [layout.allKeys copy]) if ([slot hasPrefix:@"Extra "]) [layout removeObjectForKey:slot];
    if (layout) [d setObject:layout forKey:@"MoonlightTouchMNKHUD1"];
    [d removeObjectForKey:@"MoonlightTouchMNKBindings1"];
    if (_visible) [self updateControls];
}
- (void)clearMNKLabels {
    NSDictionary *buttons = [self hudButtons];
    for (NSString *slot in [self mnkSlots]) {
        CALayer *layer = buttons[slot];
        BOOL decorated = NO;
        for (CALayer *sub in [layer.sublayers copy]) {
            if ([sub.name isEqualToString:@"MoonlightMNKLabel"]) { [sub removeFromSuperlayer]; decorated=YES; }
        }
        if (decorated) { layer.backgroundColor=nil; layer.borderColor=nil; layer.borderWidth=0; layer.cornerRadius=0; }
    }
}
- (void)drawMNKLabels {
    NSDictionary *buttons = [self hudButtons];
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    for (NSString *slot in [self mnkSlots]) {
        CALayer *layer = buttons[slot];
        if (!layer.superlayer) continue;
        layer.contents=nil; layer.backgroundColor=[UIColor colorWithWhite:0 alpha:0.35].CGColor;
        layer.borderColor=[UIColor colorWithWhite:1 alpha:0.8].CGColor; layer.borderWidth=1;
        layer.cornerRadius=MIN(layer.bounds.size.width,layer.bounds.size.height)/3;
        CATextLayer *label=[CATextLayer layer]; label.name=@"MoonlightMNKLabel";
        NSDictionary *shortNames=@{@"Mouse Left":@"M1",@"Mouse Right":@"M2",@"Mouse Middle":@"M3",
                                   @"Wheel Up":@"Wh↑",@"Wheel Down":@"Wh↓",@"Space":@"Spc",@"Backspace":@"Bksp",
                                   @"Up Arrow":@"↑",@"Down Arrow":@"↓",@"Left Arrow":@"←",@"Right Arrow":@"→"};
        NSArray<NSString *> *bindings=[self mnkBindingKeysForSlot:slot];
        NSMutableArray<NSString *> *parts=[NSMutableArray array];
        NSUInteger shown=bindings.count>3 ? 2 : bindings.count;
        for (NSUInteger i=0;i<shown;i++) {
            NSString *name=bindings[i];
            [parts addObject:shortNames[name] ?: name];
        }
        NSString *key=[parts componentsJoinedByString:@"+"];
        if (shown<bindings.count) key=[key stringByAppendingFormat:@" +%lu",(unsigned long)(bindings.count-shown)];
        CGFloat font=MAX(5,MIN(15,layer.bounds.size.width/MAX(2.0,key.length*0.65)));
        label.string=key; label.fontSize=font; label.alignmentMode=kCAAlignmentCenter;
        label.foregroundColor=UIColor.whiteColor.CGColor; label.contentsScale=UIScreen.mainScreen.scale;
        label.frame=CGRectMake(0,(layer.bounds.size.height-font*1.35)/2,layer.bounds.size.width,font*1.35);
        [layer addSublayer:label];
    }
    [CATransaction commit];
}
- (BOOL)isMNKMode { return _mnkMode; }
- (void)setMNKMode:(BOOL)enabled {
    if (_mnkMode == enabled || (enabled && _level != OnScreenControlsLevelFull)) return;
    [self releaseTouchInputs];
    [self hudCancel];
    _mnkMode=enabled;
    if (_visible) [self updateControls];
}
- (char)mnkModifiers {
    char mods=0;
    if (_mnkHeld[@16].integerValue) mods |= MODIFIER_SHIFT;
    if (_mnkHeld[@17].integerValue) mods |= MODIFIER_CTRL;
    if (_mnkHeld[@18].integerValue) mods |= MODIFIER_ALT;
    return mods;
}
- (void)mnkSend:(NSNumber *)code down:(BOOL)down {
    NSInteger k=code.integerValue;
    if (k == -4 || k == -5) { if (down) LiSendScrollEvent(k == -4 ? 1 : -1); return; }
    if (k < 0) {
        int button=k == -1 ? BUTTON_LEFT : k == -2 ? BUTTON_RIGHT : BUTTON_MIDDLE;
        LiSendMouseButtonEvent(down ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE,button);
    } else if (k > 0) {
        LiSendKeyboardEvent((short)(0x8000 | k),down ? KEY_ACTION_DOWN : KEY_ACTION_UP,[self mnkModifiers]);
    }
}
- (void)mnkHold:(NSNumber *)code {
    if (!code) return;
    if (code.integerValue <= -4) { [self mnkSend:code down:YES]; return; }
    NSInteger n=_mnkHeld[code].integerValue;
    _mnkHeld[code]=@(n+1);
    if (!n) [self mnkSend:code down:YES];
}
- (void)mnkRelease:(NSNumber *)code {
    if (!code || code.integerValue <= -4) return;
    NSInteger n=_mnkHeld[code].integerValue;
    if (n <= 0) return;
    if (n == 1) { [_mnkHeld removeObjectForKey:code]; [self mnkSend:code down:NO]; }
    else _mnkHeld[code]=@(n-1);
}
- (NSArray<NSNumber *> *)mnkCodesForSlot:(NSString *)slot {
    NSMutableArray<NSNumber *> *modifiers=[NSMutableArray array];
    NSMutableArray<NSNumber *> *normal=[NSMutableArray array];
    NSMutableArray<NSNumber *> *wheel=[NSMutableArray array];
    for (NSString *key in [self mnkBindingKeysForSlot:slot]) {
        NSNumber *code=[self mnkKeyCodes][key];
        if (!code) continue;
        NSInteger k=code.integerValue;
        if (k>=16 && k<=18) [modifiers addObject:code];
        else if (k<=-4) [wheel addObject:code];
        else [normal addObject:code];
    }
    [modifiers addObjectsFromArray:normal];
    [modifiers addObjectsFromArray:wheel];
    return [modifiers copy];
}
- (void)mnkSetDirections:(NSSet<NSNumber *> *)next {
    for (NSNumber *code in _mnkDirections) if (![next containsObject:code]) [self mnkRelease:code];
    for (NSNumber *code in next) if (![_mnkDirections containsObject:code]) [self mnkHold:code];
    _mnkDirections=[next copy];
}
- (void)mnkMove:(CGPoint)p {
    CGPoint center=_leftStickBackground.position;
    CGFloat rx=MAX(1,_leftStickBackground.bounds.size.width/2),ry=MAX(1,_leftStickBackground.bounds.size.height/2);
    CGFloat x=(p.x-center.x)/rx, y=(p.y-center.y)/ry;
    CGFloat magnitude=hypot(x,y);
    CGFloat scale=MAX(1.0,magnitude);
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    _leftStick.position=CGPointMake(center.x+x/scale*rx,center.y+y/scale*ry);
    [CATransaction commit];

    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    CGFloat deadZone=[d objectForKey:@"MoonlightMNKMoveDeadZone"] ? [d doubleForKey:@"MoonlightMNKMoveDeadZone"]/100.0 : 0.30;
    deadZone=MAX(0.0,MIN(0.80,deadZone));
    // Neutral circle: release movement keys without affecting other fingers.
    if (magnitude<=deadZone) {
        [self mnkSetDirections:[NSSet set]];
        return;
    }
    BOOL azerty=[d boolForKey:@"MoonlightMNKAzerty"];
    NSNumber *horizontal=x<0 ? (azerty ? @81 : @65) : @68;
    NSNumber *vertical=y<0 ? (azerty ? @90 : @87) : @83;
    CGFloat ax=fabs(x), ay=fabs(y);
    NSMutableSet<NSNumber *> *keys=[NSMutableSet set];
    // Favor the dominant direction. Enter a diagonal only with a deliberate
    // tilt (~33 degrees); keep its second axis until ~27 degrees to avoid chatter.
    if (ax>=ay) {
        [keys addObject:horizontal];
        CGFloat ratio=[_mnkDirections containsObject:vertical] ? 0.50 : 0.65;
        if (ay>=ax*ratio) [keys addObject:vertical];
    } else {
        [keys addObject:vertical];
        CGFloat ratio=[_mnkDirections containsObject:horizontal] ? 0.50 : 0.65;
        if (ax>=ay*ratio) [keys addObject:horizontal];
    }
    [self mnkSetDirections:keys];
}
- (void)mnkAim:(CGPoint)p {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    double h=[d objectForKey:@"MoonlightMNKH"] ? [d doubleForKey:@"MoonlightMNKH"] : 2;
    double v=[d objectForKey:@"MoonlightMNKV"] ? [d doubleForKey:@"MoonlightMNKV"] : 2;
    h=MAX(0.1,MIN(10,h)); v=MAX(0.1,MIN(10,v));
    double x=(p.x-_mnkPrevious.x)*h+_mnkRemainder.x;
    double y=(p.y-_mnkPrevious.y)*v+_mnkRemainder.y;
    _mnkPrevious=p;
    short dx=(short)MAX(-32767,MIN(32767,trunc(x))),dy=(short)MAX(-32767,MIN(32767,trunc(y)));
    _mnkRemainder=CGPointMake(x-trunc(x),y-trunc(y));
    if (dx || dy) LiSendMouseMoveEvent(dx,dy);
}
- (void)mnkClaimAim:(UITouch *)touch origin:(CGPoint)origin {
    _mnkAimTouch=touch;
    _mnkPrevious=origin;
    _mnkRemainder=CGPointZero;
}
- (BOOL)mnkTouchDown:(NSSet *)touches {
    NSDictionary *buttons=[self hudButtons];
    NSArray *slots=[self mnkSlots];
    // Extra buttons are drawn above the base HUD, so test them first.
    NSMutableArray *hitOrder=[NSMutableArray array];
    for (NSString *slot in [slots reverseObjectEnumerator]) if ([slot hasPrefix:@"Extra "]) [hitOrder addObject:slot];
    for (NSString *slot in slots) if (![slot hasPrefix:@"Extra "]) [hitOrder addObject:slot];
    for (UITouch *touch in touches) {
        CGPoint p=[touch locationInView:_view];
        BOOL matched=NO;
        for (NSString *slot in hitOrder) {
            CALayer *layer=buttons[slot];
            if (!layer.superlayer || !CGRectContainsPoint(layer.frame,p)) continue;
            NSArray<NSNumber *> *codes=[self mnkCodesForSlot:slot];
            if (codes.count && ![_mnkButtons objectForKey:touch]) {
                [_mnkButtons setObject:codes forKey:touch];
                for (NSNumber *code in codes) [self mnkHold:code];
            }
            matched=YES; break;
        }
        if (matched) continue;
        if (_leftStickBackground.superlayer && CGRectContainsPoint(_leftStickBackground.frame,p)) {
            if (!_mnkMoveTouch) { _mnkMoveTouch=touch; [self mnkMove:p]; }
        } else if (p.x >= CGRectGetMidX(_view.bounds)) {
            [_mnkFreeAimTouches addObject:touch];
            // A dedicated aim finger takes precedence over a held button.
            if (!_mnkAimTouch || ![_mnkFreeAimTouches containsObject:_mnkAimTouch]) [self mnkClaimAim:touch origin:p];
        }
    }
    return YES;
}
- (BOOL)mnkTouchMoved:(NSSet *)touches {
    if (_mnkMoveTouch && [touches containsObject:_mnkMoveTouch]) [self mnkMove:[_mnkMoveTouch locationInView:_view]];
    // Keep an active dedicated aim finger, even when other buttons move.
    if (!_mnkAimTouch || ![_mnkFreeAimTouches containsObject:_mnkAimTouch]) {
        UITouch *candidate=nil;
        for (UITouch *touch in _mnkFreeAimTouches) {
            if ([touches containsObject:touch]) { candidate=touch; break; }
        }
        if (!candidate && !_mnkFreeAimTouches.count) {
            // A button which is already aiming keeps ownership while moving.
            // If it stops, another moving button may take over without releasing keys.
            CGFloat ownerDistance=0;
            if (_mnkAimTouch && [touches containsObject:_mnkAimTouch]) {
                CGPoint p=[_mnkAimTouch locationInView:_view], prev=[_mnkAimTouch previousLocationInView:_view];
                ownerDistance=hypot(p.x-prev.x,p.y-prev.y);
            }
            if (ownerDistance <= 0.5) {
                CGFloat best=0.5;
                for (UITouch *touch in touches) {
                    if (touch == _mnkAimTouch || touch == _mnkMoveTouch || ![_mnkButtons objectForKey:touch]) continue;
                    CGPoint p=[touch locationInView:_view], prev=[touch previousLocationInView:_view];
                    CGFloat distance=hypot(p.x-prev.x,p.y-prev.y);
                    if (distance>best) { best=distance; candidate=touch; }
                }
            }
        }
        if (candidate && candidate != _mnkAimTouch) [self mnkClaimAim:candidate origin:[candidate previousLocationInView:_view]];
    }
    if (_mnkAimTouch && [touches containsObject:_mnkAimTouch]) [self mnkAim:[_mnkAimTouch locationInView:_view]];
    return YES;
}
- (BOOL)mnkTouchUp:(NSSet *)touches {
    for (UITouch *touch in touches) {
        NSArray<NSNumber *> *codes=[_mnkButtons objectForKey:touch];
        if (codes.count) {
            // Release in reverse order so modifiers stay down until the other keys are up.
            for (NSNumber *code in [codes reverseObjectEnumerator]) [self mnkRelease:code];
            [_mnkButtons removeObjectForKey:touch];
        }
        [_mnkFreeAimTouches removeObject:touch];
        if (touch == _mnkMoveTouch) { _mnkMoveTouch=nil; [self mnkSetDirections:[NSSet set]]; _leftStick.position=_leftStickBackground.position; }
        if (touch == _mnkAimTouch) { _mnkAimTouch=nil; _mnkRemainder=CGPointZero; }
    }
    // Do not jump the camera when handing off to another finger.
    if (!_mnkAimTouch && _mnkFreeAimTouches.count) {
        UITouch *next=_mnkFreeAimTouches.firstObject;
        [self mnkClaimAim:next origin:[next locationInView:_view]];
    }
    return YES;
}
- (void)releaseTouchInputs {
    if (_mnkMode) {
        NSArray *held=[_mnkHeld.allKeys copy];
        for (NSNumber *code in held) {
            if (code.integerValue >= 16 && code.integerValue <= 18) continue;
            [_mnkHeld removeObjectForKey:code]; [self mnkSend:code down:NO];
        }
        for (NSNumber *code in [_mnkHeld.allKeys copy]) { [_mnkHeld removeObjectForKey:code]; [self mnkSend:code down:NO]; }
        [_mnkButtons removeAllObjects]; [_mnkFreeAimTouches removeAllObjects]; _mnkDirections=[NSSet set];
        _mnkMoveTouch=nil; _mnkAimTouch=nil; _mnkRemainder=CGPointZero;
        _leftStick.position=_leftStickBackground.position;
    } else if (_level == OnScreenControlsLevelFull) {
        [_padTouches removeAllObjects]; [_padFreeAimTouches removeAllObjects];
        [_padLatched removeAllObjects]; [_deadTouches removeAllObjects];
        _padStickClick=NO; _padAutoSprint=NO; _lsTouch=nil; _rsTouch=nil;
        [self resetPadMoveCenter];
        [self resetRelativeAim];
        [self refreshPadButtons];
        [_controllerSupport updateLeftStick:_controller x:0 y:0];
        [_controllerSupport updateRightStick:_controller x:0 y:0];
        [_controllerSupport updateFinished:_controller];
        l3Set=r3Set=NO; l3TouchStart=nil;
        _l3Button.borderWidth=_r3Button.borderWidth=0;
    } else {
        NSMutableSet *active=[NSMutableSet setWithArray:_deadTouches];
        for (id touch in @[_aTouch ?: NSNull.null,_bTouch ?: NSNull.null,_xTouch ?: NSNull.null,_yTouch ?: NSNull.null,_dpadTouch ?: NSNull.null,_lsTouch ?: NSNull.null,_rsTouch ?: NSNull.null,_startTouch ?: NSNull.null,_selectTouch ?: NSNull.null,_l1Touch ?: NSNull.null,_r1Touch ?: NSNull.null,_l2Touch ?: NSNull.null,_r2Touch ?: NSNull.null,_l3Touch ?: NSNull.null,_r3Touch ?: NSNull.null]) if (touch != NSNull.null) [active addObject:touch];
        [self handleTouchUpEvent:active];
        [self resetRelativeAim];
        if (_controller && (_controller.lastButtonFlags || _controller.lastLeftTrigger || _controller.lastRightTrigger || _controller.lastLeftStickX || _controller.lastLeftStickY || _controller.lastRightStickX || _controller.lastRightStickY)) {
            [_controllerSupport clearButtonFlag:_controller flags:_controller.lastButtonFlags];
            [_controllerSupport updateButtonFlags:_controller flags:0];
            [_controllerSupport updateLeftStick:_controller x:0 y:0];
            [_controllerSupport updateRightStick:_controller x:0 y:0];
            [_controllerSupport updateTriggers:_controller left:0 right:0];
            [_controllerSupport updateFinished:_controller];
        }
        l3Set=r3Set=NO; l3TouchStart=nil;
        _l3Button.borderWidth=_r3Button.borderWidth=0;
    }
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    _leftStick.position=_leftStickBackground.position;
    [CATransaction commit];
}

- (void)clearAimHistory {
    _aimHistoryNext=0; _aimHistoryCount=0; _aimFastDuration=0;
    _aimVelocity=CGPointZero; _aimVelocityValid=NO;
}
- (void)stopAimOutputClock {
    [_aimOutputClock invalidate]; _aimOutputClock=nil;
}
- (void)resetRelativeAim {
    [_aimIdleTimer invalidate]; _aimIdleTimer=nil;
    [self stopAimOutputClock];
    _aimFiltered=CGPointZero; _aimTarget=CGPointZero; _aimOutput=CGPointZero; _aimOutputTime=0;
    [self clearAimHistory];
    _aimTimestamp = 0;
    _lastDebugSample=0; _debugHz=0; _lastDebugAt=0;
    if (_inputDebug) _inputDebug.text=@"Input idle — right stick centered";
}

- (void)startRelativeAim:(UITouch *)touch {
    [self resetRelativeAim];
    [self loadFPSConfig];
    _aimPrevious = [touch locationInView:_view];
    _aimTimestamp = touch.timestamp;
}

- (void)processAimPoint:(CGPoint)p timestamp:(NSTimeInterval)timestamp {
    double elapsed=timestamp-_aimTimestamp;
    if (elapsed<=0 || !isfinite(elapsed)) return; // discard duplicate/coalesced stale samples
    // Keep the previous anchor for sub-millisecond samples: the next real
    // interval includes their displacement instead of creating a velocity spike.
    if (elapsed<0.001) return;
    double dt=fmin(elapsed,0.25);
    double dx=(p.x-_aimPrevious.x)/elapsed, dy=(p.y-_aimPrevious.y)/elapsed;
    _aimPrevious=p; _aimTimestamp=timestamp;
    if (!isfinite(dx) || !isfinite(dy)) return;
    // Estimate finger speed over roughly 18 ms of *real* displacement.
    // Time-weighted averaging avoids treating a burst of coalesced samples
    // as a sequence of unrelated speed spikes. The latest direction remains
    // authoritative, including a zero axis; no motion is predicted.
    double rawSpeed=hypot(dx,dy);
    BOOL reversed=(dx*_aimVelocity.x+dy*_aimVelocity.y)<0;
    if (rawSpeed<0.01 || elapsed>0.08 || reversed) [self clearAimHistory];
    if (rawSpeed>=0.01) {
        double interval=fmin(elapsed,0.018);
        _aimHistory[_aimHistoryNext]=(TouchAimSample){CGPointMake(dx*interval,dy*interval),interval};
        _aimHistoryNext=(_aimHistoryNext+1)%TOUCH_AIM_HISTORY;
        if (_aimHistoryCount<TOUCH_AIM_HISTORY) _aimHistoryCount++;
        double sumX=0,sumY=0,total=0;
        for (NSUInteger i=0;i<_aimHistoryCount && total<0.018;i++) {
            NSUInteger index=(_aimHistoryNext+TOUCH_AIM_HISTORY-1-i)%TOUCH_AIM_HISTORY;
            TouchAimSample sample=_aimHistory[index];
            double take=fmin(sample.duration,0.018-total);
            sumX+=sample.delta.x*(take/sample.duration);
            sumY+=sample.delta.y*(take/sample.duration);
            total+=take;
        }
        double estimated=total>0?hypot(sumX,sumY)/total:rawSpeed;
        // Follow braking without retaining the speed of an earlier flick.
        if (estimated>rawSpeed) estimated=rawSpeed+0.25*(estimated-rawSpeed);
        _aimVelocity=CGPointMake(dx*estimated/rawSpeed,dy*estimated/rawSpeed);
        _aimVelocityValid=YES;
        dx=_aimVelocity.x; dy=_aimVelocity.y;
    } else dx=dy=0;
    TouchFPSConfig c=_fps;
    BOOL ads=_padADS || _l2Touch!=nil, fire=_padFire || _r2Touch!=nil;
    BOOL modeChanged=ads!=_aimWasADS || fire!=_aimWasFire;
    if (modeChanged) {
        // A button press must not momentarily center an otherwise steady stick.
        _aimWasADS=ads; _aimWasFire=fire; _aimFastDuration=0;
    }
    double h=ads?c.adsH:c.h, v=ads?c.adsV:c.v, smooth=ads?c.adsSmooth:c.smooth, dose=ads?c.adsDose:c.dose;
    if (fire) { dose=fmin(dose,c.fireDose); smooth=fmax(smooth,c.fireSmooth); }
    double speed=hypot(dx,dy);
    if (speed<=c.noise || speed<0.01) { dx=dy=0; speed=0; }
    else if (c.noise>0) { double f=(speed-c.noise)/speed; dx*=f; dy*=f; speed-=c.noise; }
    // Reduce only the weaker axis on nearly straight swipes. Diagonal
    // motion remains available and an axis is never moved by itself.
    double ax=fabs(dx), ay=fabs(dy), major=fmax(ax,ay);
    if (major>0) {
        double minor=fmin(ax,ay);
        double lock=c.axisLock*(1-TouchRamp(minor/major/0.55));
        if (ax>ay) dy*=1-lock; else if (ay>ax) dx*=1-lock;
    }
    // Quick turns require a sustained fast movement, not a single jittery
    // sample. This leaves ordinary tracking and small corrections alone.
    if (speed>c.threshold && rawSpeed>c.threshold && !reversed && !modeChanged) {
        _aimFastDuration=fmin(0.018,_aimFastDuration+fmin(elapsed,0.010));
    } else _aimFastDuration=0;
    double mix=dose*TouchRamp((speed-c.threshold)/(1.5*c.threshold))*TouchRamp(_aimFastDuration/0.018);
    double gain=1;
    if (c.customCurve) {
        gain=fire?TouchCurveGain(speed,c.threshold,c.fireMicroGain,c.fireMidGain,c.fireFastGain):
             ads?TouchCurveGain(speed,c.threshold,c.adsMicroGain,c.adsMidGain,c.adsFastGain):
                 TouchCurveGain(speed,c.threshold,c.microGain,c.midGain,c.fastGain);
    }
    double x=dx*h*gain/(100*c.reference), y=dy*v*gain/(100*c.reference);
    double magnitude=hypot(x,y);
    if (magnitude>0) {
        double base=fmin(c.limit,pow(fmin(1,magnitude),c.curve));
        double shaped=base+(c.limit-base)*mix;
        x*=shaped/magnitude; y*=shaped/magnitude;
    }
    if (fire) {
        x*=c.fireGain; y*=c.fireGain*c.fireVertical;
        // Manual-only correction: a straight horizontal swipe cannot create
        // vertical drift, and a stationary finger never generates movement.
        if (speed>0 && fabs(dy)>0) y+=c.bias*TouchClamp(fabs(dy)/c.reference,0,1);
    }
    if (c.invertX) x=-x; if (c.invertY) y=-y;
    double adaptive=TouchRamp(speed/c.threshold);
    double retention=TouchClamp(smooth/100+c.adaptive*0.42*(1-adaptive)-c.adaptive*0.5*adaptive,0,0.95);
    double alpha=retention>0?1-pow(retention,dt*60):1;
    alpha+=(1-alpha)*mix;
    double previous=hypot(_aimFiltered.x,_aimFiltered.y), target=hypot(x,y);
    BOOL outputReversed=(x*_aimFiltered.x+y*_aimFiltered.y)<0;
    if (target<previous || outputReversed) alpha+=(1-alpha)*c.stopAssist;
    if (speed==0) { x=y=0; _aimFiltered=CGPointZero; }
    else {
        x=_aimFiltered.x+(x-_aimFiltered.x)*alpha;
        y=_aimFiltered.y+(y-_aimFiltered.y)*alpha;
    }
    magnitude=hypot(x,y);
    if (magnitude>c.limit) { x*=c.limit/magnitude; y*=c.limit/magnitude; magnitude=c.limit; }
    _aimFiltered=CGPointMake(x,y);
    if (magnitude>0 && magnitude<c.minimum) { x*=c.minimum/magnitude; y*=c.minimum/magnitude; }
    _aimTarget=CGPointMake(x,y);
    [self updateInputDebug:speed turn:mix x:x y:y timestamp:timestamp];
}

// Interpolate toward the most recent measured target, never beyond it.
// Touch events still publish immediately; display callbacks only finish
// the small transition between events, and send nothing once settled.
- (BOOL)publishAimOutputAt:(CFTimeInterval)now {
    CGPoint target=_aimTarget, old=_aimOutput;
    double dt=_aimOutputTime>0?TouchClamp(now-_aimOutputTime,0,0.05):1.0/120.0;
    _aimOutputTime=now;
    double mag=hypot(target.x,target.y);
    if (mag<1.0/32766.0) {
        _aimOutput=CGPointZero;
    } else {
        CGPoint from=old;
        if (from.x*target.x<0) from.x=0;
        if (from.y*target.y<0) from.y=0;
        // An approximately 6 ms transition, faster when braking. No extra
        // user setting and no added look movement from a stopped finger.
        double tau=mag<hypot(from.x,from.y)?0.003:0.006;
        double alpha=1-exp(-dt/tau);
        _aimOutput=CGPointMake(from.x+(target.x-from.x)*alpha,from.y+(target.y-from.y)*alpha);
        if (fabs(_aimOutput.x-target.x)<1.0/32766.0) _aimOutput.x=target.x;
        if (fabs(_aimOutput.y-target.y)<1.0/32766.0) _aimOutput.y=target.y;
    }
    short oldX=(short)lround(32766*old.x), oldY=(short)lround(-32766*old.y);
    short newX=(short)lround(32766*_aimOutput.x), newY=(short)lround(-32766*_aimOutput.y);
    if (oldX==newX && oldY==newY) return NO;
    [_controllerSupport updateRightStick:_controller x:newX y:newY];
    return YES;
}
- (void)aimOutputFrame:(CADisplayLink *)link {
    if (link!=_aimOutputClock) { [link invalidate]; return; }
    if (!_rsTouch || _mnkMode || _level!=OnScreenControlsLevelFull) {
        [self stopAimOutputClock]; return;
    }
    if ([self publishAimOutputAt:CACurrentMediaTime()]) [_controllerSupport updateFinished:_controller];
    if (CGPointEqualToPoint(_aimTarget,_aimOutput)) [self stopAimOutputClock];
}
- (void)updateRelativeAim:(UITouch *)touch {
#if !TARGET_OS_TV
    if (_fps.coalesced && _aimMoveEvent) {
        // UIKit supplies real historical samples, not predicted positions.
        // Process all in timestamp order, then send only the final state.
        for (UITouch *sample in [_aimMoveEvent coalescedTouchesForTouch:touch]) {
            [self processAimPoint:[sample locationInView:_view] timestamp:sample.timestamp];
        }
    }
#endif
    [self processAimPoint:[touch locationInView:_view] timestamp:touch.timestamp];
    if (_level==OnScreenControlsLevelFull && !_mnkMode) {
        [self publishAimOutputAt:CACurrentMediaTime()];
        if (!CGPointEqualToPoint(_aimTarget,_aimOutput) && !_aimOutputClock) {
            _aimOutputClock=[CADisplayLink displayLinkWithTarget:self selector:@selector(aimOutputFrame:)];
            [_aimOutputClock addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        } else if (CGPointEqualToPoint(_aimTarget,_aimOutput)) [self stopAimOutputClock];
    } else {
        // Preserve the legacy partial-controller path.
        [_controllerSupport updateRightStick:_controller x:(short)lround(32766*_aimTarget.x) y:(short)lround(-32766*_aimTarget.y)];
    }
    // Keep only one idle timer instead of queuing a block for every sample.
    double idle=_fps.idle;
    if (_aimIdleTimer.isValid) {
        _aimIdleTimer.fireDate=[NSDate dateWithTimeIntervalSinceNow:idle];
    } else {
        __weak OnScreenControls *weakSelf=self;
        _aimIdleTimer=[NSTimer timerWithTimeInterval:idle repeats:NO block:^(NSTimer *timer) {
            OnScreenControls *strongSelf=weakSelf;
            if (!strongSelf || strongSelf->_aimIdleTimer!=timer) return;
            strongSelf->_aimIdleTimer=nil;
            [strongSelf stopAimOutputClock];
            strongSelf->_aimFiltered=CGPointZero; strongSelf->_aimTarget=CGPointZero; strongSelf->_aimOutput=CGPointZero; strongSelf->_aimOutputTime=0;
            [strongSelf clearAimHistory];
            [strongSelf->_controllerSupport updateRightStick:strongSelf->_controller x:0 y:0];
            [strongSelf->_controllerSupport updateFinished:strongSelf->_controller];
            if (strongSelf->_inputDebug) strongSelf->_inputDebug.text=@"Input idle — right stick centered";
            strongSelf->_lastDebugSample=0; strongSelf->_debugHz=0; strongSelf->_lastDebugAt=0;
        }];
        [[NSRunLoop mainRunLoop] addTimer:_aimIdleTimer forMode:NSRunLoopCommonModes];
    }
}

- (BOOL)handleTouchMovedEvent:(NSSet *)touches withEvent:(UIEvent *)event {
    _aimMoveEvent=event;
    BOOL handled=[self handleTouchMovedEvent:touches];
    _aimMoveEvent=nil;
    return handled;
}

- (void)padClaimAim:(UITouch *)touch origin:(CGPoint)origin previousSample:(BOOL)previousSample {
    _rsTouch=touch; _rsAnchor=origin;
    [self resetRelativeAim];
    [self loadFPSConfig];
    _aimPrevious=origin;
    _aimTimestamp=touch ? touch.timestamp-(previousSample?1.0/60.0:0) : 0;
    [_controllerSupport updateRightStick:_controller x:0 y:0];
}
- (BOOL)padIsAimTriggerTouch:(UITouch *)touch {
    if (!touch) return NO;
    NSString *slot=[_padTouches objectForKey:touch];
    if (!slot) return NO;
    NSArray *keys=[self padBindingKeysForSlot:slot];
    // RT always wins over LT in a combined binding: firing fingers never aim.
    return [keys containsObject:@"LT"] && ![keys containsObject:@"RT"];
}
- (UITouch *)padPreferredAimTrigger {
    if ([self padIsAimTriggerTouch:_rsTouch]) return _rsTouch;
    UITouch *best=nil;
    for (UITouch *touch in _padTouches.keyEnumerator) {
        if ([self padIsAimTriggerTouch:touch] && (!best || touch.timestamp<best.timestamp)) best=touch;
    }
    return best;
}
- (BOOL)padFullTouchDown:(NSSet *)touches {
    // LT may own the camera immediately, but RT never does. Free camera
    // fingers retain priority; the trigger state is independent of ownership.
    if (!_padTouches.count && !_padFreeAimTouches.count && !_lsTouch) [self loadFPSConfig];
    for (UITouch *touch in touches) {
        if ([_padTouches objectForKey:touch] || touch==_lsTouch || [_padFreeAimTouches containsObject:touch]) continue;
        CGPoint p=[touch locationInView:_view];
        NSString *slot=[self padSlotAtPoint:p dpadOnly:NO];
        CGFloat edge=TouchSetting(@"TouchFPSEdgeGuard",0,0,24);
        if (!slot && edge>0 && (p.x<edge || p.x>CGRectGetWidth(_view.bounds)-edge || p.y<edge || p.y>CGRectGetHeight(_view.bounds)-edge)) { [_deadTouches addObject:touch]; continue; }
        if (slot) {
            [_padTouches setObject:slot forKey:touch];
#if !TARGET_OS_TV
            if (TouchSetting(@"TouchFPSHaptics",0,0,1)>0) {
                if (@available(iOS 10.0,*)) {
                    if (!_padFeedback) _padFeedback=[[UISelectionFeedbackGenerator alloc] init];
                    [_padFeedback selectionChanged]; [_padFeedback prepare];
                }
            }
#endif
            if ([self padSlotLatches:slot]) {
                if ([_padLatched containsObject:slot]) [_padLatched removeObject:slot];
                else [_padLatched addObject:slot];
            }
        } else if (!_lsTouch && _leftStickBackground.superlayer &&
                   (CGRectContainsPoint(_leftStickBackground.frame,p) || (TouchSetting(@"TouchFPSMoveFloating",0,0,1)>0 && p.x<CGRectGetMidX(_view.bounds) && p.y>CGRectGetMidY(_view.bounds)))) {
            _lsTouch=touch;
            if (TouchSetting(@"TouchFPSMoveFloating",0,0,1)>0) {
                _padMoveHome=_leftStickBackground.position; _padMoveFloating=YES;
                [CATransaction begin]; [CATransaction setDisableActions:YES];
                _leftStickBackground.position=p; _leftStick.position=p;
                [CATransaction commit];
            }
            if (l3TouchStart && -[l3TouchStart timeIntervalSinceNow]*1000 < TouchSetting(@"TouchPadSprintWindow",100,0,500)) _padStickClick=YES;
        } else if (_rightStick.superlayer && p.x>=CGRectGetMidX(_view.bounds)) {
            [_padFreeAimTouches addObject:touch];
        } else {
            // Reserve unused screen areas so the legacy mouse/keyboard touch
            // handler cannot interpret a third gamepad finger as a gesture.
            [_deadTouches addObject:touch];
        }
    }
    UITouch *next=_padFreeAimTouches.count?((_rsTouch && [_padFreeAimTouches containsObject:_rsTouch])?_rsTouch:_padFreeAimTouches.firstObject):[self padPreferredAimTrigger];
    if (next && next!=_rsTouch) {
        [self padClaimAim:next origin:[next locationInView:_view] previousSample:NO];
    }
    [self refreshPadButtons];
    [_controllerSupport updateFinished:_controller];
    return YES;
}
- (BOOL)padFullTouchUp:(NSSet *)touches {
    BOOL lostAim=NO;
    for (UITouch *touch in touches) {
        [_padTouches removeObjectForKey:touch];
        [_padFreeAimTouches removeObject:touch]; [_deadTouches removeObject:touch];
        if (touch==_lsTouch) {
            _lsTouch=nil; _padStickClick=NO; _padAutoSprint=NO; l3TouchStart=[NSDate date];
            [self resetPadMoveCenter];
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            _leftStick.position=_leftStickBackground.position; [CATransaction commit];
            [_controllerSupport updateLeftStick:_controller x:0 y:0];
        }
        if (touch==_rsTouch) { _rsTouch=nil; lostAim=YES; }
    }
    if (lostAim) {
        UITouch *next=_padFreeAimTouches.firstObject ?: [self padPreferredAimTrigger];
        [self padClaimAim:next origin:next?[next locationInView:_view]:CGPointZero previousSample:NO];
    }
    [self refreshPadButtons];
    [_controllerSupport updateFinished:_controller];
    return YES;
}

- (BOOL) handleTouchMovedEvent:touches {
    if (_mnkMode) return [self mnkTouchMoved:touches];
    BOOL updated = false;
    BOOL buttonTouch = false;
    if (_level==OnScreenControlsLevelFull) {
        // Prefer a free camera finger. If no free finger exists, an actual
        // button swipe may steer, without changing its held action.
        UITouch *candidate=nil;
        if (_padFreeAimTouches.count) {
            if ((!_rsTouch || ![_padFreeAimTouches containsObject:_rsTouch])) candidate=_padFreeAimTouches.firstObject;
        } else if ([self padPreferredAimTrigger]) {
            UITouch *lt=[self padPreferredAimTrigger];
            if (lt!=_rsTouch) candidate=lt;
        } else if (TouchSetting(@"TouchPadButtonAim",1,0,1)>0) {
            BOOL ownerMoving=_rsTouch && [touches containsObject:_rsTouch];
            if (ownerMoving) {
                CGPoint p=[_rsTouch locationInView:_view], prev=[_rsTouch previousLocationInView:_view];
                ownerMoving=hypot(p.x-prev.x,p.y-prev.y)>0.5;
            }
            if (!ownerMoving) {
                double best=TouchSetting(@"TouchFPSButtonDrag",5,0.5,30);
                for (UITouch *touch in touches) {
                    NSString *slot=[_padTouches objectForKey:touch];
                    if (!slot || [self padIsDpad:slot] || touch==_rsTouch) continue;
                    NSArray *keys=[self padBindingKeysForSlot:slot];
                    // LT has a dedicated ownership path above; RT is
                    // permanently excluded even if remapped to an extra slot.
                    if ([keys containsObject:@"LT"] || [keys containsObject:@"RT"]) continue;
                    if (TouchSetting(@"TouchFPSSlide",0,0,1)>0) continue;
                    CGPoint p=[touch locationInView:_view], prev=[touch previousLocationInView:_view];
                    double distance=hypot(p.x-prev.x,p.y-prev.y);
                    if (distance>best) { best=distance; candidate=touch; }
                }
            }
        }
        if (candidate) {
            BOOL moved=[touches containsObject:candidate];
            CGPoint origin=moved?[candidate previousLocationInView:_view]:[candidate locationInView:_view];
            [self padClaimAim:candidate origin:origin previousSample:moved];
            updated=YES;
        }
    }
    CGPoint lsCenter = _leftStickBackground.position;
    float rx = MAX(1, _leftStickBackground.bounds.size.width / 2);
    float ry = MAX(1, _leftStickBackground.bounds.size.height / 2);
    float lsMaxX = lsCenter.x + rx, lsMinX = lsCenter.x - rx;
    float lsMaxY = lsCenter.y + ry, lsMinY = lsCenter.y - ry;
    
    for (UITouch* touch in touches) {
        CGPoint touchLocation = [touch locationInView:_view];
        float xLoc = touchLocation.x;
        float yLoc = touchLocation.y;
        NSString *padSlot=[_padTouches objectForKey:touch];
        if (padSlot) {
            buttonTouch=YES;
            BOOL dpad=[self padIsDpad:padSlot];
            BOOL slide=TouchSetting(@"TouchFPSSlide",0,0,1)>0;
            // Do not steal LT/RT or the camera finger. The D-pad retains its
            // original sliding behavior; other slots slide only if enabled.
            NSArray *heldKeys=[self padBindingKeysForSlot:padSlot];
            if ((dpad || (slide && touch!=_rsTouch && ![self padSlotLatches:padSlot])) &&
                ![heldKeys containsObject:@"LT"] && ![heldKeys containsObject:@"RT"]) {
                NSString *next=[self padSlotAtPoint:touchLocation dpadOnly:dpad];
                NSArray *nextKeys=next?[self padBindingKeysForSlot:next]:@[];
                if (next && ![next isEqualToString:padSlot] && ![self padSlotLatches:next] &&
                    ![nextKeys containsObject:@"LT"] && ![nextKeys containsObject:@"RT"]) {
                    [_padTouches setObject:next forKey:touch]; [self refreshPadButtons]; updated=YES;
                }
            }
        }
        if (touch == _lsTouch) {
            if (xLoc > lsMaxX) xLoc = lsMaxX;
            if (xLoc < lsMinX) xLoc = lsMinX;
            if (yLoc > lsMaxY) yLoc = lsMaxY;
            if (yLoc < lsMinY) yLoc = lsMinY;
            
            float xStickVal = (xLoc - lsCenter.x) / rx;
            float yStickVal = (yLoc - lsCenter.y) / ry;
            float visual=hypotf(xStickVal,yStickVal);
            if (visual>1) { xStickVal/=visual; yStickVal/=visual; }
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            _leftStick.position = CGPointMake(lsCenter.x+xStickVal*rx,lsCenter.y+yStickVal*ry);
            [CATransaction commit];
            
            // Movement settings are independent of the visual HUD size.
            NSUserDefaults *movement = NSUserDefaults.standardUserDefaults;
            float saturation = [movement objectForKey:@"TouchMoveSaturation"] ? [movement floatForKey:@"TouchMoveSaturation"] / 100.0f : 0.55f;
            float deadZone = [movement objectForKey:@"TouchMoveDeadZone"] ? [movement floatForKey:@"TouchMoveDeadZone"] / 100.0f : 0.05f;
            saturation = fmaxf(0.30f, fminf(1.0f, saturation));
            deadZone = fmaxf(0.0f, fminf(saturation-0.01f, deadZone));
            float magnitude = hypotf(xStickVal, yStickVal);
            if (magnitude <= deadZone) {
                xStickVal = yStickVal = 0;
            } else {
                float output = powf(fminf(1.0f, (magnitude - deadZone) / (saturation - deadZone)), TouchSetting(@"TouchMoveCurve",100,25,300)/100);
                float minOutput=TouchSetting(@"TouchMoveMin",0,0,50)/100;
                output=minOutput+(1-minOutput)*output;
                xStickVal *= output / magnitude;
                yStickVal *= output / magnitude;
            }
            
            if (_level==OnScreenControlsLevelFull) {
                double assist=TouchSetting(@"TouchFPSMoveAxis",0,0,100)/100;
                double ax=fabs(xStickVal), ay=fabs(yStickVal), major=fmax(ax,ay);
                if (major>0) {
                    double lock=assist*(1-TouchRamp(fmin(ax,ay)/major/0.55));
                    if (ax>ay) yStickVal*=1-lock; else xStickVal*=1-lock;
                }
                BOOL sprintEnabled=TouchSetting(@"TouchFPSAutoSprint",0,0,1)>0;
                double threshold=TouchSetting(@"TouchFPSSprintAt",95,60,100)/100;
                double forward=TouchSetting(@"TouchMoveInvertY",0,0,1)>0?yStickVal:-yStickVal;
                BOOL sprint=sprintEnabled && forward>=(_padAutoSprint?threshold-0.1:threshold);
                if (sprint!=_padAutoSprint) { _padAutoSprint=sprint; [self refreshPadButtons]; }
            }
            if (TouchSetting(@"TouchMoveInvertX",0,0,1)>0) xStickVal=-xStickVal;
            if (TouchSetting(@"TouchMoveInvertY",0,0,1)>0) yStickVal=-yStickVal;
            [_controllerSupport updateLeftStick:_controller x:0x7FFE * xStickVal y:0x7FFE * -yStickVal];
            
            updated = true;
        } else if (touch == _rsTouch) {
            if (![NSUserDefaults.standardUserDefaults boolForKey:@"TouchAimFloating"]) {
                [self updateRelativeAim:touch];
                updated = true;
                continue;
            }
            float radius = fmaxf(STICK_OUTER_SIZE / 2, 1.0f);
            float xStickVal = (xLoc - _rsAnchor.x) / radius;
            float yStickVal = (yLoc - _rsAnchor.y) / radius;
            float magnitude = hypotf(xStickVal, yStickVal);
            if (magnitude > 1.0f) {
                xStickVal /= magnitude;
                yStickVal /= magnitude;
            }

            float dz=TouchSetting(@"TouchAimStickDeadZone",10,0,80)/100;
            magnitude=hypotf(xStickVal,yStickVal);
            if (magnitude<=dz) xStickVal=yStickVal=0;
            else { float output=powf((magnitude-dz)/(1-dz),TouchSetting(@"TouchAimCurve",100,25,300)/100); xStickVal*=output/magnitude; yStickVal*=output/magnitude; }
            BOOL ads=_padADS || _l2Touch!=nil;
            float h=TouchSetting(@"TouchAimH",60,0,250), v=TouchSetting(@"TouchAimV",40,0,250);
            float legacy=TouchSetting(@"TouchAimADS",30,0,100)/100;
            xStickVal*= (ads ? TouchSetting(@"TouchAimADSH",h*legacy,0,250) : h)/100;
            yStickVal*= (ads ? TouchSetting(@"TouchAimADSV",v*legacy,0,250) : v)/100;
            if (TouchSetting(@"TouchAimInvertX",0,0,1)>0) xStickVal=-xStickVal;
            if (TouchSetting(@"TouchAimInvertY",0,0,1)>0) yStickVal=-yStickVal;
            magnitude=hypotf(xStickVal,yStickVal);
            float limit=TouchSetting(@"TouchAimMax",100,1,100)/100;
            if (magnitude>limit) { xStickVal*=limit/magnitude; yStickVal*=limit/magnitude; }
            
            [_controllerSupport updateRightStick:_controller x:0x7FFE * xStickVal y:0x7FFE * -yStickVal];
            
            updated = true;
        } else if (touch == _dpadTouch) {
            [_controllerSupport clearButtonFlag:_controller
                                          flags:UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG];
            
            // Allow the user to slide their finger to another d-pad button
            if ([_upButton.presentationLayer hitTest:touchLocation]) {
                [_controllerSupport setButtonFlag:_controller flags:UP_FLAG];
                updated = true;
            } else if ([_downButton.presentationLayer hitTest:touchLocation]) {
                [_controllerSupport setButtonFlag:_controller flags:DOWN_FLAG];
                updated = true;
            } else if ([_leftButton.presentationLayer hitTest:touchLocation]) {
                [_controllerSupport setButtonFlag:_controller flags:LEFT_FLAG];
                updated = true;
            } else if ([_rightButton.presentationLayer hitTest:touchLocation]) {
                [_controllerSupport setButtonFlag:_controller flags:RIGHT_FLAG];
                updated = true;
            }
            
            buttonTouch = true;
        } else if (touch == _aTouch) {
            buttonTouch = true;
        } else if (touch == _bTouch) {
            buttonTouch = true;
        } else if (touch == _xTouch) {
            buttonTouch = true;
        } else if (touch == _yTouch) {
            buttonTouch = true;
        } else if (touch == _startTouch) {
            buttonTouch = true;
        } else if (touch == _selectTouch) {
            buttonTouch = true;
        } else if (touch == _l1Touch) {
            buttonTouch = true;
        } else if (touch == _r1Touch) {
            buttonTouch = true;
        } else if (touch == _l2Touch) {
            buttonTouch = true;
        } else if (touch == _r2Touch) {
            buttonTouch = true;
        } else if (touch == _l3Touch) {
            buttonTouch = true;
        } else if (touch == _r3Touch) {
            buttonTouch = true;
        }
        if ([_deadTouches containsObject:touch]) {
            updated = true;
        }
    }
    if (updated) {
        [_controllerSupport updateFinished:_controller];
    }
    return _level==OnScreenControlsLevelFull || updated || buttonTouch;
}

- (BOOL)handleTouchDownEvent:touches {
    if (_mnkMode) return [self mnkTouchDown:touches];
    if (_level==OnScreenControlsLevelFull) return [self padFullTouchDown:touches];
    BOOL updated = false;
    BOOL stickTouch = false;
    for (UITouch* touch in touches) {
        CGPoint touchLocation = [touch locationInView:_view];
        
        if (_aButton.superlayer != nil && [_aButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:A_FLAG];
            _aTouch = touch;
            updated = true;
        } else if (_bButton.superlayer != nil && [_bButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:B_FLAG];
            _bTouch = touch;
            updated = true;
        } else if (_xButton.superlayer != nil && [_xButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:X_FLAG];
            _xTouch = touch;
            updated = true;
        } else if (_yButton.superlayer != nil && [_yButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:Y_FLAG];
            _yTouch = touch;
            updated = true;
        } else if (_upButton.superlayer != nil && [_upButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:UP_FLAG];
            _dpadTouch = touch;
            updated = true;
        } else if (_downButton.superlayer != nil && [_downButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:DOWN_FLAG];
            _dpadTouch = touch;
            updated = true;
        } else if (_leftButton.superlayer != nil && [_leftButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:LEFT_FLAG];
            _dpadTouch = touch;
            updated = true;
        } else if (_rightButton.superlayer != nil && [_rightButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:RIGHT_FLAG];
            _dpadTouch = touch;
            updated = true;
        } else if (_startButton.superlayer != nil && [_startButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:PLAY_FLAG];
            _startTouch = touch;
            updated = true;
        } else if (_selectButton.superlayer != nil && [_selectButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:BACK_FLAG];
            _selectTouch = touch;
            updated = true;
        } else if (_l1Button.superlayer != nil && [_l1Button.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:LB_FLAG];
            _l1Touch = touch;
            updated = true;
        } else if (_r1Button.superlayer != nil && [_r1Button.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:RB_FLAG];
            _r1Touch = touch;
            updated = true;
        } else if (_l2Button.superlayer != nil && [_l2Button.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport updateLeftTrigger:_controller left:0xFF];
            _l2Touch = touch;
            updated = true;
        } else if (_r2Button.superlayer != nil && [_r2Button.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport updateRightTrigger:_controller right:0xFF];
            _r2Touch = touch;
            updated = true;
        } else if (_l3Button.superlayer != nil && [_l3Button.presentationLayer hitTest:touchLocation]) {
            if (l3Set) {
                [_controllerSupport clearButtonFlag:_controller flags:LS_CLK_FLAG];
                _l3Button.borderWidth = 0.0f;
            } else {
                [_controllerSupport setButtonFlag:_controller flags:LS_CLK_FLAG];
                _l3Button.borderWidth = 2.0f;
            }
            l3Set = !l3Set;
            _l3Touch = touch;
            updated = true;
        } else if (_r3Button.superlayer != nil && [_r3Button.presentationLayer hitTest:touchLocation]) {
            if (r3Set) {
                [_controllerSupport clearButtonFlag:_controller flags:RS_CLK_FLAG];
                _r3Button.borderWidth = 0.0f;
            } else {
                [_controllerSupport setButtonFlag:_controller flags:RS_CLK_FLAG];
                _r3Button.borderWidth = 2.0f;
            }
            r3Set = !r3Set;
            _r3Touch = touch;
            updated = true;
        } else if (_leftStickBackground.superlayer != nil && _lsTouch == nil && CGRectContainsPoint(_leftStickBackground.frame, touchLocation)) {
            if (l3TouchStart != nil) {
                // Find elapsed time and convert to milliseconds
                // Use (-) modifier to conversion since receiver is earlier than now
                double l3TouchTime = [l3TouchStart timeIntervalSinceNow] * -1000.0;
                if (l3TouchTime < TouchSetting(@"TouchPadSprintWindow",100,0,500)) {
                    if (_level == OnScreenControlsLevelFull) { _padStickClick=YES; [self refreshPadButtons]; }
                    else [_controllerSupport setButtonFlag:_controller flags:LS_CLK_FLAG];
                    updated = true;
                }
            }
            _lsTouch = touch;
            stickTouch = true;
        } else if (_rightStick.superlayer != nil && _rsTouch == nil &&
                   touchLocation.x >= CGRectGetMidX(_view.bounds)) {
            _rsAnchor = touchLocation;
            _rsTouch = touch;
                [self startRelativeAim:touch];
            [_controllerSupport updateRightStick:_controller x:0 y:0];
            updated = true;
            stickTouch = true;
        }
        if (!updated && !stickTouch && [self isInDeadZone:touch]) {
            [_deadTouches addObject:touch];
            updated = true;
        }
    }
    if (updated) {
        [_controllerSupport updateFinished:_controller];
    }
    return updated || stickTouch;
}

- (BOOL)handleTouchUpEvent:touches {
    if (_mnkMode) return [self mnkTouchUp:touches];
    if (_level==OnScreenControlsLevelFull) return [self padFullTouchUp:touches];
    BOOL updated = false;
    BOOL touched = false;
    for (UITouch* touch in touches) {
        if (touch == _rsTouch && (touch == _aTouch || touch == _bTouch || touch == _xTouch || touch == _yTouch || touch == _dpadTouch || touch == _startTouch || touch == _selectTouch || touch == _l1Touch || touch == _r1Touch || touch == _l2Touch || touch == _r2Touch || touch == _l3Touch || touch == _r3Touch)) {
            _rsTouch = nil;
            [self resetRelativeAim];
            [_controllerSupport updateRightStick:_controller x:0 y:0];
            updated = true;
        }
        if (touch == _aTouch) {
            [_controllerSupport clearButtonFlag:_controller flags:A_FLAG];
            _aTouch = nil;
            updated = true;
        } else if (touch == _bTouch) {
            [_controllerSupport clearButtonFlag:_controller flags:B_FLAG];
            _bTouch = nil;
            updated = true;
        } else if (touch == _xTouch) {
            [_controllerSupport clearButtonFlag:_controller flags:X_FLAG];
            _xTouch = nil;
            updated = true;
        } else if (touch == _yTouch) {
            [_controllerSupport clearButtonFlag:_controller flags:Y_FLAG];
            _yTouch = nil;
            updated = true;
        } else if (touch == _dpadTouch) {
            [_controllerSupport clearButtonFlag:_controller
                                          flags:UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG];
            _dpadTouch = nil;
            updated = true;
        } else if (touch == _startTouch) {
            [_controllerSupport clearButtonFlag:_controller flags:PLAY_FLAG];
            _startTouch = nil;
            updated = true;
        } else if (touch == _selectTouch) {
            [_controllerSupport clearButtonFlag:_controller flags:BACK_FLAG];
            _selectTouch = nil;
            updated = true;
        } else if (touch == _l1Touch) {
            [_controllerSupport clearButtonFlag:_controller flags:LB_FLAG];
            _l1Touch = nil;
            updated = true;
        } else if (touch == _r1Touch) {
            [_controllerSupport clearButtonFlag:_controller flags:RB_FLAG];
            _r1Touch = nil;
            updated = true;
        } else if (touch == _l2Touch) {
            [_controllerSupport updateLeftTrigger:_controller left:0];
            _l2Touch = nil;
            if (_rsTouch == touch) {
                [_controllerSupport updateRightStick:_controller x:0 y:0];
                _rsTouch = nil;
                [self resetRelativeAim];
            }
            updated = true;
        } else if (touch == _r2Touch) {
            [_controllerSupport updateRightTrigger:_controller right:0];
            _r2Touch = nil;
            updated = true;
        } else if (touch == _lsTouch) {
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            _leftStick.position = _leftStickBackground.position;
            [CATransaction commit];
            [_controllerSupport updateLeftStick:_controller x:0 y:0];
            if (_level == OnScreenControlsLevelFull) { _padStickClick=NO; [self refreshPadButtons]; }
            else [_controllerSupport clearButtonFlag:_controller flags:LS_CLK_FLAG];
            l3TouchStart = [NSDate date];
            _lsTouch = nil;
            updated = true;
        } else if (touch == _rsTouch) {
            _rightStick.frame = CGRectMake(RS_CENTER_X - STICK_INNER_SIZE / 2, RS_CENTER_Y - STICK_INNER_SIZE / 2, STICK_INNER_SIZE, STICK_INNER_SIZE);
            [_controllerSupport updateRightStick:_controller x:0 y:0];
            [_controllerSupport clearButtonFlag:_controller flags:RS_CLK_FLAG];
            _rsTouch = nil;
                [self resetRelativeAim];
            updated = true;
        }
        else if (touch == _l3Touch) {
            _l3Touch = nil;
            touched = true;
        }
        else if (touch == _r3Touch) {
            _r3Touch = nil;
            touched = true;
        }
        if ([_deadTouches containsObject:touch]) {
            [_deadTouches removeObject:touch];
            updated = true;
        }
    }
    if (updated) {
        [_controllerSupport updateFinished:_controller];
    }
    
    return updated || touched;
}

- (BOOL) isInDeadZone:(UITouch*) touch {
    if ([[NSUserDefaults standardUserDefaults] dictionaryForKey:[self hudLayoutKey]]) {
        CGPoint point=[touch locationInView:_view];
        for (CALayer *layer in [self hudButtons].allValues) if (layer.superlayer && CGRectContainsPoint(CGRectInset(layer.frame,-5,-5),point)) return YES;
        return NO;
    }
    // Dynamically evaluate deadzones based on the controls
    // on screen at the time
    if (_leftButton.superlayer != nil && [self isDpadDeadZone:touch]) {
        return true;
    }
    else if (_aButton.superlayer != nil && [self isAbxyDeadZone:touch]) {
        return true;
    }
    else if (_l2Button.superlayer != nil && [self isTriggerDeadZone:touch]) {
        return true;
    }
    else if (_l1Button.superlayer != nil && [self isBumperDeadZone:touch]) {
        return true;
    }
    else if (_startButton.superlayer != nil && [self isStartSelectDeadZone:touch]) {
        return true;
    }
    else if (_l3Button.superlayer != nil && [self isL3R3DeadZone:touch]) {
        return true;
    }
    else if (_leftStickBackground.superlayer != nil && [self isStickDeadZone:touch]) {
        return true;
    }
    
    return false;
}

- (BOOL) isDpadDeadZone:(UITouch*) touch {
    return [self isDeadZone:touch
                     startX:_view.frame.origin.x
                     startY:_upButton.frame.origin.y
                       endX:_rightButton.frame.origin.x + _rightButton.frame.size.width
                       endY:_view.frame.origin.y + _view.frame.size.height];
}

- (BOOL) isAbxyDeadZone:(UITouch*) touch {
    return [self isDeadZone:touch
                     startX:_xButton.frame.origin.x
                     startY:_yButton.frame.origin.y
                       endX:_view.frame.origin.x + _view.frame.size.width
                       endY:_view.frame.origin.y + _view.frame.size.height];
}

- (BOOL) isBumperDeadZone:(UITouch*) touch {
    return [self isDeadZone:touch
                     startX:_view.frame.origin.x
                     startY:_l2Button.frame.origin.y + _l2Button.frame.size.height
                       endX:_l1Button.frame.origin.x + _l1Button.frame.size.width
                       endY:_upButton.frame.origin.y]
    || [self isDeadZone:touch
                 startX:_r2Button.frame.origin.x
                 startY:_r2Button.frame.origin.y + _r2Button.frame.size.height
                   endX:_view.frame.origin.x + _view.frame.size.width
                   endY:_yButton.frame.origin.y];
}

- (BOOL) isTriggerDeadZone:(UITouch*) touch {
    return [self isDeadZone:touch
                     startX:_view.frame.origin.x
                     startY:_l2Button.frame.origin.y
                       endX:_l2Button.frame.origin.x + _l2Button.frame.size.width
                       endY:_view.frame.origin.y + _view.frame.size.height]
    || [self isDeadZone:touch
                 startX:_r2Button.frame.origin.x
                 startY:_r2Button.frame.origin.y
                   endX:_view.frame.origin.x + _view.frame.size.width
                   endY:_view.frame.origin.y + _view.frame.size.height];
}

- (BOOL) isL3R3DeadZone:(UITouch*) touch {
    return [self isDeadZone:touch
                     startX:_view.frame.origin.x
                     startY:_l3Button.frame.origin.y
                       endX:_view.frame.origin.x
                       endY:_view.frame.origin.y + _view.frame.size.height]
    || [self isDeadZone:touch
                 startX:_r3Button.frame.origin.x
                 startY:_r3Button.frame.origin.y
                   endX:_view.frame.origin.x + _view.frame.size.width
                   endY:_view.frame.origin.y + _view.frame.size.height];
}

- (BOOL) isStartSelectDeadZone:(UITouch*) touch {
    return [self isDeadZone:touch
                     startX:_startButton.frame.origin.x
                     startY:_startButton.frame.origin.y
                       endX:_view.frame.origin.x + _view.frame.size.width
                       endY:_view.frame.origin.y + _view.frame.size.height]
    || [self isDeadZone:touch
                 startX:_view.frame.origin.x
                 startY:_selectButton.frame.origin.y
                   endX:_selectButton.frame.origin.x + _selectButton.frame.size.width
                   endY:_view.frame.origin.y + _view.frame.size.height];
}

- (BOOL) isStickDeadZone:(UITouch*) touch {
    return [self isDeadZone:touch
                     startX:_leftStickBackground.frame.origin.x - 15
                     startY:_leftStickBackground.frame.origin.y - 15
                       endX:_leftStickBackground.frame.origin.x + _leftStickBackground.frame.size.width + 15
                       endY:_view.frame.origin.y + _view.frame.size.height]
    || [self isDeadZone:touch
                 startX:_rightStickBackground.frame.origin.x - 15
                 startY:_rightStickBackground.frame.origin.y - 15
                   endX:_rightStickBackground.frame.origin.x + _rightStickBackground.frame.size.width + 15
                   endY:_view.frame.origin.y + _view.frame.size.height];
}

- (BOOL) isDeadZone:(UITouch*) touch startX:(float)deadZoneStartX startY:(float)deadZoneStartY endX:(float)deadZoneEndX endY:(float)deadZoneEndY {
    deadZoneStartX -= DEAD_ZONE_PADDING;
    deadZoneStartY -= DEAD_ZONE_PADDING;
    deadZoneEndX += DEAD_ZONE_PADDING;
    deadZoneEndY += DEAD_ZONE_PADDING;
    
    CGPoint touchLocation = [touch locationInView:_view];
    return (touchLocation.x > deadZoneStartX && touchLocation.x < deadZoneEndX
            && touchLocation.y > deadZoneStartY && touchLocation.y < deadZoneEndY);
    
}

@end
