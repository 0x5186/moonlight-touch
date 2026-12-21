# Moonlight Neural — prototype 0.1 (iOS)

This experimental, opt-in, read-only module measures the local video presentation pipeline for a coaching feature in a user's own training game. It does not send game inputs, track targets, or change aim. Existing Moonlight streaming, HUD, controller profiles and Sunshine compatibility are unchanged.

## Usage (iPhone)
1. Start a normal stream; select 60 FPS in Moonlight if desired.
2. Swipe from the left edge, open **Moonlight Neural → Analyse vidéo (expérimental)**.
3. Select 30 i/s (recommended) or 60 i/s (experimental), and authorize ReplayKit if iOS prompts.
4. Play for 20–30 seconds. Open the Neural page again to view the diagnostic.
5. Compare the observed capture/analysis cadence, processing time, skipped frames and thermal/low-power cap. The **Arrêter l’analyse** row ends capture. The analyzer pauses while the normal streaming settings are open and stops on stream exit/backgrounding.

ReplayKit gives us local app video samples, not the original compressed network video data. The decoder and stream render path are unmodified. ReplayKit may deliver fewer samples than the stream, and some video layers or HDR configurations may not be captured correctly. 30/60 i/s are target ceilings, not guarantees. Apple consent is required; no file is recorded, audio/mic samples are ignored, and this feature does not send images or recognized text anywhere. A serial worker has a single retained pixel buffer at most, skipping samples while busy. A 32×18 luminance grid estimates visual variation (not aim accuracy). Vision's fast OCR runs at most once per second and reports only the number of detected text blocks. Serious thermal state or Low Power Mode caps analysis at 15 i/s; critical thermal state suspends analysis until conditions improve.

## Device validation checklist
- Build the normal iOS target/IPA and sideload on iPhone 15.
- Compare an ordinary 60 FPS stream with Neural disabled, enabled at 30, and enabled at 60. Note stream stats and Neural report, and whether images are genuinely representative (nonzero variation while moving the camera in a training scene).
- Test consent denial, starting/stopping, changing cadence, opening menus, leaving/rejoining a stream, app background, and Low Power Mode.
- Try non-HDR first. Verify that capture is not blank/black or HUD-only.
- Report any errors and values from the diagnostics. If capture is incompatible or harms the stream, leave Neural disabled and investigate frame access.

## Scope / next phase
This is not a custom trained neural game model. No trained weights, target detector, or aim score are included. Gameplay coaching needs representative authorized footage from the user's training mode and validated labels before adding a Core ML inference stage. The first step is confirming that the iPhone can provide valid samples without noticeably degrading normal streaming.
