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
#if !TARGET_OS_TV
#import "MoonlightNeuralCoach.h"
#import "Utils.h"
#import "NeuralOverlayMath.h"
#endif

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
- (void)applyTouchProfileMode:(BOOL)mnk;
- (void)releaseTouchInputs;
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
    self.title=self.choosingKey ? (self.slot ? [NSString stringWithFormat:@"Bind %@",self.slot] : @"Add HUD button") : @"Key Bindings";
    if (self.choosingKey) {
        NSArray *existing=self.slot ? [self.streamView mnkBindingKeysForSlot:self.slot] : @[];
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
    BOOL ok=self.slot ? [self.streamView setMNKBindings:keys forSlot:self.slot] : [self.streamView addMNKButtonForKeys:keys];
    if (ok) [self.navigationController popViewControllerAnimated:YES];
    else [self showError:@"Could not save these keys. Check that MNK mode is active and that fewer than 8 extra buttons exist."];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.choosingKey ? 1 : 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.choosingKey) return [self.streamView mnkAvailableKeys].count;
    return section==0 ? [self.streamView mnkSlots].count : 2;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (self.choosingKey) return @"Select one or more keys, mouse buttons or wheel steps, then tap Save. Selected keys are held together until release; wheel steps fire once per press.";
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
        NSString *key=[self.streamView mnkAvailableKeys][indexPath.row];
        cell.textLabel.text=key;
        if ([self.selectedKeys containsObject:key]) cell.accessoryType=UITableViewCellAccessoryCheckmark;
    } else if (indexPath.section==0) {
        NSString *slot=[self.streamView mnkSlots][indexPath.row];
        cell.textLabel.text=slot;
        cell.detailTextLabel.text=[self.streamView mnkBindingNameForSlot:slot];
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
        NSArray *keys=[self.streamView mnkAvailableKeys];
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
        [a addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){ [self.streamView resetMNKBindings]; [self.tableView reloadData]; }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    if (indexPath.section==1) { [self addButton]; return; }
    NSArray *slots=[self.streamView mnkSlots];
    if (indexPath.row>=slots.count) return;
    [self openKeyPickerForSlot:slots[indexPath.row]];
}
- (void)addButton {
    if ([self.streamView mnkSlots].count>=22) { [self showError:@"Maximum of 8 extra buttons. Delete one to add another."]; return; }
    [self openKeyPickerForSlot:nil];
}
- (void)openKeyPickerForSlot:(NSString *)slot {
    TouchMNKBindingsController *picker=[[TouchMNKBindingsController alloc] initWithStyle:UITableViewStyleGrouped];
    picker.streamView=self.streamView; picker.choosingKey=YES; picker.slot=slot;
    [self.navigationController pushViewController:picker animated:YES];
}
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.choosingKey || indexPath.section!=0) return NO;
    NSArray *slots=[self.streamView mnkSlots];
    return indexPath.row<slots.count && [slots[indexPath.row] hasPrefix:@"Extra "];
}
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style!=UITableViewCellEditingStyleDelete || ![self tableView:tableView canEditRowAtIndexPath:indexPath]) return;
    NSString *slot=[self.streamView mnkSlots][indexPath.row];
    if ([self.streamView removeMNKButton:slot]) [tableView reloadData];
}
@end


static NSString *const TouchProfilesKey=@"MoonlightTouchProfiles1";
static NSString *const TouchAutoProfileKey=@"MoonlightTouchAutoProfile1";

static NSArray<NSString *> *TouchProfilePreferenceKeys(void) {
    NSMutableArray *keys=[@[@"TouchAimH",@"TouchAimV",@"TouchAimADS",@"TouchAimSmooth",
        @"TouchAimFloating",@"TouchAimAccel",@"TouchAimADSH",@"TouchAimADSV",@"TouchAimADSSmooth",
        @"TouchMoveSaturation",@"TouchMoveDeadZone",@"MoonlightMNKH",@"MoonlightMNKV",
        @"MoonlightMNKMoveDeadZone",@"MoonlightMNKAzerty",@"MoonlightTouchHUD1",
        @"MoonlightTouchMNKHUD1",@"MoonlightTouchMNKBindings1"] mutableCopy];
    for (NSString *slot in @[@"A",@"B",@"X",@"Y",@"Up",@"Down",@"Left",@"Right",@"LB",@"RB",@"LT",@"RT",@"L3",@"R3",@"Start",@"Select"])
        [keys addObject:[@"TouchDoubleTap." stringByAppendingString:slot]];
    return keys;
}
static NSArray<NSDictionary *> *TouchProfiles(void) {
    NSArray *stored=[NSUserDefaults.standardUserDefaults arrayForKey:TouchProfilesKey];
    NSMutableArray *valid=[NSMutableArray array];
    for (id p in stored) {
        if (![p isKindOfClass:NSDictionary.class]) continue;
        if (![p[@"id"] isKindOfClass:NSString.class] || ![p[@"name"] isKindOfClass:NSString.class] ||
            ![p[@"prefs"] isKindOfClass:NSDictionary.class] || ![p[@"controller"] isKindOfClass:NSDictionary.class] ||
            ![p[@"version"] isEqual:@1]) continue;
        [valid addObject:p];
    }
    return valid;
}
static NSDictionary *TouchFindProfile(NSString *identifier) {
    if (!identifier.length) return nil;
    for (NSDictionary *profile in TouchProfiles()) if ([profile[@"id"] isEqualToString:identifier]) return profile;
    return nil;
}
static NSDictionary *TouchStartupProfile(void) {
    return TouchFindProfile([NSUserDefaults.standardUserDefaults stringForKey:TouchAutoProfileKey]);
}
static NSDictionary *TouchCaptureProfile(NSString *identifier, NSString *name, ControllerSupport *support, StreamView *stream) {
    NSMutableDictionary *prefs=[NSMutableDictionary dictionary];
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    for (NSString *key in TouchProfilePreferenceKeys()) {
        id value=[d objectForKey:key];
        if (value) prefs[key]=value;
    }
    NSDictionary *state=@{
        @"right":@(support.touchRightPattern),@"rightStrength":@(support.touchPatternStrength),
        @"left":@(support.touchLeftPatternEnabled),@"realtime":@(support.touchRealtimeMovementEnabled),
        @"leftStrength":@(support.touchMovementStrength),@"interval":@(support.touchMovementIntervalMs),
        @"recoil":@(support.touchRecoilEnabled),@"recoilStrength":@(support.touchRecoilStrength),
        @"jitter":@(support.touchJitterEnabled),@"jitterStrength":@(support.touchJitterStrength)
    };
    return @{@"id":identifier,@"name":name,@"version":@1,@"prefs":prefs,@"controller":state,@"mnk":@([stream isMNKMode])};
}
static void TouchStoreProfile(NSDictionary *profile) {
    NSMutableArray *profiles=[TouchProfiles() mutableCopy];
    NSUInteger index=[profiles indexOfObjectPassingTest:^BOOL(NSDictionary *p, NSUInteger i, BOOL *stop){
        return [p[@"id"] isEqual:profile[@"id"]];
    }];
    if (index==NSNotFound) [profiles addObject:profile]; else profiles[index]=profile;
    [NSUserDefaults.standardUserDefaults setObject:profiles forKey:TouchProfilesKey];
}
static void TouchDeleteProfile(NSString *identifier) {
    NSMutableArray *profiles=[TouchProfiles() mutableCopy];
    NSIndexSet *matches=[profiles indexesOfObjectsPassingTest:^BOOL(NSDictionary *p, NSUInteger i, BOOL *stop){
        return [p[@"id"] isEqual:identifier];
    }];
    [profiles removeObjectsAtIndexes:matches];
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    [d setObject:profiles forKey:TouchProfilesKey];
    if ([[d stringForKey:TouchAutoProfileKey] isEqual:identifier]) [d removeObjectForKey:TouchAutoProfileKey];
}
static void TouchRestoreProfilePreferences(NSDictionary *profile) {
    if (!profile) return;
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSDictionary *prefs=profile[@"prefs"];
    for (NSString *key in TouchProfilePreferenceKeys()) {
        id value=prefs[key];
        BOOL layout=[key hasPrefix:@"MoonlightTouch"];
        if ((layout && [value isKindOfClass:NSDictionary.class]) ||
            (!layout && [value isKindOfClass:NSNumber.class])) [d setObject:value forKey:key];
        else [d removeObjectForKey:key];
    }
}
static NSInteger TouchProfileInt(NSDictionary *state, NSString *key, NSInteger fallback) {
    id value=state[key];
    return [value isKindOfClass:NSNumber.class]?[value integerValue]:fallback;
}
static void TouchRestoreProfileController(NSDictionary *profile, ControllerSupport *support, StreamView *stream) {
    if (!profile) return;
    // Loading never restores pressed buttons or sends synthetic inputs while
    // the settings are open. Availability is restored by the normal stream lifecycle.
    [support setTouchPatternAvailable:NO];
    [stream releaseTouchInputs];
    [stream applyTouchProfileMode:[profile[@"mnk"] boolValue]];
    NSDictionary *c=profile[@"controller"];
    BOOL realtime=TouchProfileInt(c,@"realtime",0)!=0;
    [support configureTouchRealtimeMovementEnabled:NO];
    [support configureTouchMovementEnabled:!realtime && TouchProfileInt(c,@"left",0)!=0
        strength:TouchProfileInt(c,@"leftStrength",60) intervalMs:TouchProfileInt(c,@"interval",500)];
    [support configureTouchRealtimeMovementEnabled:realtime];
    [support configureTouchPatternsRight:TouchProfileInt(c,@"right",0)
        left:support.touchLeftPatternEnabled strength:TouchProfileInt(c,@"rightStrength",5)];
    [support configureTouchRecoil:TouchProfileInt(c,@"recoil",0)!=0 strength:TouchProfileInt(c,@"recoilStrength",5)
        jitter:TouchProfileInt(c,@"jitter",0)!=0 intensity:TouchProfileInt(c,@"jitterStrength",3)];
}

typedef NS_ENUM(NSInteger, TouchMenuPage) {
    TouchMenuHome, TouchMenuAim, TouchMenuMovement, TouchMenuPatterns, TouchMenuMouse, TouchMenuButtons, TouchMenuProfiles, TouchMenuProfile, TouchMenuNeural
};

// A separate checklist keeps edits local until Enregistrer is tapped.
@interface TouchNeuralPCKeysController : UITableViewController
@property(nonatomic) BOOL recoil;
@property(nonatomic,strong) MoonlightNeuralCoach *neuralCoach;
@property(nonatomic,strong) NSMutableSet<NSNumber *> *selectedKeys;
@property(nonatomic,copy) NSArray<NSArray<NSNumber *> *> *groups;
@end

@implementation TouchNeuralPCKeysController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=self.recoil?@"Touche de recul":@"Touches Suivre";
    self.groups=@[
        @[@1,@2,@4,@5,@6],
        @[@0x70,@0x71,@0x72,@0x73,@0x74,@0x75,@0x76,@0x77,@0x78,@0x79,@0x7a,@0x7b],
        @[@0xa0,@0xa1,@0xa2,@0xa3,@0xa4,@0xa5]];
    NSNumber *button=[NSUserDefaults.standardUserDefaults objectForKey:@"NeuralRecoilKey"] ?: @1;
    self.selectedKeys=[NSMutableSet setWithArray:self.recoil ? @[button] : [self.neuralCoach pcFollowKeys]];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"Enregistrer" style:UIBarButtonItemStyleDone target:self action:@selector(savePCKeys)];
    self.tableView.backgroundColor=[UIColor colorWithWhite:.075 alpha:1];
    self.tableView.separatorColor=[UIColor colorWithWhite:.23 alpha:1];
    [self refreshSelection];
}
- (void)refreshSelection {
    NSUInteger limit=self.recoil ? 1 : [MoonlightNeuralCoach pcFollowKeyLimit];
    self.navigationItem.prompt=[NSString stringWithFormat:@"%lu/%lu sélectionnées%@",(unsigned long)self.selectedKeys.count,(unsigned long)limit,self.selectedKeys.count==limit?@" · limite atteinte":@""];
    [self.tableView reloadData];
}
- (void)savePCKeys {
    if (self.recoil) {
        [NSUserDefaults.standardUserDefaults setObject:self.selectedKeys.anyObject forKey:@"NeuralRecoilKey"];
        [self.navigationController popViewControllerAnimated:YES];
    } else if ([self.neuralCoach setPCFollowKeys:self.selectedKeys.allObjects])
        [self.navigationController popViewControllerAnimated:YES];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.groups.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.groups[section].count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"Souris",@"Touches de fonction",@"Modificateurs"][section];
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (self.recoil) return section==0 ? @"Maintiens cette touche pour activer le recul, avec ou sans suivi." : nil;
    return section==0?@"Maintenir une touche cochée suffit. Relâche toutes les touches cochées pour arrêter. Aucune sélection = suivi tactile uniquement.":nil;
}
- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:UITableViewHeaderFooterView.class])
        ((UITableViewHeaderFooterView *)view).textLabel.textColor=[UIColor colorWithWhite:.75 alpha:1];
}
- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:UITableViewHeaderFooterView.class])
        ((UITableViewHeaderFooterView *)view).textLabel.textColor=[UIColor colorWithWhite:.75 alpha:1];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"PCFollowKey"];
    if (!cell) cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"PCFollowKey"];
    NSNumber *key=self.groups[indexPath.section][indexPath.row];
    BOOL chosen=[self.selectedKeys containsObject:key];
    BOOL enabled=self.recoil || chosen || self.selectedKeys.count<[MoonlightNeuralCoach pcFollowKeyLimit];
    cell.backgroundColor=[UIColor colorWithWhite:.12 alpha:1];
    cell.textLabel.text=[MoonlightNeuralCoach pcFollowLabelForKey:key.unsignedIntegerValue];
    cell.textLabel.textColor=enabled?UIColor.whiteColor:[UIColor colorWithWhite:.5 alpha:1];
    cell.tintColor=[UIColor colorWithRed:.35 green:.74 blue:1 alpha:1];
    cell.accessoryType=chosen?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
    cell.selectionStyle=enabled?UITableViewCellSelectionStyleDefault:UITableViewCellSelectionStyleNone;
    cell.accessibilityTraits=UIAccessibilityTraitButton|(chosen?UIAccessibilityTraitSelected:0)|(enabled?0:UIAccessibilityTraitNotEnabled);
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSNumber *key=self.groups[indexPath.section][indexPath.row];
    if (self.recoil) self.selectedKeys=[NSMutableSet setWithObject:key];
    else if ([self.selectedKeys containsObject:key]) [self.selectedKeys removeObject:key];
    else if (self.selectedKeys.count<[MoonlightNeuralCoach pcFollowKeyLimit]) [self.selectedKeys addObject:key];
    [self refreshSelection];
}
@end

// A normal scrollable settings screen, not an alert. Every control updates
// the existing setting in place. Navigation and dismissal are explicit.
@interface TouchStreamSettingsController : UITableViewController
@property (nonatomic) TouchMenuPage page;
@property (nonatomic, weak) StreamView *streamView;
@property (nonatomic, strong) ControllerSupport *support;
@property (nonatomic, copy) void (^finish)(NSString *action);
@property (nonatomic, strong) NSArray<NSDictionary *> *sections;
@property (nonatomic, copy) NSString *profileID;
@property (nonatomic, copy) NSString *profileStatus;
@property (nonatomic, strong) MoonlightNeuralCoach *neuralCoach;
@end

// The menu and the stream controller must agree on every analysis action.
static BOOL NeuralIsDetectionAction(NSString *action) {
    return [action isEqualToString:@"neuralHybrid"] || [action isEqualToString:@"neuralHybridAdaptive"] || [action isEqualToString:@"neuralHybridLatest"] || [action isEqualToString:@"neuralDetect30"] ||
           [action isEqualToString:@"neuralDetect15"] || [action isEqualToString:@"neuralDetect60"] ||
           [action isEqualToString:@"neuralTrack30"] || [action isEqualToString:@"neuralRelative30"];
}

@implementation TouchStreamSettingsController

- (NSDictionary *)item:(NSString *)key title:(NSString *)title detail:(NSString *)detail kind:(NSString *)kind {
    return @{@"key":key,@"title":title,@"detail":detail ?: @"",@"kind":kind};
}
- (NSDictionary *)slider:(NSString *)key title:(NSString *)title detail:(NSString *)detail min:(double)lo max:(double)hi step:(double)step fallback:(double)fallback unit:(NSString *)unit {
    return @{@"key":key,@"title":title,@"detail":detail ?: @"",@"kind":@"slider",@"min":@(lo),@"max":@(hi),@"step":@(step),@"fallback":@(fallback),@"unit":unit};
}
- (NSDictionary *)group:(NSString *)title rows:(NSArray *)rows {
    return @{@"title":title,@"rows":rows};
}
- (BOOL)fullHUD { return [self.streamView getCurrentOscState]==OnScreenControlsLevelFull; }
- (NSArray *)buildSections {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    if (self.page==TouchMenuHome) {
        BOOL mnk=[self.streamView isMNKMode], full=[self fullHUD];
        NSMutableArray *main=[NSMutableArray array];
        if (full) {
            [main addObject:[self item:@"mode" title:@"Mode de contrôle" detail:@"Manette ou clavier / souris." kind:@"mode"]];
            [main addObject:[self item:@"hud" title:@"Modifier le HUD" detail:@"Position, taille et transparence des boutons." kind:@"link"]];
        }
        if (mnk) {
            [main addObject:[self item:@"bindings" title:@"Touches et raccourcis" detail:@"Modifier les actions des boutons." kind:@"link"]];
            [main addObject:[self item:@"mouse" title:@"Souris et déplacements" detail:@"Sensibilité, zone morte et disposition du clavier." kind:@"link"]];
        } else {
            [main addObject:[self item:@"aim" title:@"Sensibilité de la caméra" detail:@"Visée, fluidité et accélération." kind:@"link"]];
            [main addObject:[self item:@"move" title:@"Joystick de déplacement" detail:@"Zone morte et vitesse maximale." kind:@"link"]];
            if (full) {
                [main addObject:[self item:@"patterns" title:@"Assistances tactiles" detail:@"Réglages des sticks virtuels." kind:@"link"]];
                [main addObject:[self item:@"buttons" title:@"Activation des boutons" detail:@"Simple appui ou double tap, bouton par bouton." kind:@"link"]];
            }
        }
        if (full) [main addObject:[self item:@"profiles" title:@"Profils" detail:@"Sauvegarder et charger tes configurations." kind:@"link"]];
        return @[[self group:@"Contrôles" rows:main],
                 [self group:@"Moonlight Neural" rows:@[[self item:@"neural" title:@"Suivi et détection" detail:@"Caméra 3D, curseur et raccourcis PC." kind:@"link"]]],
                 [self group:@"Session" rows:@[[self item:@"disconnect" title:@"Déconnexion" detail:@"Arrêter le streaming." kind:@"danger"]]]];
    }
    if (self.page==TouchMenuNeural) {
        return @[
            [self group:@"Prévision · détection et suivi 3D" rows:@[
                [self slider:@"NeuralVisualForecastMS" title:@"Anticipation" detail:@"La vitesse de la cible pilote la souris entre les images. À 0 ms, suivi sans anticipation." min:0 max:150 step:10 fallback:50 unit:@" ms"],
                [self slider:@"NeuralCameraCounts" title:@"Compensation caméra" detail:@"Estimation en unités de souris pour traverser l’image. 0 désactive la compensation." min:0 max:4000 step:50 fallback:1000 unit:@" unités"],
                [self slider:@"NeuralCameraDelay" title:@"Délai caméra" detail:@"Temps estimé entre une commande et son effet visible sur le flux." min:0 max:150 step:5 fallback:35 unit:@" ms"]]],
            [self group:@"Source vidéo · bêta" rows:@[
                [self item:@"neuralDirectToggle" title:[NSUserDefaults.standardUserDefaults boolForKey:@"NeuralDirectDecoder"]?@"Décodeur direct : activé au prochain stream":@"Décodeur direct : désactivé" detail:@"VideoToolbox local (H.264 / HEVC SDR). Déconnecte puis reconnecte le stream pour appliquer. ReplayKit reste disponible." kind:@"link"]]],
            [self group:@"Zone de détection" rows:@[
                [self slider:@"NeuralCircleDiameter" title:@"Diamètre du cercle" detail:@"Cercle centré sur la vidéo. Seuls les objets dont le centre est dans le cercle sont retenus." min:10 max:100 step:5 fallback:60 unit:@" %"]]],
            [self group:@"Test du curseur (bureau)" rows:@[
                [self item:@"neuralTrack30" title:@"Suivi du curseur absolu" detail:@"Pour le bureau : direct jusqu’à 60 i/s ou ReplayKit 30 i/s. Maintiens Suivre. Aucun clic." kind:@"link"]]],
            [self group:@"Démo 3D personnelle · caméra relative" rows:@[
                [self item:@"neuralRelative30" title:@"Activer le suivi relatif 3D" detail:@"Lance la détection Core ML et le suivi à la souris. Maintiens Suivre ou une touche PC." kind:@"link"],
                [self slider:@"NeuralRelativeMaxStep" title:@"Déplacement maximal" detail:@"Avec anticipation, 16 correspond à 960 unités/s maximum par axe." min:1 max:NeuralRelativeMaxStepLimit step:1 fallback:16 unit:@" unités"],
                [self slider:@"NeuralRelativeGain" title:@"Réactivité" detail:@"Augmente la correction pour un même écart. Garde la limite de déplacement." min:100 max:400 step:25 fallback:200 unit:@" %"],
                [self slider:@"NeuralRelativeSmoothing" title:@"Lissage" detail:@"Plus élevé = mouvement plus progressif, mais plus lent à réagir." min:0 max:90 step:5 fallback:50 unit:@" %"]]],
            [self group:@"Recul indépendant" rows:@[
                [self item:@"NeuralRecoilEnabled" title:@"Activer le recul" detail:@"Maintiens la touche de recul pour déplacer la souris, même sans suivi ni détection. Relâche pour arrêter." kind:@"switch"],
                [self slider:@"NeuralRecoilRate" title:@"Correction verticale" detail:@"Positif vers le bas, négatif vers le haut. Zéro coupe le mouvement." min:-600 max:600 step:10 fallback:120 unit:@" unités/s"]]],
            [self group:@"Détection clavier et souris · PC" rows:@[
                [self item:@"neuralM2Pair" title:@"Associer le PC" detail:[self.neuralCoach isM2BridgeConfigured]?[NSString stringWithFormat:@"Hôte %@ configuré pour cette session. Association active pour cette session Sunshine.",[self.neuralCoach m2BridgeHost]]:@"Association manuelle de secours. Avec Sunshine configuré, le PIN apparaît au lancement du flux." kind:@"link"],
                [self item:@"neuralPCKey" title:@"Touches Suivre" detail:[NSString stringWithFormat:@"%@ · jusqu’à %lu touches, une seule suffit. La même touche peut aussi activer le recul.",[self.neuralCoach pcFollowKeyLabel],(unsigned long)[MoonlightNeuralCoach pcFollowKeyLimit]] kind:@"link"],
                [self item:@"recoilKey" title:@"Touche de recul" detail:[MoonlightNeuralCoach pcFollowLabelForKey:([d objectForKey:@"NeuralRecoilKey"]?[d integerForKey:@"NeuralRecoilKey"]:1)] kind:@"link"],
                [self item:@"neuralM2Clear" title:@"Oublier le PC" detail:@"Désactive la liaison et oublie la clé de cette session." kind:@"link"]]],
            [self group:@"Session" rows:@[
                [self item:@"neuralStop" title:@"Arrêter le suivi" detail:@"Arrête la détection et la capture. Le recul reste disponible." kind:@"danger"]]],
            [self group:@"Diagnostic" rows:@[[self item:@"neuralReport" title:@"Mesures de la session" detail:[self.neuralCoach report] kind:@"info"]]],
        ];
    }
    if (self.page==TouchMenuProfiles) {
        NSMutableArray *rows=[NSMutableArray array];
        NSString *automatic=[d stringForKey:TouchAutoProfileKey];
        for (NSDictionary *p in TouchProfiles()) {
            BOOL autoLoad=[p[@"id"] isEqual:automatic];
            [rows addObject:[self item:[@"profile:" stringByAppendingString:p[@"id"]] title:p[@"name"]
                detail:autoLoad?@"Chargement automatique activé":@"Configuration enregistrée" kind:@"link"]];
        }
        if (rows.count<12) [rows addObject:[self item:@"newProfile" title:@"+ Nouveau profil" detail:@"Enregistrer les réglages actuels." kind:@"link"]];
        return @[[self group:@"Mes profils" rows:rows]];
    }
    if (self.page==TouchMenuProfile) {
        NSDictionary *profile=TouchFindProfile(self.profileID);
        if (!profile) return @[];
        return @[
            [self group:@"Configuration" rows:@[
                [self item:@"loadProfile" title:@"Charger ce profil" detail:@"Appliquer les réglages enregistrés maintenant." kind:@"link"],
                [self item:@"saveProfile" title:@"Mettre à jour la sauvegarde" detail:@"Remplacer ce profil par les réglages actuels." kind:@"link"],
                [self item:@"autoProfile" title:@"Chargement automatique" detail:@"Restaurer ce profil au début de chaque session." kind:@"switch"]]],
            [self group:@"Gestion" rows:@[
                [self item:@"renameProfile" title:@"Renommer" detail:nil kind:@"link"],
                [self item:@"deleteProfile" title:@"Supprimer le profil" detail:nil kind:@"danger"]]]
        ];
    }
    if (self.page==TouchMenuPatterns) {
        return @[
            [self group:@"Stick gauche" rows:@[
                [self item:@"leftEnabled" title:@"Déplacement continu" detail:@"Alterne les directions par intervalle." kind:@"switch"],
                [self item:@"realtimeEnabled" title:@"Continu – temps réel" detail:@"Mouvement progressif autonome, sans appui. Remplace le mode par intervalle." kind:@"switch"],
                [self slider:@"leftInterval" title:@"Intervalle" detail:@"Durée de chaque direction." min:100 max:3000 step:50 fallback:500 unit:@" ms"],
                [self slider:@"leftStrength" title:@"Vitesse" detail:@"Inclinaison du joystick gauche virtuel." min:1 max:100 step:1 fallback:60 unit:@" %"]]],
            [self group:@"Stick droit" rows:@[
                [self item:@"rightMode" title:@"Motif" detail:@"Actif uniquement avec LT ou RT." kind:@"pattern"],
                [self slider:@"rightStrength" title:@"Intensité" detail:@"Amplitude du stick droit." min:1 max:20 step:1 fallback:5 unit:@" %"]]],
            [self group:@"Contrôle du recul (RT)" rows:@[
                [self item:@"recoilEnabled" title:@"Compensation verticale" detail:@"Correction vers le bas uniquement pendant le tir." kind:@"switch"],
                [self slider:@"recoilStrength" title:@"Intensité du recul" detail:@"Amplitude de la correction verticale. À adapter à ton jeu." min:0 max:30 step:1 fallback:5 unit:@" %"],
                [self item:@"jitterEnabled" title:@"Jitter" detail:@"Oscillation horizontale pendant le tir." kind:@"switch"],
                [self slider:@"jitterStrength" title:@"Intensité du jitter" detail:@"Amplitude de l'oscillation, indépendante du recul." min:0 max:20 step:1 fallback:3 unit:@" %"]]],
            [self group:@"Session" rows:@[[self item:@"disablePatterns" title:@"Tout désactiver" detail:@"Désactivées au début de la session, sauf si un profil automatique les restaure." kind:@"danger"]]]
        ];
    }
    if (self.page==TouchMenuButtons) {
        NSMutableArray *rows=[NSMutableArray array];
        NSArray *slots=@[@"A",@"B",@"X",@"Y",@"Up",@"Down",@"Left",@"Right",@"LB",@"RB",@"LT",@"RT",@"L3",@"R3",@"Start",@"Select"];
        NSArray *titles=@[@"A",@"B",@"X",@"Y",@"Croix : haut",@"Croix : bas",@"Croix : gauche",@"Croix : droite",@"LB (L1)",@"RB (R1)",@"LT (L2)",@"RT (R2)",@"L3",@"R3",@"Start",@"Select"];
        for (NSUInteger i=0;i<slots.count;i++) {
            [rows addObject:[self item:[@"TouchDoubleTap." stringByAppendingString:slots[i]]
                title:titles[i] detail:nil kind:@"switch"]];
        }
        return @[[self group:@"Double tap par bouton" rows:rows],
                 [self group:@"Réinitialisation" rows:@[[self item:@"resetButtons" title:@"Tout remettre en appui simple" detail:nil kind:@"danger"]]]];
    }
    if (self.page==TouchMenuAim) {
        double h=[d objectForKey:@"TouchAimH"]?[d doubleForKey:@"TouchAimH"]:60;
        double v=[d objectForKey:@"TouchAimV"]?[d doubleForKey:@"TouchAimV"]:40;
        double ads=[d objectForKey:@"TouchAimADS"]?[d doubleForKey:@"TouchAimADS"]:30;
        double smooth=[d objectForKey:@"TouchAimSmooth"]?[d doubleForKey:@"TouchAimSmooth"]:15;
        return @[
            [self group:@"Caméra" rows:@[
                [self item:@"TouchAimFloating" title:@"Joystick flottant" detail:@"Désactivé : visée par glissement du doigt." kind:@"switch"],
                [self slider:@"TouchAimH" title:@"Sensibilité horizontale" detail:@"Gauche et droite." min:0 max:100 step:1 fallback:60 unit:@" %"],
                [self slider:@"TouchAimV" title:@"Sensibilité verticale" detail:@"Haut et bas." min:0 max:100 step:1 fallback:40 unit:@" %"],
                [self slider:@"TouchAimSmooth" title:@"Fluidité" detail:@"Lissage des mouvements de caméra." min:0 max:100 step:1 fallback:15 unit:@" %"],
                [self slider:@"TouchAimAccel" title:@"Accélération" detail:@"Réponse aux glissements rapides." min:0 max:100 step:1 fallback:10 unit:@" %"]]],
            [self group:@"Visée (LT)" rows:@[
                [self slider:@"TouchAimADSH" title:@"Sensibilité horizontale" detail:@"Lorsque tu vises." min:0 max:100 step:1 fallback:h*ads/100 unit:@" %"],
                [self slider:@"TouchAimADSV" title:@"Sensibilité verticale" detail:@"Lorsque tu vises." min:0 max:100 step:1 fallback:v*ads/100 unit:@" %"],
                [self slider:@"TouchAimADSSmooth" title:@"Fluidité en visée" detail:@"Lissage lorsque tu maintiens LT." min:0 max:100 step:1 fallback:smooth unit:@" %"]]],
            [self group:@"Réinitialisation" rows:@[[self item:@"resetAim" title:@"Rétablir les valeurs par défaut" detail:nil kind:@"danger"]]]
        ];
    }
    if (self.page==TouchMenuMovement) {
        return @[
            [self group:@"Joystick gauche" rows:@[
                [self slider:@"TouchMoveSaturation" title:@"Distance pour atteindre la vitesse maximale" detail:@"Plus bas : moins de distance à parcourir avec le pouce." min:30 max:100 step:1 fallback:55 unit:@" %"],
                [self slider:@"TouchMoveDeadZone" title:@"Zone morte" detail:@"Évite les déplacements involontaires." min:0 max:20 step:1 fallback:5 unit:@" %"]]],
            [self group:@"Réinitialisation" rows:@[[self item:@"resetMove" title:@"Rétablir les valeurs par défaut" detail:nil kind:@"danger"]]]
        ];
    }
    return @[
        [self group:@"Souris" rows:@[
            [self slider:@"MoonlightMNKH" title:@"Sensibilité horizontale" detail:@"Multiplicateur gauche / droite." min:.1 max:10 step:.1 fallback:2 unit:@"×"],
            [self slider:@"MoonlightMNKV" title:@"Sensibilité verticale" detail:@"Multiplicateur haut / bas." min:.1 max:10 step:.1 fallback:2 unit:@"×"]]],
        [self group:@"Déplacements" rows:@[
            [self slider:@"MoonlightMNKMoveDeadZone" title:@"Zone morte" detail:@"Ignore les petits mouvements du joystick." min:0 max:80 step:1 fallback:30 unit:@" %"],
            [self item:@"MoonlightMNKAzerty" title:@"Clavier AZERTY (ZQSD)" detail:@"Désactivé : QWERTY (WASD)." kind:@"switch"]]],
        [self group:@"Réinitialisation" rows:@[[self item:@"resetMouse" title:@"Rétablir les valeurs par défaut" detail:nil kind:@"danger"]]]
    ];
}
- (void)reloadPage {
    self.sections=[self buildSections];
    if (self.page==TouchMenuProfile) self.title=TouchFindProfile(self.profileID)[@"name"] ?: @"Profil";
    [self.tableView reloadData];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@[@"Moonlight Touch",@"Sensibilité",@"Déplacement",@"Assistances tactiles",@"Clavier / souris",@"Activation des boutons",@"Profils",@"Profil",@"Moonlight Neural"][self.page];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"Reprendre" style:UIBarButtonItemStyleDone target:self action:@selector(resume)];
    self.navigationItem.backBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"Retour" style:UIBarButtonItemStylePlain target:nil action:nil];
    self.tableView.rowHeight=UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight=78;
    self.tableView.backgroundColor=[UIColor colorWithWhite:.075 alpha:1];
    self.tableView.separatorColor=[UIColor colorWithWhite:.23 alpha:1];
    self.tableView.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;
    if (@available(iOS 11.0,*)) self.tableView.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentAutomatic;
    [self reloadPage];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadPage];
}
- (void)resume { if (self.finish) self.finish(@"resume"); }

- (void)openProfile:(NSString *)identifier {
    if (!TouchFindProfile(identifier)) return;
    TouchStreamSettingsController *next=[[TouchStreamSettingsController alloc] initWithStyle:UITableViewStyleGrouped];
    next.page=TouchMenuProfile; next.profileID=identifier;
    next.support=self.support; next.streamView=self.streamView; next.finish=self.finish;
    [self.navigationController pushViewController:next animated:YES];
}
- (void)editProfileName:(NSString *)identifier {
    NSDictionary *existing=TouchFindProfile(identifier);
    if (!existing && TouchProfiles().count>=12) return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:existing?@"Renommer le profil":@"Nouveau profil"
        message:@"Choisis un nom." preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *field){
        field.placeholder=@"Ex. FPS, Bureau, Profil 1";
        field.text=existing[@"name"] ?: [NSString stringWithFormat:@"Profil %lu",(unsigned long)TouchProfiles().count+1];
        field.clearButtonMode=UITextFieldViewModeWhileEditing;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert=a;
    [a addAction:[UIAlertAction actionWithTitle:@"Enregistrer" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *name=[weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!name.length) return;
        if (name.length>40) name=[name substringToIndex:40];
        if (existing) {
            NSMutableDictionary *p=[existing mutableCopy]; p[@"name"]=name;
            TouchStoreProfile(p);
            [self reloadPage];
        } else if (TouchProfiles().count<12) {
            NSString *newID=NSUUID.UUID.UUIDString;
            TouchStoreProfile(TouchCaptureProfile(newID,name,self.support,self.streamView));
            [self reloadPage];
        }
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)performProfileAction:(NSString *)key {
    NSDictionary *profile=TouchFindProfile(self.profileID);
    if (!profile) return;
    if ([key isEqualToString:@"loadProfile"]) {
        [self.support setTouchPatternAvailable:NO];
        [self.streamView releaseTouchInputs];
        TouchRestoreProfilePreferences(profile);
        TouchRestoreProfileController(profile,self.support,self.streamView);
        self.profileStatus=@"Profil chargé. Appuie sur Reprendre pour revenir au jeu.";
        [self reloadPage];
    } else if ([key isEqualToString:@"saveProfile"]) {
        TouchStoreProfile(TouchCaptureProfile(self.profileID,profile[@"name"],self.support,self.streamView));
        self.profileStatus=@"Sauvegarde mise à jour.";
        [self reloadPage];
    } else if ([key isEqualToString:@"renameProfile"]) {
        [self editProfileName:self.profileID];
    } else if ([key isEqualToString:@"deleteProfile"]) {
        UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Supprimer ce profil ?" message:@"Les réglages actuels de la manette ne seront pas modifiés." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Supprimer" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
            TouchDeleteProfile(self.profileID);
            [self.navigationController popViewControllerAnimated:YES];
        }]];
        [self presentViewController:a animated:YES completion:nil];
    }
}

- (void)openPage:(TouchMenuPage)page {
    TouchStreamSettingsController *next=[[TouchStreamSettingsController alloc] initWithStyle:UITableViewStyleGrouped];
    next.page=page; next.support=self.support; next.streamView=self.streamView; next.finish=self.finish; next.neuralCoach=self.neuralCoach;
    [self.navigationController pushViewController:next animated:YES];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self.sections[section][@"rows"] count]; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return self.sections[section][@"title"]; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (self.page==TouchMenuHome && section==0) return @"Les réglages s'appliquent immédiatement. Le streaming reste connecté.";
    if (self.page==TouchMenuProfiles && section==0) return @"Profils stockés sur cet appareil. Tu peux en créer jusqu'à 12. Un seul profil peut être chargé automatiquement.";
    if (self.page==TouchMenuProfile && section==0) return self.profileStatus ?: @"Le profil est une sauvegarde indépendante. Mets-le à jour après avoir modifié tes réglages.";
    if (self.page==TouchMenuPatterns && section==0) return @"Les deux modes gauche sont exclusifs. À utiliser dans les jeux qui autorisent ces entrées. Suspendus pendant les réglages.";
    if (self.page==TouchMenuButtons && section==0) return @"ON : premier appui ignoré, deuxième appui dans les 300 ms. OFF : appui simple. Maintien possible au deuxième appui.";
    return nil;
}
- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:UITableViewHeaderFooterView.class]) ((UITableViewHeaderFooterView *)view).textLabel.textColor=[UIColor colorWithWhite:.73 alpha:1];
}
- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:UITableViewHeaderFooterView.class]) ((UITableViewHeaderFooterView *)view).textLabel.textColor=[UIColor colorWithWhite:.72 alpha:1];
}
- (NSDictionary *)rowForKey:(NSString *)key {
    for (NSDictionary *section in self.sections) for (NSDictionary *row in section[@"rows"]) if ([row[@"key"] isEqualToString:key]) return row;
    return nil;
}
- (double)valueForRow:(NSDictionary *)row {
    NSString *key=row[@"key"];
    if ([key isEqualToString:@"autoProfile"]) return [[NSUserDefaults.standardUserDefaults stringForKey:TouchAutoProfileKey] isEqual:self.profileID];
    if ([key isEqualToString:@"leftEnabled"]) return self.support.touchLeftPatternEnabled;
    if ([key isEqualToString:@"realtimeEnabled"]) return self.support.touchRealtimeMovementEnabled;
    if ([key isEqualToString:@"leftInterval"]) return self.support.touchMovementIntervalMs;
    if ([key isEqualToString:@"leftStrength"]) return self.support.touchMovementStrength;
    if ([key isEqualToString:@"rightStrength"]) return self.support.touchPatternStrength;
    if ([key isEqualToString:@"rightMode"]) return self.support.touchRightPattern;
    if ([key isEqualToString:@"recoilEnabled"]) return self.support.touchRecoilEnabled;
    if ([key isEqualToString:@"recoilStrength"]) return self.support.touchRecoilStrength;
    if ([key isEqualToString:@"jitterEnabled"]) return self.support.touchJitterEnabled;
    if ([key isEqualToString:@"jitterStrength"]) return self.support.touchJitterStrength;
    if ([key isEqualToString:@"mode"]) return [self.streamView isMNKMode];
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    return [d objectForKey:key]?[d doubleForKey:key]:[row[@"fallback"] doubleValue];
}
- (NSString *)displayValue:(double)value row:(NSDictionary *)row {
    return [NSString stringWithFormat:[row[@"step"] doubleValue]<1?@"%.1f%@":@"%.0f%@",value,row[@"unit"] ?: @""];
}
- (void)setValue:(double)value key:(NSString *)key {
    ControllerSupport *support=self.support;
    if ([key isEqualToString:@"autoProfile"]) {
        NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
        if (value>0 && TouchFindProfile(self.profileID)) [d setObject:self.profileID forKey:TouchAutoProfileKey];
        else if ([[d stringForKey:TouchAutoProfileKey] isEqual:self.profileID]) [d removeObjectForKey:TouchAutoProfileKey];
    } else if ([key isEqualToString:@"leftEnabled"]) {
        [support configureTouchMovementEnabled:value>0 strength:support.touchMovementStrength intervalMs:support.touchMovementIntervalMs];
        [self reloadPage];
    } else if ([key isEqualToString:@"realtimeEnabled"]) {
        [support configureTouchRealtimeMovementEnabled:value>0];
        [self reloadPage];
    }
    else if ([key isEqualToString:@"leftInterval"]) [support configureTouchMovementEnabled:support.touchLeftPatternEnabled strength:support.touchMovementStrength intervalMs:(NSInteger)value];
    else if ([key isEqualToString:@"leftStrength"]) [support configureTouchMovementEnabled:support.touchLeftPatternEnabled strength:(NSInteger)value intervalMs:support.touchMovementIntervalMs];
    else if ([key isEqualToString:@"rightStrength"]) [support configureTouchPatternsRight:support.touchRightPattern left:support.touchLeftPatternEnabled strength:(NSInteger)value];
    else if ([key isEqualToString:@"rightMode"]) [support configureTouchPatternsRight:(NSInteger)value left:support.touchLeftPatternEnabled strength:support.touchPatternStrength];
    else if ([key isEqualToString:@"recoilEnabled"] || [key isEqualToString:@"recoilStrength"] ||
             [key isEqualToString:@"jitterEnabled"] || [key isEqualToString:@"jitterStrength"]) {
        [support configureTouchRecoil:[key isEqualToString:@"recoilEnabled"]?value>0:support.touchRecoilEnabled
                            strength:[key isEqualToString:@"recoilStrength"]?(NSInteger)value:support.touchRecoilStrength
                              jitter:[key isEqualToString:@"jitterEnabled"]?value>0:support.touchJitterEnabled
                           intensity:[key isEqualToString:@"jitterStrength"]?(NSInteger)value:support.touchJitterStrength];
    }
    else if ([key isEqualToString:@"mode"]) {
        [self.streamView releaseTouchInputs];
        [self.streamView setMNKMode:value>0];
        // Changing the mode may restore availability in OnScreenControls.
        // Keep automatic inputs suspended until the settings are dismissed.
        [support setTouchPatternAvailable:NO];
        [self reloadPage];
    } else {
        [NSUserDefaults.standardUserDefaults setDouble:value forKey:key];
    }
}
- (UILabel *)label:(NSString *)text secondary:(BOOL)secondary {
    UILabel *label=[[UILabel alloc] init];
    label.text=text; label.numberOfLines=0;
    label.textColor=secondary?[UIColor colorWithWhite:.72 alpha:1]:UIColor.whiteColor;
    label.font=[UIFont preferredFontForTextStyle:secondary?UIFontTextStyleFootnote:UIFontTextStyleBody];
    if (@available(iOS 10.0,*)) label.adjustsFontForContentSizeCategory=YES;
    return label;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row=self.sections[indexPath.section][@"rows"][indexPath.row];
    NSString *kind=row[@"kind"], *key=row[@"key"];
    BOOL link=[kind isEqualToString:@"link"], danger=[kind isEqualToString:@"danger"];
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.backgroundColor=[UIColor colorWithWhite:.13 alpha:1];
    cell.selectionStyle=(link || danger)?UITableViewCellSelectionStyleDefault:UITableViewCellSelectionStyleNone;
    UIView *selected=[[UIView alloc] init]; selected.backgroundColor=[UIColor colorWithWhite:.23 alpha:1]; cell.selectedBackgroundView=selected;
    if (link) cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    UIStackView *stack=[[UIStackView alloc] init]; stack.axis=UILayoutConstraintAxisVertical; stack.spacing=7;
    UIStackView *top=[[UIStackView alloc] init]; top.axis=UILayoutConstraintAxisHorizontal; top.alignment=UIStackViewAlignmentCenter; top.spacing=12;
    UILabel *name=[self label:row[@"title"] secondary:NO];
    if (danger) name.textColor=[UIColor colorWithRed:1 green:.38 blue:.38 alpha:1];
    [top addArrangedSubview:name];
    [stack addArrangedSubview:top];
    double value=[self valueForRow:row];
    if ([kind isEqualToString:@"switch"]) {
        UISwitch *toggle=[[UISwitch alloc] init]; toggle.on=value>0;
        toggle.accessibilityIdentifier=key; toggle.accessibilityLabel=row[@"title"];
        [toggle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [toggle setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [toggle addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
        [top addArrangedSubview:toggle];
    } else if ([kind isEqualToString:@"slider"]) {
        value=fmax([row[@"min"] doubleValue],fmin([row[@"max"] doubleValue],value));
        UILabel *number=[self label:[self displayValue:value row:row] secondary:NO]; number.tag=8091;
        number.font=[UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightMedium];
        number.textColor=[UIColor colorWithRed:.35 green:.74 blue:1 alpha:1];
        [number setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [top addArrangedSubview:number];
        UISlider *slider=[[UISlider alloc] init]; slider.minimumValue=[row[@"min"] floatValue]; slider.maximumValue=[row[@"max"] floatValue]; slider.value=value;
        slider.accessibilityIdentifier=key; slider.accessibilityLabel=row[@"title"]; slider.accessibilityValue=number.text;
        slider.minimumTrackTintColor=number.textColor;
        [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
        [slider addTarget:self action:@selector(sliderEnded:) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
        [stack addArrangedSubview:slider];
        [slider.heightAnchor constraintGreaterThanOrEqualToConstant:34].active=YES;
    } else if ([kind isEqualToString:@"mode"] || [kind isEqualToString:@"pattern"]) {
        BOOL mode=[kind isEqualToString:@"mode"];
        UISegmentedControl *segments=[[UISegmentedControl alloc] initWithItems:mode?@[@"Manette",@"Clavier / souris"]:@[@"Non",@"Cercle",@"Losange",@"Va-et-vient"]];
        segments.selectedSegmentIndex=MAX(0,MIN((NSInteger)segments.numberOfSegments-1,(NSInteger)value));
        segments.accessibilityIdentifier=key; segments.accessibilityLabel=row[@"title"];
        [segments addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];
        [stack addArrangedSubview:segments];
        [segments.heightAnchor constraintGreaterThanOrEqualToConstant:40].active=YES;
    }
    if ([row[@"detail"] length]) [stack addArrangedSubview:[self label:row[@"detail"] secondary:YES]];
    stack.translatesAutoresizingMaskIntoConstraints=NO; [cell.contentView addSubview:stack];
    UILayoutGuide *m=cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:m.leadingAnchor constant:4],
        [stack.trailingAnchor constraintEqualToAnchor:m.trailingAnchor constant:-4],
        [stack.topAnchor constraintEqualToAnchor:m.topAnchor constant:4],
        [stack.bottomAnchor constraintEqualToAnchor:m.bottomAnchor constant:-4],
        [cell.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:56]
    ]];
    return cell;
}
- (void)toggleChanged:(UISwitch *)toggle { [self setValue:toggle.on key:toggle.accessibilityIdentifier]; }
- (void)segmentChanged:(UISegmentedControl *)segment { [self setValue:segment.selectedSegmentIndex key:segment.accessibilityIdentifier]; }
- (void)sliderChanged:(UISlider *)slider {
    NSDictionary *row=[self rowForKey:slider.accessibilityIdentifier]; if (!row) return;
    double step=[row[@"step"] doubleValue];
    double value=round(slider.value/step)*step;
    value=fmax([row[@"min"] doubleValue],fmin([row[@"max"] doubleValue],value));
    [self setValue:value key:row[@"key"]];
    NSString *formatted=[self displayValue:value row:row];
    UILabel *number=(UILabel *)[slider.superview viewWithTag:8091]; number.text=formatted;
    slider.accessibilityValue=formatted;
}
- (void)sliderEnded:(UISlider *)slider {
    // Refresh dependent ADS defaults only after the gesture has finished.
    if (self.page==TouchMenuAim) [self reloadPage];
}
- (void)chooseNeuralPCKey:(BOOL)recoil {

    TouchNeuralPCKeysController *next=[[TouchNeuralPCKeysController alloc] initWithStyle:UITableViewStyleGrouped];
    next.neuralCoach=self.neuralCoach;
    next.recoil=recoil;
    [self.navigationController pushViewController:next animated:YES];
}
- (void)configureNeuralM2Bridge {
    UIAlertController *dialog=[UIAlertController alertControllerWithTitle:@"Associer le PC"
        message:@"Lance le nouveau compagnon Windows. Saisis son IPv4 privée pour faire apparaître le PIN sur le PC." preferredStyle:UIAlertControllerStyleAlert];
    [dialog addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder=@"192.168.x.x";
        field.keyboardType=UIKeyboardTypeNumbersAndPunctuation;
        field.autocorrectionType=UITextAutocorrectionTypeNo;
        field.text=[self.neuralCoach m2BridgeHost];
        field.accessibilityLabel=@"Adresse IP du PC";
    }];
    [dialog addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:nil]];
    __weak TouchStreamSettingsController *weakSelf=self;
    __weak UIAlertController *weakDialog=dialog;
    [dialog addAction:[UIAlertAction actionWithTitle:@"Associer" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        TouchStreamSettingsController *controller=weakSelf;
        if (!controller) return;
        NSString *host=weakDialog.textFields.firstObject.text?:@"";
        __block BOOL finished=NO;
        __block __weak UIAlertController *pairAlert=nil;
        void (^showResult)(BOOL,NSString *)=^(BOOL success,NSString *message) {
            if (finished) return;
            finished=YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.35*NSEC_PER_SEC)),dispatch_get_main_queue(), ^{
                TouchStreamSettingsController *c=weakSelf;
                if (!c.view.window) return;
                [c reloadPage];
                void (^presentResult)(void)=^{
                    if (!c.view.window || c.presentedViewController) return;
                    UIAlertController *result=[UIAlertController alertControllerWithTitle:success?@"Association réussie":@"Association interrompue" message:message preferredStyle:UIAlertControllerStyleAlert];
                    [result addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                    [c presentViewController:result animated:YES completion:nil];
                };
                if (pairAlert && c.presentedViewController==pairAlert)
                    [c dismissViewControllerAnimated:YES completion:presentResult];
                else presentResult();
            });
        };
        BOOL started=[controller.neuralCoach beginM2PairingHost:host requestPIN:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.4*NSEC_PER_SEC)),dispatch_get_main_queue(), ^{
                TouchStreamSettingsController *c=weakSelf;
                if (finished) return;
                if (!c.view.window || c.presentedViewController) { [c.neuralCoach cancelM2Pairing]; return; }
                UIAlertController *pin=[UIAlertController alertControllerWithTitle:@"PIN du PC"
                    message:@"Saisis les quatre chiffres qui viennent de s’afficher sur TON PC." preferredStyle:UIAlertControllerStyleAlert];
                [pin addTextFieldWithConfigurationHandler:^(UITextField *field) {
                    field.placeholder=@"0000";
                    field.keyboardType=UIKeyboardTypeNumberPad;
                    field.accessibilityLabel=@"PIN à quatre chiffres";
                }];
                [pin addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
                    finished=YES; [weakSelf.neuralCoach cancelM2Pairing];
                }]];
                __weak UIAlertController *weakPIN=pin;
                [pin addAction:[UIAlertAction actionWithTitle:@"Valider" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                    [weakSelf.neuralCoach submitM2PairingPIN:weakPIN.textFields.firstObject.text?:@""];
                }]];
                pairAlert=pin;
                [c presentViewController:pin animated:YES completion:nil];
            });
        } verifiedPIN:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.4*NSEC_PER_SEC)),dispatch_get_main_queue(), ^{
                TouchStreamSettingsController *c=weakSelf;
                if (finished || !c.view.window || c.presentedViewController) return;
                UIAlertController *pending=[UIAlertController alertControllerWithTitle:@"PIN correct"
                    message:@"Confirme maintenant avec Y sur TON PC. Ne confirme que si cet écran affiche PIN correct." preferredStyle:UIAlertControllerStyleAlert];
                [pending addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
                    finished=YES; [weakSelf.neuralCoach cancelM2Pairing];
                }]];
                pairAlert=pending;
                [c presentViewController:pending animated:YES completion:nil];
            });
        } completion:showResult];
        if (!started) showResult(NO,@"Entre une adresse IPv4 privée valide.");
    }]];
    [self presentViewController:dialog animated:YES completion:nil];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *key=self.sections[indexPath.section][@"rows"][indexPath.row][@"key"];
    if ([key isEqualToString:@"aim"]) [self openPage:TouchMenuAim];
    else if ([key isEqualToString:@"move"]) [self openPage:TouchMenuMovement];
    else if ([key isEqualToString:@"patterns"]) [self openPage:TouchMenuPatterns];
    else if ([key isEqualToString:@"mouse"]) [self openPage:TouchMenuMouse];
    else if ([key isEqualToString:@"buttons"]) [self openPage:TouchMenuButtons];
    else if ([key isEqualToString:@"profiles"]) [self openPage:TouchMenuProfiles];
    else if ([key isEqualToString:@"neural"]) [self openPage:TouchMenuNeural];
    else if ([key isEqualToString:@"neuralPCKey"]) [self chooseNeuralPCKey:NO];
    else if ([key isEqualToString:@"recoilKey"]) [self chooseNeuralPCKey:YES];
    else if ([key isEqualToString:@"neuralM2Pair"]) [self configureNeuralM2Bridge];
    else if ([key isEqualToString:@"neuralM2Clear"]) {
        [self.neuralCoach clearM2Bridge];
        [self reloadPage];
    }
    else if ([key isEqualToString:@"neuralDirectToggle"]) {
        NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
        [defaults setBool:![defaults boolForKey:@"NeuralDirectDecoder"] forKey:@"NeuralDirectDecoder"];
        [self reloadPage];
    }
    else if ([key isEqualToString:@"neural30"] || [key isEqualToString:@"neural60"] || [key isEqualToString:@"neuralStop"] || NeuralIsDetectionAction(key)) { if (self.finish) self.finish(key); }
    else if ([key hasPrefix:@"profile:"]) [self openProfile:[key substringFromIndex:8]];
    else if ([key isEqualToString:@"newProfile"]) [self editProfileName:nil];
    else if (self.page==TouchMenuProfile) [self performProfileAction:key];
    else if ([key isEqualToString:@"hud"] || [key isEqualToString:@"bindings"] || [key isEqualToString:@"disconnect"]) {
        if (self.finish) self.finish(key);
    } else if ([key isEqualToString:@"disablePatterns"]) {
        [self.support configureTouchRecoil:NO strength:self.support.touchRecoilStrength jitter:NO intensity:self.support.touchJitterStrength];
        [self.support configureTouchRealtimeMovementEnabled:NO];
        [self.support configureTouchPatternsRight:0 left:NO strength:self.support.touchPatternStrength];
        [self reloadPage];
    } else if ([key hasPrefix:@"reset"]) {
        NSArray *keys=nil;
        if ([key isEqualToString:@"resetAim"]) keys=@[@"TouchAimH",@"TouchAimV",@"TouchAimADS",@"TouchAimADSH",@"TouchAimADSV",@"TouchAimSmooth",@"TouchAimADSSmooth",@"TouchAimAccel",@"TouchAimFloating"];
        else if ([key isEqualToString:@"resetMove"]) keys=@[@"TouchMoveSaturation",@"TouchMoveDeadZone"];
        else if ([key isEqualToString:@"resetMouse"]) keys=@[@"MoonlightMNKH",@"MoonlightMNKV",@"MoonlightMNKMoveDeadZone",@"MoonlightMNKAzerty"];
        if ([key isEqualToString:@"resetButtons"]) {
            for (NSString *slot in @[@"A",@"B",@"X",@"Y",@"Up",@"Down",@"Left",@"Right",@"LB",@"RB",@"LT",@"RT",@"L3",@"R3",@"Start",@"Select"])
                [NSUserDefaults.standardUserDefaults removeObjectForKey:[@"TouchDoubleTap." stringByAppendingString:slot]];
        }
        for (NSString *k in keys) [NSUserDefaults.standardUserDefaults removeObjectForKey:k];
        [self reloadPage];
    }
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
    UINavigationController *_touchSettingsNavigation;
    BOOL _touchStreamEnded;
    BOOL _neuralStreamReady;
    BOOL _sunshinePromptShown;
    __weak UIAlertController *_sunshineAlert;
    MoonlightNeuralCoach *_neuralCoach;
#endif
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    
#if !TARGET_OS_TV
    [[self revealViewController] setPrimaryViewController:self];
    if (!_touchSettingsNavigation && !_touchStreamEnded && UIApplication.sharedApplication.applicationState==UIApplicationStateActive) {
        [_neuralCoach setPaused:NO];
        [self connectSunshineCompanion];
    }
#endif
}

#if !TARGET_OS_TV
- (void)connectSunshineCompanion {
    if (!_neuralStreamReady || _touchStreamEnded || _touchSettingsNavigation ||
        _sunshinePromptShown || self.presentedViewController || !self.view.window ||
        UIApplication.sharedApplication.applicationState!=UIApplicationStateActive ||
        [_neuralCoach isM2BridgeConfigured]) return;
    NSString *host=[Utils addressPortStringToAddress:self.streamConfig.host] ?: self.streamConfig.host;
    __weak StreamFrameViewController *weakSelf=self;
    [_neuralCoach resumeSunshineHost:host certificate:self.streamConfig.serverCert needsPIN:^(NSString *ip) {
        StreamFrameViewController *owner=weakSelf;
        if (!owner || !owner->_neuralStreamReady || owner->_touchStreamEnded || !owner.view.window ||
            owner.presentedViewController || owner->_touchSettingsNavigation) return;
        [owner->_neuralCoach beginM2PairingHost:ip requestPIN:^{
            StreamFrameViewController *screen=weakSelf;
            if (!screen) return;
            if (!screen.view.window || screen.presentedViewController || screen->_touchStreamEnded) {
                [screen->_neuralCoach cancelM2Pairing];
                return;
            }
            screen->_sunshinePromptShown=YES;
            UIAlertController *pin=[UIAlertController alertControllerWithTitle:@"Compagnon Sunshine"
                message:@"Saisis le PIN à quatre chiffres affiché dans la fenêtre Moonlight Neural du PC."
                preferredStyle:UIAlertControllerStyleAlert];
            [pin addTextFieldWithConfigurationHandler:^(UITextField *field) {
                field.placeholder=@"0000";
                field.keyboardType=UIKeyboardTypeNumberPad;
            }];
            [pin addAction:[UIAlertAction actionWithTitle:@"Ignorer" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
                StreamFrameViewController *c=weakSelf;
                if (c) [c->_neuralCoach cancelM2Pairing];
            }]];
            __weak UIAlertController *weakPIN=pin;
            [pin addAction:[UIAlertAction actionWithTitle:@"Valider" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                StreamFrameViewController *c=weakSelf;
                if (c) [c->_neuralCoach submitM2PairingPIN:weakPIN.textFields.firstObject.text ?: @""];
            }]];
            screen->_sunshineAlert=pin;
            [screen presentViewController:pin animated:YES completion:nil];
        } verifiedPIN:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,400*NSEC_PER_MSEC),dispatch_get_main_queue(), ^{
                StreamFrameViewController *c=weakSelf;
                if (!c || !c.view.window || c.presentedViewController || c->_touchStreamEnded ||
                    [c->_neuralCoach isM2BridgeConfigured] || !c->_sunshinePromptShown) return;
                UIAlertController *confirm=[UIAlertController alertControllerWithTitle:@"PIN correct"
                    message:@"Sur ton PC, appuie sur Y dans la fenêtre du compagnon pour confirmer cette session."
                    preferredStyle:UIAlertControllerStyleAlert];
                [confirm addAction:[UIAlertAction actionWithTitle:@"Annuler" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
                    StreamFrameViewController *screen=weakSelf;
                    if (screen) [screen->_neuralCoach cancelM2Pairing];
                }]];
                c->_sunshineAlert=confirm;
                [c presentViewController:confirm animated:YES completion:nil];
            });
        } completion:^(BOOL success,NSString *message) {
            StreamFrameViewController *c=weakSelf;
            if (!c) return;
            c->_sunshinePromptShown=YES;
            if (c->_sunshineAlert && c.presentedViewController==c->_sunshineAlert)
                [c dismissViewControllerAnimated:YES completion:nil];
            if (success) return;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,500*NSEC_PER_MSEC),dispatch_get_main_queue(), ^{
                StreamFrameViewController *screen=weakSelf;
                if (!screen || !screen.view.window || screen.presentedViewController || screen->_touchStreamEnded) return;
                UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Association interrompue"
                    message:message preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"Continuer sans compagnon" style:UIAlertActionStyleCancel handler:nil]];
                [alert addAction:[UIAlertAction actionWithTitle:@"Réessayer" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,400*NSEC_PER_MSEC),dispatch_get_main_queue(), ^{
                        StreamFrameViewController *next=weakSelf;
                        if (next) { next->_sunshinePromptShown=NO; [next connectSunshineCompanion]; }
                    });
                }]];
                screen->_sunshineAlert=alert;
                [screen presentViewController:alert animated:YES completion:nil];
            });
        }];
    }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_neuralCoach setPaused:YES];
}
- (void)stopNeuralCoach {
    MoonlightNeuralCoach *coach=_neuralCoach;
    if (NSThread.isMainThread) [coach stop];
    else dispatch_async(dispatch_get_main_queue(), ^{ [coach stop]; });
}
#endif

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
    
#if !TARGET_OS_TV
    _neuralCoach=[[MoonlightNeuralCoach alloc] init];
    NSDictionary *startupProfile=TouchStartupProfile();
    TouchRestoreProfilePreferences(startupProfile);
#endif
    _controllerSupport = [[ControllerSupport alloc] initWithConfig:self.streamConfig delegate:self];
    _inactivityTimer = nil;
    
    _streamView = [[StreamView alloc] initWithFrame:self.view.frame];
    [_streamView setupStreamView:_controllerSupport interactionDelegate:self config:self.streamConfig];
#if !TARGET_OS_TV
    TouchRestoreProfileController(startupProfile,_controllerSupport,_streamView);
    __weak StreamFrameViewController *weakDecoderSelf=self;
    _streamView.neuralVideoStateHandler=^(BOOL available,NSString *reason) {
        StreamFrameViewController *c=weakDecoderSelf;
        if (c) [c->_neuralCoach setDecodedVideoAvailable:available reason:reason];
    };
    _streamView.neuralVideoFrameHandler=^(CVPixelBufferRef buffer,CGRect rect,double sourceTime) {
        StreamFrameViewController *c=weakDecoderSelf;
        if (!c || !c->_streamView.window) return;
        // A zoomed presentation is not a valid reference for the direct
        // full-frame video coordinates.
        CGRect content=(c->_scrollView && fabs(c->_scrollView.zoomScale-1.0)>.001)?CGRectZero:
            [c->_streamView convertRect:rect toView:c.view];
        [c->_neuralCoach acceptDecodedVideoFrame:buffer videoRect:content sourceTime:sourceTime];
    };
#endif
    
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
#if !TARGET_OS_TV
    [_neuralCoach attachDetectionOverlayToView:self.view];
    __weak StreamFrameViewController *weakNeuralSelf=self;
    _neuralCoach.driveHandler=^BOOL(short dx,short dy) {
        StreamFrameViewController *owner=weakNeuralSelf;
        if (!owner || !owner->_neuralStreamReady || owner->_touchStreamEnded ||
            owner->_touchSettingsNavigation || owner.presentedViewController ||
            UIApplication.sharedApplication.applicationState!=UIApplicationStateActive ||
            !owner.view.window || owner.navigationController.topViewController!=owner ||
            !owner->_streamView.window || (owner->_scrollView && fabs(owner->_scrollView.zoomScale-1)>.001)) return NO;
        return (!dx && !dy) || LiSendMouseMoveEvent(dx,dy)==0;
    };
    _neuralCoach.recoilHandler=^BOOL(short dy) {
        StreamFrameViewController *owner=weakNeuralSelf;
        if (!owner || !owner->_neuralStreamReady || owner->_touchStreamEnded ||
            owner->_touchSettingsNavigation || owner.presentedViewController ||
            UIApplication.sharedApplication.applicationState!=UIApplicationStateActive ||
            !owner.view.window || owner.navigationController.topViewController!=owner ||
            !owner->_streamView.window) return NO;
        return !dy || LiSendMouseMoveEvent(0,dy)==0;
    };
    [_neuralCoach setCursorHandler:^BOOL(CGPoint point, BOOL relative, BOOL firstFrame) {
        StreamFrameViewController *strongSelf=weakNeuralSelf;
        if (!strongSelf || !strongSelf->_neuralStreamReady || strongSelf->_touchStreamEnded ||
            strongSelf->_touchSettingsNavigation || strongSelf.presentedViewController ||
            UIApplication.sharedApplication.applicationState!=UIApplicationStateActive ||
            !strongSelf.view.window || strongSelf.navigationController.topViewController!=strongSelf ||
            !strongSelf->_streamView.window) return NO;
        CGPoint streamPoint=[strongSelf.view convertPoint:point toView:strongSelf->_streamView];
        if (relative) {
            // A zoomed/panned view is not a reliable full-screen camera reference.
            if (strongSelf->_scrollView && fabs(strongSelf->_scrollView.zoomScale-1.0)>0.001) return NO;
            return [strongSelf->_streamView sendNeuralRelativeCursorPoint:streamPoint reset:firstFrame];
        }
        return [strongSelf->_streamView sendNeuralCursorPoint:streamPoint];
    }];
#endif
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    return _streamView;
}

- (void)willMoveToParentViewController:(UIViewController *)parent {
    // Only cleanup when we're being destroyed
    if (parent == nil) {
#if !TARGET_OS_TV
        [self stopNeuralCoach];
#endif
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
#if !TARGET_OS_TV
    _touchStreamEnded=YES;
    _neuralStreamReady=NO;
    [self stopNeuralCoach];
    if (_touchSettingsNavigation) {
        [_touchSettingsNavigation dismissViewControllerAnimated:NO completion:nil];
        _touchSettingsNavigation=nil;
    }
#endif
    [_controllerSupport setTouchPatternAvailable:NO];
    [_streamView releaseTouchInputs];
    // Reset display mode back to default
    [self updatePreferredDisplayMode:NO];
    
    [_statsUpdateTimer invalidate];
    _statsUpdateTimer = nil;
    
    [self.navigationController popToRootViewControllerAnimated:YES];
}

// This will fire if the user opens control center or gets a low battery message
- (void)applicationWillResignActive:(NSNotification *)notification {
#if !TARGET_OS_TV
    if (_sunshineAlert && self.presentedViewController==_sunshineAlert) {
        _sunshinePromptShown=NO;
        [self dismissViewControllerAnimated:NO completion:nil];
    }
    [_neuralCoach setPaused:YES];
#endif
    [_controllerSupport setTouchPatternAvailable:NO];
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
    if (self.view.window && self.navigationController.topViewController==self
#if !TARGET_OS_TV
        && !_touchSettingsNavigation && !_touchStreamEnded
#endif
        ) {
        #if !TARGET_OS_TV
        if (!self.presentedViewController) {
            [_neuralCoach setPaused:NO];
            [self connectSunshineCompanion];
        }
        #endif
        [_controllerSupport setTouchPatternAvailable:![_streamView isMNKMode] &&
            [_streamView getCurrentOscState]==OnScreenControlsLevelFull];
    }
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
- (void)showMNKBindingsPage:(NSUInteger)page {
    if (![_streamView isMNKMode] || !self.view.window) return;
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
#endif

- (void)edgeSwiped {
#if !TARGET_OS_TV
    if (_exitSwipeRecognizer.state!=UIGestureRecognizerStateEnded || self.presentedViewController || _touchSettingsNavigation) return;
    [_controllerSupport setTouchPatternAvailable:NO];
    [_streamView releaseTouchInputs];
    TouchStreamSettingsController *panel=[[TouchStreamSettingsController alloc] initWithStyle:UITableViewStyleGrouped];
    [_neuralCoach setPaused:YES];
    panel.page=TouchMenuHome; panel.streamView=_streamView; panel.support=_controllerSupport; panel.neuralCoach=_neuralCoach;
    __weak StreamFrameViewController *weakSelf=self;
    panel.finish=^(NSString *action) {
        StreamFrameViewController *strongSelf=weakSelf;
        if (!strongSelf || !strongSelf->_touchSettingsNavigation) return;
        UINavigationController *nav=strongSelf->_touchSettingsNavigation;
        strongSelf->_touchSettingsNavigation=nil;
        [nav dismissViewControllerAnimated:YES completion:^{
            if (strongSelf->_touchStreamEnded || !strongSelf.view.window ||
                strongSelf.navigationController.topViewController!=strongSelf) return;
            if ([action isEqualToString:@"disconnect"]) { [strongSelf returnToMainFrame]; return; }
            BOOL available=UIApplication.sharedApplication.applicationState==UIApplicationStateActive &&
                ![strongSelf->_streamView isMNKMode] &&
                [strongSelf->_streamView getCurrentOscState]==OnScreenControlsLevelFull;
            [strongSelf->_controllerSupport setTouchPatternAvailable:available];
            if ([action isEqualToString:@"hud"]) [strongSelf->_streamView beginHUDEditing];
            else if ([action isEqualToString:@"bindings"]) [strongSelf showMNKBindingsPage:0];
            else if ([action isEqualToString:@"neuralStop"]) {
                [strongSelf stopNeuralCoach];
                [strongSelf->_neuralCoach setPaused:NO];
            }
            else if (NeuralIsDetectionAction(action)) {
                [strongSelf->_neuralCoach setTrackingEnabled:NO relative:NO];
                BOOL relative=[action isEqualToString:@"neuralRelative30"];
                BOOL tracking=[action isEqualToString:@"neuralTrack30"] || relative;
                BOOL ready = strongSelf->_neuralStreamReady && UIApplication.sharedApplication.applicationState==UIApplicationStateActive;
                NSUInteger detectorFPS=[action isEqualToString:@"neuralDetect60"]?60:([action isEqualToString:@"neuralDetect15"]?15:30);
                BOOL adaptive=[action isEqualToString:@"neuralHybridAdaptive"];
                BOOL latest=[action isEqualToString:@"neuralHybridLatest"];
                BOOL hybrid=adaptive || latest || [action isEqualToString:@"neuralHybrid"];
                BOOL started=ready && (hybrid?
                    [strongSelf->_neuralCoach startHybridDetectionAdaptive:adaptive latest:latest]:tracking?
                    [strongSelf->_neuralCoach startFollowingRelative:relative]:
                    [strongSelf->_neuralCoach startDetectionWithTargetFPS:detectorFPS]);
                if (!started) {
                    NSString *message = ready ? ([strongSelf->_neuralCoach captureError]?:@"Vérifie qu’un modèle Core ML est importé et que la capture n’est pas occupée. Arrête l’analyse puis réessaie.") : @"Attends la connexion du stream avant d’activer la détection.";
                    UIAlertController *notice=[UIAlertController alertControllerWithTitle:@"Moonlight Neural" message:message preferredStyle:UIAlertControllerStyleAlert];
                    [notice addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                    [strongSelf presentViewController:notice animated:YES completion:nil];
                }
            }
            else if ([action isEqualToString:@"neural30"] || [action isEqualToString:@"neural60"]) {
                if (strongSelf->_neuralStreamReady && UIApplication.sharedApplication.applicationState==UIApplicationStateActive) {
                    [strongSelf->_neuralCoach setPaused:NO];
                    [strongSelf->_neuralCoach startWithTargetFPS:[action isEqualToString:@"neural60"]?60:30];
                } else {
                    UIAlertController *notice=[UIAlertController alertControllerWithTitle:@"Moonlight Neural" message:@"Attends que le stream soit connecté avant de lancer l’analyse." preferredStyle:UIAlertControllerStyleAlert];
                    [notice addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                    [strongSelf presentViewController:notice animated:YES completion:nil];
                }
            } else if (UIApplication.sharedApplication.applicationState==UIApplicationStateActive) [strongSelf->_neuralCoach setPaused:NO];
        }];
    };
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:panel];
    nav.modalPresentationStyle=UIModalPresentationFullScreen;
    nav.navigationBar.barStyle=UIBarStyleBlack;
    nav.navigationBar.translucent=NO;
    nav.navigationBar.tintColor=[UIColor colorWithRed:.35 green:.74 blue:1 alpha:1];
    nav.navigationBar.titleTextAttributes=@{NSForegroundColorAttributeName:UIColor.whiteColor};
    if (@available(iOS 13.0,*)) {
        nav.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;
        UINavigationBarAppearance *appearance=[[UINavigationBarAppearance alloc] init];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor=[UIColor colorWithWhite:.10 alpha:1];
        appearance.titleTextAttributes=@{NSForegroundColorAttributeName:UIColor.whiteColor};
        nav.navigationBar.standardAppearance=appearance;
        nav.navigationBar.scrollEdgeAppearance=appearance;
        nav.navigationBar.compactAppearance=appearance;
    }
    _touchSettingsNavigation=nav;
    [self presentViewController:nav animated:YES completion:nil];
#else
    [self returnToMainFrame];
#endif
}

- (void) connectionStarted {
    Log(LOG_I, @"Connection started");
    dispatch_async(dispatch_get_main_queue(), ^{
        #if !TARGET_OS_TV
        self->_touchStreamEnded=NO;
        self->_neuralStreamReady=YES;
        [self connectSunshineCompanion];
        #endif
        // Leave the spinner spinning until it's obscured by
        // the first frame of video.
        self->_stageLabel.hidden = YES;
        self->_tipLabel.hidden = YES;
        
        [self->_streamView showOnScreenControls];
        
        [self->_controllerSupport connectionEstablished];
#if !TARGET_OS_TV
        if (self->_touchSettingsNavigation) [self->_controllerSupport setTouchPatternAvailable:NO];
#endif
        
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
    dispatch_async(dispatch_get_main_queue(), ^{
#if !TARGET_OS_TV
        self->_touchStreamEnded=YES;
        self->_neuralStreamReady=NO;
        [self stopNeuralCoach];
        if (self->_touchSettingsNavigation) {
            [self->_touchSettingsNavigation dismissViewControllerAnimated:NO completion:nil];
            self->_touchSettingsNavigation=nil;
        }
#endif
        [self->_controllerSupport setTouchPatternAvailable:NO];
        [self->_streamView releaseTouchInputs];
    });
    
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
