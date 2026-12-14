# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.0] - 2026-12-14

### Changed: shared helpers, and a walk that stops when it is refused
Quality pass over the automation work (`/simplify`, four reviewers).
- `scripts/common.ps1` is new, dot-sourced by the launcher and both scripts --
  they still run standalone, as their own processes. It ends three copies of
  the same knowledge: the bidi-mark stripper (the function that already shipped
  one encoding bug, in two places), the port probe, and the "which claude.exe
  is Claude Desktop" filter, whose MSIX path glob appeared twice.
- A regex of `\uXXXX` escapes was the obvious way to write the stripper and was
  rejected after trying it: the editing tools here turned the escape text back
  into real characters on the way to disk, the file stopped being ASCII, and
  the code-page bug returned immediately. Code points cannot be rewritten that
  way, so the list stays numeric. That is now written down in the file.
- The port probe reads the TCP listener table instead of dialling the port.
  Measured in a cold process: 43-82 ms, against 414-487 ms for a connect to a
  closed port and 731-1689 ms to an open one. The watcher polls every two
  seconds, so it was spending a large part of each cycle inside connect().
- The walk now reports a PERMANENT refusal (exit 2, no Developer menu, so a
  managed workspace has developer mode off) apart from a transient one. The
  caller stops retrying on a permanent refusal instead of counting attempts;
  on such a machine that turns "reopen the menu on screen at every poll" into
  one attempt. The attempt counter is gone.
- The watcher defers its first walk. Its only caller is one that has just run
  the walk and failed, so the menu used to open twice within a second.
- `Join-Path` is no longer on the startup path; the cmdlet loads a module on
  first use and that cost lands on every session start.
- The mod matches the scripts' log PREFIX, not their wording. Matching phrases
  like "developer mode" coupled this file to sentences in two PowerShell
  scripts, where a reworded message would have dropped the reason silently --
  the exact failure that had just been fixed.

### Fixed: an abandoned mutex failed the next walk instead of being taken
- A run that died holding the walk lock hands the next waiter an
  `AbandonedMutexException` **together with the lock**. Treating that as a
  failure exited without releasing, which abandoned the mutex again -- so one
  crash would have broken every run after it. It now counts as acquisition.

### Fixed: the debugger checkbox was matched by name alone
- The Menu button and the Developer item were required to support
  ExpandCollapse, but the checkbox was matched on its label prefix only, and
  `Toggle()` was then called on whatever came back. That was the one step where
  a collision with page content would have flipped the wrong control rather
  than failing cleanly. It now requires the Toggle pattern too.

### Reviewed and not changed
- Caching the UI Automation tree (`CacheRequest`) and scoping the search to the
  menu popup's own subtree would both cut work, but the walk runs once per
  Claude run and the popup's topology is not something this could verify
  without guessing. Noted, not done.
- The nested `try`/`finally` around the mutex reads badly and could become a
  function. Left alone: it behaves correctly, and restructuring control flow
  was not worth the risk next to the fixes above.

### Fixed: the menu walk could match the open chat instead of the menu
- The main window's accessibility tree includes the conversation. A message that
  renders `Developer` or `Menu` as its own text run -- bold, or inline code --
  becomes a `Text` element with exactly that name, ahead of the menu in tree
  order, so `FindFirst` on the name returned chat content and
  `GetCurrentPattern` threw "Unsupported Pattern". Reported from a clean install
  where `Developer` matched Text, Text, MenuItem, the Text nodes sitting inside
  `Chat messages`.
- **Confirmed here after first being dismissed.** An earlier pass found one node
  on this machine and called the report overstated. That was wrong: the walk
  reads the MAIN window, and this machine's reproduction depends on what that
  window's conversation shows. Enumerating a session window whose chat is about
  this plugin found **7** Text nodes named `Developer` and **3** named `Menu` --
  so the reported failure, and the report's untested prediction that `Menu`
  would break the same way, are both real.
- `Find-ByName` becomes `Find-MenuControl`, which requires the control type the
  menu actually uses (Button for `Menu`, MenuItem for `Developer`) **and**
  ExpandCollapse support. Either test alone fixes the report; together they also
  survive page content holding a Button named `Menu` or a collapsible row named
  `Developer`. Verified: the helper picks the Button and MenuItem in the main
  window and rejects all ten chat Text nodes.
- **One walk at a time.** A session start can run the injector while the
  launcher's watcher runs its own -- both appeared in the same second in a run
  log. Two walks that each read the checkbox as Off would both toggle, and the
  second toggle CLOSES the inspector the first opened. A named mutex now spans
  the whole walk, and whoever takes it second re-checks the port and exits 0.

### Fixed: a failed `-Mode Inject` reported success
- `Invoke-InjectMode` discarded the result with `[void]`, so a run that injected
  nothing still exited 0. It now exits 1, which anything scripted on top of it
  can see.

### Fixed: `/rtl` hid the reason it failed
- Output matching "No inspector on" was replaced wholesale with a generic "the
  inspector is closed", discarding the `[enable-inspector]` lines that say WHY
  -- the one thing the user did not already know. Those lines are now quoted.

### Changed: `Setup` no longer describes the retired DevTools flow
- "Next" still told people DevTools would auto-open and to paste the snippet in
  the Console, in the same run that clears `CLAUDE_DEV_TOOLS` to stop DevTools
  auto-opening. Setup also copied the snippet to the clipboard for that same
  retired flow. Both are gone; Setup is two steps, and says that reopening
  Claude is all that is left.
- "Removed CLAUDE_DEV_TOOLS user env var." was printed even when the variable
  was not set. It now reports what was actually there.

### Fixed: changelog wording about the `Ctrl+Alt+R` hotkey
- An entry called the hotkey removed, while `-Mode InstallShortcut` still
  creates it and the README still documents it. What was removed was the global
  hotkey that fired wherever the keyboard pointed; the shortcut's own hotkey
  stays, and is simply no longer something anyone has to press.

### Fixed: the menu walk picked a node by tree order, not by what it can do
- Reported from a clean install on another machine: `FindFirst` on the name
  `Developer` returned a `Text` node rather than the `MenuItem`, because
  Chromium can surface one menu row as several nodes and `FindFirst` hands back
  whichever comes first. A `Text` node has no ExpandCollapse, so the walk
  stopped at the submenu and `enable-inspector.ps1` reported the debugger item
  missing.
- **Not reproduced here**, which is the reason to fix it rather than to argue
  about it: on this machine exactly one node carries the name, a `MenuItem`,
  and `FindFirst` returns it. The tree's shape varies with the Chromium build
  and with whichever client built it, so neither result generalizes.
- `Find-ByName` is replaced by `Find-Expandable`, which enumerates every node
  with the name and takes the first that supports ExpandCollapse -- selection
  by capability rather than by position. Both lookups use it: `Menu` surfaces
  as a `Button` and `Developer` as a `MenuItem`, so filtering on a fixed
  control type would have needed a different type per call site and would still
  have been a guess about the next build.
- Verified against the live tree: `Menu` -> Button, `Developer` -> MenuItem,
  one node named Developer and one of them expandable.

### Fixed: a bidi-stripping regex that deleted every "i" (PS 5.1 + ANSI code page)
- `Strip-BidiMarks` in `claude-rtl.ps1` and `Remove-BidiMarks` in
  `enable-inspector.ps1` matched a character class written as literal
  U+200E/U+200F/U+202A-U+202E characters. Windows PowerShell 5.1 reads a .ps1
  with no BOM through the ANSI code page -- 1255 on a Hebrew machine -- so each
  three-byte UTF-8 mark became three mangled characters, and the resulting
  ranges swallowed ordinary letters. Every "i" was dropped:
  `Enable Main Process Debugger` came back as `Enable Man Process Debugger`,
  `Record Rendering Trace (rolling)` as `Record Renderng Trace (rollng)`, and
  no menu label ever matched.
- This is why the first end-to-end run of the UI Automation walk reported "the
  debugger item is not in the Developer menu" while an interactive probe found
  it: the tool's inline PowerShell converted the escapes to real characters
  before the shell saw them, so the same source behaved differently in a file.
  It also silently broke window-title matching in the launcher.
- Both now filter by code point with no regex and no literal non-ASCII, and
  cover the isolates (U+2066-U+2069) as well. Keep these sources pure ASCII.
- Also replaced the walk's fixed `Start-Sleep` waits with polling: Chromium
  builds the renderer's accessibility tree only once a UI Automation client
  asks, so a freshly opened submenu lands in it a beat later and 700 ms was
  enough on a warm tree, not on a cold one.
- Verified end to end with the inspector off: the injector opened it by itself
  and injected 9 views, exit 0. Re-run with it open: the walk is skipped.
- `-Mode Status` no longer tells you to click the menu item; it says Inject
  handles it, and names the manual path only as the fallback.

### Added: the Developer-menu click is automated -- there is no daily step left
- `scripts/enable-inspector.ps1` opens the main-process inspector by walking
  Claude's own menu through **Windows UI Automation**: the `Menu` button and
  the `Developer` item both expose ExpandCollapse, and the
  `Enable Main Process Debugger` item exposes Toggle with a readable state.
  Verified on 19.9903 that toggling drives the real inspector, not just a
  checkbox: port 6665 went OPEN -> closed -> OPEN across two toggles.
- **Not synthetic input.** Nothing is posted to the keyboard or mouse queue;
  each element's own automation provider is called, addressed by element. The
  earlier `SendKeys` approach that leaked keystrokes into other applications
  stays deleted, and nothing in this repo synthesizes input.
- Wired into `cdp-inject.ps1` at one point, so `/rtl`, `-Mode Inject`, the
  session-start run and the watcher all benefit. Tries are capped at three and
  the walk is skipped entirely while the inspector is open, because it opens
  Claude's menu on screen for about a second and can take focus off the
  composer. `-NoAutoEnable` turns it off. The watcher retries it as the app
  comes up, since the launcher starts a watcher before the main window exists.
- The toast and the manual click are now the fallback, not the path.

### Fixed: a wrong conclusion in this repo's own documentation
- The previous entry claimed UI Automation could not reach the menu, because a
  probe found only the three window-chrome buttons. That probe used
  `MainWindowHandle`, which on a multi-window Claude returns a **session**
  window -- and a session window genuinely has no `Menu` button. Enumerating
  the process's top-level windows and picking the one titled `Claude` finds the
  menu, 335 buttons and the Developer submenu. Chromium also does not build the
  renderer's accessibility tree until a UI Automation client asks for it, so
  the first look understates what is there.
- Also corrected: `WS_EX_LAYOUTRTL` is absent on Claude's window even on a
  Hebrew Windows, so it is useless as a mirroring test -- Chromium does not use
  that flag. The window controls' own x coordinates are the test, and they put
  the buttons at the LEFT edge here: the window IS mirrored, and the ghost
  preview pane that `LaunchLtr` works around can still occur.

### Changed: the one manual step is now the ONLY step, and it announces itself
- The Developer-menu click cannot be removed. Every remaining route was tested
  against 19.9903 and each is shut on purpose: `process._debugProcess(pid)`,
  Node's documented Windows mechanism, fails with `OpenFileMappingW ENOENT`
  (MSIX gives the app a package identity, so its named objects are out of reach
  of an unpackaged process); the menu item carries no accelerator while dozens
  of other items do; the tray menu has no Developer entries; and UI Automation
  -- the screen-reader route, which needs no synthetic input -- sees only the
  three window-chrome buttons, because the renderer's content is not in the
  accessibility tree. The full table is in the README.
- So the cost was never the click itself but having to REMEMBER it: Hebrew just
  came up broken with nothing to say why. Now, when a session starts and the
  inspector is closed, the mod starts the watcher and raises one toast naming
  the click. Deduped by the watcher's own single-instance guard, so ten
  sessions before clicking still say it once.
- **Removed the clipboard takeover.** `LaunchLtr` and `Inject` both ran
  `Copy-SnippetToClipboard` on every invocation, so launching Claude silently
  discarded whatever you had copied -- all to maintain a DevTools snippet saved
  by hand. `Show-SnippetFreshness` and the mod's version watcher served the
  same retired workflow and are gone with it. Nothing reads a saved copy any
  more: the injector and the hook read `inject-snippet.js` directly.
  `-Mode CopySnippet` still copies on request.
- Rewrote "Per-session workflow", which recommended the wrong route (DevTools
  on a single view) and still presented the `Ctrl+Alt+R` shortcut hotkey as the
  per-session trigger -- the hotkey itself is still created by
  `-Mode InstallShortcut` and is still a fine manual trigger; it is simply no
  longer something anyone has to press. It now states the single flow, what
  happens around the click, and keeps the DevTools route only as a fallback for
  when the Developer menu is unavailable.

### Documented: how an update actually reaches another machine
- Auto-update is now on for this marketplace locally, which is what had kept
  the installed plugin on an old commit (v19) while the repo was at v21. The
  setting lives in `~/.claude/plugins/known_marketplaces.json`, and that path
  is gitignored in the config repo on purpose -- so it is **per machine** and
  cannot be shared. The README now carries the snippet to set it.
- A plugin install is pinned to the version in `plugin.json`, so the version
  must be bumped whenever the snippet changes or an update has nothing to pick
  up.
- Added a table of the distribution channels, because they are not equivalent:
  a cloned repo self-updates on every launch and inject; the plugin needs
  auto-update or `/plugin update`; a snippet saved by hand in DevTools never
  updates at all (and can now be abandoned, since the injector and hook read
  the file directly); the browser extension needs Chrome/Edge to reload it.

### Added: `-Mode Watch` -- the Developer-menu click is now the only manual step
- Everything after that click was already automatic, but only if something was
  there to notice it. A one-shot injection attempt wins only when the click
  already happened: `LaunchLtr` injected right after launching, when the
  inspector is never open yet, and the session-start auto-run fires when the
  session opens, which may be long before the click. Both lost the race, and
  the user had to come back and run `Inject` by hand.
- The waiting lives in `cdp-inject.ps1 -Wait <seconds>`, which already owns
  port discovery -- no second port list, no parallel loop in the launcher. It
  tries once, then knocks over TCP every `-WatchIntervalSeconds` (2) until the
  inspector appears, Claude exits (exit 2), or the deadline passes (exit 1).
- `claude-rtl.ps1 -Mode Watch` starts one hidden copy and supervises it:
  `Get-RunningWatchers` refuses to start a second, and the hidden process logs
  to `%TEMP%\claude-rtl-watch.log`. `-WatchSeconds` defaults to 900.
- `LaunchLtr` now hands off to the watcher instead of injecting once. The
  60-second "wait for the app window" loop and the 4-second settle went with
  it: the watcher keys off the inspector appearing, not off the window.
  A watcher also starts when the launcher is clicked on an already-running
  instance.
- Verified on 19.9903.1, all three paths: inspector already open -> injected 7
  views and exited, no stderr; inspector closed -> waited the full window, gave
  up cleanly with exit 1 (which also proves the Claude-alive check stays true
  rather than bailing with exit 2); second start -> refused and named the
  running watcher's PID, with no stray processes left behind.

### Changed: quality pass on the 19.9903 fixes
- **The session-start auto-run no longer blocks, and the comment that said it
  was free was wrong.** A closed loopback port is not refused instantly on
  Windows: measured 2202 ms through `Invoke-RestMethod` and 356 ms through a
  raw TCP connect. With both candidate ports closed -- the normal state, since
  the inspector is opened by hand once per Claude run -- that was about five
  seconds added to every session start. The port probe now knocks with
  `TcpClient` before spending an HTTP request, and `session.start` fires the
  injector without awaiting it, since nothing reads the result. A closed-port
  run now costs ~1.2 s end to end, including PowerShell startup.
- **Port discovery lives in one place.** `Find-InspectorPort` and the second
  copy of the port list are gone from the launcher; `cdp-inject.ps1` probes by
  itself when called with no `-Port`, and the launcher reads its exit code. The
  next port move needs one edit, not two.
- `Resolve-ClaudeUserDataDir` checks the `Claude-Data\claude_*` folder first and
  calls `Get-AppxPackage` only when that is ambiguous (no match, or more than
  one install), which is what the package is actually needed to settle. The
  two-pass candidate loop collapsed into one.
- Dropped the fragile `Step $($step - 1)` arithmetic in `Status`.

### Fixed: one dead view aborted the inspector socket and silently skipped every view after it
This is the actual reason a session in its own window stayed LTR. Found by
running the injector against a live 19.9903 and reading the per-view results.

- **A webContents with no renderer (`getOSProcessId() === 0`) cannot be
  evaluated in -- the attempt tears down the main-process inspector
  connection itself.** The run then failed for every view still to come:
  `[7] failed: the remote side closed the WebSocket`, then `[2] ... invalid
  state ('Aborted')` for the chat session, the preview pane and the shell.
  Only 2 of 9 views were injected, and *which* 2 depended on iteration order,
  so it looked intermittent. Verified twice: evaluating in view 1 (also pid 0)
  aborts the socket on its own.
- The enumeration now reports `pid` and skips `pid <= 0`. Confirmed that the
  shell view costs nothing: on 19.9903 the real UI lives in the session
  renderer, and the shell reports pid 0 with no content to tag.
- **`about:blank` is no longer skipped.** A session opened in its own window
  keeps `about:blank` as its frame URL while its title is already the session
  name -- so the old "skip about:blank" rule skipped exactly the windows that
  were reported as not picking the snippet up. Those two views tagged **74 and
  88 elements** on the first run after the change.
- The socket is rebuilt and the loop continues if a view aborts it anyway, so
  one bad view costs that view and nothing else.
- Result on a live app: **8 views injected, up from 2.** A quality probe on a
  separate session window: style present, 51 elements tagged `dir="rtl"`, and
  exactly one Hebrew leaf still LTR -- the document `<title>`, not rendered.

### Added: snippet v21 -- 19.9903's question and tool cards
- Read off a live view: `epitaxy-question-card` and
  `epitaxy-tool-card-in-flow` ship alongside `epitaxy-approval-card`. Both are
  now in `CLAUDE_CARD_SELECTOR`.
- `epitaxy-branch-row` and `epitaxy-user-turn` were not present in that view.
  Kept anyway -- absence from one view is not proof of removal, and an
  unmatched selector costs nothing.

### Checked and rejected: using Claude's own RTL mode instead of tagging
- 19.9903 ships a `page-rtl` Tailwind variant, so the web UI has some native
  RTL support. Switching it on would be better than tagging -- so it was
  tested, not assumed.
- It is off: `<html>` carries no `dir`, `lang=en-US`, and no element matches
  `.page-rtl`/`[data-page-rtl]`. No CSS rule in the page selects on it either,
  so the variant has no active styles to turn on.
- Setting `<html dir="rtl">` (and adding `.page-rtl`) was measured
  synchronously and restored in the same task, so nothing was painted and the
  view ended as found. The probe element's computed direction stayed `ltr`:
  Claude pins `dir="ltr"` on containers, which is exactly why the snippet has
  to re-tag instead of relying on inheritance from the root.
- Note the trap even if it could be switched on: an RTL *UI locale* is what
  causes the duplicated preview pane (`-Mode LaunchLtr` exists to avoid it),
  upstream closed as NOT_PLANNED.

### Added: every session start injects by itself (plugin 0.3.0)
- `/rtl` was the only thing that ran the injector, so a session opened in its
  own window came up LTR: the window is created long after any earlier `/rtl`,
  and nothing re-ran for it.
- `session.start` now runs the injector too, silently. A new window covers
  itself as it opens, and the run also re-installs the
  `web-contents-created` hook in case it is the first session of the app run.
  It is idempotent, and with the inspector closed the injector exits at once
  (a refused local connection, not a timeout), so the cost is a spawn.
- `/rtl` stays, as the way to *see* what happened (it reports view and element
  counts); the auto-run says nothing on success.
- Fixed: the "inspector is closed" branch tested for `inspector is not open`,
  which is the launcher's wording. `cdp-inject.ps1` prints
  `No inspector on 127.0.0.1 (...)`, so `/rtl` never gave the friendly hint
  and fell through to the raw-output branch. It now matches either wording.

### Fixed: the inspector port moved from 9229 to 6665 -- `-Mode Inject` could not connect at all
- Claude 19.9903 opens the main-process inspector on **6665**, not Node's
  default 9229, and now prints it in the menu label itself: *Enable Main
  Process Debugger (localhost:6665)*. Evidence in the bundle:
  `W5o=6665` and `ae.open(W5o)` behind that menu item's click handler.
- Both scripts had 9229 hard-coded, so the whole injection path was dead on
  the new build: `-Mode Inject` reported "Main-process inspector is not open"
  even with the debugger enabled, and `cdp-inject.ps1` exited 1.
- Both now probe `6665`, then `9229`, so one copy serves both builds.
  `cdp-inject.ps1 -Port` still forces a specific port, and the run prints
  which one answered.

### Known risk: developer mode can be switched off by workspace policy
- The Developer menu, and with it the whole injection route, is gated on
  `J().workspace?.developerModeEnabled !== false`. A managed workspace that
  sets it to false removes the menu item, and there is no fallback -- every
  other door is closed (below).

### Re-checked the automation question on 19.9903 -- still no unattended route
- **Node inspector / CDP:** the menu item is the only opener. No
  `inspector.open` elsewhere, no `_debugProcess`, no `--inspect` handler.
  `NODE_OPTIONS` is only *read* (to detect debugging), never honoured as an
  enabler.
- **Own Chromium extension:** the loader reads `<userData>\Extensions`, but
  verifies every folder before loading: the manifest `key` must hash to the
  store id, the manifest must be byte-identical to the store's signed copy,
  `_metadata/verified_contents.json` must be present, and every file must
  match its hash (an extra file, a missing list or a symlink is refused). A
  hand-made folder cannot pass. `<userData>\Claude Extensions` is the DXT
  location, not Chromium extensions.
- **A supported inject hook:** none. Every `insertCSS` and
  `registerPreloadScript` call uses an app-bundled path; no `userStyles`,
  `userScripts` or user-supplied preload; `developer_settings.json` still
  takes only `allowDevTools`.
- So the manual step stays exactly one menu click per app run, and the hook
  added earlier still covers everything opened after it.

### Fixed: Claude 19.9903 moved its user-data folder -- `EnableDevMode` was writing to a dead path
- Claude 19.9903 (2026-11-23) moved the whole user-data folder from
  `%APPDATA%\Claude` to `%LOCALAPPDATA%\Claude-Data\claude_<publisherId>`,
  leaving a zero-byte `.user-data-left.<publisherId>` marker behind. The
  launcher had `%APPDATA%\Claude\config.json` hard-coded, so every write
  still *succeeded* -- into a folder the app no longer reads. `EnableDevMode`
  would have reported success while DevTools stayed off, and `Status` read
  a stale file.
- `Resolve-ClaudeUserDataDir` now finds the folder at run time: the MSIX
  package's publisher id first, then whatever `Claude-Data` actually holds,
  then the old roaming path -- preferring a folder that has a `config.json`,
  so both layouts work and a first run lands in the current one.
- This machine kept working only because the migration carried the old
  `allowDevTools: true` across. A reset, or any new machine, would have
  failed silently.
- `Status`'s "Next steps" was still the pre-injector recipe (copy snippet ->
  paste in Console). It now points at *Enable Main Process Debugger* ->
  `-Mode Inject`, and says the paste is a fallback.

### Verified unchanged on Claude 19.9903.1 (MSIX, from 6.28899.2)
- The injection route is intact: *Enable Main Process Debugger* still ships
  in the Developer menu, and the main-process inspector still reaches every
  view.
- The debugging-switch guard is still in place, with the blocklist
  `remote-debugging-port`, `remote-debugging-pipe`,
  `ignore-certificate-errors`, `host-resolver-rules`, `host-rules`,
  `disable-web-security`, `log-net...`.
- `developer_settings.json` still accepts exactly one key, `allowDevTools`.
- `Get-AppxPackage`/`Get-ClaudeExeInfo` already handled the MSIX layout, so
  the exe path and the AppsFolder launch needed no change. The stale Squirrel
  stub at `%LOCALAPPDATA%\AnthropicClaude\claude.exe` (6.28899.2) is still on
  disk -- do not launch Claude through it.

### Added: future views are injected automatically (main-process hook)
- Injecting the views that exist at the moment of a run covered only that
  moment. Claude opens a new `WebContentsView` constantly -- a session in
  its own window, a new chat, an incognito chat, a preview pane -- and each
  one arrives *after* the run that injected the others, which is why
  windows opened later looked untouched.
- `scripts/cdp-inject.ps1` now installs an `app.on('web-contents-created')`
  listener in the main process and binds `dom-ready` on every view. The
  listener lives as long as Claude does, so each view created from then on
  injects itself with nothing to re-run, and `dom-ready` firing again after
  a navigation re-covers a view that reloaded.
- The snippet source is parked on `globalThis.__rtlSource`, and both the
  hook and the listener are idempotent (`__rtlBound`, `__rtlHooked`), so
  re-running the injector does not stack duplicates.
- Verified on Claude Desktop 6.28899.2.0: 13 webContents found, the session
  view tagged 423 elements, three preview panes ~80 each, and a window
  opened *after* the run came up already aligned.

### Fixed: snippet v20 -- Hebrew text leaves (sidebar titles, truncated labels, `<bdi>`)
- Chat and incognito were "not perfect": Hebrew sitting in a bare
  `<span>`/`<div>` -- sidebar session titles, `truncate` labels, chips --
  is unreachable from the semantic tag set, so it stayed LTR. `BDI` joined
  `AUTO_TAGS`, and a new fifth tagging pass covers the rest.
- The pass condition is the defect itself: a childless leaf holding Hebrew
  whose **computed** direction is still `ltr`. Measured first on a live
  session -- 82 leaves hold Hebrew but all except ~17 already inherit RTL
  from a tagged ancestor, so a blanket rule would have rewritten dozens of
  attributes per pass for no visual change. `getComputedStyle` runs only
  for the few candidates that survive the cheap filters, and that set is
  normally empty on later passes.
- Measured after: LTR Hebrew leaves went from **17 to 1**, and the one left
  is a `SCRIPT` element, which is not rendered.

### Changed: the plugin is now `rtl-companion` (was `claude-rtl`)
- Claude Code 2.1.321 and newer reserve third-party plugin names that
  start with `claude-`, so `claude-rtl` stopped loading: `/reload-plugins`
  reported a load error and `/rtl` was missing. The plugin name is now
  `rtl-companion` in `.claude-plugin/plugin.json` and
  `.claude-plugin/marketplace.json`; plugin version 0.1.0 -> 0.2.0. The
  marketplace name `claude-rtl-companion` is unchanged.
- **Existing users must reinstall under the new name** -- an update cannot
  carry a rename. Steps are in the README under *Upgrading from
  `claude-rtl`*.
- The store key `claude-rtl:snippet-version` is kept, but the plugin store
  is a file per plugin name, so the renamed plugin starts with an empty
  one: the first session shows the "snippet is on your clipboard" notice
  once more.
- Not renamed, because they are not plugin names: `claude-rtl.ps1`, the
  `Claude-RTL` DevTools snippet, the log file names and the
  `<style id="claude-rtl-companion">` tag.

### Added: browser extension for claude.ai (Chrome / Edge)
- `manifest.json` at the repo root turns the repo into an unpacked MV3
  extension whose content script is `scripts/inject-snippet.js` itself --
  one source of rules for Desktop and web, no copy to drift. Runs on
  `https://claude.ai/*` at every page load; no extra permissions.
- `-Mode BuildExtension` packages it into
  `dist\claude-rtl-extension-<snippet>.<commits>.zip` (forward-slash entry
  names) for machines without git or a Chrome Web Store upload. The file
  list is derived from `manifest.json`; its `version` must equal the
  snippet number (the build checks), and the zip appends the commit count.
- Verified by loading both the repo root and the built zip into Edge:
  the content script injected on claude.ai and tagged Hebrew paragraphs
  and lists RTL, English LTR, code LTR. Then confirmed by the user on a
  real signed-in claude.ai chat in Edge (loaded unpacked from the repo).

### Confirmed: Ctrl+Alt+I DOES reach the session view (1.34493)
- User test settled the open question: with focus **inside the chat** and
  an English keyboard layout, `Ctrl+Alt+I` opens DevTools attached to
  `claude.ai/epitaxy/local_<id>` -- the session document, not the shell.
  Opening DevTools from the hamburger menu always yields the shell,
  because clicking the hamburger moves focus to the title-bar renderer;
  that is why running the snippet from there did nothing to the chat.
- So the shortest per-run flow is the user's own suggestion: click in the
  chat -> `Ctrl+Alt+I` -> `Ctrl+Enter` on the saved snippet, then leave
  the window open and re-apply with a single `Ctrl+Enter`. Documented as
  Option A; the main-process inspector remains as Option A2 for fixing
  every view at once.

### Snippet freshness is now reported instead of silently drifting
- The saved DevTools snippet cannot be refreshed automatically any more
  (that used to mean synthesizing keystrokes into the editor). Rather
  than let it drift silently, `LaunchLtr`/`Inject` now parse the version
  from the snippet header, compare it against the last announced one,
  and print an explicit re-paste instruction only when it changed -- with
  the new version already on the clipboard.

### Reverted: Claude 1.34493 REFUSES TO START with debugging switches
- The previous entry's `--remote-debugging-port` approach was wrong and
  broke launching entirely: the shortcut ran, Claude started, and exited
  immediately. Root cause, straight from the bundle:

  ```js
  if (Zz(process.argv) && !iB()) {
    fs.writeSync(2, 'Claude: refusing to start - a debugging or ' +
                    'network-override switch is present on the command line.
')
    process.exit(1)
  }
  ```

  `Zz` matches a blocklist (`remote-debugging-port`, `disable-web-security`,
  `host-rules`, ...) and `iB()` is satisfied only by a `CLAUDE_CDP_AUTH`
  token verified against an Anthropic Ed25519 public key. This is a
  deliberate vendor hardening with a signed-token escape hatch we cannot
  and should not forge -- so that channel is closed, permanently.
  Reading the blocklist earlier as "merely detected" was a misreading:
  the detection that only disables Claude-in-Chrome pairing is a
  *different* call site than the one that exits.
- `LaunchLtr` passes only `--lang=en-US --force-ui-direction=ltr` again
  (neither is on the blocklist), and `scripts/cdp-renderer.ps1` is deleted.
- Injection channel remains the shipped main-process inspector, enabled
  once per Claude run from the Developer menu.

### Removed the legacy CLAUDE_DEV_TOOLS=detach environment variable
- User-reported: DevTools popped open on every launch, even when starting
  Claude normally. That was this variable, set by `-Mode Setup` back when
  injection meant pasting into the DevTools Console.
- Nothing needs it now, so `Setup` clears it instead of setting it, and
  the value has been removed from the affected machine.

### Removed ALL synthetic input -- the tool no longer touches your desktop
- User report: the launcher "escapes Claude's boundaries, opens other
  things". Correct, and the root cause was structural: every UI-automation
  path (menu navigation, DevTools driving) worked by synthesizing mouse
  clicks at fixed coordinates and `SendKeys` keystrokes. Those go to
  whatever window is focused at that instant -- so any focus race, slow
  frame or stolen foreground leaked clicks and keystrokes into other
  applications. The focus guards reduced the odds but could not remove
  the hazard.
- Deleted (~400 lines): `Invoke-AutoInject` (the whole DevTools
  automation), `Enable-MainProcessDebugger`, `Invoke-NativeMenuItem`,
  `Set-TypingTarget`, `Restore-TypingLayout`, `Find-DevToolsWindow`, the
  DevTools title matching, and the mouse/keyboard/keyboard-layout
  P/Invokes. Nothing in the tool now calls `SendKeys`, `mouse_event`,
  `SetCursorPos`, `AppActivate` or `WM_INPUTLANGCHANGEREQUEST`.
- This also permanently fixes the "keyboard stuck on English" bug: the
  layout is never switched, so it can never be left switched.
- Injection is CDP-only now (`scripts/cdp-inject.ps1`): a local socket
  conversation with Electron that reaches every view at once and cannot
  affect focus. When the main-process inspector is closed, the tool
  prints the one-time menu step and stops instead of trying to click it.
- Trade-off, stated plainly: enabling the inspector is now a deliberate
  two-second user action once per Claude run (hamburger -> Developer ->
  Enable Main Process Debugger). That is the price of never letting the
  tool drive the desktop, and it is the right trade.

### Verified on Claude 1.34493.1.0
- Architecture unchanged from 1.30096: 8x WebContentsView/addChildView,
  no `<webview>` tags, same `Enable Main Process Debugger` menu item,
  same `developer_settings.json` gate. CDP injection path applies as-is.
- `--inspect` is still ignored (flag accepted, port never opens) and
  `process._debugProcess` is still absent from the bundle.

### NEW injection architecture: main-process inspector (CDP) -- 1.30096+
- Claude 1.30096 rebuilt the app shell as a LOCAL Vite renderer
  (`app.asar/.vite/renderer/main_window/index.html`, verified by
  extracting the bundle) that only draws the title bar and the
  connection-error overlay. The chat still lives at
  `claude.ai/epitaxy/local_*`, but in a WebContentsView that
  `Ctrl+Alt+I` (accelerator dead in the popup menu) and even
  "Show All Dev Tools" cannot attach DevTools to -- the whole
  UI-automation approach is unreachable on this version.
- New `scripts/cdp-inject.ps1` replaces it: it connects to Electron's
  main-process inspector -- a shipped feature (Developer -> Enable Main
  Process Debugger; the launcher now also passes `--inspect=9229` so
  it is open from launch) -- enumerates every webContents and injects
  the snippet into each via `webContents.debugger` +
  `Runtime.evaluate`. That is the same channel the DevTools console
  uses, so unlike `webContents.executeJavaScript()` it is not blocked
  by the renderers' CSP.
- Verified live on 1.30096.5.0: shell, chat session (268 elements
  tagged) and both preview panes injected in a single call, with zero
  keystrokes, focus stealing, window hunting or title matching -- the
  three things every previous Claude update broke.
- `LaunchLtr` and `Inject` now try CDP first and fall back to the old
  DevTools automation, so older builds keep working unchanged.
- Implementation note: build the payload with
  `[System.IO.File]::ReadAllText` + `ConvertTo-Json -InputObject`.
  `Get-Content` decorates its string with PS note-properties and
  `ConvertTo-Json` then serializes the whole object, which the debugger
  rejects as "Invalid parameters".

### Launcher: survive Claude 1.30096 -- developer_settings.json + docked DevTools
- Claude 1.30096 moved the dev-tools permission out of `config.json`
  into a dedicated `%APPDATA%\Claude\developer_settings.json`
  (`{"allowDevTools": true}`) -- found by reading the app bundle: the
  new gate parses only that file. `Set-AllowDevTools` now writes BOTH
  files (BOM-less: Node's `JSON.parse` rejects a BOM and the app then
  silently acts as if dev tools are disabled).
- The Ctrl+Alt+I accelerator survives (verified in the bundle,
  `CommandOrControl+Alt+I`), but DevTools can now open DOCKED inside
  the main window -- no separate top-level window, so the window-based
  finder saw nothing and inject died with "No DevTools window
  appeared". New fallback: when no window appears after the chord,
  assume docked (focus is inside DevTools), drive the Command Menu to
  `undock`, and wait again. DevTools persists the dock state per
  profile, so the fix is one-time and self-healing.
- The detached window title changed AGAIN (bare `Developer Tools`, no
  URL suffix, observed in a successful morning run) -- already matched
  by the existing `*Developer Tools*` pattern; noted for the record.
- The auto-restart of flagless instances (previous entry) was observed
  working in production during this update cycle.

### Launcher: survive Claude 1.26832 -- bidi-marked titles; auto-restart
- Claude 1.26832 wraps window titles in Unicode bidi control marks
  (U+202A "Claude" U+202C -- measured codepoint-by-codepoint), which
  silently broke `AppActivate('Claude')`, `FindWindow`, and the
  `'Claude*'` pattern checks -- hotkey injects failed with confusing
  "No DevTools window appeared" / empty-foreground symptoms.
  All title comparisons now strip bidi control marks first
  (`Strip-BidiMarks`), and activation always uses the EXACT marked
  title discovered by window enumeration (`Find-ClaudeMainTitle`).
  Verified live: Ctrl+Alt+I works unchanged on 1.26832 once the window
  is correctly focused.
- `LaunchLtr` now AUTO-RESTARTS a flagless instance: Store updates
  relaunch Claude without our CLI flags (mirrored window, ghost pane);
  clicking the LTR launcher in that state previously just focused the
  broken instance and told the user to quit manually. It now closes the
  flagless instance gracefully (falling back to Stop-Process, since the
  close button minimizes to tray) and proceeds with a fresh flagged
  launch -- post-update recovery is one click again.

### Launcher: survive Claude 1.259xx -- editor-focus click before sync
- Claude Desktop updated 1.22209 -> 1.25927 (new Electron/DevTools). Two
  findings from live re-verification on the new build:
  1. Quick Open's Enter now leaves FOCUS in the navigator, not the
     editor -- so the select-all/paste/save sync silently no-oped (the
     saved snippet was still v17, proving the sync had actually never
     landed on the old build either; the run step masked it because the
     stale snippet still produced correct-looking alignment). The
     status-bar Line/Column indicator is the tell. Auto-inject now
     CLICKS into the editor pane after Quick Open before syncing --
     verified live: saved snippet content flipped to v19 and ran.
  2. A Store update relaunches Claude WITHOUT the CLI flags; clicking
     the pinned shortcut then only focuses the flagless instance (by
     design). The remedy remains: quit fully, relaunch via the
     shortcut. Re-run InstallShortcut to refresh the (cosmetic) icons.
- Everything else survived the version bump unchanged: dynamic MSIX exe
  resolution, epitaxy URLs, window titles, allowDevTools, Ctrl+Alt+I,
  Quick Open '!' semantics, and Ctrl+Enter run.

### v19 (snippet) -- geometric title-bar pad, flush start-edge buttons
- With the launcher's unmirrored (LTR) window the OS controls sit on the
  right, so the app's hamburger/panel buttons can sit flush at the start
  edge -- but the old pad logic sniffed navigator.language, which the
  launcher's `--lang=en-US` falsifies, and could pad when it should not.
- The pad decision is now purely geometric: pad `padding-inline-start`
  only when `windowControlsOverlay.getTitlebarAreaRect().x > 0` (the OS
  controls actually occupy the left edge, i.e. a mirrored window), by
  exactly the controls' width (`rect.x`). Zero pad otherwise. The 140px
  locale fallback is removed entirely; legacy mirrored-window users
  without WCO should launch via `LaunchLtr` instead.
- Applied automatically everywhere via the self-update + snippet sync
  chain. Harness: 32/32 (the WCO path no-ops in a plain browser page).

### Launcher: DevTools zoom self-heal + stuck-modifier hardening
- User observed DevTools opening "zoomed out" at startup. Root cause: a
  chord's Ctrl can register as still held when the next typed character
  arrives while DevTools is busy loading -- the '-' in "!Claude-RTL"
  then lands as Ctrl+Minus (zoom out), and DevTools PERSISTS its zoom
  across sessions, so one race sticks forever.
- The Quick Open filter is now derived as lowercase alphanumerics only
  ("!claudertl" -- fuzzy matching still finds Claude-RTL), removing the
  hyphen and Shift chords from the typed stream entirely.
- Every inject now sends Ctrl+0 right after focusing DevTools:
  normalizes zoom going forward and heals any previously-stuck level.

### Docs: upgrade guide for pre-launcher installs
- README gained an "Upgrading from an older install" section: the
  canonical 3-step path (git pull -> InstallShortcut + pin -> verify the
  DevTools snippet is named `Claude-RTL`) for machines set up in the
  CopySnippet-and-paste era. Snippet content needs no manual update --
  the editor-sync refreshes it from the repo on first inject.

### Launcher: self-update on every launch/inject
- `LaunchLtr` and `Inject` now run a silent `git pull --ff-only` on the
  repo before copying the snippet, with `GIT_TERMINAL_PROMPT=0` so a
  credential prompt can never hang the hidden window. Offline, missing
  git, local changes, or a non-repo folder all skip silently.
- Combined with the DevTools editor-sync, installs are now fully
  self-maintaining: set up once per machine (README "One-time setup"
  checklist), then every launch runs the latest launcher + snippet.
- README's One-time setup section rewritten as the complete per-machine
  checklist (Setup -> save snippet named `Claude-RTL` -> InstallShortcut)
  -- this is the canonical "what other installs need to do" reference.

### v18 (snippet) -- RTL blockquote border flip; launcher auto-syncs snippet
- Live verification of v17 in the real app surfaced one cosmetic gap:
  Tailwind prose draws the blockquote bar with a physical `border-left`,
  so RTL quotes kept the bar on the wrong side. v18 flips bar + padding
  to the right for `blockquote:dir(rtl)`, matching prose's color via
  `--tw-prose-quote-borders` when defined. Harness: 32 assertions.
- The auto-inject now SYNCS the saved DevTools snippet from the repo on
  every run: after Quick Open opens the snippet in the editor, it does
  select-all + paste (clipboard holds the current inject-snippet.js) +
  save, then Ctrl+Enter. `git pull` + inject = latest snippet -- no
  manual re-pasting after updates. `-Mode Inject` now also copies the
  snippet to the clipboard for this purpose.

### Launcher: fully automatic launch flow (shared session view)
- User-verified: Claude REUSES one session WebContentsView across all
  sessions (switching chats keeps the injected RTL fixes). One
  injection per app launch therefore covers every session.
- `LaunchLtr`'s auto-inject now targets the session view instead of the
  shell: after the main window appears it CLICKS into the transcript
  area (62%/45% of the window) to move focus into the session view,
  opens DevTools, and verifies by title that it reached a
  `.../epitaxy/local_*` document -- if it caught the shell instead, it
  closes that DevTools and retries (up to 3 attempts). Verified live:
  click -> Ctrl+Alt+I attaches to the session document.
- End state: launching via the pinned "Claude (LTR)" icon is fully
  zero-touch -- LTR window, session view injected, DevTools closed.
  Ctrl+Alt+R remains as a manual fallback (e.g. if the launch-time
  click landed on the Home screen with no session open).

### Launcher: per-session `Inject` mode + Ctrl+Alt+R hotkey
- In-page overlay diagnostics revealed the real app architecture:
  Claude Desktop is a shell document (`claude.ai/epitaxy`) plus one
  document per Claude Code session (`claude.ai/epitaxy/local_<id>`)
  hosting the transcript, composer, and terminal. The snippet had only
  ever run in the shell; the session documents -- where the user
  actually reads and types -- were untouched (`style: false` there).
- Session views are native `WebContentsView`s, not `<webview>` tags
  (verified by scanning app.asar: 8x WebContentsView/addChildView,
  zero `<webview>`), so shell JavaScript cannot propagate into them.
  Injection must happen per session view, via its own DevTools.
- New `-Mode Inject`: with focus inside a session, opens DevTools for
  that session (Ctrl+Alt+I targets the focused webview), runs the
  saved snippet, closes DevTools, and restores the user's keyboard
  layout. `InstallShortcut` now also creates "Claude RTL Inject" with
  global hotkey **Ctrl+Alt+R**.
- Auto-inject closes the DevTools window it opened (the injected
  style/observers live in the page and survive), and `LaunchLtr`'s
  launch-time pass now only covers the shell document.
- Verified live in the user's session: after injection the session
  document reported `style: true`, user bubbles `rtl/rtl`, composer
  `dir=auto`.

### Launcher: auto-inject actually runs the snippet (Ctrl+Enter step)
- Screenshot-driven live debugging (window captures after every
  keystroke) revealed that on current DevTools (148), Quick Open's
  `!name` + Enter only OPENS the snippet in the Sources editor -- it
  does not run it. That is why every earlier attempt "succeeded"
  keystroke-wise yet nothing executed, and why the user's DevTools
  showed the snippet tab open.
- The sequence now ends with `Ctrl+Enter` (run the snippet open in the
  editor), verified live: green run-indicator on the snippet, Console
  drawer opened with the result, and the main window flipped to RTL.
  If Enter ever does run the snippet (older DevTools), running twice is
  harmless -- the snippet is idempotent.
- `Set-TypingTarget` gained a `SwitchToThisWindow` fallback:
  `AppActivate` alone loses to the Windows foreground lock when the
  user is actively working in another app (observed live against
  Outlook); the guard still refuses to type if focus cannot be won.

### Launcher: auto-inject fixes from live end-to-end debugging
- First real launch showed the snippet not running; live debugging on a
  running instance found two root causes:
  1. The detached DevTools window title is **"Developer Tools - <url>"**,
     not "DevTools" -- the wait loop's title pattern could never match.
  2. `CLAUDE_DEV_TOOLS=detach` did not auto-open DevTools at all on the
     current build, so there was no window to find in the first place.
- Auto-inject now: waits for the main Claude window, gives auto-open a
  10s grace, then opens DevTools itself (focus main window, switch its
  input language to en-US, send Ctrl+Alt+I -- verified working), then
  waits for the `*Developer Tools*` window and drives the Command Menu
  as before. Every keystroke target goes through the same
  focus-verify + layout-switch helper.
- `LaunchLtr` now writes a transcript to `%TEMP%\claude-rtl-launch.log`
  so failures are diagnosable when run hidden from the pinned shortcut.
- The full sequence (open DevTools via Ctrl+Alt+I -> Command Menu ->
  `!Claude-RTL` -> Enter) was executed live end-to-end on a running
  Claude Desktop 1.22209.3.0 and confirmed to reach the snippet.

### Launcher: auto-inject runs the existing `Claude-RTL` snippet name
- The auto-inject no longer requires renaming the DevTools snippet to
  `1`. It now targets the historical name `Claude-RTL` by default
  (matching existing installs; override with `-SnippetName`).
- The digit-only name was a workaround for `SendKeys` translating
  characters through the active keyboard layout. Root cause fixed
  instead: before typing, the launcher switches the DevTools window's
  input language to en-US (`LoadKeyboardLayout` +
  `WM_INPUTLANGCHANGEREQUEST`, per-window -- the rest of the desktop is
  unaffected). This also fixes a latent bug where the `Ctrl+Shift+P`
  chord itself ('p' resolves through the layout too) could mis-fire
  under a Hebrew layout.
- SendKeys metacharacters in custom snippet names are escaped.

### Launcher: zero-touch auto-inject in `LaunchLtr`
- After launching Claude, `LaunchLtr` now waits (up to 45s) for the
  detached DevTools window (`CLAUDE_DEV_TOOLS=detach`), focuses it,
  verifies via Win32 `GetForegroundWindow` that DevTools really is the
  foreground window (never types blind), and drives the DevTools
  Command Menu with synthetic keystrokes: `Ctrl+Shift+P` -> `!1` ->
  `Enter`, running the user's saved DevTools snippet named `1`.
- One-time prerequisite: save the snippet as a DevTools snippet named
  exactly `1` (Sources -> Snippets). The name must be a digit because
  `SendKeys` characters go through the active keyboard layout -- letters
  would come out as Hebrew characters under a Hebrew layout; digits are
  layout-safe.
- Every failure path (no DevTools window, focus stolen, activation
  failed) degrades gracefully with a warning; the snippet is already on
  the clipboard for manual paste.
- Combined with `InstallShortcut`, the full per-session flow is now one
  click: pinned icon -> LTR window -> DevTools opens -> snippet runs.
- Filed the ghost-pane bug upstream:
  https://github.com/anthropics/claude-code/issues/79038

### Launcher: `-Mode InstallShortcut` -- pinnable LTR launcher
- Creates a Start Menu shortcut "Claude (LTR)" with Claude's own icon
  that silently runs `-Mode LaunchLtr` (hidden PowerShell window). Pin
  it to the taskbar and launching Claude feels native again -- no
  console, no command to remember.
- `LaunchLtr` behavior change: if Claude is already running it now
  FOCUSES the existing window (like a normal app icon) instead of
  erroring -- Electron's single-instance lock would ignore the flags on
  a second launch either way.
- Verified there is no persistent alternative: the `locale` key in
  `%APPDATA%\Claude\config.json` was already `en-US` in a pre-bug
  backup, i.e. it controls app UI language only and does not stop the
  OS-locale window mirroring. Windows offers no per-app locale override
  for desktop (full-trust) apps, so the CLI flags must be applied on
  every launch -- hence the shortcut.
- Shortcut caveat: after a Microsoft Store update the icon may go
  generic (versioned exe path); the shortcut keeps working because it
  resolves the exe dynamically at launch. Re-run `InstallShortcut` to
  refresh the icon.

### Launcher: `-Mode LaunchLtr` -- ghost preview-pane workaround
- New launcher mode that starts Claude Desktop with
  `--lang=en-US --force-ui-direction=ltr`, forcing an unmirrored (LTR)
  window frame on Hebrew/Arabic Windows display languages.
- Motivation: on RTL-mirrored Windows, Claude Desktop draws its embedded
  browser/preview pane twice -- the live webview in one coordinate space
  and a snapshot layer in the mirrored one -- so a ghost copy of the pane
  floats over the chat (disappears when the pane has focus, returns on
  blur). Confirmed to reproduce with NO snippet injected (clean app
  restart), i.e. an upstream app bug, not an injection side effect.
- The mode resolves the MSIX executable dynamically from the package
  manifest (survives Store version bumps), copies the snippet to the
  clipboard, and refuses to run while Claude is already open --
  Electron's single-instance lock makes a second launch ignore CLI
  flags, so the flags would silently do nothing.
- `Claude-RTL.cmd` now delegates to `-Mode LaunchLtr` instead of
  activating the app via `shell:AppsFolder` (which cannot pass CLI
  arguments).
- Side effect of `--lang=en-US`: window controls return to the right,
  so the snippet's title-bar padding fallback correctly stays inactive.

### v17 (snippet) -- live epitaxy class inventory coverage
- Coverage extended using a class-name inventory dumped from the running
  Claude Desktop app (`[class*="epitaxy-"]` scan):
  - `.epitaxy-user-turn` -- the user's own message bubble. It is plain
    div text (no `<p>`), so the semantic tag set never matched it and
    Hebrew user messages stayed LTR. Now tagged `dir="rtl"` when they
    contain Hebrew, like the other epitaxy cards.
  - `.epitaxy-codeblock` / `.epitaxy-diff` -- Claude's code and diff
    containers. "codeblock" has no hyphen, so the generic
    `[class*="code-block"]` patterns did NOT match them. Both join the
    tagging skip-list and the forced-LTR CSS explicitly.
  - `.epitaxy-prompt-input` -- the composer, now covered by its own
    class in the input selector and CSS instead of relying only on
    contenteditable/framework-class heuristics.
- Removal helper updated accordingly (user-turn bubbles and prompt-input
  are cleaned up on `claudeRtlRemove()`).
- Harness grew to 31 assertions (user bubble, codeblock-as-divs, diff
  container, prompt-input-by-class). Zero attribute churn re-verified.

### Removed
- `styles/rtl.css` and the launcher's `-CssPath` parameter: dead since
  the snippet began embedding its own CSS. The file had drifted (v9-era
  copy, no button/table/epitaxy coverage) and nothing consumed it --
  `-CssPath` was parsed but never read. README and SECURITY.md updated
  to match.

### v16 (snippet) -- stateless re-evaluation; simulation test harness
- Added `test/simulation.html`: a 27-assertion harness that mimics Claude
  Desktop's rendering (Tailwind-prose absolute `::before` list markers,
  Claude-shipped `dir="ltr"` attributes, epitaxy cards, a composer,
  streaming mutations, code blocks). Serve the repo root over HTTP
  (`python -m http.server 8123`, or the bundled `.claude/launch.json`
  config) and open `/test/simulation.html` -- results render in-page and
  in `window.__rtlResults`. Run it before bumping any snippet version.
- The harness proved v15 still had six holes, all one bug class: the
  `:not([dir])` selectors treated "has a dir attribute" as "already
  processed", so elements Claude shipped with `dir="ltr"` (`<p>`, `<h2>`,
  `<table>`, epitaxy cards, individual `<li>`) were never re-evaluated --
  and neither were elements the snippet itself tagged early during
  streaming: a paragraph tagged `dir="auto"` while still English-only
  stayed LTR even after Hebrew streamed in.
- v16 switches every tagging pass to stateless re-evaluation: selectors
  match all target elements, each pass computes the desired dir from
  current content, and writes only when the value actually differs
  (verified zero attribute churn across idle re-tag passes). Streamed
  content now flips direction on the next observer tick.
- `<li>`/`<p>` descendants of RTL lists get any Claude-shipped `dir`
  stripped so they inherit the list direction (the v9 marker-side lesson).
- Shipped `dir="ltr"` on pure-English block elements is left alone (it
  resolves the same as `auto`; rewriting would fight React re-renders).
- Trimmed the v11-v15 history comments from the snippet header -- the
  paste payload shrinks by ~90 lines; history lives here and in git log.

### v15 (snippet) -- override Claude-shipped `dir="ltr"` on Hebrew lists
- Numbered/bulleted lists whose first item starts with an English acronym
  (e.g. `1. SHIMI (האחרונה): ...`) were staying LTR: markers on the left,
  padding on the wrong side, whole list unreadable. Diagnostic in DevTools
  confirmed Claude Desktop ships the offending `<ol>` with `dir="ltr"`
  already set (first-strong-char auto-detect on Claude's side).
- v14 used `ul:not([dir]), ol:not([dir])` as the list selector, so it
  skipped any list with a pre-existing dir attribute -- including these
  mis-detected ones. v15 selects `ul, ol` unconditionally and skips only
  lists that are already `dir="rtl"`. If Hebrew/Arabic appears anywhere
  in the list's textContent, dir="rtl" is set, overriding Claude's ltr.
- No changes to tables, epitaxy cards, editable inputs, or CSS.

### Launcher updates (post-initial-release)
- Added `-Mode Setup` that does the full one-shot install non-interactively:
  `EnableDevMode` + sets `CLAUDE_DEV_TOOLS=detach` user env var +
  broadcasts `WM_SETTINGCHANGE` to Explorer + copies the snippet to the
  clipboard. Intended path for both manual users and automated installs
  (e.g. Claude Code running through the script).
- `EnableDevMode` no longer requires `config.json` to pre-exist. If the
  user's roaming Claude profile directory is missing, it is created.
  If `config.json` is missing, a minimal one is created with just
  `allowDevTools: true`. Claude fills in its own keys on first launch.
- Removed the `Read-Host` Y/N prompts from `EnableDevMode` and
  `DisableDevMode`. Both actions are reversible (`DisableDevMode`),
  auto-backed-up, and the user already consented by specifying the
  mode -- there was no reason to second-guess. The `-NoConfirm` switch
  is retained as a no-op for backwards compatibility.
- This unblocks the install loop reported when running the script from
  inside Claude Code's non-interactive shell, where `Read-Host` never
  received input.
- `EnableDevMode` also no longer hard-errors when Claude Desktop's MSIX
  package is not yet installed. It writes the config anyway with a
  warning so the value is in place when Claude is installed later.

### v14 (snippet) -- Claude epitaxy UI (AskUserQuestion picker, branch row)
- Extends coverage to Claude Desktop's custom UI components built on the
  internal "epitaxy" design system: the AskUserQuestion picker
  (`.epitaxy-approval-card`) and the branch info row
  (`.epitaxy-branch-row`). Those cards are constructed from
  `<button>`/`<div>` with custom class names, not from semantic
  `<p>`/`<li>`/`<td>`, so the v13 tag set never matched them. The Q&A
  picker stayed LTR even when the question and option labels contained
  Hebrew.
- v14 adds `BUTTON` to the AUTO_TAGS tag set so any `<button>` whose text
  contains Hebrew/Arabic gets `dir="rtl"`. The button's flex layout
  reorders naturally (text/icon swap sides). Pure-English buttons get
  `dir="auto"` and keep their LTR layout.
- Adds a CLAUDE_CARD_SELECTOR pass that tags
  `.epitaxy-approval-card` / `.epitaxy-branch-row` with `dir="rtl"`
  when the card's textContent has Hebrew. Descendant flex containers
  inherit RTL direction and flip their child order accordingly.
- Adds `button` to the CSS `text-align: start` rule so button label
  text follows the button's resolved direction (right for Hebrew,
  left for English) instead of Tailwind's hard-coded `text-left`.

### v13 (snippet) -- mixed-content RTL + flipped tables
- Mixed-language paragraphs now force `dir="rtl"` even when the line
  starts with English. Earlier versions tagged `<p>`, `<td>`, etc with
  `dir="auto"`, which used first-strong-char to pick a direction:
  a line like `<strong>Note</strong> שים לב` auto-detected as LTR
  because the first strong char was "N". v13 sets `dir="rtl"` whenever
  any Hebrew/Arabic character appears anywhere in the element's
  textContent. Pure-English elements still get `dir="auto"` which
  resolves to LTR, so English-only paragraphs are unchanged.
- All tables outside code blocks now get `dir="rtl"`, which flips the
  column order to right-to-left. The previous CSS rule
  `table { direction: ltr !important }` is removed; the HTML dir
  attribute is the source of truth.
- Per-cell direction is still independent. `<td>`/`<th>` get `dir="rtl"`
  if their own text has Hebrew, `dir="auto"` otherwise. A pure-English
  cell in an RTL-ordered table stays left-aligned within its cell.
- The `[dir="rtl"]` ancestor skip in step 3 was narrowed to
  `ul[dir="rtl"], ol[dir="rtl"]` only. Cells inside an RTL table are
  no longer skipped, so they get their own per-content direction.

### v12 (snippet) -- chat input direction
- Broadens CSS input selectors to cover Lexical, ProseMirror, Tiptap,
  Quill, Slate, and `[aria-label*="Message"]` editors so the chat
  composer is reliably caught across Claude Desktop builds.
- JS sets `dir="auto"` on those input elements via the same tagging
  loop used for `<p>`/`<td>`/etc, so the input flips direction once
  the first strong character is typed (Hebrew -> RTL, English -> LTR).
- Drops `unicode-bidi: plaintext` from input CSS for the same reason
  v11 dropped it from `<p>`/`<li>`: when the editor is inside an
  explicit RTL ancestor, `plaintext` would override the inherited
  direction.

### v11 (snippet) -- mixed-language items in RTL lists
- v10 had `unicode-bidi: plaintext !important` on every `<p>`, `<li>`,
  `<td>`, etc. When a `<p>` was inside a `<ul dir="rtl">`, the `<p>`
  inherited element direction RTL but `plaintext` overrode the
  paragraph base direction to "first-strong of own content". For
  English-first mixed content the paragraph direction went LTR,
  giving a broken-looking split between the right-side marker and
  left-drifting content.
- v11 keeps `dir="rtl"` on the list, no longer applies `plaintext`
  to `<p>`/`<li>` etc, and tags `<p>`/`<td>`/etc with `dir="auto"`
  only when they are NOT inside an `[dir="rtl"]` ancestor. Inside
  RTL lists, elements inherit RTL direction and the bidi algorithm
  handles mixed Hebrew+English chunks within each line naturally.

### Changed in v10 (snippet) -- real-time tagging
- v9's tagAuto re-ran on a 3-second `setInterval`, leaving a 0--3 second
  gap between new content arriving and getting tagged. Visible for things
  like AskUserQuestion picker UIs and freshly-streamed assistant messages
  -- the bullet would render on the wrong side until the next interval.
- v10 adds a debounced `MutationObserver` on `document.body` that schedules
  a 200ms timeout on the first mutation in a burst, then runs `tagAuto()`.
  Subsequent mutations during the same 200ms window are coalesced into the
  single pending run. The observer callback itself does no heavy work.
- The observer does NOT watch attribute mutations, so our own `dir="rtl"`
  writes do not feed back into the observer (avoiding v3's cascade).
- Backup `setInterval` retained at 5 seconds for resilience against
  observer disconnects.

### Changed in v9 (snippet) -- working state for list markers
- v8 set `dir="rtl"` on `<ul>`/`<ol>` containing Hebrew but ALSO set
  `dir="auto"` on each `<li>`. CSS spec places list markers at the
  inline-start of the `<li>` itself, so the `<li>`'s direction is what
  matters -- and `dir="auto"` overrides any inherited direction. List
  items that started with English (e.g. an HTML tag in code formatting)
  detected as LTR, so markers stayed on the left even when the
  surrounding list was RTL.
- v9 keeps `dir="rtl"` on the list container but does NOT tag `<li>`.
  With no `dir` on the items, they inherit the list's direction. RTL
  list -> RTL `<li>` -> marker on the inline-start of the `<li>` =
  right edge.
- Tailwind prose draws markers as `::before` with
  `position: absolute; left: 0`, which is a physical offset that does
  not flip in RTL. v9 uses the `:dir(rtl)` pseudo-class to override
  those `::before` rules to `right: 0` whenever the computed direction
  is RTL (works for both attribute-set and inherited direction). The
  list and item `padding-left` are mirrored to `padding-right` the
  same way.
- Per-paragraph content within `<li>` still uses
  `unicode-bidi: plaintext` so a single line containing English code
  followed by Hebrew text still flows naturally as one paragraph
  rather than fragmenting.

### Changed in v8 (snippet)
- Attempted to fix list markers by tagging `<ul>`/`<ol>` with `dir="rtl"`
  via a Hebrew/Arabic content heuristic. Worked partially but markers
  still appeared on the wrong side because the per-`<li>` `dir="auto"`
  from v6/v7 overrode the inherited direction (see v9 note above).

### Changed in v7 (snippet)
- Identified the actual cause of the misplaced list markers: Claude renders
  message content with Tailwind Typography (`@tailwindcss/typography`,
  the `prose` plugin), which draws ordered- and unordered-list markers
  with `::before` pseudo-elements positioned at `position: absolute;
  left: 0`. `left` is a *physical* offset, not a logical one. Setting
  `dir="auto"` on the `<li>` correctly flips text direction, but the
  absolutely-positioned pseudo-marker stays glued to the left edge.
- v7 hides the prose `::before` markers (`display: none !important;
  content: none !important`) and uses the browser's native list markers
  with `list-style-position: inside`, so the marker joins the bidi text
  flow and the browser positions it according to the element's direction.
  Native markers natively respect `dir="auto"`.
- v7 also resets the prose-applied `padding-left` on `<li>` (which existed
  to make room for the absolute `::before` markers) so RTL text is no
  longer pushed away from the right edge.

### Changed in v6 (snippet)
- v5 used `* { unicode-bidi: plaintext !important }`. That applied the
  property to inline elements (span, strong, em, code, a) inside paragraphs
  too. Inline elements with `plaintext` become their own bidi paragraphs,
  which fragments mixed-content lines: a bullet item containing `<strong>`
  English keywords plus surrounding Hebrew text rendered as a stack of
  orphaned fragments, with bullets visually disconnected from their text.
- v6 scopes `unicode-bidi: plaintext` to block-level text containers only:
  `p, li, dt, dd, blockquote, td, th, summary, figcaption, caption, h1-h6`.
  Inline elements keep their default bidi behavior so mixed-language text
  inside a paragraph flows as a single line.
- Otherwise carries over v5: `dir="auto"` on those same block elements as
  the load-bearing mechanism, `setInterval` re-tag every 3s, no subtree
  observer, table column-order LTR.

### Changed in v5 (snippet)
- v4's pure-CSS approach to list markers (`* { unicode-bidi: plaintext }` +
  `list-style-position: inside`) lost the cascade against Claude's Tailwind
  prose CSS, which has higher specificity with `!important` on `<li>`. Lines
  inside lists rendered LTR even when content was Hebrew, leaving the
  marker on the wrong side.
- v4 also did nothing for tables; Claude inherits `direction: rtl` from a
  locale-aware Tailwind path, which flips column order from source.
- v5 sets HTML `dir="auto"` on `<li>`, `<p>`, `<td>`, `<th>` elements. The
  `dir` attribute is honored by the bidi algorithm below CSS-specificity,
  so it always wins. `auto` makes the browser auto-detect direction per
  element from the first strong character, so English and Hebrew items in
  the same list each get the right direction.
- v5 adds `table, thead, tbody, tfoot, tr, colgroup { direction: ltr
  !important }` so column order is preserved; per-cell direction is
  handled by `dir="auto"` on each `<td>`/`<th>`.
- v5 replaces v4's `MutationObserver` over `document.head` with a
  `setInterval` (3s) that re-runs the small `querySelectorAll` to tag
  newly-rendered list items. No subtree observer at all; the only
  observer left watches `document.head.childList` for re-adding the
  `<style>` if Claude removes it.
- `claudeRtlRemove()` cleans up the `dir="auto"` attributes we added (only
  on the four element tags we target, by tagName whitelist).

### Changed in v4 (snippet)
- v3 froze Claude. Two root causes:
  1. The MutationObserver watched `document.documentElement` with
     `subtree:true` and ran a TreeWalker plus a title-bar querySelector on
     every batch. Claude's React SPA produces thousands of mutations per
     second, so the observer callback became the dominant load.
  2. Setting `dir="rtl"` on text-bearing descendants of `<table>` cells
     interacted with React's reconciliation and ended up flipping table
     column order on the next render.
- v4 reverts to pure CSS. No DOM walker, no `dir` attributes added. List
  markers move to the correct side via `list-style-position: inside`,
  which puts the marker in the line box so the bidi algorithm positions
  it from the line's first strong character. Trade-off: English lists
  also get inside markers (slightly different visual layout, no
  functional issue).
- v4's MutationObserver watches only `document.head` with `childList:true`,
  and only re-adds the `<style>` if Claude removes it. `document.head`
  doesn't churn, so this observer is essentially idle.
- Title-bar pad is now applied once + on `geometrychange`, not on every
  mutation. A bounded retry covers the case where `.draggable` isn't
  present on the first frame.

### Changed in v3 (snippet)
- Snippet now walks the DOM, detects Hebrew/Arabic text, and tags the
  immediate text-bearing host with `dir="rtl"`. It also propagates
  `dir="rtl"` to the closest `<ul>`/`<ol>` ancestor so list markers
  (1., 2., 3., bullets) move to the correct side. v2's blanket `*`
  selector did not solve this; v3 uses targeted CSS plus DOM tagging.
- Snippet adds title-bar overlap fix using the
  `navigator.windowControlsOverlay` API: when the OS draws window
  controls on the inline-start side (Hebrew/Arabic locale on Windows
  11), it queries `getTitlebarAreaRect()` and applies
  `padding-inline-start` to the `.draggable:not(.draggable-none)` drag
  region so the menu button is no longer covered. Falls back to 140px
  padding when the WCO API is unavailable but the locale is RTL.
- CSS now mirrors the targeted approach informed by
  shraga100/claude-desktop-rtl-patch's runtime fix, reimplemented as a
  console snippet so we never modify `app.asar`. Code blocks get
  `direction:ltr; unicode-bidi:isolate` explicitly.
- Snippet exposes `claudeRtlRemove()` that also cleans up the
  `dir` attributes we added and the title-bar padding we set.

### Added
- Initial launcher `claude-rtl.ps1` with five modes:
  `Status`, `EnableDevMode`, `DisableDevMode`, `CopySnippet`, `PrintSnippet`.
- `styles/rtl.css` -- conservative bidirectional CSS using
  `unicode-bidi: plaintext` on text-bearing elements only. Code blocks
  are kept LTR explicitly.
- `scripts/inject-snippet.js` -- the snippet that goes into Claude
  Desktop's DevTools Console. Idempotent, includes `claudeRtlRemove()`
  for in-session undo, installs a `MutationObserver` to survive
  SPA route swaps.
- `docs/SECURITY.md` -- threat-model write-up explaining why the
  approach does not trip antivirus / EDR the way `app.asar` patching
  does.
- Atomic `config.json` editing with timestamped `.bak` backup before
  every write. Edits exactly one key (`allowDevTools`).
- Status mode that prints whether Claude is installed, whether it is
  running, and the current value of `allowDevTools`, with a numbered
  next-steps list.
- `Set-Clipboard` integration so `CopySnippet` puts the snippet on the
  clipboard and prints the five paste keystrokes.

### Changed
- Approach pivoted away from `--remote-debugging-port` + Chrome DevTools
  Protocol injection after verifying that Electron 30+ (Claude is on
  Electron 41.5.0) strips the flag at the CLI level before application
  JavaScript runs. The new approach uses the application's own
  officially-shipped Developer Mode feature, which writes the same
  config-file key the in-app menu writes.

### Removed
- The original CDP injector (`Send-CdpCommand`, `Receive-CdpResponse`,
  `Page.addScriptToEvaluateOnNewDocument`, `Runtime.evaluate`,
  `Watch` mode) -- unused on the current Electron build.
- The Win32 `PostMessage(WM_CLOSE)` graceful-close P/Invoke -- no
  longer needed because the script no longer launches Claude itself.
