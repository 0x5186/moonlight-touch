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

#define UPDATE_BUTTON(x, y) (buttonFlags = \
(y) ? (buttonFlags | (x)) : (buttonFlags & ~(x)))

@interface OnScreenControls ()
- (void)updateControls;
- (void)hudCancel;
- (void)resetRelativeAim;
- (void)releaseTouchInputs;
- (BOOL)isMNKMode;
- (void)setMNKMode:(BOOL)enabled;
- (void)beginHUDEditing;
- (NSString *)hudLayoutKey;
- (NSString *)mnkBindingNameForSlot:(NSString *)slot;
- (void)clearMNKLabels;
- (void)drawMNKLabels;
- (NSArray<NSString *> *)mnkSlots;
- (NSArray<NSString *> *)normalizeKeys:(id)raw;
- (NSMutableArray<NSDictionary *> *)loadCustomButtonsRaw;
- (void)saveCustomButtonsRaw:(NSArray<NSDictionary *> *)arr;
- (BOOL)isCustomButtonID:(NSString *)bid;
- (void)rebuildCustomLayers;
- (void)updateCustomButtonFrame:(UIButton *)b;
- (void)hudSelectCustom:(UIButton *)b;
- (void)hudDragCustom:(UIPanGestureRecognizer *)g;
- (void)hudAddCustom:(UIButton *)sender;
- (void)hudDeleteCustom:(UILongPressGestureRecognizer *)g;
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
    NSUInteger _aimGeneration;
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
    UISlider *_hudSize;
    UISlider *_hudOpacity;
    NSMutableDictionary *_hudPreviews;
    BOOL _mnkMode;
    NSMapTable<UITouch *, NSNumber *> *_mnkButtons;
    NSMutableDictionary<NSNumber *, NSNumber *> *_mnkHeld;
    NSSet<NSNumber *> *_mnkDirections;
    UITouch *_mnkMoveTouch;
    UITouch *_mnkAimTouch;
    CGPoint _mnkPrevious;
    CGPoint _mnkRemainder;

    NSMutableDictionary<NSString *, CALayer *> *_customLayers;
    NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *_customHeld;
    NSInteger _customButtonCounter;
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
    _customLayers = [NSMutableDictionary dictionary];
    _customHeld = [NSMutableDictionary dictionary];
    _customButtonCounter = 0;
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
    if (_level != level && _mnkMode) {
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
    return @{@"A":_aButton,@"B":_bButton,@"X":_xButton,@"Y":_yButton,
      @"Up":_upButton,@"Down":_downButton,@"Left":_leftButton,@"Right":_rightButton,
      @"Start":_startButton,@"Select":_selectButton,@"LB":_l1Button,@"RB":_r1Button,
      @"LT":_l2Button,@"RT":_r2Button,@"L3":_l3Button,@"R3":_r3Button,@"LS":_leftStickBackground};
}

#pragma mark - Boutons virtuels personnalisés

static NSString *const kCustomButtonsKey = @"MoonlightTouchMNKCustomButtons1";

- (NSMutableArray<NSDictionary *> *)loadCustomButtonsRaw {
    NSArray *arr = [[NSUserDefaults standardUserDefaults] arrayForKey:kCustomButtonsKey];
    return arr ? [arr mutableCopy] : [NSMutableArray array];
}

- (void)saveCustomButtonsRaw:(NSArray<NSDictionary *> *)arr {
    [[NSUserDefaults standardUserDefaults] setObject:arr forKey:kCustomButtonsKey];
}

- (NSArray<NSDictionary *> *)customButtons {
    return [self loadCustomButtonsRaw];
}

- (BOOL)isCustomButtonID:(NSString *)bid {
    for (NSDictionary *e in [self loadCustomButtonsRaw]) {
        if ([e[@"id"] isEqual:bid]) return YES;
    }
    return NO;
}

- (NSArray<NSString *> *)normalizeKeys:(id)raw {
    if ([raw isKindOfClass:NSString.class]) {
        return [(NSString *)raw length] ? @[raw] : @[];
    }
    if ([raw isKindOfClass:NSArray.class]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id k in raw) {
            if ([k isKindOfClass:NSString.class] && [self mnkKeyCodes][k]) [out addObject:k];
        }
        return out;
    }
    return @[];
}

- (NSArray<NSString *> *)mnkKeysForCustomButton:(NSString *)bid {
    for (NSDictionary *e in [self loadCustomButtonsRaw]) {
        if ([e[@"id"] isEqual:bid]) return [self normalizeKeys:e[@"keys"]];
    }
    return @[];
}

- (BOOL)setMNKKeys:(NSArray<NSString *> *)keys forCustomButton:(NSString *)bid {
    NSMutableArray *valid = [NSMutableArray array];
    for (NSString *k in keys) if ([self mnkKeyCodes][k]) [valid addObject:k];
    NSMutableArray *arr = [self loadCustomButtonsRaw];
    BOOL found = NO;
    for (NSMutableDictionary *e in arr) {
        if ([e[@"id"] isEqual:bid]) {
            e[@"keys"] = valid;
            found = YES;
            break;
        }
    }
    if (!found) return NO;
    [self saveCustomButtonsRaw:arr];
    if (_visible) [self updateControls];
    return YES;
}

- (NSString *)addCustomButtonAtPosition:(CGPoint)pos size:(CGSize)size {
    NSMutableArray *arr = [self loadCustomButtonsRaw];
    _customButtonCounter++;
    NSString *bid = [NSString stringWithFormat:@"custom%ld_%@",
                     (long)_customButtonCounter,
                     [[NSUUID UUID].UUIDString substringToIndex:6]];
    NSDictionary *entry = @{@"id":bid,
                            @"x":@(pos.x), @"y":@(pos.y),
                            @"w":@(size.width), @"h":@(size.height),
                            @"keys":@[]};
    [arr addObject:entry];
    [self saveCustomButtonsRaw:arr];
    [self rebuildCustomLayers];
    if (_visible) [self updateControls];
    return bid;
}

- (BOOL)removeCustomButtonWithID:(NSString *)bid {
    NSMutableArray *arr = [self loadCustomButtonsRaw];
    NSIndexSet *toRemove = [arr indexesOfObjectsPassingTest:^BOOL(NSDictionary *e, NSUInteger i, BOOL *stop) {
        return [e[@"id"] isEqual:bid];
    }];
    if (!toRemove.count) return NO;
    [arr removeObjectsAtIndexes:toRemove];
    [self saveCustomButtonsRaw:arr];
    [_customLayers[bid] removeFromSuperlayer];
    [_customLayers removeObjectForKey:bid];
    [_customHeld removeObjectForKey:bid];
    [_hudPreviews removeObjectForKey:bid];
    return YES;
}

- (void)rebuildCustomLayers {
    for (CALayer *l in _customLayers.allValues) [l removeFromSuperlayer];
    [_customLayers removeAllObjects];
    if (_level != OnScreenControlsLevelFull) return;

    CGSize screen = _view.bounds.size;
    if (screen.width <= 0 || screen.height <= 0) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSDictionary *e in [self loadCustomButtonsRaw]) {
        CALayer *layer = [CALayer layer];
        layer.name = @"MoonlightCustomButton";
        layer.frame = CGRectMake([e[@"x"] doubleValue]*screen.width,
                                 [e[@"y"] doubleValue]*screen.height,
                                 [e[@"w"] doubleValue]*screen.width,
                                 [e[@"h"] doubleValue]*screen.height);
        layer.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35].CGColor;
        layer.borderColor = [UIColor colorWithRed:0.4 green:0.9 blue:1 alpha:0.9].CGColor;
        layer.borderWidth = 1.5;
        layer.cornerRadius = 12;
        [_view.layer addSublayer:layer];
        _customLayers[e[@"id"]] = layer;
    }
    [CATransaction commit];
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
- (void)beginHUDEditing {
    if (_hudEditor || _level != OnScreenControlsLevelFull) return;
    [self releaseTouchInputs];
    _hudDraft = [NSMutableDictionary dictionary]; _hudPreviews = [NSMutableDictionary dictionary];
    _hudEditor = [[UIView alloc] initWithFrame:_view.bounds];
    _hudEditor.backgroundColor = [UIColor colorWithWhite:0 alpha:0.65];
    [_view addSubview:_hudEditor];
    CGSize size = _hudEditor.bounds.size;
    NSDictionary *buttons = [self hudButtons];
    for (NSString *key in buttons) {
        CALayer *layer = buttons[key]; if (!layer.superlayer) continue;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = layer.frame; b.accessibilityIdentifier = key;
        [b setTitle:(_mnkMode && ![key isEqualToString:@"LS"] ? [self mnkBindingNameForSlot:key] : key) forState:UIControlStateNormal]; [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        b.backgroundColor = [UIColor colorWithWhite:0.3 alpha:0.8]; b.layer.borderWidth = 1; b.layer.borderColor = UIColor.whiteColor.CGColor;
        [b addTarget:self action:@selector(hudSelect:) forControlEvents:UIControlEventTouchUpInside];
        [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(hudDrag:)]];
        [_hudEditor addSubview:b]; _hudPreviews[key] = b;
        _hudDraft[key] = [@{@"x":@(b.center.x/size.width),@"y":@(b.center.y/size.height),@"w":@(b.bounds.size.width/size.width),@"h":@(b.bounds.size.height/size.height),@"opacity":@(layer.opacity)} mutableCopy];
    }

    for (NSDictionary *e in [self loadCustomButtonsRaw]) {
        NSString *bid = e[@"id"];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.accessibilityIdentifier = bid;
        b.frame = CGRectMake([e[@"x"] doubleValue]*size.width,
                             [e[@"y"] doubleValue]*size.height,
                             [e[@"w"] doubleValue]*size.width,
                             [e[@"h"] doubleValue]*size.height);
        NSArray *keys = [self mnkKeysForCustomButton:bid];
        [b setTitle:(keys.count ? [keys componentsJoinedByString:@"+"] : @"?") forState:UIControlStateNormal];
        [b setTitleColor:UIColor.cyanColor forState:UIControlStateNormal];
        b.backgroundColor = [UIColor colorWithWhite:0.25 alpha:0.85];
        b.layer.borderWidth = 2;
        b.layer.borderColor = UIColor.cyanColor.CGColor;
        [b addTarget:self action:@selector(hudSelectCustom:) forControlEvents:UIControlEventTouchUpInside];
        [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(hudDragCustom:)]];
        [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc]
            initWithTarget:self action:@selector(hudDeleteCustom:)]];
        [_hudEditor addSubview:b];
        _hudPreviews[bid] = b;
    }

    UIButton *addBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    addBtn.frame = CGRectMake(size.width - 70, size.height - 70, 60, 60);
    addBtn.backgroundColor = [UIColor colorWithRed:0 green:0.7 blue:0.4 alpha:0.9];
    [addBtn setTitle:@"+" forState:UIControlStateNormal];
    [addBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    addBtn.titleLabel.font = [UIFont boldSystemFontOfSize:34];
    addBtn.layer.cornerRadius = 30;
    [addBtn addTarget:self action:@selector(hudAddCustom:) forControlEvents:UIControlEventTouchUpInside];
    [_hudEditor addSubview:addBtn];

    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(size.width/2-180, 8, 360, 76)]; bar.backgroundColor = UIColor.darkGrayColor; [_hudEditor addSubview:bar];
    NSArray *titles = @[@"Save",@"Cancel",@"Reset"]; NSArray *actions = @[@"hudSave",@"hudCancel",@"hudReset"];
    for (NSInteger i=0;i<3;i++) { UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem]; b.frame=CGRectMake(i*120,0,120,32); [b setTitle:titles[i] forState:UIControlStateNormal]; [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal]; [b addTarget:self action:NSSelectorFromString(actions[i]) forControlEvents:UIControlEventTouchUpInside]; [bar addSubview:b]; }
    _hudSize=[[UISlider alloc] initWithFrame:CGRectMake(45,35,125,35)]; _hudSize.minimumValue=24; _hudSize.maximumValue=240; _hudSize.accessibilityLabel=@"Size";
    _hudOpacity=[[UISlider alloc] initWithFrame:CGRectMake(225,35,125,35)]; _hudOpacity.minimumValue=0.05; _hudOpacity.maximumValue=1; _hudOpacity.accessibilityLabel=@"Opacity";
    for (UISlider *slider in @[_hudSize,_hudOpacity]) { [bar addSubview:slider]; [slider addTarget:self action:@selector(hudAdjust:) forControlEvents:UIControlEventValueChanged]; slider.enabled=NO; }
    for (NSInteger i=0;i<2;i++) { UILabel *label=[[UILabel alloc] initWithFrame:CGRectMake(i*180+4,35,43,35)]; label.text=i?@"Alpha":@"Size"; label.font=[UIFont systemFontOfSize:11]; label.textColor=UIColor.whiteColor; [bar addSubview:label]; }
}
- (void)hudSelect:(UIButton *)b {
    _hudSelected=b.accessibilityIdentifier; _hudSize.enabled=YES; _hudOpacity.enabled=YES;
    _hudSize.value=b.bounds.size.width; _hudOpacity.value=[_hudDraft[_hudSelected][@"opacity"] floatValue];
    for (UIButton *preview in _hudPreviews.allValues) preview.layer.borderColor=(preview==b?UIColor.cyanColor:UIColor.whiteColor).CGColor;
}

- (void)hudSelectCustom:(UIButton *)b {
    _hudSelected = b.accessibilityIdentifier;
    _hudSize.enabled = YES;
    _hudOpacity.enabled = YES;
    _hudSize.value = b.bounds.size.width;
    CALayer *l = _customLayers[_hudSelected];
    _hudOpacity.value = l ? l.opacity : 1;
    for (UIButton *preview in _hudPreviews.allValues) {
        preview.layer.borderColor = (preview == b ? UIColor.cyanColor : UIColor.whiteColor).CGColor;
    }
}

- (void)hudRecord:(UIButton *)b {
    CGSize s=_hudEditor.bounds.size; NSMutableDictionary *e=_hudDraft[b.accessibilityIdentifier];
    e[@"x"]=@(b.center.x/s.width); e[@"y"]=@(b.center.y/s.height); e[@"w"]=@(b.bounds.size.width/s.width); e[@"h"]=@(b.bounds.size.height/s.height);
}

- (void)updateCustomButtonFrame:(UIButton *)b {
    NSString *bid = b.accessibilityIdentifier;
    NSMutableArray *arr = [self loadCustomButtonsRaw];
    CGSize s = _hudEditor.bounds.size;
    for (NSMutableDictionary *e in arr) {
        if (![e[@"id"] isEqual:bid]) continue;
        e[@"x"] = @((b.center.x - b.bounds.size.width/2)/s.width);
        e[@"y"] = @((b.center.y - b.bounds.size.height/2)/s.height);
        e[@"w"] = @(b.bounds.size.width/s.width);
        e[@"h"] = @(b.bounds.size.height/s.height);
        break;
    }
    [self saveCustomButtonsRaw:arr];
    [self rebuildCustomLayers];
}

- (void)hudDrag:(UIPanGestureRecognizer *)g {
    UIButton *b=(UIButton *)g.view; [self hudSelect:b]; CGPoint d=[g translationInView:_hudEditor]; CGSize s=_hudEditor.bounds.size;
    b.center=CGPointMake(MAX(b.bounds.size.width/2,MIN(s.width-b.bounds.size.width/2,b.center.x+d.x)),MAX(b.bounds.size.height/2,MIN(s.height-b.bounds.size.height/2,b.center.y+d.y)));
    [g setTranslation:CGPointZero inView:_hudEditor]; [self hudRecord:b];
}

- (void)hudDragCustom:(UIPanGestureRecognizer *)g {
    UIButton *b = (UIButton *)g.view;
    [self hudSelectCustom:b];
    CGPoint d = [g translationInView:_hudEditor];
    CGSize s = _hudEditor.bounds.size;
    b.center = CGPointMake(
        MAX(b.bounds.size.width/2, MIN(s.width-b.bounds.size.width/2, b.center.x+d.x)),
        MAX(b.bounds.size.height/2, MIN(s.height-b.bounds.size.height/2, b.center.y+d.y)));
    [g setTranslation:CGPointZero inView:_hudEditor];
    [self updateCustomButtonFrame:b];
}

- (void)hudAdjust:(UISlider *)slider {
    UIButton *b=_hudPreviews[_hudSelected]; if (!b) return;
    BOOL isCustom = [self isCustomButtonID:_hudSelected];
    if (slider==_hudSize) {
        CGFloat ratio=b.bounds.size.height/MAX(1,b.bounds.size.width);
        b.bounds=CGRectMake(0,0,slider.value,slider.value*ratio);
        if (isCustom) [self updateCustomButtonFrame:b];
        else [self hudRecord:b];
    } else if (isCustom) {
        CALayer *l = _customLayers[_hudSelected];
        l.opacity = slider.value;
    } else {
        _hudDraft[_hudSelected][@"opacity"]=@(slider.value);
        b.backgroundColor=[UIColor colorWithWhite:0.3 alpha:MAX(0.2,slider.value)];
    }
}

- (void)hudAddCustom:(UIButton *)sender {
    CGSize s = _hudEditor.bounds.size;
    CGPoint center = CGPointMake(s.width/2, s.height/2);
    CGSize bsize = CGSizeMake(70, 70);
    NSString *bid = [self addCustomButtonAtPosition:
                     CGPointMake((center.x - bsize.width/2)/s.width,
                                 (center.y - bsize.height/2)/s.height)
                                                size:CGSizeMake(bsize.width/s.width,
                                                                bsize.height/s.height)];

    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.accessibilityIdentifier = bid;
    b.frame = CGRectMake(center.x-bsize.width/2, center.y-bsize.height/2,
                         bsize.width, bsize.height);
    [b setTitle:@"?" forState:UIControlStateNormal];
    [b setTitleColor:UIColor.cyanColor forState:UIControlStateNormal];
    b.backgroundColor = [UIColor colorWithWhite:0.25 alpha:0.85];
    b.layer.borderWidth = 2;
    b.layer.borderColor = UIColor.cyanColor.CGColor;
    [b addTarget:self action:@selector(hudSelectCustom:) forControlEvents:UIControlEventTouchUpInside];
    [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(hudDragCustom:)]];
    [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc]
                             initWithTarget:self action:@selector(hudDeleteCustom:)]];
    [_hudEditor addSubview:b];
    _hudPreviews[bid] = b;
    [self hudSelectCustom:b];
}

- (void)hudDeleteCustom:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UIButton *b = (UIButton *)g.view;
    NSString *bid = b.accessibilityIdentifier;
    if (![self removeCustomButtonWithID:bid]) return;
    [b removeFromSuperview];
    if ([_hudSelected isEqual:bid]) {
        _hudSelected = nil;
        _hudSize.enabled = NO;
        _hudOpacity.enabled = NO;
    }
}

- (void)hudCancel { [_hudEditor removeFromSuperview]; _hudEditor=nil; _hudDraft=nil; _hudPreviews=nil; _hudSelected=nil; }
- (void)hudSave { [[NSUserDefaults standardUserDefaults] setObject:_hudDraft forKey:[self hudLayoutKey]]; [self hudCancel]; [self updateControls]; }
- (void)hudReset { [[NSUserDefaults standardUserDefaults] removeObjectForKey:[self hudLayoutKey]]; [self hudCancel]; [self updateControls]; [self beginHUDEditing]; }

- (void) updateControls {
    [self clearMNKLabels];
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
    [self applyHUDLayout];
    if (_mnkMode && _level == OnScreenControlsLevelFull) [self drawMNKLabels];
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


// MNK uses only Moonlight's standard remote input APIs. One binding per button.
- (NSArray<NSString *> *)mnkSlots {
    return @[@"A",@"B",@"X",@"Y",@"LT",@"RT",@"LB",@"RB",@"Up",@"Down",@"Left",@"Right",@"Start",@"Select"];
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
- (NSString *)mnkBindingNameForSlot:(NSString *)slot {
    NSDictionary *defaults = @{@"A":@"Space",@"B":@"Ctrl",@"X":@"R",@"Y":@"E",@"LT":@"Mouse Right",@"RT":@"Mouse Left",@"LB":@"Q",@"RB":@"F",@"Up":@"1",@"Down":@"2",@"Left":@"3",@"Right":@"4",@"Start":@"Esc",@"Select":@"Tab"};
    NSString *saved = [[NSUserDefaults.standardUserDefaults dictionaryForKey:@"MoonlightTouchMNKBindings1"] objectForKey:slot];
    return [saved isKindOfClass:NSString.class] && [self mnkKeyCodes][saved] ? saved : (defaults[slot] ?: @"");
}
- (BOOL)setMNKBinding:(NSString *)key forSlot:(NSString *)slot {
    if (![[self mnkSlots] containsObject:slot] || ![self mnkKeyCodes][key]) return NO;
    [self releaseTouchInputs];
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *map = [[d dictionaryForKey:@"MoonlightTouchMNKBindings1"] mutableCopy] ?: [NSMutableDictionary dictionary];
    map[slot] = key;
    [d setObject:map forKey:@"MoonlightTouchMNKBindings1"];
    if (_visible) [self updateControls];
    return YES;
}
- (void)resetMNKBindings {
    [self releaseTouchInputs];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"MoonlightTouchMNKBindings1"];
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
        NSString *key=[self mnkBindingNameForSlot:slot];
        if ([key isEqualToString:@"Mouse Left"]) key=@"M1";
        else if ([key isEqualToString:@"Mouse Right"]) key=@"M2";
        else if ([key isEqualToString:@"Mouse Middle"]) key=@"M3";
        else if ([key isEqualToString:@"Wheel Up"]) key=@"Wh+";
        else if ([key isEqualToString:@"Wheel Down"]) key=@"Wh-";
        CGFloat font=MAX(8,MIN(15,layer.bounds.size.width/MAX(2.0,key.length*0.65)));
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
- (void)mnkSetDirections:(NSSet<NSNumber *> *)next {
    for (NSNumber *code in _mnkDirections) if (![next containsObject:code]) [self mnkRelease:code];
    for (NSNumber *code in next) if (![_mnkDirections containsObject:code]) [self mnkHold:code];
    _mnkDirections=[next copy];
}
- (void)mnkMove:(CGPoint)p {
    CGPoint center=_leftStickBackground.position;
    CGFloat rx=MAX(1,_leftStickBackground.bounds.size.width/2),ry=MAX(1,_leftStickBackground.bounds.size.height/2);
    CGFloat x=MAX(-1,MIN(1,(p.x-center.x)/rx)),y=MAX(-1,MIN(1,(p.y-center.y)/ry));
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    _leftStick.position=CGPointMake(center.x+x*rx,center.y+y*ry);
    [CATransaction commit];
    BOOL azerty=[NSUserDefaults.standardUserDefaults boolForKey:@"MoonlightMNKAzerty"];
    NSMutableSet *keys=[NSMutableSet set];
    if (y < -0.22) [keys addObject:azerty ? @90 : @87];
    if (y > 0.22) [keys addObject:@83];
    if (x < -0.22) [keys addObject:azerty ? @81 : @65];
    if (x > 0.22) [keys addObject:@68];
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
- (BOOL)mnkTouchDown:(NSSet *)touches {
    NSDictionary *buttons=[self hudButtons];
    for (UITouch *touch in touches) {
        CGPoint p=[touch locationInView:_view];
        BOOL matched=NO;
        for (NSString *slot in [self mnkSlots]) {
            CALayer *layer=buttons[slot];
            if (!layer.superlayer || !CGRectContainsPoint(layer.frame,p)) continue;
            NSNumber *code=[self mnkKeyCodes][[self mnkBindingNameForSlot:slot]];
            if (code) { [_mnkButtons setObject:code forKey:touch]; [self mnkHold:code]; }
            matched=YES; break;
        }
        if (matched) continue;
        if (_leftStickBackground.superlayer && CGRectContainsPoint(_leftStickBackground.frame,p)) {
            if (!_mnkMoveTouch) { _mnkMoveTouch=touch; [self mnkMove:p]; }
        } else if (!_mnkAimTouch && p.x >= CGRectGetMidX(_view.bounds)) {
            _mnkAimTouch=touch; _mnkPrevious=p; _mnkRemainder=CGPointZero;
        }
    }
    return YES; // Never fall through to Moonlight's tap-to-click handler in MNK.
}
- (BOOL)mnkTouchMoved:(NSSet *)touches {
    for (UITouch *touch in touches) {
        CGPoint p=[touch locationInView:_view];
        if (touch == _mnkMoveTouch) { [self mnkMove:p]; continue; }
        // A held mouse-button touch may also aim if no separate aim finger is active.
        NSNumber *code=[_mnkButtons objectForKey:touch];
        if (!_mnkAimTouch && (code.integerValue == -1 || code.integerValue == -2)) {
            CGPoint previous=[touch previousLocationInView:_view];
            if (hypot(p.x-previous.x,p.y-previous.y)>0.5) {
                _mnkAimTouch=touch; _mnkPrevious=previous; _mnkRemainder=CGPointZero;
            }
        }
        if (touch == _mnkAimTouch) [self mnkAim:p];
    }
    return YES;
}
- (BOOL)mnkTouchUp:(NSSet *)touches {
    for (UITouch *touch in touches) {
        NSNumber *code=[_mnkButtons objectForKey:touch];
        if (code) { [self mnkRelease:code]; [_mnkButtons removeObjectForKey:touch]; }
        if (touch == _mnkMoveTouch) { _mnkMoveTouch=nil; [self mnkSetDirections:[NSSet set]]; _leftStick.position=_leftStickBackground.position; }
        if (touch == _mnkAimTouch) { _mnkAimTouch=nil; _mnkRemainder=CGPointZero; }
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
        [_mnkButtons removeAllObjects]; _mnkDirections=[NSSet set];
        _mnkMoveTouch=nil; _mnkAimTouch=nil; _mnkRemainder=CGPointZero;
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

- (void)resetRelativeAim {
    _aimGeneration++;
    _aimFiltered = CGPointZero;
    _aimTimestamp = 0;
}

- (void)startRelativeAim:(UITouch *)touch {
    [self resetRelativeAim];
    _aimPrevious = [touch locationInView:_view];
    _aimTimestamp = touch.timestamp;
}

- (void)updateRelativeAim:(UITouch *)touch {
    CGPoint p = [touch locationInView:_view];
    double dt = fmax(0.004, fmin(0.05, touch.timestamp - _aimTimestamp));
    double dx = (p.x - _aimPrevious.x) / dt;
    double dy = (p.y - _aimPrevious.y) / dt;
    _aimPrevious = p;
    _aimTimestamp = touch.timestamp;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    double h = [d objectForKey:@"TouchAimH"] ? [d doubleForKey:@"TouchAimH"] : 60;
    double v = [d objectForKey:@"TouchAimV"] ? [d doubleForKey:@"TouchAimV"] : 40;
    double ads = [d objectForKey:@"TouchAimADS"] ? [d doubleForKey:@"TouchAimADS"] : 30;
    double smooth = [d objectForKey:@"TouchAimSmooth"] ? [d doubleForKey:@"TouchAimSmooth"] : 15;
    double accel = [d objectForKey:@"TouchAimAccel"] ? [d doubleForKey:@"TouchAimAccel"] : 10;
    double boost = 1 + accel / 100 * fmin(2, hypot(dx, dy) / 600);
    if (_l2Touch) {
        h = [d objectForKey:@"TouchAimADSH"] ? [d doubleForKey:@"TouchAimADSH"] : h * ads / 100;
        v = [d objectForKey:@"TouchAimADSV"] ? [d doubleForKey:@"TouchAimADSV"] : v * ads / 100;
        smooth = [d objectForKey:@"TouchAimADSSmooth"] ? [d doubleForKey:@"TouchAimADSSmooth"] : smooth;
    }
    double scale = 1;
    double x = dx * h / 100 * scale * boost / 600;
    double y = dy * v / 100 * scale * boost / 600;
    double a = smooth / 100 * 0.8;
    x = x * (1-a) + _aimFiltered.x * a;
    y = y * (1-a) + _aimFiltered.y * a;
    double m = hypot(x,y);
    if (m > 1) { x /= m; y /= m; }
    _aimFiltered = CGPointMake(x,y);
    [_controllerSupport updateRightStick:_controller x:(short)(32766*x) y:(short)(-32766*y)];
    NSUInteger generation = ++_aimGeneration;
    __weak OnScreenControls *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.025 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        OnScreenControls *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_aimGeneration != generation) return;
        strongSelf->_aimFiltered = CGPointZero;
        [strongSelf->_controllerSupport updateRightStick:strongSelf->_controller x:0 y:0];
        [strongSelf->_controllerSupport updateFinished:strongSelf->_controller];
    });
}

- (BOOL) handleTouchMovedEvent:touches {
    if (_mnkMode) return [self mnkTouchMoved:touches];
    BOOL updated = false;
    BOOL buttonTouch = false;
    CGPoint lsCenter = _leftStickBackground.position;
    float rx = MAX(1, _leftStickBackground.bounds.size.width / 2);
    float ry = MAX(1, _leftStickBackground.bounds.size.height / 2);
    float lsMaxX = lsCenter.x + rx, lsMinX = lsCenter.x - rx;
    float lsMaxY = lsCenter.y + ry, lsMinY = lsCenter.y - ry;

    for (UITouch* touch in touches) {
        CGPoint touchLocation = [touch locationInView:_view];
        float xLoc = touchLocation.x;
        float yLoc = touchLocation.y;
        if (_level == OnScreenControlsLevelFull && _rsTouch == nil &&
            (touch == _aTouch || touch == _bTouch || touch == _xTouch || touch == _yTouch ||
             touch == _startTouch || touch == _selectTouch ||
             touch == _l1Touch || touch == _r1Touch || touch == _l2Touch ||
             touch == _l3Touch || touch == _r3Touch)) {
            CGPoint previous = [touch previousLocationInView:_view];
            if (hypot(touchLocation.x - previous.x, touchLocation.y - previous.y) > 0.5) {
                _rsTouch = touch;
                _rsAnchor = previous;
                [self startRelativeAim:touch];
                _aimPrevious = previous;
                _aimTimestamp = touch.timestamp - 0.016;
            }
        }
        if (touch == _lsTouch) {
            if (xLoc > lsMaxX) xLoc = lsMaxX;
            if (xLoc < lsMinX) xLoc = lsMinX;
            if (yLoc > lsMaxY) yLoc = lsMaxY;
            if (yLoc < lsMinY) yLoc = lsMinY;

            [CATransaction begin]; [CATransaction setDisableActions:YES];
            _leftStick.position = CGPointMake(xLoc,yLoc);
            [CATransaction commit];

            float xStickVal = (xLoc - lsCenter.x) / rx;
            float yStickVal = (yLoc - lsCenter.y) / ry;

            // Movement settings are independent of the visual HUD size.
            NSUserDefaults *movement = NSUserDefaults.standardUserDefaults;
            float saturation = [movement objectForKey:@"TouchMoveSaturation"] ? [movement floatForKey:@"TouchMoveSaturation"] / 100.0f : 0.55f;
            float deadZone = [movement objectForKey:@"TouchMoveDeadZone"] ? [movement floatForKey:@"TouchMoveDeadZone"] / 100.0f : 0.05f;
            saturation = fmaxf(0.30f, fminf(1.0f, saturation));
            deadZone = fmaxf(0.0f, fminf(0.20f, deadZone));
            float magnitude = hypotf(xStickVal, yStickVal);
            if (magnitude <= deadZone) {
                xStickVal = yStickVal = 0;
            } else {
                float output = fminf(1.0f, (magnitude - deadZone) / (saturation - deadZone));
                xStickVal *= output / magnitude;
                yStickVal *= output / magnitude;
            }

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

            if (fabsf(xStickVal) < STICK_DEAD_ZONE) xStickVal = 0;
            if (fabsf(yStickVal) < STICK_DEAD_ZONE) yStickVal = 0;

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
    return updated || buttonTouch;
}

- (BOOL)handleTouchDownEvent:touches {
    if (_mnkMode) return [self mnkTouchDown:touches];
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
                if (l3TouchTime < STICK_CLICK_RATE) {
                    [_controllerSupport setButtonFlag:_controller flags:LS_CLK_FLAG];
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
            [_controllerSupport clearButtonFlag:_controller flags:LS_CLK_FLAG];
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
