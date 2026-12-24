# Moonlight Neural — prototype 0.19 (iOS)

## V0.19 beta: browser-only visual marker and local shortcuts

The Performance A/B engine, model, thermal protections, short local URL, and existing absolute/relative camera modes are unchanged. In a personal visual demo, open the PC dashboard, click a rectangle to select it, then use **Suivre visuellement** or hold one of the configured shortcuts. A blue marker belongs only to the browser's schematic and follows an unambiguous overlapping selection on each diagnostic snapshot; a missing or ambiguous detection clears the selection, with no automatic reacquisition or prediction. The diagnostic remains sampled at 1 Hz and only GET requests are made. The page never moves the OS pointer, sends keys, changes camera motion, or integrates with another application.

Use **Ajouter une touche** to bind a keyboard key or mouse button by interacting with the browser (mouse over the schematic). Up to six shortcuts can be configured, any held binding activates the local marker, and release, tab blur, visibility change, pause or connection loss releases it. M2 is the default binding. The configuration is session-local in the browser and is not sent to Moonlight or a PowerShell companion. A new dashboard port/address may need a new configuration. These browser-only shortcuts require focus; the older explicit camera mode and its existing input configuration are kept separate and untouched.


Run the browser logic test: `node tests/NeuralDashboardBrowserTests.cjs`.

## V0.18 beta: read-only Neural Performance A/B

For a personal desktop or your own visual demo, enable VideoToolbox direct before connecting, import the same Core ML model, and select **Neural Performance · Benchmark A** (video presentation on) or **Benchmark B** (video presentation skipped). A and B use identical pure Core ML inference, the source cadence when thermal state permits, a single worker and at most one recent waiting frame; no ReplayKit fallback. Thermal/Low Power Mode caps and critical suspension are unchanged. Existing detection and cursor modes retain their original settings. The model loader already uses `MLComputeUnitsAll`; V0.18 does not change model weights, compute-unit configuration, mouse bindings or any input behavior.

Both benchmarks suppress the on-phone per-frame detection overlay and show a small diagnostic label instead. Only B also skips construction and enqueueing of the decoded raw display sample. Decoding continues, so this is not a reduction in network bitrate. A pause, stop, app leaving foreground or decoder failure restores the standard video presentation and stops or pauses the benchmark. A disconnect ends the session.

V0.18.1 displays an ephemeral, private Wi-Fi URL with exactly four unambiguous lowercase characters after the port (e.g. `http://192.168.1.73:62823/r7k2/`). Open it on the **same PC to which Moonlight is connected by private IPv4**. Other IP addresses, network subnets and unrelated Host headers are rejected; repeated invalid paths are temporarily blocked. The four-character route is not an authentication secret; use only a trusted LAN because HTTP is not encrypted. The listener is not intended for port forwarding or Internet exposure. If the selected host uses a hostname or IPv6, reconnect to the PC by its private IPv4 address. The Neural menu can copy the URL. No host companion script is required. The browser displays metrics and a schematic of the most recent detections sampled once a second (no video pixels or recording). Its pause button changes only the browser view. There are no input, cursor, or remote mutation routes; it is not an overlay on the original PC application. Inference is started/stopped locally on the phone.

Run A and B for 60 seconds each on the same personal desktop scene, same model, ROI, source resolution and bitrate, with the PC script off. Compare actual YOLO IPS, mean inference ms, reception-to-finish ms, dropped images, errors, phone temperature and stream fluidity. The reception-to-finish measure excludes host/network capture latency. Browser snapshots are coarse diagnostic samples, not a 60 Hz feedback channel. Do not compare the read-only V0.18 benchmark to an automated control mode. Stop analysis on the iPhone to invalidate the dashboard address.

The LAN/request and performance-mode gating logic is covered by `tests/NeuralDashboardPolicyTests.c`. On-device iOS testing is still needed for the direct decoder, rendering suppression and local Wi-Fi access.


## V0.17 beta: latest-frame scheduling comparison

Select **Hybride fixe · dernière image** to compare against the original fixed 100 ms mode on a personal desktop scene, with the same model and direct stream. The analysis retains at most one waiting decoded frame at 60 FPS; a newer frame replaces it, and any frame more than 30 ms old at submission is refused. No waiting frame survives a mode change, pause, disconnect, or invalid decoder geometry. Thermal/low-power caps remain enforced. The diagnostic reports queued, replaced, drained, refused/expired and queue wait times. This read-only experiment can improve throughput but may increase sample age or contend with video decoding; compare both visual FPS and local end-to-end time. Existing model, pointer controls and other modes are unchanged.

## V0.16 beta: adaptive visual refresh comparison

The existing fixed 100 ms hybrid mode remains available. The separate adaptive mode can extend Vision-only estimates to at most 200 ms after a real YOLO detection, after consecutive high-confidence results with no abrupt box-area change. Lower confidence or geometry changes shorten the interval; uncertainty clears the estimate. Both modes are read-only and direct-video-only. Compare visual cadence, actual detections, Vision errors, and the number of frames exceeding the 100 ms reference, using the same model, source and personal desktop scene. A longer interval may delay new-object discovery or drift; it does not guarantee improved performance.

## V0.15 beta: read-only YOLO + Vision comparison

Use the direct VideoToolbox decoder, reconnect the stream, and select **Hybride YOLO + Vision · bêta** under Moonlight Neural. Use the same Core ML model, ROI, video stream and personal desktop test scene as in the normal 60 FPS detection mode. Green rectangles are actual YOLO detections; dashed blue rectangles are Vision tracking estimates. The tracker refreshes with YOLO after at most 100 ms of source time and clears uncertain or out-of-region estimates. It attempts Vision only for one to four suitable objects; otherwise the regular detector runs. It cannot drive the cursor or send follow commands. Existing follow modes, M2 companion, model and training are unchanged.

Compare the displayed visual FPS, actual YOLO FPS, busy drops, Vision success/failure and initialization latency in the diagnostic. 60 FPS is a target, not a measured result. Seeding the tracker adds overhead and may be slower on some devices or scenes. Check occlusions, camera cuts, empty scenes and pause/resume; estimates are not semantic re-detections. Select the old 60 FPS mode to return to standard detection.

## New in 0.14: multiple PC follow shortcuts
**Moonlight Neural → Raccourci de suivi PC → Touches Suivre** opens a checklist. Choose up to six allowed mouse/function/modifier keys and tap Enregistrer. Any one selected key held activates the existing follow mode; the hold continues if another selected key remains pressed, and ends when all are up. Clear all to disable the PC trigger (the on-screen button still works). The V0.13 selected key is migrated automatically. Saving a changed selection releases the old PC hold; the new authenticated connection must observe all keys released before arming.
 
Update both the IPA and Windows companion to V0.14 and pair again with the four-digit comparison code and explicit PC approval. The L handshake signs the sorted list of up to six virtual keys with both fresh nonces (six bytes, zero padded); unsupported, duplicate, or malformed selections are rejected. Only the aggregate pressed/released state is transmitted; the companion never sends individual key states or typed text. S and K remain compatible for a single shortcut. No video, inference, or motion logic changed. Test overlapping holds, releasing the last key, disconnect, changing the setting while held, and the tactile-only configuration in your own desktop or personal 3D demo.

## V0.13: configurable PC follow shortcut (historical)
For your own desktop or personal 3D demo, **Moonlight Neural → Raccourci de suivi PC → Touche Suivre** lets you select M1–M5, F1–F12, or left/right Shift, Ctrl, Alt. M2 remains the default; the choice is stored locally, not the pairing key. The on-screen Suivre button still works. Hold the selected PC key to follow, release to stop; Windows receives the original input normally. Switching the binding cancels the previous bridge hold and requires an observed released state before a new hold can begin.

**Update the Windows companion and the IPA.** Stop the earlier script, launch the V0.13 script on your own private LAN, associate again with the four-digit comparison PIN and approve on your PC. The companion displays the requested shortcut on each authenticated connection. The old M2-only state protocol is retained for M2; other bindings need V0.13. An authenticated K handshake signs the selected virtual key along with both fresh nonces. Only one selected non-text key state is polled, during explicit following; no letter/digit selection, key history, keyboard hook or input override. Key state traffic is authenticated, not encrypted. Read-only detection and the video pipeline are unchanged. Test the actual iPhone/Windows session, release, disconnect, switch binding while held, and the tactile button before relying on it.

## New in 0.12: direct-video follow and explicit source diagnostics

For your own desktop or personal 3D demo, the existing explicit follow modes now request up to 60 FPS when the direct decoder is available; ReplayKit follow remains at 30 FPS. The overlay checks for a new completed sample at the corresponding cadence. The detected frame still has to be fresh, mapped to the video content correctly, and the hold still has to be active. A genuine decoder failure stops direct analysis and releases the hold; follow refuses to silently restart on ReplayKit when direct was selected at connection. Reconnect to retry direct, or switch the source off and reconnect for ReplayKit. The diagnostic distinguishes an inactive detector from ReplayKit and reports the decoder failure reason. The decoder watchdog ignores gaps when frames are not being submitted continuously (e.g. a paused display link).

The relative-motion slider supports 1–160 units per axis per confirmed frame, keeping the previous default and saved settings. Increase gradually and verify that releasing the button, hiding the app or losing valid detections stops the motion. Faster detection and larger motion limits do not guarantee stability; validate on your own demo. No change to Windows M2 pairing, model export or local-only processing. The V0.11 measurements below are historical.

## New in 0.11: local direct-video beta and detection diagnostics

In Moonlight Neural → **Source vidéo · bêta**, toggle the experimental direct decoder, then disconnect and reconnect the stream. This option is off by default. It uses VideoToolbox for H.264 and HEVC 8-bit SDR only; HDR/Main10, AV1 and 4:4:4 keep the ordinary renderer. It decodes once into a local NV12 pixel buffer, presents the same decoded image and passes it to Vision without ReplayKit or copying the screen. The asynchronous decoder keeps only the newest pending output, drops stale analysis samples and reverts to the ordinary compressed renderer on decode, presentation or timeout failure. If direct analysis is active when it fails, analysis stops and the user may restart it on ReplayKit. Never assume that all codec/display combinations have been verified.

Start with **Détection · 30 i/s** (read-only), then try **Détection expérimentale · 60 i/s** with a 60 FPS stream. Compare the diagnostics against ReplayKit with the same model, ROI, stream resolution and scene. The follow modes preserve their existing 30 fps target and release/loss conditions. The direct overlay maps into the video rectangle rather than the phone's entire screen, and rejects zoomed or incompatible geometry. The preview is optional; the detector no longer locks every frame for the luminance grid when the preview is off. Diagnostic reports now show source, model input, capture cadence, inference time, time from local frame intake to inference completion, and dropped stale frames.

The region of interest and model input dimensions are different. To compare 320 with 416, re-export the same trusted local checkpoint, without training:

```bash
bash training/train_wsl.sh --export-only "/path/to/best.pt" --imgsz 320 --output ./Neural-results-320
```

Save the original 416 package first. Import the newly exported 320 package in Neural Studio; verify the reported input resolution. A smaller input can lose small-object detail, so compare on the same recorded test scene. The performance improvement and direct decoder compatibility must be measured on-device, not inferred from pixel counts alone.

## New in 0.10: faster relative mode and four-digit local pairing

The relative mode now has a configurable maximum of 1–80 motion counts per axis per freshly confirmed frame (new default: 16) and an independent 100–400% response setting (default: 200%). Existing preferences are preserved. Start with 16–20 counts, increase step by step, and release if the cursor overcorrects. Motion remains bounded and stops on release, stale detection, or disconnect. This does not change Core ML inference cadence or the observed lock rules.

**Update both the iOS app and the Windows script.** The previous 32-hex-character bridge protocol is not compatible with this version.

## Optional PC M2 companion on a private LAN (historical V0.10 instructions; see V0.13 above)

This companion is for your own remote desktop or personal demo, not an input override. A mouse plugged into Windows continues to click and move normally. The helper reads only the current physical right-button state via Windows GetAsyncKeyState (high bit; Windows reports the button state rather than a unique hardware device). It sends no synthetic clicks, installs no drivers or hooks, and does not redirect motion or read keyboard input.

On the Windows PC, from the updated repository directory in **PowerShell**:

```powershell
powershell -NoProfile -File .\host-tools\NeuralM2Bridge.ps1
```

Choose the PC's Wi-Fi or Ethernet private IPv4 address from the list (not a virtual WSL adapter). Keep the PowerShell window open; the companion displays its IPv4 address and waits for a pairing request. If Windows Firewall prompts, allow only the private network; do not make a public firewall rule or forward port 48090. The listener binds to the chosen private address and serves one authenticated client.

On the iPhone, in stream settings → **Moonlight Neural → Souris physique du PC · réseau local → Configurer M2 PC**, enter the PC IPv4. A temporary four-digit PIN appears in Windows; enter it on the iPhone. Only once your own iPhone displays **PIN correct**, press Y in the Windows console to approve within 55 seconds. Do not approve unsolicited requests. Select the desktop cursor or personal full-screen 3D demo tracking option. The connection is active only during the opted-in tracking mode. Release M2 after association, then hold it to activate the existing Suivre behavior. Release it to stop. The temporary touch button still works; a hold has a single owner so a touch release does not cancel an active M2 hold. No normal Windows input binding is modified.

A random challenge and HMAC-SHA256 signed, monotonic state messages authenticate the local connection (the button state itself is not encrypted). A heartbeat timeout of 350 ms closes the connection and cancels an active M2 hold. Reconnection requires a newly observed released state before an app can trigger the next hold. A stream menu, pause, disconnect, or manual **Déconnecter M2 PC** cancels the bridge. Pairing uses ephemeral P-256 key agreement with both public points committed before reveal, a four-digit short authentication comparison, and explicit Windows approval. The PIN is not the HMAC key; the derived 256-bit session key is held in memory only. This is a local pairing protocol, not an independently audited security product. Stop the Windows companion with Ctrl+C or close its window. Use only a trusted, shared local network; no internet port forwarding.

The protocol's C helpers have portable tests. Test the actual Windows PowerShell companion and iPhone build/connection before relying on it; their network and input behavior cannot be validated by the portable tests alone.

The section below documents the previous continuous-hold prototype.

## New in 0.8: continuous hold and visible detection gaps

The V0.7 hold previously ended on the first missed detection or unavailable fresh frame. In V0.8, the hold stays armed until release, cancellation, stream pause, disconnect or an invalid input destination. The button displays **Attente** while waiting, and returns to **Relâcher** once a fresh eligible detection is available. Briefly dragging off the button does not end the hold; releasing outside still ends it.

A retained lock uses the same class and spatial matching for up to 700 ms since the last confirmed sample. If a valid match returns within that window, tracking continues without a second touch. After a longer gap the lock is discarded, but the hold stays armed and can select a new eligible object nearest the region center. This may be a different object: the heuristic does not guarantee identity across occlusion. No mouse event is emitted while waiting, from a stale frame, or from the displayed estimate. A destination failure is still a hard stop until release.

The orange confirmed rectangle is visually smoothed. During a short gap, a dashed orange **Attente** rectangle shows the last known display position, not a new inference result. Other green boxes still reflect detector output. The visual-only filter does not change the coordinates used by the desktop or personal 3D demo input modes. M2, model export, and user mappings are unchanged.

Device testing: hold Suivre while a benign object briefly leaves or is occluded. Verify the wait marker, no movement while uncertain, automatic continuation when a plausible detection returns, and immediate stop on physical release (including outside the button). Check a longer absence followed by a new object; detection may select a new object while held. If model cadence is low, inspect Neural diagnostics rather than assuming a higher model FPS.

The section below documents the previous separate relative-mode prototype.

## New in 0.7: separate relative movement for a personal full-screen 3D demo

The 0.6 desktop cursor mode sends absolute mouse positions. A browser demo using Pointer Lock instead receives relative mouse motion, and interpreting absolute positioning as camera motion can produce abrupt rotation. The desktop mode remains unchanged.

For your own full-screen 3D demo with captured mouse input, select **Moonlight Neural → Analyse vidéo et détection → Démo 3D personnelle · caméra relative → Activer le suivi relatif · 30 i/s**. Keep the demo viewport centered and do not zoom the stream. Hold **Suivre** to test; release immediately if motion is incorrect. The region and lock behavior are the same as the desktop mode. No clicks or existing button binding changes are made.

The relative mode sends only bounded motion counts based on the object's offset from the center of the streamed video, with a small dead zone, optional smoothing and filter reset on each new hold. The original 0.7 limit was 4 counts per frame per axis (1–12); V0.10 raises the limit to 80 and adds independent response gain. Smoothing is 50% (0–90%). Host sensitivity depends on the demo, so start with the low default. Motion stops when the hold ends or the lock is lost. No claim is made that the game is detected or that pointer lock is detected automatically: choose the appropriate mode yourself. Test on-device first; the portable tests check direction, caps, dead zone, reset, invalid data and fractional movement.

The section below documents the previous desktop prototype.

## New in 0.6: configurable analysis area and absolute desktop cursor test

- In the stream settings, open **Moonlight Neural → Analyse vidéo et détection**. The four sliders under **Zone de détection** set width, height and horizontal/vertical position. Defaults are 60% × 60%, centered. Set both dimensions to 100% to restore full-frame inference.
- Vision receives the explicitly cropped, orientation-corrected app-screen image. Boxes are remapped to the original screen coordinates; the dashed blue rectangle shows the analyzed region, and green boxes show detections. Changing the region takes effect when the stream resumes.
- The ordinary 15/30 fps detection options remain read-only. For a test with a moving object on your own remote desktop, choose **Activer le suivi · 30 i/s**. Hold the separate **Suivre** button: the first fresh detection closest to the region center is selected (orange). Subsequent frames use same-label spatial matching. This is a conservative heuristic, not guaranteed object identity across crossings or occlusion.
- Release the button to stop. If a selected detection disappears, a fresh frame is unavailable, the view is misaligned, or the cursor destination is invalid, movement stops; release and press again to select a new object. Opening settings, backgrounding, stopping or disconnecting also cancels the hold.
- Only absolute desktop mouse-position events are sent; no click, M2 remapping, controller input, or relative camera events. The feature is off by default and is not intended for locked-pointer or relative-mouse applications.
- Validate on iPhone: use a benign moving desktop object; confirm detections outside the zone disappear, the absolute pointer follows only during the hold, and the pointer stops on release or loss. Test multiple objects, zone changes, landscape, letterboxing and the normal read-only mode. ReplayKit can capture Moonlight's own UI and crop preprocessing performance may vary by device; device validation is necessary.

Existing streaming, bindings, HUD, controller profiles and the offline Studio model remain unchanged.

The section below documents the previous read-only prototype.

## New in 0.5: live Core ML detection (read-only)

1. Import a Vision-compatible object detector into Neural Studio and validate it on a still image.
2. Connect to your own training scene or desktop, then swipe from the left edge → Moonlight Neural → **Analyse vidéo et détection**.
3. Choose **Activer la détection · 30 i/s** (or 15 i/s for a lower-load trial) and grant ReplayKit consent if iOS prompts.
4. The overlay displays the detector's latest normalized boxes, labels and confidence, plus measured successful inference cadence, last inference time and the object count. The menu's diagnostic also reports mean inference time, successes and failures. The model is loaded once per activation from the same private compiled file used by Studio. Stop via **Arrêter l’analyse et la détection** to release capture.

This is an experimental visualization, not an object identity tracker or an input feature. All recognized model categories can be shown; at most 64 boxes are rendered. If you have imported a model with a single custom class such as `humanoid`, only the categories it was trained to recognize can be detected. There is no mouse, controller, keyboard or target-selection integration.

Detection reuses the existing ReplayKit app-screen sampler, not the decoder's original pixels. It uses the same Vision ScaleFill preprocessing as Studio and respects the existing thermal/low-power cap. The serial worker drops new samples while busy, does not queue every frame, and skips the feature-print/OCR requests during detection. The overlay is non-interactive; it displays only fresh observations, hides during menus or disconnect, and refuses to draw boxes if the oriented capture and full-screen view do not match in aspect. Because ReplayKit captures app presentation, the diagnostic may also see its own boxes or the HUD; on-device testing is necessary. No frames are saved or uploaded by this mode.

Device validation (iPhone):
- Import and test a model in Studio first. In a normal non-HDR stream, activate detection and compare displayed objects and rectangle alignment to the still-image results.
- Move the test objects, remove all objects, switch between 15/30 i/s, enter the menu, background/resume, then stop or disconnect. Old boxes must disappear; normal mouse/controller/touch input must be unaffected.
- Check confidence, measured cadence, latency, errors and stream smoothness. Test absent model, consent refusal, an incompatible model, landscape orientation and Low Power Mode. If the screen capture is blank, misaligned, or slows down streaming, stop detection and report the device diagnostic.
- Verify that legacy 30/60 i/s diagnostic and offline Studio remain functional after switching modes.

## New in 0.4: install a real Core ML detector

Neural Studio supports a local `.mlmodel` or `.mlpackage` (up to 150 MiB). For a real downloadable **general-purpose** detector, use Apple's [YOLOv3TinyFP16.mlmodel (17.7 MB)](https://ml-assets.apple.com/coreml/models/Image/ObjectDetection/YOLOv3Tiny/YOLOv3TinyFP16.mlmodel) from its [Core ML Models catalogue](https://developer.apple.com/machine-learning/models/). The model is not embedded in this repository or downloaded automatically. Save it in Files, open Moonlight's home-screen Neural Studio, import/replace the Core ML model, wait for the local compilation and validation, then choose a still image.

The Studio preserves the previous model on failure, stores the compiled model privately across launches and accepts only Vision-compatible object detection outputs (`VNRecognizedObjectObservation`). It displays only the generic categories `person`, `human`, `humanoid`, `people`, and `mannequin` on a manually selected image. Raw YOLO tensors/classifiers need a different export with compatible object-detection outputs; they are not silently treated as detections. General-purpose COCO models are not guaranteed to recognize game art. In V0.4 this detector was offline-only; V0.5 adds an opt-in live diagnostic overlay without input control. The ZIP dataset continues to be stored separately; training happens outside the app.

Device validation: import the Apple model, verify a still photo containing a person and one without people, restart Studio, verify the model stays selected, attempt an incompatible model, verify an unsuccessful import preserves the previous model, then remove it to revert to built-in Vision.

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
The original diagnostics include Apple's pretrained general-image representation model; V0.5 also accepts a user-imported detector for live visualization. No weights are bundled, and no aim score or input automation is included. The live detector needs representative authorized footage from the user's training mode and validated labels; a successful import alone does not establish accuracy or runtime performance. The first step is confirming that the iPhone can provide valid samples without noticeably degrading normal streaming.
