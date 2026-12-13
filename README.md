# Claude RTL Companion

Safe, update-resilient RTL/Hebrew text rendering for **Claude Desktop** on
Windows that uses the application's own officially-shipped Developer Mode
feature -- not any kind of binary or `app.asar` patching.

## TL;DR (עברית)

פתרון לתצוגת RTL בעברית ב-Claude Desktop בלי לגעת בקבצי האפליקציה.
משתמש בפיצ'ר רשמי של Claude בשם Developer Mode (כותב `allowDevTools=true`
לקובץ הגדרות משתמש) ובמנגנון ה-Main Process Debugger שהאפליקציה מספקת.
אחרי הגדרה חד-פעמית אין פעולה יומית: פותחים את Claude וזהו.
ההזרקה מדליקה את ה-debugger בעצמה, דרך ממשק הנגישות של Windows
(אותו מנגנון שקוראי מסך משתמשים בו). אין הקלדות או הקלקות מסונתזות.
לגרסת הדפדפן של claude.ai יש תוסף לכרום ולאדג' עם אותם חוקים,
והוא פועל אוטומטית בכל טעינת דף. ההתקנה מוסברת בהמשך.
אין שינוי קוד אפליקציה, אין שבירה של חתימת MSIX, אין persistence שמסומן
ב-AV/EDR. עדכוני Microsoft Store עוברים שקופים.

## What this is, and what it isn't

**Is:** A small PowerShell script + CSS/JS snippet that:
1. Sets `allowDevTools: true` in Claude's own `config.json` -- the same key
   Claude's own *Enable Developer Mode* menu item writes. The folder is
   resolved at run time, never hard-coded (see *Where Claude keeps its
   settings* below).
2. Injects a CSS/`dir`-tagging snippet into every Claude view through
   Electron's main-process inspector -- the channel behind Claude's own
   *Enable Main Process Debugger* menu item.
3. Synthesizes **no** mouse clicks and **no** keystrokes, so it can never
   steal focus or type into another application.

**Isn't:** A patcher. The script does not unpack, modify, or repack
`app.asar`. It does not touch anything under
`C:\Program Files\WindowsApps\Claude_…\`. It does not break Claude's
MSIX signature.

## Why this approach

See [docs/SECURITY.md](docs/SECURITY.md) for the full threat-model
write-up. Short version: patchers that modify `app.asar` (e.g.
[shraga100/claude-desktop-rtl-patch](https://github.com/shraga100/claude-desktop-rtl-patch))
break the MSIX signature, require taking ownership of `WindowsApps`,
and need a watcher to re-apply after every Microsoft Store update.
All of those are legitimate red flags for endpoint protection. This
approach uses features Claude itself ships, exercised the same way
Claude's own UI exercises them.

## What it fixes

Out of the box, Claude Desktop ships with no Hebrew locale and a hard-coded
LTR layout. Mixed Hebrew+English text gets visibly wrong direction. This
project fixes:

- Hebrew/Arabic message text auto-aligning per paragraph
- Mixed-language paragraphs flowing correctly (Hebrew RTL with English
  chunks rendering left-to-right within the line)
- List bullets and numbers on the correct side of items
- Numbered lists (`1.`, `2.`, `3.`) sitting on the inline-start of RTL items
- Tables keeping source-order columns (Hebrew-only cells right-aligning,
  English-only cells left-aligning)
- Code blocks staying LTR
- The chat composer auto-flipping direction when you start typing
- Title-bar buttons not overlapping the menu button on Windows 11 RTL
  locales (via the Window Controls Overlay API)

## Requirements

- Windows 10/11
- Claude Desktop installed from Microsoft Store (MSIX). Verify with
  `Get-AppxPackage -Name Claude`.
- PowerShell 5.1 (built in) or PowerShell 7+. Both work.
- Git, if you're cloning. Otherwise you can download the repo as a ZIP.
- No admin rights needed.
- No Node / npm / external tooling required.

## Install

```powershell
# Clone anywhere you like. C:\dev\RTL is the path the docs assume.
git clone https://github.com/Sabarhealth/claude-rtl-companion.git C:\dev\RTL
cd C:\dev\RTL
```

## One-time setup (per machine -- the complete checklist)

After this checklist the machine maintains itself: every launch and
every inject silently `git pull`s this repo and re-syncs the saved
DevTools snippet from it, so updates propagate with zero manual steps.

**1. Enable dev mode** (idempotent, non-interactive, safe to re-run):

```powershell
.\claude-rtl.ps1 -Mode Setup
```

Writes `allowDevTools: true` into Claude's `config.json` and
`developer_settings.json` (timestamped backup first), clears the legacy
`CLAUDE_DEV_TOOLS` variable (it force-opened DevTools on every launch),
and copies the current snippet to your clipboard.

#### Where Claude keeps its settings

Claude 19.9903 (November 2026) moved its whole user-data folder out of the
roaming profile:

| Build | Folder |
| --- | --- |
| 19.9903 and newer | `%LOCALAPPDATA%\Claude-Data\claude_<publisherId>` |
| older | `%APPDATA%\Claude` |

It leaves a zero-byte `.user-data-left.<publisherId>` marker behind in the
old folder. The script resolves the live folder on every run (package
publisher id first, then whatever `Claude-Data` holds, then the old path),
so it never writes to the dead one -- which would have reported success
while DevTools stayed off.

**2. Save the snippet in DevTools** (optional -- only for the manual
Console fallback):

Quit Claude fully (tray → Quit) and relaunch. Open DevTools with
`Ctrl+Alt+I` (switch to an English keyboard layout first if the chord
does nothing), then: **Sources** tab → sidebar **>>** → **Snippets** →
right-click → **New snippet** → name it exactly `Claude-RTL` → click
into the editor → `Ctrl+V` → `Ctrl+S`. The snippet persists across
restarts and Store updates; from now on the automation re-syncs its
content from the repo before every run, so you will never paste again.

**3. Install the launchers:**

```powershell
.\claude-rtl.ps1 -Mode InstallShortcut
```

Creates two Start Menu shortcuts: **"Claude (LTR)"** (pin it to the
taskbar -- it is the app icon from now on) and **"Claude RTL Inject"**
(global hotkey `Ctrl+Alt+R`).

**Daily use:** launch Claude via the pinned "Claude (LTR)" icon (that is
what gives you the unmirrored window; skip it if your Windows display
language is not Hebrew or Arabic -- there is no ghost pane to work around),
then apply the snippet once per run
-- see *Per-session workflow* below for the two ways to do it.

## Upgrading from an older install (pre-launcher era)

If you set this up back when the flow was "CopySnippet → paste in the
Console" (snippet v13-v14), your machine already has dev mode and the
env var. To move to the current flow:

1. Pull the latest:

   ```powershell
   git pull
   ```

2. Install the launchers and pin **"Claude (LTR)"** to the taskbar --
   launch Claude only through it from now on:

   ```powershell
   .\claude-rtl.ps1 -Mode InstallShortcut
   ```

That's the whole upgrade. You get: an unmirrored window (no ghost
preview-pane on Hebrew/Arabic Windows), RTL applied to every view at once
-- including every window, chat, incognito chat and preview pane opened
*afterwards*, which a main-process hook injects on its own, with no
keystroke or command needed -- and silent self-updates (the launcher git-pulls this repo on
every launch/inject).

Note: the DevTools snippet named `Claude-RTL` is only used by the manual
Console fallback now -- current builds inject through the main-process
inspector instead, straight from `scripts/inject-snippet.js`. Nothing
re-syncs that saved copy for you, so if you still run it by hand, paste
the current source over it (`-Mode CopySnippet`) when the version
changes.

If anything misbehaves: re-run `.\claude-rtl.ps1 -Mode Setup`
(idempotent) and check `%TEMP%\claude-rtl-launch.log`.

### If you'd rather do the steps individually

```powershell
.\claude-rtl.ps1                     # Status (read-only)
.\claude-rtl.ps1 -Mode EnableDevMode # writes config.json + developer_settings.json
.\claude-rtl.ps1 -Mode CopySnippet   # snippet -> clipboard
```

### PowerShell execution policy

If `.\claude-rtl.ps1` errors with *"running scripts is disabled on this
system"*, you have two options:

```powershell
# Option 1 -- bypass once for the current process only (safest):
powershell -ExecutionPolicy Bypass -File .\claude-rtl.ps1 -Mode Setup

# Option 2 -- allow local scripts for your user (persistent):
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned
```

## Install as a plugin (adds the `/rtl` command)

The repository doubles as a Claude Code plugin, so the RTL fix can be
triggered from inside Claude instead of from a global hotkey:

```
/plugin marketplace add Sabarhealth/claude-rtl-companion
/plugin install rtl-companion@claude-rtl-companion
```

Restart Claude Code, then run **`/rtl`** in any session. It injects the
snippet into every Claude view and reports how many elements it tagged.
It still needs the main-process inspector open (see below) -- when that
is closed, `/rtl` says so and tells you how to open it.

**How others get snippet updates:** the snippet ships inside the plugin,
so `/plugin update rtl-companion` pulls the latest `inject-snippet.js`
along with the command. Nothing to paste, nothing to copy between
machines.

To stop having to remember that command, turn on auto-update for this
marketplace. It is **per machine** -- the setting lives in
`~/.claude/plugins/known_marketplaces.json`, which is deliberately outside
the config repo, so it cannot be shared and each person sets it once:

```json
"claude-rtl-companion": {
  "source": { "source": "github", "repo": "Sabarhealth/claude-rtl-companion" },
  "lastUpdated": "...",
  "autoUpdate": true
}
```

A plugin install is pinned to the version in `plugin.json`
(`~/.claude/plugins/cache/claude-rtl-companion/rtl-companion/<version>/`),
so bump that version whenever the snippet changes -- without a bump there is
nothing for an update to pick up.

Note that the three distribution channels are not equivalent:

| Channel | Updates itself? |
| --- | --- |
| Cloned repo (launcher, snippet, extension files) | **Yes** -- `Update-RepoQuietly` runs `git pull --ff-only` on every launch and every inject. |
| Plugin (`/rtl`, the bundled snippet) | Only with auto-update on, or `/plugin update rtl-companion`. |
| A snippet saved by hand in DevTools | **Never.** It is a private copy. Since the injector and the hook read straight from the file, that copy can simply be abandoned. |
| Browser extension on claude.ai | Files update with the pull, but Chrome/Edge must reload the extension. |

### Upgrading from `claude-rtl`

The plugin used to be called `claude-rtl`. Claude Code 2.1.321 and newer
reserve plugin names that start with `claude-`, so under that name the
plugin fails to load and `/rtl` disappears. It is now `rtl-companion`
(the marketplace is still `claude-rtl-companion`). A plugin update cannot
carry a rename, so reinstall it once:

```
/plugin uninstall claude-rtl@claude-rtl-companion
/plugin marketplace update claude-rtl-companion
/plugin install rtl-companion@claude-rtl-companion
/reload-plugins
```

Nothing else changes: the launcher, the snippet and the browser extension
keep their names, and the plugin keeps no state that a reinstall would have
to rebuild.

## Browser extension for claude.ai (Chrome / Edge)

The same rules also ship as a Chrome extension for **claude.ai in the
browser** (chat and Claude Code on the web). `manifest.json` sits at the
repo root and registers `scripts/inject-snippet.js` -- the exact file the
Desktop flow injects -- as a content script on `https://claude.ai/*`. In a
browser there is nothing to inject per session: the rules apply on every
page load, automatically. It asks for no permissions beyond running on
claude.ai.

It does not run inside Claude Desktop (Electron does not load browser
extensions); keep using the flow above there.

### Install on each machine

**A. Machines with the git clone (recommended -- updates itself):**

1. `chrome://extensions` (or `edge://extensions`) -> turn on
   **Developer mode**.
2. **Load unpacked** -> select the repo root (`C:\dev\RTL`).

Updates arrive with `git pull`, which the Desktop launcher already runs on
every launch. Chrome re-reads an unpacked extension when the browser
restarts; to pick up a change right away, press the reload arrow on the
extension's card.

**B. Machines without git:** build a zip on any machine that has the repo,

```powershell
.\claude-rtl.ps1 -Mode BuildExtension
```

copy `dist\claude-rtl-extension-<version>.zip` over, extract it to a folder
that will stay put (e.g. `%LOCALAPPDATA%\ClaudeRTL`), then Developer mode ->
**Load unpacked** -> that folder. To update, replace the folder's contents
with a newer zip and press reload. The zip's version is
`<snippet number>.<commit count>`, so a newer zip always has a higher one.
(When bumping the snippet version, set `manifest.json`'s `version` to the
same number -- `BuildExtension` refuses to build until they match. The zip
ships exactly the files `manifest.json` references.)

**C. Whole team, zero touch (not set up yet):** the same zip is
Chrome Web Store-ready. Upload it as an *unlisted* (or domain-private)
item, then force-install it through Intune/GPO with the
`ExtensionInstallForcelist` policy. Browsers then install and auto-update
it without Developer mode.

If Developer mode is greyed out, an organization policy blocks unpacked
extensions -- only option C works on that machine.

## Per-session workflow

The injected CSS lives in the renderer process. When Claude closes, the page
is gone, and the next run needs the snippet applied again. **There is no way
around that without modifying `app.asar`** -- which is exactly what this tool
does not do.

**The flow is: open Claude. That is the whole flow.**

- **Every Claude Code session start runs the injector**, so a new window, a new
  chat or an incognito view covers itself as it opens.
- **If the inspector is closed, the injector opens it** through Claude's own
  menu (`scripts/enable-inspector.ps1`, below) -- no click needed.
- **If that fails**, a watcher keeps looking and a toast names the one click,
  so a step you have to take shows up as a message rather than as broken
  Hebrew. The watcher injects the moment you click, however much later.
- **The run installs a `web-contents-created` hook**, so views created after it
  cover themselves inside the app, with no further process.

### Opening the inspector without the click

`scripts/enable-inspector.ps1` walks Claude's menu through **Windows UI
Automation** -- the interface screen readers use. The app exposes its `Menu`
button (ExpandCollapse), the `Developer` item (ExpandCollapse) and the
`Enable Main Process Debugger` item (Toggle, with a readable state), so the
script opens the menu, reads the state and flips the item. Verified on
19.9903: toggling drives the real inspector (port open -> closed -> open).

**This is not synthetic input.** Nothing is posted to the keyboard or mouse
queue; each element's own automation provider is called, addressed by element.
That distinction matters here: an earlier version of this tool drove the menu
with `SendKeys` and leaked keystrokes into other applications. Nothing in this
repo synthesizes input, and this does not change that.

Two costs, both real:

- The menu opens and closes on screen for about a second, and can take focus
  off the composer. So the walk runs **only when the inspector is closed**
  (once per Claude run) and is capped at three tries. Pass `-NoAutoEnable` to
  `cdp-inject.ps1` to turn it off and go back to clicking by hand.
- Querying UI Automation makes Electron switch on Chromium's accessibility
  tree, which then stays on for the life of the process and is not free.

It also still depends on the Developer menu existing -- see the
`workspace.developerModeEnabled` note below. The script says so plainly and
exits 1 when the submenu is absent, which puts you back on the manual path
only if the menu is there at all.

You can also apply it on demand with `/rtl` in Claude Code, or
`-Mode Inject` from a terminal, but in normal use neither is needed.

### The other routes, and why they are closed

The UI Automation walk above is the one that works. Everything else was
checked against 19.9903 and is shut:

| Route | Why not |
| --- | --- |
| Another inspector opener in the app | None. No `inspector.open` elsewhere, no `_debugProcess`, no `--inspect` handler; `NODE_OPTIONS` is only read to *detect* debugging. |
| A debugging switch on the command line | The app refuses to start when one is present, unless a signed token is supplied. |
| `process._debugProcess(pid)` from outside | Node's documented Windows mechanism; fails with `OpenFileMappingW ENOENT`. MSIX gives the app a package identity, so its named objects are not reachable from an unpackaged process. |
| A keyboard accelerator on the menu item | The item's own definition carries none, while dozens of other items in the app do. |
| The tray menu | Carries Show App, Quick Entry and similar; no Developer items. |
| ~~UI Automation~~ | **This one is open** -- see above. It looked closed at first because the probe used `MainWindowHandle`, which on a multi-window Claude returns a *session* window: that window has no `Menu` button, and the renderer's accessibility tree is not built until a UI Automation client asks for it. Enumerating the process's top-level windows and picking the one titled `Claude` finds the menu. |
| Our own Chromium extension | The loader verifies the manifest `key` against the store id, requires a byte-identical manifest and `_metadata/verified_contents.json`, checks every file hash, and refuses extra files and symlinks. |
| A supported inject hook | None. Every `insertCSS`/`registerPreloadScript` uses an app-bundled path; there is no user stylesheet, user script or user preload. `developer_settings.json` accepts only `allowDevTools`. |
| Claude's own RTL support | 19.9903 ships a `page-rtl` Tailwind variant, but no CSS selects on it and no switch turns it on -- and containers carry an explicit `dir="ltr"`, which beats any inherited direction. |

Synthetic input (keystrokes or clicks sent to the menu) is **not** a fallback
here: an earlier version did that and leaked input into other applications.
No code in this repo synthesizes input, and none should. The UI Automation
walk is a different mechanism, not a softer version of the same one -- see
above.

Note also that the Developer menu is gated on the `workspace.developerModeEnabled`
policy. If a managed workspace sets it to false the menu disappears, and there
is no alternative.

### Fallback -- DevTools on one view

Only needed when the Developer menu is unavailable. DevTools attaches to one
document, so the snippet reaches the chat only if it attached to the *session*
view: click inside the chat first (not the toolbar), switch to an English
keyboard layout (`Win+Space` -- under a Hebrew layout `Ctrl+Alt` is swallowed
as AltGr), then press `Ctrl+Alt+I`. The window title must read
`Developer Tools - https://claude.ai/epitaxy/local_...`; `file:///...app.asar/...`
means you got the shell instead. Paste the snippet
(`-Mode CopySnippet` puts it on the clipboard) into the Console and press Enter.

**A saved DevTools snippet is not worth keeping.** It was never updatable for
you -- that would mean typing into the editor -- so it could only go stale, and
the launcher used to take over your clipboard on every run to help you
re-paste it. Both are gone: the injector and the hook read
`inject-snippet.js` directly, so there is nothing to keep in sync. Delete the
saved copy.

## Modes

| Mode | What it does |
|---|---|
| `Status` (default) | Read-only. Shows version, run state, current `allowDevTools` value. |
| `Setup` | One-shot: `EnableDevMode` + clears the legacy `CLAUDE_DEV_TOOLS` env var (it force-opened DevTools on every launch) + copies snippet to clipboard. |
| `EnableDevMode` | Creates or updates `config.json`, sets `allowDevTools = true`. Auto-creates the file/directory if Claude has never launched. Backs up first if it exists. |
| `DisableDevMode` | Backs up `config.json`, removes the `allowDevTools` key. |
| `CopySnippet` | Puts the injection snippet on your clipboard. |
| `PrintSnippet` | Prints the snippet to stdout. |
| `LaunchLtr` | Launches Claude with `--lang=en-US --force-ui-direction=ltr` (unmirrored window chrome on Hebrew/Arabic Windows display languages -- works around the ghost preview-pane layer, see Troubleshooting), then starts the watcher (below). If Claude is already running with the flags it just focuses the window and still starts a watcher; if it is running WITHOUT them (the usual post-Store-update state) it restarts it. |
| `Watch` | Starts a background watcher that injects **the moment** the main-process inspector is opened, then exits. This is what makes the Developer-menu click the only manual step: a one-shot attempt only works if the click already happened, and a fresh launch never has the inspector open. Waits `-WatchSeconds` (default 900), gives up quietly, and stops early if Claude exits. Only one runs at a time. Log: `%TEMP%\claude-rtl-watch.log`. `LaunchLtr` starts one for you -- run this mode only if Claude was launched some other way. |
| `Inject` | **Applies the RTL fix to everything** through Electron's main-process inspector (CDP): the shell, the chat session and any preview panes in one call. Needs no focus and synthesizes no input, so it is safe to trigger from any window. Requires the inspector to be enabled once per Claude run (hamburger -> Developer -> Enable Main Process Debugger); if it is closed, the mode says so and does nothing. |
| `BuildExtension` | Packages the claude.ai browser extension (root `manifest.json` + the snippet + icons) into `dist\claude-rtl-extension-<snippet>.<commits>.zip`, for machines without git or for a Chrome Web Store upload. |
| `InstallShortcut` | Creates two Start Menu shortcuts with Claude's icon: **"Claude (LTR)"** (silently runs `LaunchLtr` -- pin to taskbar, it IS the app icon from now on) and **"Claude RTL Inject"** (silently runs `Inject`, global hotkey **Ctrl+Alt+R**). Re-run after a Store update if the icons go generic. |

All modes are non-interactive (no Y/N prompts). The `-NoConfirm` flag is
accepted for backwards compatibility but is now a no-op.

## How it works (one paragraph)

The snippet adds one `<style id="claude-rtl-companion">` tag to the document
and tags certain elements with HTML `dir` attributes. CSS uses `:dir(rtl)`
to flip Tailwind Typography's absolutely-positioned list markers from
`left: 0` to `right: 0` for items inside RTL lists. The bidi algorithm
handles mixed Hebrew+English within paragraphs naturally. A debounced
`MutationObserver` (200ms) re-tags freshly-rendered content for things
like AskUserQuestion pickers and streaming assistant messages, with a
5-second `setInterval` as a safety net.

## After a Microsoft Store update

Nothing to do for `allowDevTools` (it's in your roaming profile,
untouched by Store updates). Nothing to do for the env var (also user-
scope). The DevTools Snippet you saved in Option A persists across
updates as well -- it's stored in DevTools' own profile.

The only thing that goes away on every Claude restart is the in-page
CSS injection itself. That's per-session, by design, and unavoidable
without modifying the app.

## Uninstall

```powershell
.\claude-rtl.ps1 -Mode DisableDevMode
[Environment]::SetEnvironmentVariable("CLAUDE_DEV_TOOLS", $null, "User")
```

After Claude restarts, dev mode is off, DevTools no longer auto-opens,
and there is no residual change anywhere on your system. Delete the
checkout directory and the DevTools Snippet (Sources → Snippets →
right-click → Remove) to fully clean up.

## Files

```
claude-rtl-companion/
├── claude-rtl.ps1               main launcher (PowerShell)
├── Claude-RTL.cmd               one-click per-session helper
├── manifest.json                claude.ai browser extension (MV3);
│                                load the repo root as an unpacked extension
├── assets/icons/                extension icons
├── scripts/
│   ├── inject-snippet.js        the snippet applied to every view
│   │                            (embeds its own CSS)
│   ├── cdp-inject.ps1           applies it to every view over the
│   │                            main-process inspector
│   └── enable-inspector.ps1     opens that inspector through Claude's own
│                                menu, via Windows UI Automation
├── test/
│   └── simulation.html          31-assertion harness mimicking Claude's DOM
├── docs/
│   └── SECURITY.md              threat-model write-up
├── CHANGELOG.md
└── README.md
```

## Testing

`test/simulation.html` replicates Claude Desktop's rendering quirks
(Tailwind-prose absolute list markers, Claude-shipped `dir="ltr"`
attributes, epitaxy cards/user bubbles/codeblocks, streaming mutations)
and runs 31 assertions against the real `scripts/inject-snippet.js`. Serve the
repo root over HTTP and open the page -- results render in-page and in
`window.__rtlResults`:

```
python -m http.server 8123
# then open http://localhost:8123/test/simulation.html
```

Don't open it via `file://` -- browsers/panes may snapshot the script
and you'll test a stale version. Run this before bumping any snippet
version.

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Script hangs at "Type Y to proceed" | Older version with `Read-Host` prompt running in a non-interactive shell (e.g. inside Claude Code) | Pull the latest -- prompts have been removed. Or pass `-Mode Setup` which is always non-interactive |
| `Config not found at … launch Claude at least once first` | Older version that required pre-existing `config.json` | Pull the latest -- `EnableDevMode` now creates the file if missing |
| `running scripts is disabled on this system` | PowerShell execution policy | Run with `powershell -ExecutionPolicy Bypass -File .\claude-rtl.ps1 -Mode Setup` or change policy (see *PowerShell execution policy* above) |
| `Ctrl+Alt+I` does nothing in Claude | Hebrew keyboard layout intercepts `Ctrl+Alt` as `AltGr` | Switch to English layout (`Win+Space`) before pressing, or rely on the auto-open env var instead |
| Hamburger menu hidden behind window-controls overlay | Windows RTL OS locale flips title-bar buttons | The snippet adds inline-start padding via the WCO API; falls back to 140px if WCO API is unavailable. Or launch via `-Mode LaunchLtr`, which unmirrors the window entirely |
| Browser/preview pane draws a duplicate "ghost" copy floating over the chat; disappears on focus, returns on blur | Claude Desktop bug on RTL-mirrored Windows (Hebrew/Arabic display language): the embedded webview and its snapshot layer are positioned in different coordinate spaces. Reproduces with no snippet injected | Quit Claude fully, relaunch via `Claude-RTL.cmd` or `-Mode LaunchLtr` (forces LTR window chrome). Chat content RTL is unaffected -- the snippet handles that inside the page |
| Snippet runs but no visual change | An older version is loaded -- clear with `claudeRtlRemove()` then re-paste current snippet |
| Lists with mixed-language items split visually (marker right, content drifting left) | Older snippet (≤ v10) -- pull latest and re-copy |
| Chat composer doesn't flip direction when typing Hebrew | Older snippet (≤ v11) without input coverage -- pull latest and re-copy |
| `Set-Clipboard` not found in PowerShell | Very old PowerShell -- use `-Mode PrintSnippet` and copy by hand |

## Upstream

The real fix is native RTL support in the app. If you use this companion,
please 👍 and follow the upstream issues so they get prioritized:

- [anthropics/claude-code#79402](https://github.com/anthropics/claude-code/issues/79402)
  -- RTL support + word-boundary wrapping (the canonical feature request;
  currently labeled macOS, though everything here reproduces on Windows).
- [anthropics/claude-code#87309](https://github.com/anthropics/claude-code/issues/87309)
  -- RTL-mirrored window draws a duplicate "ghost" preview pane (open,
  triaged as a bug with a repro).

## Contributing

Bug reports and PRs welcome. If you find a Claude Desktop UI element
that isn't handled (lists with weird structures, custom pickers,
embedded webviews), open an issue with a screenshot and the output of
the diagnostic snippet from CHANGELOG.md's v6/v7 sections.

## License

MIT.
