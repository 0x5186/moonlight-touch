# Tactile input settings

Available in the in-stream Moonlight menu in full touchscreen controller mode. Both options are off at the start of each streaming session. These are explicit input automation settings, only for games that authorize them. It is not a modification of any game's aim-assist algorithm or anti-cheat.

- Right stick: circle, diamond, or alternating horizontal motion.
- Left stick: optional continuous lateral movement, alternating sustained analog deflections without a neutral dwell, while the real movement stick is centered, independently of LT and RT. Actual movement takes priority.
- The **Déplacement continu** submenu provides an on/off control, independent stick strength (1–100%, default 60%) and duration per direction (100–3000 ms, default 500 ms). These are session settings. Strength is a stick deflection, not a guarantee of in-game speed. The game may ignore inputs below its own dead zone.
- Right-stick pattern intensity remains independent (1–20%, default 5). Both modes can run together. Right-stick patterns require LT or RT; left-stick mode does not.
- The layer affects outgoing touchscreen controller packets and does not overwrite the manual stick state. Right-stick patterns fade at large manual deflections; the left-stick pattern yields immediately to any real movement. Releasing both triggers stops only the right-stick pattern. Left-stick mode continues until disabled, a manual movement takes priority, or the session becomes unavailable.
- No physical controller or keyboard/mouse mode is altered. The timer stops when the gamepad mode is left, the stream ends, the app becomes inactive, or all applicable features are disabled. The left-stick mode continues during in-stream menus while enabled.

The host normally receives ordinary controller packets. It cannot reliably establish whether the originating device is a touchscreen from the stick pattern or the Xbox device type. A game's official policy for this feature needs an authenticated server-side entitlement; a client assertion or device name alone is not adequate. No anti-cheat exemption is implemented by this branch.

The left-stick real-time mode is a separate, smooth trajectory that runs without touches or triggers. It is mutually exclusive with the held alternating movement mode and shares the movement speed and interval. Both pause while settings are open or the player holds the left joystick. Each of the 16 HUD buttons can require a double tap, with a completed first tap and a second press within 300 ms. This is separate from the existing stick-click shortcuts.

The fire-only recoil and jitter options are independent, with separate on/off controls and intensity sliders. They affect the virtual right stick while RT is active; release restores the original axes. Recoil is a constant downward deflection, not a weapon-specific compensation algorithm. Jitter is a horizontal oscillation. Actual results depend on game settings. Both are off at session start, suspend in menus, and do not modify physical controller inputs. Use only in games where these features are permitted.
