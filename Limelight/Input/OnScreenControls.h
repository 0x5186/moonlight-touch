//
//  OnScreenControls.h
//  Moonlight
//
//  Created by Diego Waxemberg on 12/28/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import <Foundation/Foundation.h>

@class ControllerSupport;
@class StreamConfiguration;

@interface OnScreenControls : NSObject

typedef NS_ENUM(NSInteger, OnScreenControlsLevel) {
    OnScreenControlsLevelOff,
    OnScreenControlsLevelAuto,
    OnScreenControlsLevelSimple,
    OnScreenControlsLevelFull,
    
    // Internal levels selected by ControllerSupport
    OnScreenControlsLevelAutoGCGamepad,
    OnScreenControlsLevelAutoGCExtendedGamepad,
    OnScreenControlsLevelAutoGCExtendedGamepadWithStickButtons
};

- (id) initWithView:(UIView*)view controllerSup:(ControllerSupport*)controllerSupport streamConfig:(StreamConfiguration*)streamConfig;
- (BOOL) handleTouchDownEvent:(NSSet*)touches;
- (BOOL) handleTouchUpEvent:(NSSet*)touches;
- (BOOL) handleTouchMovedEvent:(NSSet*)touches;
- (void) setLevel:(OnScreenControlsLevel)level;
- (OnScreenControlsLevel) getLevel;
- (void) show;

- (void) beginHUDEditing;

#pragma mark - MNK multi-key bindings

// Retourne les bindings multi-touches d'un slot standard ("A", "B", "LB", ...).
// Format normalisé: tableau de noms de touches (ex: @[@"Space", @"Ctrl"]).
- (NSArray<NSString *> *)mnkKeysForSlot:(NSString *)slot;

// Remplace les bindings d'un slot standard. Tableau non vide requis.
- (BOOL)setMNKKeys:(NSArray<NSString *> *)keys forSlot:(NSString *)slot;

// Ajoute / retire une touche d'un slot sans écraser les autres.
- (BOOL)addMNKKey:(NSString *)key forSlot:(NSString *)slot;
- (BOOL)removeMNKKey:(NSString *)key forSlot:(NSString *)slot;

#pragma mark - MNK custom virtual buttons

// Crée un nouveau bouton virtuel vide. Position et taille normalisées [0..1].
// Retourne l'identifiant unique du bouton créé.
- (NSString *)addCustomButtonAtPosition:(CGPoint)normalizedPos
                                   size:(CGSize)normalizedSize;

// Supprime un bouton virtuel par son identifiant.
- (BOOL)removeCustomButtonWithID:(NSString *)buttonID;

// Liste brute des boutons virtuels (dictionnaires persistés).
- (NSArray<NSDictionary *> *)customButtons;

// Bindings d'un bouton virtuel.
- (NSArray<NSString *> *)mnkKeysForCustomButton:(NSString *)buttonID;
- (BOOL)setMNKKeys:(NSArray<NSString *> *)keys
   forCustomButton:(NSString *)buttonID;

#pragma mark - MNK helpers (utile pour UI de binding)

// Dictionnaire nom -> code (Space, Ctrl, Mouse Left, ..., "Wheel Up", F1..F12, A..Z, 0..9, ...)
- (NSDictionary<NSString *, NSNumber *> *)mnkKeyCodes;

// Liste triée des noms de touches disponibles pour l'UI de sélection.
- (NSArray<NSString *> *)mnkAvailableKeys;

@end