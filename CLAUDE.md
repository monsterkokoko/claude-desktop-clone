# CLAUDE.md — claude-desktop-clone

Guidance for Claude Code (or any AI assistant) working in this repository.

## What this project is

A small Windows tool to run **multiple isolated instances of the Claude Desktop
app**, one per account. It does **not** modify or repackage the Claude app — it
only launches the officially installed MSIX app with Chromium's
`--user-data-dir` flag so each instance gets its own single-instance lock and
its own login.

## Core mechanism (do not break this)

1. **Resolve the exe dynamically.** The app is an MSIX package at
   `C:\Program Files\WindowsApps\Claude_<version>_x64__<hash>\app\Claude.exe`.
   The version segment changes on every update, and that folder is
   permission-restricted for directory listing. Always resolve the path via
   `Get-AppxPackage -Name '*Claude*'` and read `.InstallLocation`. Only fall
   back to a `WindowsApps\Claude_*__*\app\Claude.exe` glob if the Appx query
   fails. **Never hard-code the versioned path** — it will break on the next
   update.

2. **Isolation = a distinct `--user-data-dir`.** This is the entire trick. Two
   shortcuts must point at two different data directories. Don't "optimize" by
   sharing a directory — that re-merges the accounts and defeats the tool.

3. **Launch directly via the exe**, not via MSIX shell activation. MSIX
   activation (`shell:AppsFolder\...!Claude`) does not reliably forward the
   `--user-data-dir` argument; launching the exe path does.

4. **Icons must point at a stable path, never the versioned exe.** `Setup.ps1`
   extracts the Claude icon once into `bin\claude.ico` and sets every shortcut's
   `IconLocation` to that file. Setting `IconLocation` to the versioned
   `WindowsApps\Claude_<version>\...\Claude.exe` makes icons go blank after the
   next update deletes that folder. Extract via `PrivateExtractIcons` → render to
   a `Bitmap` → write a 32-bit **PNG-based `.ico`** by hand. Do **not** use
   `Icon.Save()`: saving an icon built from an `HICON` drops the colour plane and
   writes only the 1-bit mask, producing a grey icon.

## Optional second isolation layer (`CLAUDE_CONFIG_DIR`)

`--user-data-dir` isolates the **Claude Desktop login** only. The embedded
**Claude Code / Cowork** still reads the shared `~/.claude` store (memory,
settings) regardless of which profile launched it. To isolate that too, a
profile can point `CLAUDE_CONFIG_DIR` at a dedicated directory:

- `Launch-Claude.ps1 -ConfigDir <path>` sets `$env:CLAUDE_CONFIG_DIR` before
  `Start-Process`. The child app (and any `claude-code` it spawns) inherits it.
- `launch.vbs` forwards an optional **2nd argument** as that config dir.
- `Setup.ps1 -ConfigDir @{ Personal = '<path>' }` (a hashtable) wires a profile's
  shortcut to pass the 3rd `wscript` argument.

This is **additive and optional** — omitting it keeps the shared `~/.claude`
store, which is the default. Don't make it mandatory or hard-code a path.

## Per-profile taskbar identity (`TaskbarId.ps1`)

The taskbar groups buttons by AppUserModelID (AUMID). All instances share the
package AUMID (`<PackageFamilyName>!Claude`), so without help every profile
collapses into one button and can't be pinned on its own.

- Isolated profiles get the AUMID `ClaudeProfiles.<data folder name>` (see
  `Get-ClaudeProfileAppId`). The default `%APPDATA%\Claude` profile keeps the
  package AUMID, so it stays merged with the regular Claude pin.
- `Setup.ps1` writes that AUMID onto the shortcut (`System.AppUserModel.ID` via
  the `.lnk`'s `IPropertyStore`). It also writes a badged icon,
  `bin\claude-<name>.ico`, unless `-NoProfileBadge` is set.
- `Launch-Claude.ps1` then calls `Watch-ClaudeWindows`, which sets the same
  AUMID (plus `RelaunchCommand` / `RelaunchDisplayNameResource` /
  `RelaunchIconResource`, set *before* the ID) on every top-level window of
  the instance via `SHGetPropertyStoreForWindow`. The app can create windows at
  any time, so the launcher stays alive, hidden, until the instance exits. A
  named mutex keeps it to one watcher per profile.
- The watcher also uses the badged icon in two other places. It sends
  `WM_SETICON` to the app's `Chrome_WidgetWin_1` windows (title bar, Alt+Tab),
  and calls `Shell_NotifyIcon(NIM_MODIFY)` on the tray icon owned by
  `Electron_NotifyIconHostWindow` to change its icon and its tooltip
  (`Claude (<name>)`). The tray icon's uID isn't known, so it tries 0–31. The
  app can redraw its tray icon and there's no way to read it back, so the
  watcher re-applies every 5 s. The icon handles belong to the watcher, which
  is one more reason it must live as long as the instance.
- The tray icon isn't the app icon. `Setup.ps1` (`New-ProfileTrayIcon`) builds
  `bin\claude-<name>-tray.ico` and `-tray-light.ico` from the app's own
  `app\resources\Tray-Win32-Dark.ico` (white glyph, dark taskbar) and
  `Tray-Win32.ico` (black glyph, light taskbar). Each size is drawn from the
  app's matching frame, with a transparent gap cut around the badge. The watcher
  picks one by `SystemUsesLightTheme` at every refresh. If the files are
  missing, it falls back to the badged app icon.
- Keep the loop cheap: it runs for hours. Check whether processes are alive with
  `IsAlive` (OpenProcess + wait), not `Get-Process`, which costs ~18 ms per call.
- The instance is found by its main `Claude.exe` process (no `--type=`) under
  `WindowsApps\Claude_*\app\`, whose `--user-data-dir` matches the profile.
  Claude Code's CLI is also called `claude.exe`, so always filter on the path.
- All of this is additive. If `TaskbarId.ps1` is missing next to the launcher,
  the launcher behaves exactly as before.

## claude:// link chooser (`Open-ClaudeLink.ps1`)

Browser buttons open `claude://` links, which Windows hands to `Claude.exe`
without `--user-data-dir`, so they always reach the default profile.

- **Registration.** The app rewrites `HKCU\Software\Classes\claude` (Electron
  `setAsDefaultProtocolClient`) on every start, so don't take that key over.
  `Setup.ps1` (`Register-ClaudeLinkHandler`) adds its own ProgID
  `ClaudeProfiles.Link` → `wscript open-link.vbs "%1"`, plus
  `Software\ClaudeProfiles\Capabilities` and a `RegisteredApplications` value,
  so the chooser shows up under Default apps by protocol. The user picks it as
  the default for `claude:` there: that `UserChoice` is hash-protected, never
  write it from a script. `Uninstall.ps1` removes exactly those keys.
- The ProgID needs an `Application` subkey (`ApplicationName`,
  `ApplicationIcon`). Without it, Default apps names the handler after its exe,
  "Microsoft Windows Based Script Host". Setup then just opens
  `ms-settings:defaultapps`: `IApplicationAssociationRegistrationUI` hangs on
  Windows 10 instead of opening the app's page.
- **Never `New-Item -Force` an existing registry key**: it recreates the key
  empty. On `RegisteredApplications` that would wipe every other app's entry.
  Create a key only when `Test-Path` says it's missing.
- **The link is untrusted input** that ends up on Claude's command line. Both
  `open-link.vbs` and the scripts accept only `^claude://[^\s"<>]*$`.
- **Choosing.** `profiles.json` (written by `Setup.ps1`) lists the profiles.
  The one whose visible `Chrome_WidgetWin_1` window is highest in the Z-order
  (EnumWindows order) is preselected. `Get-ClaudeInstancePids` treats
  flagless processes as the default `%APPDATA%\Claude` profile.
- **Hand-off.** `Launch-Claude.ps1 -Url` appends the link to the app's command
  line. If the profile is running, Chromium's singleton forwards it to that
  instance (`second-instance`) and the extra process exits.
- **Hidden-start gotcha.** `open-link.vbs` starts PowerShell with SW_HIDE, and
  Windows applies that to the process's first `ShowWindow` call: the form would
  stay invisible. The script spends it on an explicit `ShowWindow(SW_HIDE)`
  before `ShowDialog`.

## Layout

```
scripts/
  Launch-Claude.ps1   # resolve exe + Start-Process with --user-data-dir; optional -ConfigDir sets CLAUDE_CONFIG_DIR
  launch.vbs          # run the .ps1 hidden (no console window); finds the .ps1 next to itself; optional 2nd arg = config dir
  TaskbarId.ps1       # dot-sourced helper: per-profile AUMID on shortcuts + windows (separate taskbar pins)
  Open-ClaudeLink.ps1 # claude:// handler: asks which profile opens the link, then calls Launch-Claude.ps1 -Url
  open-link.vbs       # runs Open-ClaudeLink.ps1 hidden; this is what the claude:// ProgID points at
  Setup.ps1           # installer: copies scripts to %USERPROFILE%\ClaudeProfiles\bin, extracts a stable bin\claude.ico, makes profiles + desktop shortcuts (with per-profile AUMID + badge icon); -ConfigDir hashtable maps a profile to its own memory store
  Uninstall.ps1       # removes shortcuts (and optionally profile data)
  Build-Exe.ps1       # optional: wrap Launch-Claude.ps1 into an .exe via ps2exe
```

## Conventions

- **PowerShell** is the primary language. Keep scripts dependency-free — only
  built-in cmdlets and `WScript.Shell` COM. The only optional external piece is
  `ps2exe` in `Build-Exe.ps1`.
- Scripts must run **without admin rights**.
- Windows PowerShell 5.1 reads a `.ps1` without a BOM as ANSI. A script with
  non-ASCII **strings** (e.g. the Russian text in `Open-ClaudeLink.ps1`) must be
  saved as **UTF-8 with BOM**, or its text turns into mojibake and the file may
  not even parse.
- Keep everything **idempotent**: re-running `Setup.ps1` should just refresh.
- Resolve user paths via `$env:USERPROFILE`, `$env:APPDATA`, and
  `[Environment]::GetFolderPath('Desktop')` — never hard-code `C:\Users\<name>`.
- Use comment-based help (`.SYNOPSIS` / `.PARAMETER`) on every script.

## Testing changes

There is no automated test suite (it's OS/GUI integration). To verify by hand:

```powershell
# 1) Resolve + launch an isolated instance:
.\scripts\Launch-Claude.ps1 -ProfileDir "$env:TEMP\claude-test"

# 2) Confirm it launched with the right flag:
Get-CimInstance Win32_Process -Filter "Name='Claude.exe'" |
    Where-Object { $_.CommandLine -like '*claude-test*' } |
    Select-Object ProcessId, CommandLine
```

A successful run shows `Claude.exe --user-data-dir=...\claude-test` and creates
a populated `claude-test` folder (Local Storage, lockfile, etc.).

To verify config isolation, add `-ConfigDir` and confirm the env var reaches the
child process:

```powershell
.\scripts\Launch-Claude.ps1 -ProfileDir "$env:TEMP\claude-test" -ConfigDir "$env:TEMP\claude-cfg-test"
# The launched process inherits CLAUDE_CONFIG_DIR=...\claude-cfg-test;
# the directory is created if missing.
```

## Git workflow

Two long-lived branches, mirroring the `vodongha-personal` setup.

```
feature/* ──┐
bug/*    ──→  develop  →  PR → develop (merged)  →  PR → master
hotfix/* ──────────────────────────────────────→  PR → master
                                                        ↓
                                          develop ← auto-synced by sync-develop.yml
```

| Branch type | Base branch | PR target | When to use |
|---|---|---|---|
| `feature/short-description` | `develop` | `develop` | New feature |
| `bug/short-description` | `develop` | `develop` | Non-urgent fix |
| `hotfix/short-description` | `master` | `master` | Urgent fix |

- **`master` is the stable branch — never commit directly.** Feature/bug work goes through
  `develop`; merge `develop → master` to release. Hotfixes branch from `master` and PR straight to
  it; `develop` picks them up via `sync-develop.yml` (merges `master → develop` after every push to
  `master`). There is no deploy — `master` is just the published, stable state.
- `ci.yml` runs **PSScriptAnalyzer** (errors only) on pushes to `develop` and PRs to `master`.
- Merge with **merge commits** (no squash/rebase). Personal repo — set the identity locally
  (`git config --local user.email "vodongha@hotmail.com"`). AI-assisted commits are **authored by
  `vodongha`** with **Claude as the committer**:
  ```bash
  GIT_COMMITTER_NAME="Claude Opus 4.8" GIT_COMMITTER_EMAIL="noreply@anthropic.com" \
    git commit --author="vodongha <vodongha@hotmail.com>" -m "..."
  ```

## Out of scope

- Codex / other apps (this repo is Claude-only by design).
- Modifying the Claude app's files or signing/repackaging it.
- Anything requiring admin elevation.
