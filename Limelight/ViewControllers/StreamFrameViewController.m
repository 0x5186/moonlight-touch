//
//  StreamFrameViewController.m
//  Moonlight
//
//  Created by Diego Waxemberg on 1/18/14.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "StreamFrameViewController.h"
#import "MainFrameViewController.h"
#import "VideoDecoderRenderer.h"
#import "StreamManager.h"
#import "ControllerSupport.h"
#import "DataManager.h"

#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <Limelight.h>
#include <math.h>

#if TARGET_OS_TV
#import <AVFoundation/AVDisplayCriteria.h>
#import <AVKit/AVDisplayManager.h>
#import <AVKit/UIWindow.h>
#endif

@interface AVDisplayCriteria()
@property(readonly) int videoDynamicRange;
@property(readonly, nonatomic) float refreshRate;
- (id)initWithRefreshRate:(float)arg1 videoDynamicRange:(int)arg2;
@end

@interface StreamView (TouchDualMode)
- (BOOL)isMNKMode;
- (void)setMNKMode:(BOOL)enabled;
- (void)releaseTouchInputs;
- (void)refreshTouchConfiguration;
- (void)beginHUDEditing;
- (NSArray<NSString *> *)mnkSlots;
- (NSArray<NSString *> *)mnkAvailableKeys;
- (NSString *)mnkBindingNameForSlot:(NSString *)slot;
- (NSArray<NSString *> *)mnkBindingKeysForSlot:(NSString *)slot;
- (BOOL)setMNKBindings:(NSArray<NSString *> *)keys forSlot:(NSString *)slot;
- (BOOL)addMNKButtonForKeys:(NSArray<NSString *> *)keys;
- (BOOL)setMNKBinding:(NSString *)key forSlot:(NSString *)slot;
- (void)resetMNKBindings;
- (BOOL)addMNKButtonForKey:(NSString *)key;
- (BOOL)removeMNKButton:(NSString *)slot;
- (NSArray<NSString *> *)hudBindingSlots;
- (NSArray<NSString *> *)hudAvailableKeys;
- (NSString *)hudBindingNameForSlot:(NSString *)slot;
- (NSArray<NSString *> *)hudBindingKeysForSlot:(NSString *)slot;
- (BOOL)setHUDBindings:(NSArray<NSString *> *)keys forSlot:(NSString *)slot;
- (BOOL)addHUDButtonForKeys:(NSArray<NSString *> *)keys;
- (BOOL)removeHUDButton:(NSString *)slot;
- (void)resetHUDBindings;
@end

#if !TARGET_OS_TV
@interface TouchMNKBindingsController : UITableViewController
@property (nonatomic, weak) StreamView *streamView;
@property (nonatomic, copy) NSString *slot;
@property (nonatomic) BOOL choosingKey;
@property (nonatomic, strong) NSMutableOrderedSet<NSString *> *selectedKeys;
@end

@implementation TouchMNKBindingsController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=self.choosingKey ? (self.slot ? [NSString stringWithFormat:@"Bind %@",self.slot] : @"Add HUD button") : ([self.streamView isMNKMode] ? @"Key Bindings" : @"Controller Bindings");
    if (self.choosingKey) {
        NSArray *existing=self.slot ? [self.streamView hudBindingKeysForSlot:self.slot] : @[];
        self.selectedKeys=[NSMutableOrderedSet orderedSetWithArray:existing ?: @[]];
        self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(saveKeys)];
        [self refreshKeySelection];
    } else {
        self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeEditor)];
        self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addButton)];
    }
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}
- (void)closeEditor { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)refreshKeySelection {
    self.navigationItem.rightBarButtonItem.enabled=self.selectedKeys.count>0;
    self.navigationItem.prompt=[NSString stringWithFormat:@"%lu selected — tap Save to apply",(unsigned long)self.selectedKeys.count];
}
- (void)saveKeys {
    if (!self.selectedKeys.count) return;
    NSArray *keys=[self.selectedKeys.array copy];
    BOOL ok=self.slot ? [self.streamView setHUDBindings:keys forSlot:self.slot] : [self.streamView addHUDButtonForKeys:keys];
    if (ok) [self.navigationController popViewControllerAnimated:YES];
    else [self showError:@"Could not save these bindings. Check that Full controls are active and that fewer than 8 extra buttons exist."];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.choosingKey ? 1 : 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.choosingKey) return [self.streamView hudAvailableKeys].count;
    return section==0 ? [self.streamView hudBindingSlots].count : 2;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (self.choosingKey) return [self.streamView isMNKMode] ? @"Select one or more keys, mouse buttons or wheel steps, then tap Save. Selected keys are held together until release; wheel steps fire once per press." : @"Select one or more controller buttons or triggers. All are held together until release. LT can optionally latch in Controller Settings.";
    return section==1 ? @"Add up to 8 extra buttons. Swipe an extra button left to delete it. Use Edit HUD to move and resize buttons. Reset restores the default bindings and removes extras." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"MNKBinding"];
    if (!cell) cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"MNKBinding"];
    cell.accessoryType=UITableViewCellAccessoryNone;
    cell.detailTextLabel.text=nil;
    cell.detailTextLabel.numberOfLines=2;
    cell.detailTextLabel.lineBreakMode=NSLineBreakByTruncatingTail;
    if (@available(iOS 13.0, *)) cell.textLabel.textColor=UIColor.labelColor;
    else cell.textLabel.textColor=UIColor.blackColor;
    if (self.choosingKey) {
        NSString *key=[self.streamView hudAvailableKeys][indexPath.row];
        cell.textLabel.text=key;
        if ([self.selectedKeys containsObject:key]) cell.accessoryType=UITableViewCellAccessoryCheckmark;
    } else if (indexPath.section==0) {
        NSString *slot=[self.streamView hudBindingSlots][indexPath.row];
        cell.textLabel.text=slot;
        cell.detailTextLabel.text=[self.streamView hudBindingNameForSlot:slot];
        cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    } else {
        cell.textLabel.text=indexPath.row==0 ? @"+ Add HUD button" : @"Reset bindings";
        cell.textLabel.textColor=indexPath.row==0 ? self.view.tintColor : UIColor.systemRedColor;
    }
    return cell;
}
- (void)showError:(NSString *)message {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Key Bindings" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.choosingKey) {
        NSArray *keys=[self.streamView hudAvailableKeys];
        if (indexPath.row>=keys.count) return;
        NSString *key=keys[indexPath.row];
        if ([self.selectedKeys containsObject:key]) [self.selectedKeys removeObject:key];
        else [self.selectedKeys addObject:key];
        [self refreshKeySelection];
        [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        return;
    }
    if (indexPath.section==1 && indexPath.row==1) {
        UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Reset bindings?" message:@"Restore the 14 default bindings and remove all extra buttons." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){ [self.streamView resetHUDBindings]; [self.tableView reloadData]; }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    if (indexPath.section==1) { [self addButton]; return; }
    NSArray *slots=[self.streamView hudBindingSlots];
    if (indexPath.row>=slots.count) return;
    [self openKeyPickerForSlot:slots[indexPath.row]];
}
- (void)addButton {
    if ([self.streamView hudBindingSlots].count>=22) { [self showError:@"Maximum of 8 extra buttons. Delete one to add another."]; return; }
    [self openKeyPickerForSlot:nil];
}
- (void)openKeyPickerForSlot:(NSString *)slot {
    TouchMNKBindingsController *picker=[[TouchMNKBindingsController alloc] initWithStyle:UITableViewStyleGrouped];
    picker.streamView=self.streamView; picker.choosingKey=YES; picker.slot=slot;
    [self.navigationController pushViewController:picker animated:YES];
}
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.choosingKey || indexPath.section!=0) return NO;
    NSArray *slots=[self.streamView hudBindingSlots];
    return indexPath.row<slots.count && [slots[indexPath.row] hasPrefix:@"Extra "];
}
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style!=UITableViewCellEditingStyleDelete || ![self tableView:tableView canEditRowAtIndexPath:indexPath]) return;
    NSString *slot=[self.streamView hudBindingSlots][indexPath.row];
    if ([self.streamView removeHUDButton:slot]) [tableView reloadData];
}
@end

@interface TouchControllerTuningController : UITableViewController
@property (nonatomic) BOOL movementOnly;
@property (nonatomic) BOOL advanced;
@property (nonatomic, weak) StreamView *streamView;
@property (nonatomic, strong) NSArray<NSDictionary *> *groups;
@end
@implementation TouchControllerTuningController
// Each setting is key, title, default, min, max, suffix. Switches use 0/1 with suffix "switch".
- (NSArray *)aimGroups {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    double h=[d objectForKey:@"TouchAimH"]?[d doubleForKey:@"TouchAimH"]:60;
    double v=[d objectForKey:@"TouchAimV"]?[d doubleForKey:@"TouchAimV"]:40;
    double ads=[d objectForKey:@"TouchAimADS"]?[d doubleForKey:@"TouchAimADS"]:30;
    NSNumber *smooth=[d objectForKey:@"TouchAimSmooth"] ?: @15;
    return @[
      @{@"title":@"Aim mode and sensitivity", @"footer":@"Relative swipe uses finger speed; floating stick uses distance from the touch anchor. Settings with % are normalized stick values, not degrees.",
        @"rows":@[@[@"TouchAimFloating",@"Floating stick (off = relative swipe)",@0,@0,@1,@"switch"],@[@"TouchAimH",@"Horizontal sensitivity",@60,@0,@250,@"%"],@[@"TouchAimV",@"Vertical sensitivity",@40,@0,@250,@"%"],@[@"TouchAimInvertX",@"Invert horizontal",@0,@0,@1,@"switch"],@[@"TouchAimInvertY",@"Invert vertical",@0,@0,@1,@"switch"],@[@"TouchAimCurve",@"Response curve",@100,@25,@300,@"%"],@[@"TouchAimMax",@"Maximum stick output",@100,@1,@100,@"%"],@[@"TouchAimStickDeadZone",@"Floating stick dead zone",@10,@0,@80,@"%"]]},
      @{@"title":@"Relative swipe precision", @"footer":@"Higher smoothing reduces jitter but adds delay. Curve above 100% favors fine control. Minimum output can compensate for a game's own stick dead zone.",
        @"rows":@[@[@"TouchAimSmooth",@"Smoothing",@15,@0,@95,@"%"],@[@"TouchAimNoise",@"Ignore very slow motion",@0,@0,@100,@" pt/s"],@[@"TouchAimReference",@"Reference swipe speed",@600,@100,@2000,@" pt/s"],@[@"TouchAimMin",@"Minimum nonzero output",@0,@0,@40,@"%"],@[@"TouchAimIdleMs",@"Return-to-center delay",@35,@16,@100,@" ms"]]},
      @{@"title":@"FPS stability / adaptive filtering", @"footer":@"Adaptive smoothing protects micro-movements and reduces lag on fast turns. Stop assist clears stale motion faster. Axis stabilization only affects nearly straight swipes.", @"rows":@[@[@"TouchFPSAdaptive",@"Adaptive smoothing",@65,@0,@100,@"%"],@[@"TouchFPSAxisLock",@"Straight swipe stabilization",@30,@0,@100,@"%"],@[@"TouchFPSStopAssist",@"Stop / reversal response",@70,@0,@100,@"%"],@[@"TouchFPSCoalesced",@"Process intermediate touch samples",@1,@0,@1,@"switch"],@[@"TouchFPSDebug",@"Live input diagnostics",@0,@0,@1,@"switch"]]},
            @{@"title":@"Custom response curve", @"footer":@"Optional gain curve with separate normal, ADS and RT values. 100% leaves that speed range unchanged. Use the FPS Stable preset first.", @"rows":@[@[@"TouchFPSCustomCurve",@"Enable custom gain curve",@0,@0,@1,@"switch"],@[@"TouchFPSMicro",@"Normal micro gain",@80,@0,@200,@"%"],@[@"TouchFPSMid",@"Normal medium gain",@100,@0,@200,@"%"],@[@"TouchFPSFast",@"Normal fast gain",@100,@0,@200,@"%"],@[@"TouchFPSADSMicro",@"ADS micro gain",@80,@0,@200,@"%"],@[@"TouchFPSADSMid",@"ADS medium gain",@100,@0,@200,@"%"],@[@"TouchFPSADSFast",@"ADS fast gain",@100,@0,@200,@"%"],@[@"TouchFPSFireMicro",@"RT micro gain",@75,@0,@200,@"%"],@[@"TouchFPSFireMid",@"RT medium gain",@90,@0,@200,@"%"],@[@"TouchFPSFireFast",@"RT fast gain",@100,@0,@200,@"%"]]},
            @{@"title":@"HUD comfort", @"footer":@"Hitboxes extend the touch area without changing the icon. Edit HUD also lets you set individual hitbox padding and priority. Trigger buttons stay held during other swipes.", @"rows":@[@[@"TouchFPSHitbox",@"Extra touch padding",@4,@0,@24,@" pt"],@[@"TouchFPSHaptics",@"Haptic button feedback",@0,@0,@1,@"switch"],@[@"TouchFPSSlide",@"Slide between non-trigger buttons",@0,@0,@1,@"switch"],@[@"TouchFPSButtonDrag",@"Button aiming threshold",@5,@0.5,@30,@" pt"],@[@"TouchFPSEdgeGuard",@"Ignore empty edge touches",@0,@0,@24,@" pt"]]},
      @{@"title":@"Quick turn acceleration", @"footer":@"Keep your normal sensitivity low for precision. A fast swipe blends toward the maximum stick output. Dose controls how much extra speed you get; threshold controls how fast your finger must move. Start at 70% and 350 pt/s. Applies to relative swipe only.",
        @"rows":@[@[@"TouchAimTurnDose",@"Quick turn dose",@70,@0,@100,@"%"],@[@"TouchAimTurnThreshold",@"Fast swipe threshold",@350,@50,@1500,@" pt/s"]]},
      @{@"title":@"ADS (LT)", @"footer":@"Independent aim settings when the virtual left trigger is active, including remapped buttons.",
        @"rows":@[@[@"TouchAimADSH",@"ADS horizontal",@(h*ads/100),@0,@250,@"%"],@[@"TouchAimADSV",@"ADS vertical",@(v*ads/100),@0,@250,@"%"],@[@"TouchAimADSSmooth",@"ADS smoothing",smooth,@0,@95,@"%"],@[@"TouchAimADSTurnDose",@"ADS quick turn dose",@0,@0,@100,@"%"]]},
      @{@"title":@"Recoil and firing sensitivity (RT)", @"footer":@"These settings change manual camera swipes only while RT is held, even when RT is mapped to a custom button. Other fingers can still move, aim and press buttons. 100% firing sensitivity and 0% recoil bias leave normal aiming unchanged. No automatic movement when idle. Actual weapon recoil is controlled by the game on the PC.",
        @"rows":@[@[@"TouchAimFireGain",@"Firing sensitivity multiplier",@100,@0,@250,@"%"],@[@"TouchAimRecoilBias",@"Recoil: vertical swipe bias",@0,@-50,@50,@"%"],@[@"TouchFPSFireVertical",@"RT vertical sensitivity multiplier",@100,@0,@200,@"%"],@[@"TouchFPSFireTurn",@"RT maximum quick turn dose",@20,@0,@100,@"%"],@[@"TouchFPSFireSmooth",@"RT minimum smoothing",@30,@0,@95,@"%"]]},
      @{@"title":@"Touch buttons", @"footer":@"LT: hold to aim down sights and drag to control the camera. RT: fire only, dragging never moves the camera. A separate camera finger has priority; releasing it returns control to held LT. Bindings containing both LT and RT are fire-only for camera ownership. Other buttons remain usable.",
        @"rows":@[@[@"TouchPadButtonAim",@"Aim by swiping on buttons",@1,@0,@1,@"switch"],@[@"TouchPadToggleADS",@"Toggle LT instead of hold",@0,@0,@1,@"switch"],@[@"TouchPadLTStrength",@"LT trigger strength",@100,@1,@100,@"%"],@[@"TouchPadRTStrength",@"RT trigger strength",@100,@1,@100,@"%"]]}
    ];
}
- (NSArray *)movementGroups {
    return @[@{@"title":@"Left stick", @"footer":@"Dead zone ignores small motion. Saturation is the distance needed for full speed; it is always above the dead zone. Curve above 100% favors walking precision.",
       @"rows":@[@[@"TouchMoveSaturation",@"Saturation",@55,@30,@100,@"%"],@[@"TouchMoveDeadZone",@"Dead zone",@5,@0,@80,@"%"],@[@"TouchMoveCurve",@"Response curve",@100,@25,@300,@"%"],@[@"TouchMoveMin",@"Minimum movement",@0,@0,@50,@"%"],@[@"TouchMoveInvertX",@"Invert movement X",@0,@0,@1,@"switch"],@[@"TouchMoveInvertY",@"Invert movement Y",@0,@0,@1,@"switch"],@[@"TouchPadSprintWindow",@"Double tap L3 window (0 = off)",@100,@0,@500,@" ms"],@[@"TouchFPSMoveFloating",@"Floating movement stick",@0,@0,@1,@"switch"],@[@"TouchFPSMoveAxis",@"Straight movement assist",@0,@0,@100,@"%"],@[@"TouchFPSAutoSprint",@"Sprint at full forward input (L3)",@0,@0,@1,@"switch"],@[@"TouchFPSSprintAt",@"Auto sprint threshold",@95,@60,@100,@"%"]]}];
}
- (NSArray *)simpleGroups {
    // Reuse the full schema for defaults and limits. The simplified screen
    // changes presentation only; existing preferences and profiles stay valid.
    NSMutableDictionary *byKey=[NSMutableDictionary dictionary];
    for (NSDictionary *group in (self.movementOnly?[self movementGroups]:[self aimGroups])) {
        for (NSArray *row in group[@"rows"]) byKey[row[0]]=row;
    }
    NSArray *specs=self.movementOnly?@[
        @[@"Déplacement", @"Règle la manette gauche. Les boutons et le HUD ne sont pas modifiés.", @[
            @[@"TouchMoveDeadZone",@"Zone morte",@"Monte si ton personnage bouge alors que ton doigt est presque immobile."],
            @[@"TouchMoveSaturation",@"Distance pour courir",@"Plus bas = vitesse maximale atteinte avec un déplacement plus court du pouce."],
            @[@"TouchFPSMoveFloating",@"Joystick flottant",@"Le joystick se place sous ton pouce dans la zone gauche."]]]
    ]:@[
        @[@"Caméra", @"Petite sensibilité pour viser précisément, accélération pour te retourner rapidement.", @[
            @[@"TouchAimH",@"Sensibilité horizontale",@"Vitesse de la caméra de gauche à droite."],
            @[@"TouchAimV",@"Sensibilité verticale",@"Vitesse de la caméra de haut en bas."],
            @[@"TouchAimTurnDose",@"Accélération",@"0 = désactivée. Monte pour te retourner plus vite avec un swipe rapide, sans augmenter la sensibilité des petits mouvements."],
            @[@"TouchAimSmooth",@"Fluidité",@"Monte si la caméra tremble. Baisse si elle paraît lente à répondre."]]],
        @[@"Visée (LT)", @"Maintiens LT et glisse le doigt pour déplacer la caméra.", @[
            @[@"TouchAimADSH",@"Sensibilité en visée horizontale",@"Vitesse gauche/droite lorsque tu maintiens LT."],
            @[@"TouchAimADSV",@"Sensibilité en visée verticale",@"Vitesse haut/bas lorsque tu maintiens LT."]]],
        @[@"Tir (RT)", @"RT tire uniquement. La caméra est contrôlée par LT ou un doigt libre.", @[
            @[@"TouchAimFireGain",@"Sensibilité pendant le tir",@"100 % = normale ; 80 % = mouvements plus doux pendant RT."],
            @[@"TouchFPSFireSmooth",@"Stabilité pendant le tir",@"Monte si tes mouvements manuels sont trop brusques. Ne modifie pas le recul créé par le jeu."]]]
    ];
    NSMutableArray *result=[NSMutableArray array];
    for (NSArray *section in specs) {
        NSMutableArray *rows=[NSMutableArray array];
        for (NSArray *spec in section[2]) {
            NSMutableArray *row=[byKey[spec[0]] mutableCopy];
            if (!row) continue;
            row[1]=spec[1]; [row addObject:spec[2]];
            [rows addObject:row];
        }
        [result addObject:@{@"title":section[0],@"footer":section[1],@"rows":rows}];
    }
    return result;
}
- (NSArray *)visibleGroups {
    return self.advanced?(self.movementOnly?[self movementGroups]:[self aimGroups]):[self simpleGroups];
}
- (void)updateTuningNavigation {
    self.title=self.advanced?@"Réglages avancés":(self.movementOnly?@"Déplacement":@"Sensibilité FPS");
    self.navigationItem.rightBarButtonItems=@[
        [[UIBarButtonItem alloc] initWithTitle:@"OK" style:UIBarButtonItemStyleDone target:self action:@selector(closeTuning)],
        [[UIBarButtonItem alloc] initWithTitle:self.advanced?@"Simple":@"Avancé" style:UIBarButtonItemStylePlain target:self action:@selector(toggleAdvanced)]
    ];
    self.navigationItem.leftBarButtonItems=@[
        [[UIBarButtonItem alloc] initWithTitle:@"Profils" style:UIBarButtonItemStylePlain target:self action:@selector(showFPSProfiles)],
        [[UIBarButtonItem alloc] initWithTitle:@"Réinit." style:UIBarButtonItemStylePlain target:self action:@selector(resetTuning)]
    ];
}
- (void)toggleAdvanced {
    self.advanced=!self.advanced;
    self.groups=[self visibleGroups];
    [self updateTuningNavigation]; [self.tableView reloadData];
    if (self.groups.count && [self.groups[0][@"rows"] count]) {
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:NO];
    }
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.advanced=NO;
    self.tableView.rowHeight=UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight=88;
    self.groups=[self visibleGroups];
    [self updateTuningNavigation];
}
- (void)closeTuning { [self.streamView refreshTouchConfiguration]; [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSArray *)allFPSRows {
    NSMutableArray *rows=[NSMutableArray array];
    for (NSDictionary *group in [self aimGroups]) [rows addObjectsFromArray:group[@"rows"]];
    for (NSDictionary *group in [self movementGroups]) [rows addObjectsFromArray:group[@"rows"]];
    return rows;
}
- (void)reloadFPSPage {
    self.groups=[self visibleGroups];
    [self.tableView reloadData]; [self.streamView refreshTouchConfiguration];
}
- (NSDictionary *)fpsSnapshot {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *snapshot=[NSMutableDictionary dictionary];
    for (NSArray *row in [self allFPSRows]) snapshot[row[0]]=[d objectForKey:row[0]] ?: row[2];
    return snapshot;
}
- (void)applyFPSValues:(NSDictionary *)values replace:(BOOL)replace {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    for (NSArray *row in [self allFPSRows]) {
        id n=values[row[0]];
        if ([n isKindOfClass:NSNumber.class] && isfinite([n doubleValue])) {
            [d setDouble:fmax([row[3] doubleValue],fmin([row[4] doubleValue],[n doubleValue])) forKey:row[0]];
        } else if (replace) [d removeObjectForKey:row[0]];
    }
    double sat=[d objectForKey:@"TouchMoveSaturation"]?[d doubleForKey:@"TouchMoveSaturation"]:55;
    double dead=[d objectForKey:@"TouchMoveDeadZone"]?[d doubleForKey:@"TouchMoveDeadZone"]:5;
    if (dead>=sat) [d setDouble:sat-1 forKey:@"TouchMoveDeadZone"];
    [self reloadFPSPage];
}
- (NSDictionary *)stableFPSPreset {
    return @{@"TouchAimFloating":@0,@"TouchAimH":@28,@"TouchAimV":@20,@"TouchAimSmooth":@25,
        @"TouchAimCurve":@110,@"TouchAimMax":@100,@"TouchAimMin":@0,@"TouchAimReference":@600,@"TouchAimNoise":@5,@"TouchAimIdleMs":@28,
        @"TouchAimTurnDose":@85,@"TouchAimTurnThreshold":@420,@"TouchAimADSH":@18,@"TouchAimADSV":@14,@"TouchAimADSSmooth":@35,@"TouchAimADSTurnDose":@0,
        @"TouchAimFireGain":@85,@"TouchAimRecoilBias":@0,@"TouchFPSFireVertical":@80,@"TouchFPSFireTurn":@10,@"TouchFPSFireSmooth":@40,
        @"TouchFPSAdaptive":@65,@"TouchFPSAxisLock":@35,@"TouchFPSStopAssist":@80,@"TouchFPSCoalesced":@1,@"TouchFPSCustomCurve":@0,
        @"TouchPadButtonAim":@1,@"TouchFPSButtonDrag":@5,@"TouchFPSSlide":@0,@"TouchFPSHitbox":@4,
        @"TouchMoveSaturation":@65,@"TouchMoveDeadZone":@15,@"TouchMoveCurve":@115,@"TouchMoveMin":@0,@"TouchFPSMoveAxis":@35};
}
- (void)showFPSProfiles {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Profils FPS" message:@"Manette naturelle : réponse analogique simple, sans correction directionnelle ni changement de sensibilité pendant le tir. Essaie ce profil si ton jeu fonctionne mieux avec une manette physique. Ton HUD et tes boutons restent inchangés." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Manette naturelle (conseillé)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSMutableDictionary *p=[[self stableFPSPreset] mutableCopy];
        // Standard linear analog response, without stacked axis correction
        // or firing multipliers. Keep the existing sensitivity/ADS values.
        [p addEntriesFromDictionary:@{@"TouchAimCurve":@100,@"TouchAimSmooth":@15,@"TouchAimADSSmooth":@15,@"TouchAimNoise":@0,
            @"TouchAimIdleMs":@20,@"TouchAimTurnDose":@65,@"TouchAimTurnThreshold":@500,@"TouchAimADSTurnDose":@0,
            @"TouchAimFireGain":@100,@"TouchAimRecoilBias":@0,@"TouchFPSFireVertical":@100,@"TouchFPSFireTurn":@0,@"TouchFPSFireSmooth":@15,
            @"TouchFPSAdaptive":@25,@"TouchFPSAxisLock":@0,@"TouchFPSStopAssist":@90,@"TouchFPSCustomCurve":@0,@"TouchPadButtonAim":@0}];
        NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
        for (NSString *key in @[@"TouchAimH",@"TouchAimV",@"TouchAimADSH",@"TouchAimADSV"]) {
            NSNumber *saved=[d objectForKey:key];
            if (saved) p[key]=saved;
        }
        [self applyFPSValues:p replace:NO];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"FPS Stable" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        [self applyFPSValues:[self stableFPSPreset] replace:NO];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Rapide / réactif" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSMutableDictionary *p=[[self stableFPSPreset] mutableCopy];
        [p addEntriesFromDictionary:@{@"TouchAimH":@40,@"TouchAimV":@28,@"TouchAimSmooth":@10,@"TouchAimTurnDose":@95,@"TouchAimTurnThreshold":@300,@"TouchFPSAdaptive":@30,@"TouchFPSFireSmooth":@25,@"TouchFPSFireTurn":@20,@"TouchAimFireGain":@100}];
        [self applyFPSValues:p replace:NO];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Doux / précis" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSMutableDictionary *p=[[self stableFPSPreset] mutableCopy];
        [p addEntriesFromDictionary:@{@"TouchAimH":@22,@"TouchAimV":@16,@"TouchAimSmooth":@40,@"TouchAimTurnDose":@60,@"TouchAimTurnThreshold":@500,@"TouchFPSAdaptive":@85,@"TouchFPSFireSmooth":@50,@"TouchFPSFireTurn":@0,@"TouchAimFireGain":@75}];
        [self applyFPSValues:p replace:NO];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Sauvegarder ou charger un profil" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [self showLocalFPSProfiles]; });
    }]];
    if (self.advanced) {
    [a addAction:[UIAlertAction actionWithTitle:@"Copier les réglages (JSON)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"version":@1,@"settings":[self fpsSnapshot]} options:NSJSONWritingPrettyPrinted error:nil];
        if (data) UIPasteboard.generalPasteboard.string=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Importer les réglages (JSON)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *raw=UIPasteboard.generalPasteboard.string;
        NSData *data=[raw dataUsingEncoding:NSUTF8StringEncoding];
        id obj=(data.length>0 && data.length<65536)?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
        NSDictionary *settings=[obj isKindOfClass:NSDictionary.class] && [obj[@"version"] isEqual:@1] && [obj[@"settings"] isKindOfClass:NSDictionary.class]?obj[@"settings"]:nil;
        BOOL valid=NO;
        for (NSArray *row in [self allFPSRows]) if ([settings[row[0]] isKindOfClass:NSNumber.class]) { valid=YES; break; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            UIAlertController *confirm=[UIAlertController alertControllerWithTitle:valid?@"Import tuning?":@"Invalid tuning JSON" message:valid?@"Known numeric settings are clamped to supported ranges. Your HUD and bindings stay unchanged.":@"Copy a version 1 controller tuning JSON first." preferredStyle:UIAlertControllerStyleAlert];
            [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
            if (valid) [confirm addAction:[UIAlertAction actionWithTitle:@"Apply" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){ [self applyFPSValues:settings replace:NO]; }]];
            [self presentViewController:confirm animated:YES completion:nil];
        });
    }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Fermer" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)showLocalFPSProfiles {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSArray *hudKeys=@[@"MoonlightTouchHUD1",@"MoonlightTouchPadBindings1"];
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Profils enregistrés" message:@"Chaque emplacement conserve les réglages, le HUD et les boutons de la manette. Charger remplace ces réglages. Le mode clavier/souris ne change pas." preferredStyle:UIAlertControllerStyleAlert];
    for (NSUInteger i=1;i<=3;i++) {
        NSString *key=[NSString stringWithFormat:@"TouchFPSProfile%lu",(unsigned long)i];
        NSDictionary *saved=[d dictionaryForKey:key];
        [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Sauvegarder %lu%@",(unsigned long)i,saved?@" (remplacer)":@""] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            NSMutableDictionary *hud=[NSMutableDictionary dictionary];
            for (NSString *k in hudKeys) if ([d objectForKey:k]) hud[k]=[d objectForKey:k];
            [d setObject:@{@"settings":[self fpsSnapshot],@"hud":hud} forKey:key];
        }]];
        if (saved) [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Charger %lu",(unsigned long)i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            for (NSString *k in hudKeys) {
                id v=saved[@"hud"][k]; if ([v isKindOfClass:NSDictionary.class]) [d setObject:v forKey:k]; else [d removeObjectForKey:k];
            }
            [self applyFPSValues:saved[@"settings"] replace:YES];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)resetTuning {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Réinitialiser ?" message:self.advanced?@"Rétablir tous les réglages de cette page, y compris les options avancées.":@"Rétablir uniquement les réglages visibles aux valeurs FPS Stable. Ton HUD et tes autres options restent inchangés." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Réinitialiser" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
        if (self.advanced) {
            for (NSDictionary *group in self.groups) for (NSArray *row in group[@"rows"]) [d removeObjectForKey:row[0]];
            if (!self.movementOnly) for (NSString *key in @[@"TouchAimADS",@"TouchAimAccel",@"TouchAimAccelStart",@"TouchAimAccelEnd",@"TouchAimADSAccel",@"TouchFPSAimOnTrigger"]) [d removeObjectForKey:key];
        } else {
            NSDictionary *preset=[self stableFPSPreset];
            NSMutableDictionary *values=[NSMutableDictionary dictionary];
            for (NSDictionary *group in self.groups) for (NSArray *row in group[@"rows"]) values[row[0]]=preset[row[0]] ?: row[2];
            [self applyFPSValues:values replace:NO];
            return;
        }
        [self reloadFPSPage];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (NSString *)explanationForKey:(NSString *)key {
    static NSDictionary *help;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ help=@{
        @"TouchAimFloating":@"Off: swipe to steer the camera using finger speed. On: drag away from the touch anchor and hold to keep turning. Quick turn acceleration works only when this is off.",
        @"TouchAimH":@"Controls normal left/right camera response. Lower it for precise aiming; use Quick turn dose instead of raising this if fast turns are too slow. 0 disables horizontal input.",
        @"TouchAimV":@"Controls normal up/down camera response. Lower than horizontal often feels more stable. 0 disables vertical input.",
        @"TouchAimInvertX":@"On reverses left and right camera movement.",
        @"TouchAimInvertY":@"On reverses up and down camera movement.",
        @"TouchAimCurve":@"100% is linear. 150% softens small swipes for precision; 75% makes small swipes more reactive. Quick turn still blends toward the maximum.",
        @"TouchAimMax":@"Caps the virtual right stick output. Keep 100% if you want the fastest turn your game allows; a low cap limits even quick turns.",
        @"TouchAimStickDeadZone":@"Floating stick only: ignores movement near the touch anchor. 10% ignores the first tenth of the stick radius.",
        @"TouchAimSmooth":@"Reduces jitter in ordinary swipes. 0% is immediate; 20–35% is a good starting range; very high values add lag. Quick turns partially bypass smoothing.",
        @"TouchAimNoise":@"Ignores tiny, slow finger motion in screen points per second. Increase if the camera shakes when you try to stay still. Too high removes fine control.",
        @"TouchAimReference":@"The finger speed used to scale ordinary sensitivity. Higher values make all ordinary swipes slower. Leave at 600 pt/s unless you need to change the overall feel.",
        @"TouchAimMin":@"Minimum nonzero right-stick output, useful if the game ignores tiny stick values. 0% preserves the finest movement. Increase only if small swipes do nothing.",
        @"TouchAimIdleMs":@"Time after the last swipe before the right stick returns to center. Lower is more immediate; higher tolerates irregular touch samples but may feel less responsive.",
        @"TouchAimTurnDose":@"0% disables quick turn. 50% blends halfway from normal output toward the maximum on a very fast swipe; 100% can reach the maximum. Slow swipes keep your existing sensitivity exactly. Start at 70%.",
        @"TouchAimTurnThreshold":@"Speed at which the extra turn begins. Lower it if fast swipes never trigger; raise it if ordinary swipes turn too quickly. At 2.5 times this speed the full dose applies.",
        @"TouchAimADSH":@"Normal horizontal sensitivity with LT held. Adjust separately for scoped aiming. The default derives from your base sensitivity and legacy ADS percentage.",
        @"TouchAimADSV":@"Normal vertical sensitivity with LT held. Adjust independently for fine vertical aiming.",
        @"TouchAimADSSmooth":@"Smoothing while LT is active. Higher is steadier but adds delay. Only affects relative swipe.",
        @"TouchAimADSTurnDose":@"Independent quick-turn dose while LT is active. 0% keeps scoped aiming precise; raise if you also want fast turns while aiming.",
        @"TouchAimFireGain":@"Relative swipe sensitivity while RT is held. 100% changes nothing; 75% is softer; 125% is faster. Other buttons remain usable.",
        @"TouchAimRecoilBias":@"Manual vertical swipe correction while RT is held. 0 disables it. Positive adds downward motion before axis inversion; negative adds upward motion. Only a vertical finger component can activate it; a straight horizontal swipe and stationary finger do not generate vertical correction.",
        @"TouchPadButtonAim":@"On lets you drag ordinary held HUD buttons to steer when no free camera or LT finger is active. LT always supports drag aiming; RT never controls the camera. Slide between ordinary buttons takes priority when enabled.",
        @"TouchPadToggleADS":@"On makes the LT HUD slot toggle on/off with each press instead of holding. Off uses normal hold-to-aim. Remapped LT actions on other slots still work as hold.",
        @"TouchPadLTStrength":@"Virtual left trigger pressure. 100% is fully pressed. Lower it for games that use analog trigger pressure.",
        @"TouchPadRTStrength":@"Virtual right trigger pressure. 100% is fully pressed. Some games ignore low trigger values.",
        @"TouchMoveSaturation":@"Distance from the center needed for full movement speed. 55% reaches full speed early; 100% requires moving to the edge.",
        @"TouchMoveDeadZone":@"Radius around the center where no movement is sent. Increase if your character moves accidentally. Must be less than saturation.",
        @"TouchMoveCurve":@"100% is linear. Above 100% gives more precision at low movement speeds; below 100% makes small joystick motions more responsive.",
        @"TouchMoveMin":@"Minimum movement output once outside the dead zone. Increase only if the game ignores small analog inputs.",
        @"TouchMoveInvertX":@"Reverses left/right movement.",
        @"TouchMoveInvertY":@"Reverses forward/back movement.",
        @"TouchPadSprintWindow":@"Maximum time between releasing and pressing the left stick to activate L3. 0 disables the shortcut. Larger values make double taps easier but can trigger accidentally.",
        @"TouchFPSAdaptive":@"Adds filtering at low finger speeds and reduces it for fast swipes. Start at 65%; reduce if the camera feels delayed.",
        @"TouchFPSAxisLock":@"Suppresses unwanted motion on the weaker axis during nearly straight swipes. 0% leaves diagonals untouched; higher values make horizontal tracking steadier.",
        @"TouchFPSStopAssist":@"Helps the camera stop when you slow down or reverse direction. 70% is a balanced value; 100% follows stops immediately.",
        @"TouchFPSCoalesced":@"Uses real intermediate UIKit touch samples when available. Sends the final stick state once per touch event; does not force the screen or stream to run at 120 Hz.",
        @"TouchFPSDebug":@"Displays measured sample frequency, current swipe speed, boost, stick output and active gameplay fingers. This is not end-to-end network latency.",
        @"TouchFPSCustomCurve":@"Enables the three-point gain curves below. Off keeps the ordinary response curve and quick turn.",
        @"TouchFPSMicro":@"Normal micro-movement sensitivity gain. 80% softens very slow motion; 100% leaves it unchanged.",
        @"TouchFPSMid":@"Normal medium-speed gain near the quick-turn threshold. 100% leaves the base sensitivity unchanged.",
        @"TouchFPSFast":@"Normal high-speed gain, before quick-turn blending. 100% is neutral.",
        @"TouchFPSADSMicro":@"Low-speed gain while LT is held. Lower for fine scoped motion.",
        @"TouchFPSADSMid":@"Medium-speed gain while LT is held. 100% is neutral.",
        @"TouchFPSADSFast":@"Fast-swipe gain while LT is held. 100% is neutral.",
        @"TouchFPSFireMicro":@"Low-speed gain while RT is held, including ADS+RT. Lower values make small corrections less abrupt.",
        @"TouchFPSFireMid":@"Medium-speed gain while RT is held. Reduce if tracking while firing feels twitchy.",
        @"TouchFPSFireFast":@"Fast-swipe gain while RT is held. Does not override the RT quick-turn cap.",
        @"TouchFPSHitbox":@"Extra touch padding on every controller button in screen points. Visible button hits normally win over padded areas. Per-button padding is set in Edit HUD.",
        @"TouchFPSHaptics":@"Light local feedback on button presses on compatible iPhones. Off avoids extra vibration.",
        @"TouchFPSSlide":@"Allows a finger to slide between ordinary buttons instead of aiming with those buttons. Trigger and latched button holds are protected. Off preserves each button until release.",
        @"TouchFPSButtonDrag":@"Minimum movement per event to take camera ownership from an ordinary button. LT aims immediately without this threshold; RT can never take camera ownership.",
        @"TouchFPSEdgeGuard":@"Ignore new touches on empty screen edges. Actual HUD button hits are still accepted.",
        @"TouchFPSFireVertical":@"Additional vertical sensitivity while holding RT. 70% softens up/down swipes; 100% is neutral. It does not counteract in-game recoil automatically.",
        @"TouchFPSFireTurn":@"Caps quick-turn dose during RT. 0% disables acceleration during firing; 20% allows mild fast turns. Normal quick turn remains unchanged.",
        @"TouchFPSFireSmooth":@"Minimum smoothing during RT. Higher values steady continuous tracking but may add lag.",
        @"TouchFPSMoveFloating":@"Allows the movement stick to appear under a finger in the lower left free area. It returns to the saved HUD position on release.",
        @"TouchFPSMoveAxis":@"Reduces small perpendicular movement on almost straight joystick directions. 0% keeps full analog freedom.",
        @"TouchFPSAutoSprint":@"Optional L3 hold at full forward stick input. Off uses your usual sprint binding; game support depends on its L3 behavior.",
        @"TouchFPSSprintAt":@"Forward stick output needed to activate optional sprint. A 10-point hysteresis prevents repeated toggling near the threshold."
    }; });
    return help[key] ?: @"Adjust to your preference.";
}
- (UITableViewCell *)simpleCellForRow:(NSArray *)row value:(double)value {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle=UITableViewCellSelectionStyleNone;
    BOOL isSwitch=[row[5] isEqualToString:@"switch"];
    UILabel *name=[[UILabel alloc] init]; name.text=row[1]; name.numberOfLines=0; name.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    UILabel *help=[[UILabel alloc] init]; help.text=row[6]; help.numberOfLines=0; help.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    if (@available(iOS 13.0,*)) help.textColor=UIColor.secondaryLabelColor; else help.textColor=UIColor.grayColor;
    UIStackView *header=[[UIStackView alloc] init]; header.axis=UILayoutConstraintAxisHorizontal; header.alignment=UIStackViewAlignmentCenter; header.spacing=10;
    [header addArrangedSubview:name];
    UIStackView *stack=[[UIStackView alloc] init]; stack.axis=UILayoutConstraintAxisVertical; stack.spacing=6;
    [stack addArrangedSubview:header];
    if (isSwitch) {
        UISwitch *toggle=[[UISwitch alloc] init]; toggle.on=value>0;
        toggle.accessibilityIdentifier=row[0]; toggle.accessibilityLabel=row[1];
        [toggle addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
        [header addArrangedSubview:toggle];
        [toggle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    } else {
        UILabel *number=[[UILabel alloc] init]; number.tag=5721;
        number.text=[NSString stringWithFormat:@"%.0f %@",value,row[5]];
        number.font=[UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightMedium];
        [number setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [header addArrangedSubview:number];
        UISlider *slider=[[UISlider alloc] init];
        slider.minimumValue=[row[3] floatValue]; slider.maximumValue=[row[4] floatValue]; slider.value=value;
        slider.accessibilityIdentifier=row[0]; slider.accessibilityLabel=row[1]; slider.accessibilityValue=number.text;
        [slider addTarget:self action:@selector(simpleSliderChanged:) forControlEvents:UIControlEventValueChanged];
        [slider addTarget:self action:@selector(simpleSliderFinished:) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
        [stack addArrangedSubview:slider];
    }
    [stack addArrangedSubview:help];
    stack.translatesAutoresizingMaskIntoConstraints=NO; [cell.contentView addSubview:stack];
    UILayoutGuide *m=cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:m.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:m.topAnchor constant:3],
        [stack.bottomAnchor constraintEqualToAnchor:m.bottomAnchor constant:-3]
    ]];
    return cell;
}
- (void)simpleSliderChanged:(UISlider *)slider {
    NSString *key=slider.accessibilityIdentifier;
    if (!key) return;
    double n=round(slider.value);
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    if ([key isEqualToString:@"TouchMoveDeadZone"]) {
        double sat=[d objectForKey:@"TouchMoveSaturation"]?[d doubleForKey:@"TouchMoveSaturation"]:55;
        n=fmin(n,sat-1); slider.value=n;
    }
    [d setDouble:n forKey:key];
    if ([key isEqualToString:@"TouchMoveSaturation"]) {
        double dead=[d objectForKey:@"TouchMoveDeadZone"]?[d doubleForKey:@"TouchMoveDeadZone"]:5;
        if (dead>=n) [d setDouble:n-1 forKey:@"TouchMoveDeadZone"];
    }
    UILabel *label=(UILabel *)[slider.superview viewWithTag:5721];
    NSString *formatted=[NSString stringWithFormat:@"%.0f %%",n];
    label.text=formatted; slider.accessibilityValue=formatted;
}
- (void)simpleSliderFinished:(UISlider *)slider {
    // Refresh dependent ADS defaults and movement bounds after the gesture,
    // never while the finger is dragging the slider.
    self.groups=[self visibleGroups]; [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.groups.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self.groups[section][@"rows"] count]; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return self.groups[section][@"title"]; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section { return self.groups[section][@"footer"]; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSArray *row=self.groups[indexPath.section][@"rows"][indexPath.row];
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    double value=[d objectForKey:row[0]]?[d doubleForKey:row[0]]:[row[2] doubleValue];
    value=fmax([row[3] doubleValue],fmin([row[4] doubleValue],value));
    if (!self.advanced && row.count>6) return [self simpleCellForRow:row value:value];
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    BOOL isSwitch=[row[5] isEqualToString:@"switch"];
    cell.textLabel.text=isSwitch?row[1]:[NSString stringWithFormat:@"%@   •   %g%@",row[1],value,row[5]];
    cell.textLabel.numberOfLines=0;
    cell.detailTextLabel.text=[self explanationForKey:row[0]];
    cell.detailTextLabel.numberOfLines=0;
    if (isSwitch) {
        UISwitch *toggle=[[UISwitch alloc] init]; toggle.on=value>0;
        toggle.accessibilityIdentifier=row[0]; toggle.accessibilityLabel=row[1];
        [toggle addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView=toggle; cell.selectionStyle=UITableViewCellSelectionStyleNone;
    } else {
        cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}
- (void)toggleChanged:(UISwitch *)toggle { [NSUserDefaults.standardUserDefaults setBool:toggle.on forKey:toggle.accessibilityIdentifier]; }
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!self.advanced) return;
    NSArray *row=self.groups[indexPath.section][@"rows"][indexPath.row];
    if ([row[5] isEqualToString:@"switch"]) return;
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    double value=[d objectForKey:row[0]]?[d doubleForKey:row[0]]:[row[2] doubleValue];
    UIAlertController *a=[UIAlertController alertControllerWithTitle:row[1] message:[NSString stringWithFormat:@"%@\n\nRange: %@ to %@%@. Default: %@%@",[self explanationForKey:row[0]],row[3],row[4],row[5],row[2],row[5]] preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *field){ field.keyboardType=UIKeyboardTypeNumbersAndPunctuation; field.text=[NSString stringWithFormat:@"%g",value]; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Default" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){ [d removeObjectForKey:row[0]]; self.groups=[self visibleGroups]; [self.tableView reloadData]; }]];
    __weak UIAlertController *weakAlert=a;
    [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *s=[weakAlert.textFields.firstObject.text stringByReplacingOccurrencesOfString:@"," withString:@"."];
        NSScanner *scanner=[NSScanner scannerWithString:s ?: @""]; double n=0;
        if ([scanner scanDouble:&n] && scanner.isAtEnd && isfinite(n)) {
            [d setDouble:fmax([row[3] doubleValue],fmin([row[4] doubleValue],n)) forKey:row[0]];
            if ([row[0] isEqualToString:@"TouchMoveDeadZone"] || [row[0] isEqualToString:@"TouchMoveSaturation"]) {
                double dead=[d objectForKey:@"TouchMoveDeadZone"]?[d doubleForKey:@"TouchMoveDeadZone"]:5;
                double sat=[d objectForKey:@"TouchMoveSaturation"]?[d doubleForKey:@"TouchMoveSaturation"]:55;
                if (dead>=sat) [d setDouble:sat-1 forKey:@"TouchMoveDeadZone"];
            }
            self.groups=[self visibleGroups];
            [self.tableView reloadData];
        }
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
#endif

@implementation StreamFrameViewController {
    ControllerSupport *_controllerSupport;
    StreamManager *_streamMan;
    TemporarySettings *_settings;
    NSTimer *_inactivityTimer;
    NSTimer *_statsUpdateTimer;
    UITapGestureRecognizer *_menuTapGestureRecognizer;
    UITapGestureRecognizer *_menuDoubleTapGestureRecognizer;
    UITapGestureRecognizer *_playPauseTapGestureRecognizer;
    UITextView *_overlayView;
    UILabel *_stageLabel;
    UILabel *_tipLabel;
    UIActivityIndicatorView *_spinner;
    StreamView *_streamView;
    UIScrollView *_scrollView;
    BOOL _userIsInteracting;
    CGSize _keyboardSize;
    
#if !TARGET_OS_TV
    UIScreenEdgePanGestureRecognizer *_exitSwipeRecognizer;
#endif
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    
#if !TARGET_OS_TV
    [[self revealViewController] setPrimaryViewController:self];
#endif
}

#if TARGET_OS_TV
- (void)controllerPauseButtonPressed:(id)sender { }
- (void)controllerPauseButtonDoublePressed:(id)sender {
    Log(LOG_I, @"Menu double-pressed -- backing out of stream");
    [self returnToMainFrame];
}
- (void)controllerPlayPauseButtonPressed:(id)sender {
    Log(LOG_I, @"Play/Pause button pressed -- backing out of stream");
    [self returnToMainFrame];
}
#endif


- (void)viewDidLoad
{
    [super viewDidLoad];
    
    [self.navigationController setNavigationBarHidden:YES animated:YES];
    
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    
    _settings = [[[DataManager alloc] init] getSettings];
    
    _stageLabel = [[UILabel alloc] init];
    [_stageLabel setUserInteractionEnabled:NO];
    [_stageLabel setText:[NSString stringWithFormat:@"Starting %@...", self.streamConfig.appName]];
    [_stageLabel sizeToFit];
    _stageLabel.textAlignment = NSTextAlignmentCenter;
    _stageLabel.textColor = [UIColor whiteColor];
    _stageLabel.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height / 2);
    
    _spinner = [[UIActivityIndicatorView alloc] init];
    [_spinner setUserInteractionEnabled:NO];
#if TARGET_OS_TV
    [_spinner setActivityIndicatorViewStyle:UIActivityIndicatorViewStyleWhiteLarge];
#else
    [_spinner setActivityIndicatorViewStyle:UIActivityIndicatorViewStyleWhite];
#endif
    [_spinner sizeToFit];
    [_spinner startAnimating];
    _spinner.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height / 2 - _stageLabel.frame.size.height - _spinner.frame.size.height);
    
    _controllerSupport = [[ControllerSupport alloc] initWithConfig:self.streamConfig delegate:self];
    _inactivityTimer = nil;
    
    _streamView = [[StreamView alloc] initWithFrame:self.view.frame];
    [_streamView setupStreamView:_controllerSupport interactionDelegate:self config:self.streamConfig];
    
#if TARGET_OS_TV
    if (!_menuTapGestureRecognizer || !_menuDoubleTapGestureRecognizer || !_playPauseTapGestureRecognizer) {
        _menuTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPauseButtonPressed:)];
        _menuTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypeMenu)];

        _playPauseTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPlayPauseButtonPressed:)];
        _playPauseTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypePlayPause)];
        
        _menuDoubleTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPauseButtonDoublePressed:)];
        _menuDoubleTapGestureRecognizer.numberOfTapsRequired = 2;
        [_menuTapGestureRecognizer requireGestureRecognizerToFail:_menuDoubleTapGestureRecognizer];
        _menuDoubleTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypeMenu)];
    }
    
    [self.view addGestureRecognizer:_menuTapGestureRecognizer];
    [self.view addGestureRecognizer:_menuDoubleTapGestureRecognizer];
    [self.view addGestureRecognizer:_playPauseTapGestureRecognizer];

#else
    _exitSwipeRecognizer = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(edgeSwiped)];
    _exitSwipeRecognizer.edges = UIRectEdgeLeft;
    _exitSwipeRecognizer.maximumNumberOfTouches = 1;
    _exitSwipeRecognizer.delaysTouchesBegan = NO;
    _exitSwipeRecognizer.delaysTouchesEnded = NO;
    
    [self.view addGestureRecognizer:_exitSwipeRecognizer];
#endif
    
    _tipLabel = [[UILabel alloc] init];
    [_tipLabel setUserInteractionEnabled:NO];
    
#if TARGET_OS_TV
    [_tipLabel setText:@"Tip: Tap the Play/Pause button on the Apple TV Remote to disconnect from your PC"];
#else
    [_tipLabel setText:@"Tip: Swipe from the left edge to open the streaming menu"];
#endif
    
    [_tipLabel sizeToFit];
    _tipLabel.textColor = [UIColor whiteColor];
    _tipLabel.textAlignment = NSTextAlignmentCenter;
    _tipLabel.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height * 0.9);
    
    _streamMan = [[StreamManager alloc] initWithConfig:self.streamConfig
                                            renderView:_streamView
                                   connectionCallbacks:self];
    NSOperationQueue* opQueue = [[NSOperationQueue alloc] init];
    [opQueue addOperation:_streamMan];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applicationWillResignActive:)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(applicationDidBecomeActive:)
                                                 name: UIApplicationDidBecomeActiveNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(applicationDidEnterBackground:)
                                                 name: UIApplicationDidEnterBackgroundNotification
                                               object: nil];

#if 0
    // FIXME: This doesn't work reliably on iPad for some reason. Showing and hiding the keyboard
    // several times in a row will not correctly restore the state of the UIScrollView.
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(keyboardWillShow:)
                                                 name: UIKeyboardWillShowNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(keyboardWillHide:)
                                                 name: UIKeyboardWillHideNotification
                                               object: nil];
#endif
    
    // Only enable scroll and zoom in absolute touch mode
    if (_settings.absoluteTouchMode) {
        _scrollView = [[UIScrollView alloc] initWithFrame:self.view.frame];
#if !TARGET_OS_TV
        [_scrollView.panGestureRecognizer setMinimumNumberOfTouches:2];
#endif
        [_scrollView setShowsHorizontalScrollIndicator:NO];
        [_scrollView setShowsVerticalScrollIndicator:NO];
        [_scrollView setDelegate:self];
        [_scrollView setMaximumZoomScale:10.0f];
        
        // Add StreamView inside a UIScrollView for absolute mode
        [_scrollView addSubview:_streamView];
        [self.view addSubview:_scrollView];
    }
    else {
        // Add StreamView directly in relative mode
        [self.view addSubview:_streamView];
    }
    
    [self.view addSubview:_stageLabel];
    [self.view addSubview:_spinner];
    [self.view addSubview:_tipLabel];
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    return _streamView;
}

- (void)willMoveToParentViewController:(UIViewController *)parent {
    // Only cleanup when we're being destroyed
    if (parent == nil) {
        [_streamView releaseTouchInputs];
        [_controllerSupport cleanup];
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        [_streamMan stopStream];
        if (_inactivityTimer != nil) {
            [_inactivityTimer invalidate];
            _inactivityTimer = nil;
        }
        [[NSNotificationCenter defaultCenter] removeObserver:self];
    }
}

#if 0
- (void)keyboardWillShow:(NSNotification *)notification {
    _keyboardSize = [[[notification userInfo] objectForKey:UIKeyboardFrameBeginUserInfoKey] CGRectValue].size;

    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_scrollView.frame;
        frame.size.height -= self->_keyboardSize.height;
        self->_scrollView.frame = frame;
    }];
}

-(void)keyboardWillHide:(NSNotification *)notification {
    // NOTE: UIKeyboardFrameEndUserInfoKey returns a different keyboard size
    // than UIKeyboardFrameBeginUserInfoKey, so it's unsuitable for use here
    // to undo the changes made by keyboardWillShow.
    
    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_scrollView.frame;
        frame.size.height += self->_keyboardSize.height;
        self->_scrollView.frame = frame;
    }];
}
#endif

- (void)updateStatsOverlay {
    NSString* overlayText = [self->_streamMan getStatsOverlayText];
    
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateOverlayText:overlayText];
    });
}

- (void)updateOverlayText:(NSString*)text {
    if (_overlayView == nil) {
        _overlayView = [[UITextView alloc] init];
#if !TARGET_OS_TV
        [_overlayView setEditable:NO];
#endif
        [_overlayView setUserInteractionEnabled:NO];
        [_overlayView setSelectable:NO];
        [_overlayView setScrollEnabled:NO];
        
        // HACK: If not using stats overlay, center the text
        if (_statsUpdateTimer == nil) {
            [_overlayView setTextAlignment:NSTextAlignmentCenter];
        }
        
        [_overlayView setTextColor:[UIColor lightGrayColor]];
        [_overlayView setBackgroundColor:[UIColor blackColor]];
#if TARGET_OS_TV
        [_overlayView setFont:[UIFont systemFontOfSize:24]];
#else
        [_overlayView setFont:[UIFont systemFontOfSize:12]];
#endif
        [_overlayView setAlpha:0.5];
        [self.view addSubview:_overlayView];
    }
    
    if (text != nil) {
        // We set our bounds to the maximum width in order to work around a bug where
        // sizeToFit interacts badly with the UITextView's line breaks, causing the
        // width to get smaller and smaller each time as more line breaks are inserted.
        [_overlayView setBounds:CGRectMake(self.view.frame.origin.x,
                                           _overlayView.frame.origin.y,
                                           self.view.frame.size.width,
                                           _overlayView.frame.size.height)];
        [_overlayView setText:text];
        [_overlayView sizeToFit];
        [_overlayView setCenter:CGPointMake(self.view.frame.size.width / 2, _overlayView.frame.size.height / 2)];
        [_overlayView setHidden:NO];
    }
    else {
        [_overlayView setHidden:YES];
    }
}

- (void) returnToMainFrame {
    [_streamView releaseTouchInputs];
    // Reset display mode back to default
    [self updatePreferredDisplayMode:NO];
    
    [_statsUpdateTimer invalidate];
    _statsUpdateTimer = nil;
    
    [self.navigationController popToRootViewControllerAnimated:YES];
}

// This will fire if the user opens control center or gets a low battery message
- (void)applicationWillResignActive:(NSNotification *)notification {
    [_streamView releaseTouchInputs];
    if (_inactivityTimer != nil) {
        [_inactivityTimer invalidate];
    }
    
#if !TARGET_OS_TV
    // Terminate the stream if the app is inactive for 60 seconds
    Log(LOG_I, @"Starting inactivity termination timer");
    _inactivityTimer = [NSTimer scheduledTimerWithTimeInterval:60
                                                      target:self
                                                    selector:@selector(inactiveTimerExpired:)
                                                    userInfo:nil
                                                     repeats:NO];
#endif
}

- (void)inactiveTimerExpired:(NSTimer*)timer {
    Log(LOG_I, @"Terminating stream after inactivity");

    [self returnToMainFrame];
    
    _inactivityTimer = nil;
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    // Stop the background timer, since we're foregrounded again
    if (_inactivityTimer != nil) {
        Log(LOG_I, @"Stopping inactivity timer after becoming active again");
        [_inactivityTimer invalidate];
        _inactivityTimer = nil;
    }
}

// This fires when the home button is pressed
- (void)applicationDidEnterBackground:(UIApplication *)application {
    Log(LOG_I, @"Terminating stream immediately for backgrounding");

    if (_inactivityTimer != nil) {
        [_inactivityTimer invalidate];
        _inactivityTimer = nil;
    }
    
    [self returnToMainFrame];
}

#if !TARGET_OS_TV
- (void)showControllerTuning:(BOOL)movementOnly {
    [_streamView releaseTouchInputs];
    TouchControllerTuningController *editor=[[TouchControllerTuningController alloc] initWithStyle:UITableViewStyleGrouped];
    editor.movementOnly=movementOnly;
    editor.streamView=_streamView;
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:editor];
    nav.modalPresentationStyle=UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)showMovementSettings { [self showControllerTuning:YES]; }
- (void)showTouchAimSettings { [self showControllerTuning:NO]; }
#endif

#if !TARGET_OS_TV
- (void)showMNKBindingsPage:(NSUInteger)page {
    if ([_streamView getCurrentOscState] != OnScreenControlsLevelFull || !self.view.window) return;
    if (self.presentedViewController) {
        if ([self.presentedViewController isKindOfClass:UIAlertController.class] && page<8) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.15*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [self showMNKBindingsPage:page+1]; });
        }
        return;
    }
    [_streamView releaseTouchInputs];
    TouchMNKBindingsController *editor=[[TouchMNKBindingsController alloc] initWithStyle:UITableViewStyleGrouped];
    editor.streamView=_streamView;
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:editor];
    nav.modalPresentationStyle=UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)showMNKMovementSettings {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSString *key=@"MoonlightMNKMoveDeadZone";
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"MNK Movement Settings"
        message:@"Joystick dead zone: 0–80% of its radius. Default: 30%. Increase it if small finger movements trigger ZQSD/WASD. Diagonal filtering is always enabled."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *field){
        field.keyboardType=UIKeyboardTypeNumberPad;
        field.placeholder=@"Dead zone (%)";
        field.text=[([d objectForKey:key] ?: @30) stringValue];
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        [self->_streamView releaseTouchInputs];
        [d removeObjectForKey:key];
    }]];
    __weak UIAlertController *weakAlert=a;
    UIAlertAction *save=[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *value=weakAlert.textFields.firstObject.text;
        if (!value.length) return;
        NSScanner *scanner=[NSScanner scannerWithString:value];
        NSInteger percent=0;
        if ([scanner scanInteger:&percent] && scanner.isAtEnd && percent>=0 && percent<=80) {
            [self->_streamView releaseTouchInputs];
            [d setInteger:percent forKey:key];
        }
    }];
    [a addAction:save];
    // Keep Save disabled until a valid value is entered.
    UITextField *field=a.textFields.firstObject;
    [field addTarget:self action:@selector(validateMNKDeadZoneField:) forControlEvents:UIControlEventEditingChanged];
    [self presentViewController:a animated:YES completion:^{ [self validateMNKDeadZoneField:field]; }];
}
- (void)validateMNKDeadZoneField:(UITextField *)field {
    UIAlertController *a=(UIAlertController *)self.presentedViewController;
    if (![a isKindOfClass:UIAlertController.class] || a.textFields.firstObject!=field) return;
    NSScanner *scanner=[NSScanner scannerWithString:field.text ?: @""];
    NSInteger percent=0;
    a.actions.lastObject.enabled=[scanner scanInteger:&percent] && scanner.isAtEnd && percent>=0 && percent<=80;
}
- (void)showMNKSensitivity {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Mouse Sensitivity" message:@"Relative mouse movement multiplier (0.1–10). Default: 2.0 per axis." preferredStyle:UIAlertControllerStyleAlert];
    for (NSString *key in @[@"MoonlightMNKH",@"MoonlightMNKV"]) {
        [a addTextFieldWithConfigurationHandler:^(UITextField *field){ field.keyboardType=UIKeyboardTypeDecimalPad; field.placeholder=[key hasSuffix:@"H"]?@"Horizontal":@"Vertical"; field.text=[NSString stringWithFormat:@"%.2f",[d objectForKey:key]?[d doubleForKey:key]:2.0]; }];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){ [d removeObjectForKey:@"MoonlightMNKH"]; [d removeObjectForKey:@"MoonlightMNKV"]; }]];
    __weak UIAlertController *weakAlert=a;
    [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSArray *keys=@[@"MoonlightMNKH",@"MoonlightMNKV"];
        for (NSUInteger i=0;i<keys.count;i++) {
            NSString *text=[weakAlert.textFields[i].text stringByReplacingOccurrencesOfString:@"," withString:@"."];
            NSScanner *scanner=[NSScanner scannerWithString:text]; double value=0;
            if ([scanner scanDouble:&value] && scanner.isAtEnd && value>=0.1 && value<=10) [d setDouble:value forKey:keys[i]];
        }
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
#endif

- (void)edgeSwiped {
#if !TARGET_OS_TV
    if (_exitSwipeRecognizer.state != UIGestureRecognizerStateEnded || self.presentedViewController != nil) {
        return;
    }
    [_streamView releaseTouchInputs];
    BOOL mnk=[_streamView isMNKMode];
    BOOL full=[_streamView getCurrentOscState] == OnScreenControlsLevelFull;
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"Moonlight Touch"
        message:[NSString stringWithFormat:@"Input: %@. Streaming continues while this menu is open.%@",mnk?@"Mouse & Keyboard":@"Controller",full?@"":@" Select Full on-screen controls in Moonlight settings to enable MNK."]
        preferredStyle:UIAlertControllerStyleAlert];
    [menu addAction:[UIAlertAction actionWithTitle:@"Resume Game" style:UIAlertActionStyleCancel handler:nil]];
    if (full) {
        [menu addAction:[UIAlertAction actionWithTitle:(mnk?@"Switch to Controller":@"Switch to Mouse & Keyboard") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            [self->_streamView setMNKMode:!mnk];
        }]];
        [menu addAction:[UIAlertAction actionWithTitle:@"Edit HUD" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self->_streamView beginHUDEditing];
        }]];
    }
    if (mnk) {
        [menu addAction:[UIAlertAction actionWithTitle:@"Key Bindings" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.4*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [self showMNKBindingsPage:0]; });
        }]];
        [menu addAction:[UIAlertAction actionWithTitle:@"Mouse Sensitivity" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.4*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [self showMNKSensitivity]; });
        }]];
        [menu addAction:[UIAlertAction actionWithTitle:@"MNK Movement Settings" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.4*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [self showMNKMovementSettings]; });
        }]];
        BOOL azerty=[NSUserDefaults.standardUserDefaults boolForKey:@"MoonlightMNKAzerty"];
        [menu addAction:[UIAlertAction actionWithTitle:(azerty?@"Movement: ZQSD (switch to WASD)":@"Movement: WASD (switch to ZQSD)") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            [NSUserDefaults.standardUserDefaults setBool:!azerty forKey:@"MoonlightMNKAzerty"];
        }]];
    } else {
    if (full) [menu addAction:[UIAlertAction actionWithTitle:@"Controller Bindings" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.4*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [self showMNKBindingsPage:0]; });
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Sensibilité FPS" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self showTouchAimSettings]; });
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Déplacement manette" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self showMovementSettings]; });
    }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"Disconnect" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self returnToMainFrame];
    }]];
    [self presentViewController:menu animated:YES completion:nil];
#else
    [self returnToMainFrame];
#endif
}

- (void) connectionStarted {
    Log(LOG_I, @"Connection started");
    dispatch_async(dispatch_get_main_queue(), ^{
        // Leave the spinner spinning until it's obscured by
        // the first frame of video.
        self->_stageLabel.hidden = YES;
        self->_tipLabel.hidden = YES;
        
        [self->_streamView showOnScreenControls];
        
        [self->_controllerSupport connectionEstablished];
        
        if (self->_settings.statsOverlay) {
            self->_statsUpdateTimer = [NSTimer scheduledTimerWithTimeInterval:1.0f
                                                                       target:self
                                                                     selector:@selector(updateStatsOverlay)
                                                                     userInfo:nil
                                                                      repeats:YES];
        }
    });
}

- (void)connectionTerminated:(int)errorCode {
    Log(LOG_I, @"Connection terminated: %d", errorCode);
    
    unsigned int portFlags = LiGetPortFlagsFromTerminationErrorCode(errorCode);
    unsigned int portTestResults = LiTestClientConnectivity(CONN_TEST_SERVER, 443, portFlags);
    
    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        NSString* title;
        NSString* message;
        
        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
            title = @"Connection Error";
            message = @"Your device's network connection is blocking Moonlight. Streaming may not work while connected to this network.";
        }
        else {
            switch (errorCode) {
                case ML_ERROR_GRACEFUL_TERMINATION:
                    [self returnToMainFrame];
                    return;
                    
                case ML_ERROR_NO_VIDEO_TRAFFIC:
                    title = @"Connection Error";
                    message = @"No video received from host.";
                    if (portFlags != 0) {
                        char failingPorts[256];
                        LiStringifyPortFlags(portFlags, "\n", failingPorts, sizeof(failingPorts));
                        message = [message stringByAppendingString:[NSString stringWithFormat:@"\n\nCheck your firewall and port forwarding rules for port(s):\n%s", failingPorts]];
                    }
                    break;
                    
                case ML_ERROR_NO_VIDEO_FRAME:
                    title = @"Connection Error";
                    message = @"Your network connection isn't performing well. Reduce your video bitrate setting or try a faster connection.";
                    break;
                    
                case ML_ERROR_UNEXPECTED_EARLY_TERMINATION:
                case ML_ERROR_PROTECTED_CONTENT:
                    title = @"Connection Error";
                    message = @"Something went wrong on your host PC when starting the stream.\n\nMake sure you don't have any DRM-protected content open on your host PC. You can also try restarting your host PC.\n\nIf the issue persists, try reinstalling your GPU drivers and GeForce Experience.";
                    break;
                    
                case ML_ERROR_FRAME_CONVERSION:
                    title = @"Connection Error";
                    message = @"The host PC reported a fatal video encoding error.\n\nTry disabling HDR mode, changing the streaming resolution, or changing your host PC's display resolution.";
                    break;
                    
                default:
                {
                    NSString* errorString;
                    if (abs(errorCode) > 1000) {
                        // We'll assume large errors are hex values
                        errorString = [NSString stringWithFormat:@"%08X", (uint32_t)errorCode];
                    }
                    else {
                        // Smaller values will just be printed as decimal (probably errno.h values)
                        errorString = [NSString stringWithFormat:@"%d", errorCode];
                    }
                    
                    title = @"Connection Terminated";
                    message = [NSString stringWithFormat: @"The connection was terminated\n\nError code: %@", errorString];
                    break;
                }
            }
        }
        
        UIAlertController* conTermAlert = [UIAlertController alertControllerWithTitle:title
                                                                              message:message
                                                                       preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:conTermAlert];
        [conTermAlert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:conTermAlert animated:YES completion:nil];
    });

    [_streamMan stopStream];
}

- (void) stageStarting:(const char*)stageName {
    Log(LOG_I, @"Starting %s", stageName);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString* lowerCase = [NSString stringWithFormat:@"%s in progress...", stageName];
        NSString* titleCase = [[[lowerCase substringToIndex:1] uppercaseString] stringByAppendingString:[lowerCase substringFromIndex:1]];
        [self->_stageLabel setText:titleCase];
        [self->_stageLabel sizeToFit];
        self->_stageLabel.center = CGPointMake(self.view.frame.size.width / 2, self->_stageLabel.center.y);
    });
}

- (void) stageComplete:(const char*)stageName {
}

- (void) stageFailed:(const char*)stageName withError:(int)errorCode portTestFlags:(int)portTestFlags {
    Log(LOG_I, @"Stage %s failed: %d", stageName, errorCode);
    
    unsigned int portTestResults = LiTestClientConnectivity(CONN_TEST_SERVER, 443, portTestFlags);

    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        NSString* message = [NSString stringWithFormat:@"%s failed with error %d", stageName, errorCode];
        if (portTestFlags != 0) {
            char failingPorts[256];
            LiStringifyPortFlags(portTestFlags, "\n", failingPorts, sizeof(failingPorts));
            message = [message stringByAppendingString:[NSString stringWithFormat:@"\n\nCheck your firewall and port forwarding rules for port(s):\n%s", failingPorts]];
        }
        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
            message = [message stringByAppendingString:@"\n\nYour device's network connection is blocking Moonlight. Streaming may not work while connected to this network."];
        }
        
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Connection Failed"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:alert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
    
    [_streamMan stopStream];
}

- (void) launchFailed:(NSString*)message {
    Log(LOG_I, @"Launch failed: %@", message);
    
    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Connection Error"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:alert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
}

- (void)rumble:(unsigned short)controllerNumber lowFreqMotor:(unsigned short)lowFreqMotor highFreqMotor:(unsigned short)highFreqMotor {
    Log(LOG_I, @"Rumble on gamepad %d: %04x %04x", controllerNumber, lowFreqMotor, highFreqMotor);
    
    [_controllerSupport rumble:controllerNumber lowFreqMotor:lowFreqMotor highFreqMotor:highFreqMotor];
}

- (void) rumbleTriggers:(uint16_t)controllerNumber leftTrigger:(uint16_t)leftTrigger rightTrigger:(uint16_t)rightTrigger {
    Log(LOG_I, @"Trigger rumble on gamepad %d: %04x %04x", controllerNumber, leftTrigger, rightTrigger);
    
    [_controllerSupport rumbleTriggers:controllerNumber leftTrigger:leftTrigger rightTrigger:rightTrigger];
}

- (void) setMotionEventState:(uint16_t)controllerNumber motionType:(uint8_t)motionType reportRateHz:(uint16_t)reportRateHz {
    Log(LOG_I, @"Set motion state on gamepad %d: %02x %u Hz", controllerNumber, motionType, reportRateHz);
    
    [_controllerSupport setMotionEventState:controllerNumber motionType:motionType reportRateHz:reportRateHz];
}

- (void) setControllerLed:(uint16_t)controllerNumber r:(uint8_t)r g:(uint8_t)g b:(uint8_t)b {
    Log(LOG_I, @"Set controller LED on gamepad %d: l%02x%02x%02x", controllerNumber, r, g, b);
    
    [_controllerSupport setControllerLed:controllerNumber r:r g:g b:b];
}

- (void)connectionStatusUpdate:(int)status {
    Log(LOG_W, @"Connection status update: %d", status);

    // The stats overlay takes precedence over these warnings
    if (_statsUpdateTimer != nil) {
        return;
    }
    
    dispatch_async(dispatch_get_main_queue(), ^{
        switch (status) {
            case CONN_STATUS_OKAY:
                [self updateOverlayText:nil];
                break;
                
            case CONN_STATUS_POOR:
                if (self->_streamConfig.bitRate > 5000) {
                    [self updateOverlayText:@"Slow connection to PC\nReduce your bitrate"];
                }
                else {
                    [self updateOverlayText:@"Poor connection to PC"];
                }
                break;
        }
    });
}

- (void) updatePreferredDisplayMode:(BOOL)streamActive {
#if TARGET_OS_TV
    if (@available(tvOS 11.2, *)) {
        UIWindow* window = [[[UIApplication sharedApplication] delegate] window];
        AVDisplayManager* displayManager = [window avDisplayManager];
        
        // This logic comes from Kodi and MrMC
        if (streamActive) {
            int dynamicRange;
            
            if (LiGetCurrentHostDisplayHdrMode()) {
                dynamicRange = 2; // HDR10
            }
            else {
                dynamicRange = 0; // SDR
            }
            
            AVDisplayCriteria* displayCriteria = [[AVDisplayCriteria alloc] initWithRefreshRate:[_settings.framerate floatValue]
                                                                              videoDynamicRange:dynamicRange];
            displayManager.preferredDisplayCriteria = displayCriteria;
        }
        else {
            // Switch back to the default display mode
            displayManager.preferredDisplayCriteria = nil;
        }
    }
#endif
}

- (void) setHdrMode:(bool)enabled {
    Log(LOG_I, @"HDR is now: %s", enabled ? "active" : "inactive");
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updatePreferredDisplayMode:YES];
    });
}

- (void) videoContentShown {
    [_spinner stopAnimating];
    [self.view setBackgroundColor:[UIColor blackColor]];
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    // Dispose of any resources that can be recreated.
}

- (void)gamepadPresenceChanged {
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

- (void)mousePresenceChanged {
#if !TARGET_OS_TV
    if (@available(iOS 14.0, *)) {
        [self setNeedsUpdateOfPrefersPointerLocked];
    }
#endif
}

- (void) streamExitRequested {
    Log(LOG_I, @"Gamepad combo requested stream exit");
    
    [self returnToMainFrame];
}

- (void)userInteractionBegan {
    // Disable hiding home bar when user is interacting.
    // iOS will force it to be shown anyway, but it will
    // also discard our edges deferring system gestures unless
    // we willingly give up home bar hiding preference.
    _userIsInteracting = YES;
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

- (void)userInteractionEnded {
    // Enable home bar hiding again if conditions allow
    _userIsInteracting = NO;
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

#if !TARGET_OS_TV
// Require a confirmation when streaming to activate a system gesture
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
    return UIRectEdgeAll;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    if ([_controllerSupport getConnectedGamepadCount] > 0 &&
        [_streamView getCurrentOscState] == OnScreenControlsLevelOff &&
        _userIsInteracting == NO) {
        // Autohide the home bar when a gamepad is connected
        // and the on-screen controls are disabled. We can't
        // do this all the time because any touch on the display
        // will cause the home indicator to reappear, and our
        // preferredScreenEdgesDeferringSystemGestures will also
        // be suppressed (leading to possible errant exits of the
        // stream).
        return YES;
    }
    
    return NO;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (BOOL)prefersPointerLocked {
    // Pointer lock breaks the UIKit mouse APIs, which is a problem because
    // GCMouse is horribly broken on iOS 14.0 for certain mice. Only lock
    // the cursor if there is a GCMouse present.
    return [GCMouse mice].count > 0;
}
#endif

@end
