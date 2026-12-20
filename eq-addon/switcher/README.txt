Virtual AC3 Encoder Switcher  v3
================================

WHAT'S NEW IN v3
  - No more false "engine not running" alerts. You are notified only when the engine was
    running and then crashed / reported an error. Starting the app, opening Settings, or an
    engine you stopped yourself never triggers a notification. (Tray tooltip just says
    "running" / "engine stopped".)
  - ONE start button. "Save & Start" (engine stopped) turns into "Save & Restart" (engine
    running). The separate "Start / Restart" button is gone. "Stop engine" stays.
  - New "Equalizer" page: 10 bands (31 Hz - 16 kHz, +/-12 dB), live frequency-response
    curve, presets (Flat, Bass boost, Treble boost, Voice / dialog, Cinema, Warm), pre-amp
    with "auto pre-amp" so boosting can never clip. Double-click a slider to reset it.
    Changes apply live while audio plays. Stored in the engine config (eq=, eq_bands=,
    eq_preamp=, eq_auto_preamp=) and saved inside profiles.
  - New look: dark theme, sidebar navigation, live engine status pill, gradient level meters.

EQUALIZER NEEDS THE UPDATED ENGINE
  The EQ runs inside engine.exe (right before the AC3 / DTS encode, on all channels). The stock
  engine.exe has no EQ. Build the patched engine from the ../engine-equalizer folder (see
  BUILD-NOTES.txt there) and replace engine.exe. Until then the Equalizer page tells you so
  and just stores your settings. Everything else in v3 works with the stock engine.

HOW THE LIVE EQ TALKS TO THE ENGINE
  The engine polls ac3-control.ini (next to engine.exe) every 50 ms. This app writes the eq_*
  keys there (other keys such as the Control Center trims are preserved) and also into the
  normal config so the EQ survives restarts.

Unofficial add-on; PowerShell alternative to the Control Center.

FILES
  AC3-Switcher.ps1               the program (single entry point)
  Run-AC3-Switcher.bat           run the script (no console window)
  Run-AC3-Switcher-Debug.bat     run the script with a visible console (for errors)
  AudioDeviceCmdlets.dll         YOU copy this next to the script/exe (see below)

RUN AS SCRIPT
  Put the files anywhere (they do NOT have to be in the engine folder). On first run
  the app looks for engine.exe next to itself and in %LOCALAPPDATA%\virtual-ac3-encoder,
  otherwise it asks you to locate it and remembers the choice (ac3-switcher.json).
  Double-click Run-AC3-Switcher.bat. Use -Quiet to start tray-only.

CONVERT TO EXE (ps2exe)
  Recommended options:
    ps2exe .\AC3-Switcher.ps1 .\AC3-Switcher.exe -noConsole -STA ^
       -title "Virtual AC3 Encoder Switcher" -product "Virtual AC3 Encoder Switcher" ^
       -version 2.0.0.0 -iconFile .\icon.ico
  The exe takes the same -Quiet argument. Keep AudioDeviceCmdlets.dll next to the exe.
  Some antivirus programs flag converted scripts; the .ps1 + .bat always work as backup.

AUDIO MODULE (default-device switching and level meters)
  Copy AudioDeviceCmdlets.dll (from the AudioDeviceCmdlets 3.1.0.2 package) into the same
  folder as the script/exe. If it is missing the app offers to install the module from the
  PowerShell Gallery (current user, needs internet). Without it everything else still works.

NEW IN v2
  - Switches Windows' default playback device to the cable when the engine starts and
    restores your previous devices when it stops. Loopback ON: the input device is the
    playback device. Loopback OFF: the paired playback end of the cable is detected from
    the names (CABLE Output<->Input, VAC "Line 1"<->"Line 1") with a manual override.
    Optional: also the Default Communications device; also the default RECORDING device
    (off by default - it would redirect your microphone).
  - Auto-recover: restarts the engine when the output device comes back (TV on / HDMI
    replug) and after the PC wakes from sleep; optional frozen-engine detection.
  - Levels tab: live per-channel meters of what your apps send into the cable.
  - Profiles: save/apply engine settings per TV (also in the tray menu).
  - Settings window with tabs: Audio, Devices, Levels, Profiles, Startup, Tools.
  - Own log: ac3-switcher.log (Tools > View switcher log).
  - Single entry point, exe-friendly.

FIXES / ADDITIONS (v2.1)
  - FIXED: the tray right-click menu did not appear (the menu object was missing from the code).
  - Settings: new "Stop engine" button (force-stops supervisor + engine and keeps them stopped
    until you press "Save & Start"), and "Exit tray app" on the Tools tab.
  - Tray menu: "Stop engine (force)", "Start / restart engine", "Refresh device list";
    the menu now opens fast (cached device list) and always contains Settings, Stop and Exit.
  - A failed audio-module load is no longer retried every few seconds (it froze the tray).

KEPT FROM v1
  Tray quick-switch of output/mode, problem detection with plain-language fixes,
  Test configuration, run at startup, supervisor control, Control Center button.

NOTES
  - Original config is backed up once as virtual-ac3-encoder.conf.bak.
  - Use this OR the Control Center to change settings, not both at once.
  - Per-channel trims and engine-side meters of the Control Center are not available here
    (the Control Center uses ac3-control.ini in the engine folder; only the EQ keys are written by this app).
