# Equalizer add-on (engine patch + settings menu)

Everything here is additive. No original file of the project is edited:

| Path | What it is |
|---|---|
| `eq-addon/patches/engine-equalizer.patch` | 10-band equalizer for `engine.exe`. Applied to a temporary copy during the build only. |
| `eq-addon/switcher/` | The settings menu / tray app (PowerShell), v3: crash-only alerts, one Start button, Equalizer page, new look. |
| `.github/workflows/build-eq-release.yml` | Builds the patched engine and publishes engine + settings menu as one release. |

## Make a release
1. **Actions** tab -> **Build engine with equalizer + publish settings menu** -> **Run workflow**.
2. Wait about 8-15 minutes. Green check = patch applied, built, unit tests passed.
3. **Releases** (right side of the repo page) -> newest `Engine with equalizer + settings menu (eq-build-N)`:
   - `engine-eq-win64.zip` - new `engine.exe` + DLLs
   - `AC3-Switcher-v3.zip` - settings menu

Releases are marked **Pre-release** on purpose: the repo's own `Release` workflow picks its next version number from the
"latest" release, and pre-releases are ignored for that, so its numbering is not disturbed.

## Install
1. In the switcher press **Stop engine**.
2. Copy `engine.exe` (and the DLLs) from `engine-eq-win64.zip` over the old ones. Keep your `virtual-ac3-encoder.conf`.
3. Replace the old switcher folder with `AC3-Switcher-v3.zip` (or just its `AC3-Switcher.ps1`), run it, press **Save & Start**.
   The **Equalizer** page then shows no warning.

## Updating the settings menu later
Replace the files in `eq-addon/switcher/` (GitHub: open the file -> pencil / upload) with **commit message containing
`[skip ci]`** (see below), then run the workflow again.

## Good to know
- Committing to `main` starts the repo's existing `Release` workflow (it auto-tags and publishes a normal release without the
  equalizer). To avoid that when you add or change files in `eq-addon/`, put `[skip ci]` in the commit message.
- If you later pull upstream changes into your fork and they touch the engine files the patch edits, the "Apply equalizer
  patch" step fails with a clear message and nothing is published. Send the log and the patch can be refreshed.
- The patch was tested against engine sources at commit `0f5695c`.
