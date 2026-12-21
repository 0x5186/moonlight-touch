# Moonlight Neural — prototype 0.3 (iOS)

This experimental, opt-in, read-only module measures the local video presentation pipeline for a coaching feature in a user's own training game. It does not send game inputs, track targets, or change aim. Existing Moonlight streaming, HUD, controller profiles and Sunshine compatibility are unchanged.

## New in 0.3: offline Neural Studio

On the Moonlight home screen (before opening a stream), tap **Neural**. Choose a still image in the iOS Files picker. Apple's pretrained general human-rectangle detector (upper-body configuration) runs locally and shows its output on that manually selected image. This is a general human model, not trained on the user's game, and may miss stylized characters. It is not connected to the video stream, targeting, game inputs, or gameplay overlays.

Use **Importer / remplacer le ZIP** to store one local dataset archive from Files (maximum 250 MiB). The archive is copied to the app's private Application Support directory, has its ZIP signature checked, and is neither extracted nor treated as model weights. **Exporter le ZIP** copies it back to Files (the exported filename may be an internal archive identifier); **Supprimer le ZIP** removes the app's copy only. Replacing a dataset does not retrain the model. The actual dataset annotations are not validated in the app. No images or archives are transmitted, no model is trained on the phone, and deleting the app removes its private copy. Train a game-specific model separately using authorized data.

Device check: select a still image, try an image with no people, an unsupported/oversized file, import and replace a ZIP, close/reopen Studio, export, and delete. Verify that the normal Moonlight stream and V0.2 diagnostics remain unchanged.

## New in 0.2

- A phase-preserving frame sampler reports rate-limit drops separately from busy-worker drops; the C cadence test can run on a host with a C compiler.
- Apple's pretrained Vision feature-print model runs up to twice per second (once per second at the reduced analysis rate). It computes a descriptor of the captured image and compares adjacent descriptors using Vision's distance API. Only the previous descriptor and aggregated counts/distances/timing are retained; descriptors are never exported. Distances are not a measure of aiming performance, game events or target location. The existing pixel-analysis cadence remains configurable separately. A slow model can still cause the worker to drop frames.
- Optional grayscale preview: enable in the Neural menu, resume, then reopen. Only one downsampled thumbnail is retained in RAM (longest side 320 pixels), refreshed up to once a second during active analysis. It is not stored or transmitted, and is cleared by disabling the preview or stopping the analysis. It shows raw capture orientation.

## Usage (iPhone)
1. Start a normal stream; select 60 FPS in Moonlight if desired.
2. Swipe from the left edge, open **Moonlight Neural → Analyse vidéo (expérimental)**.
3. Select 30 i/s (recommended) or 60 i/s (experimental), and authorize ReplayKit if iOS prompts.
4. Optionally enable the preview, resume, and play for 20–30 seconds in your own training scene. Open the Neural page again to view the diagnostic, model timing, comparisons and thumbnail.
5. Compare the observed capture/analysis cadence, processing time, skipped frames and thermal/low-power cap. The **Arrêter l’analyse** row ends capture. The analyzer pauses while the normal streaming settings are open and stops on stream exit/backgrounding.

ReplayKit gives us local app video samples, not the original compressed network video data. The decoder and stream render path are unmodified. ReplayKit may deliver fewer samples than the stream, and some video layers or HDR configurations may not be captured correctly. 30/60 i/s are target ceilings, not guarantees. Apple consent is required; no file is recorded, audio/mic samples are ignored, and this feature does not send images or recognized text anywhere. A serial worker has a single retained pixel buffer at most, skipping samples while busy. A 32×18 luminance grid estimates visual variation (not aim accuracy). Vision's fast OCR runs at most once per second and reports only the number of detected text blocks. Serious thermal state or Low Power Mode caps analysis at 15 i/s; critical thermal state suspends analysis until conditions improve.

## Device validation checklist
- Build the normal iOS target/IPA and sideload on iPhone 15.
- Compare an ordinary 60 FPS stream with Neural disabled, enabled at 30, and enabled at 60. Note stream stats and Neural report, and whether images are genuinely representative (nonzero variation while moving the camera in a training scene).
- Test consent denial, starting/stopping, changing cadence, opening menus, leaving/rejoining a stream, app background, and Low Power Mode.
- Try non-HDR first. Verify that capture is not blank/black or HUD-only.
- Report any errors and values from the diagnostics. If capture is incompatible or harms the stream, leave Neural disabled and investigate frame access.

## Test cadence on a host

From the repository root: \`cc -std=c11 -Wall -Wextra -Werror tests/NeuralCadenceTests.c -o neural-cadence-test && ./neural-cadence-test\`

## Scope / next phase
This version includes Apple's pretrained general-image representation model, not a custom trained neural game model. No custom weights, target detector, or aim score are included. Gameplay coaching needs representative authorized footage from the user's training mode and validated labels before adding a game-specific Core ML inference stage. The first step is confirming that the iPhone can provide valid samples without noticeably degrading normal streaming.
