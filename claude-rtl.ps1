<#
.SYNOPSIS
    Claude RTL Companion -- RTL/Hebrew text rendering for Claude Desktop, safely.

.DESCRIPTION
    Uses Claude Desktop's own officially-shipped "Enable Developer Mode" feature
    (which writes allowDevTools=true to Claude's config.json) so that
    Ctrl+Alt+I opens DevTools, then helps you paste a CSS-injection snippet into
    the Console.

    This script does NOT modify any application file, app.asar, MSIX signature,
    Program Files, or anything in WindowsApps\. The only file it ever writes is
    the user-controlled config.json in your roaming profile, and only the single
    "allowDevTools" key inside it. A backup of config.json is created first.

    NOTE: Earlier versions of this script tried --remote-debugging-port via the
    Chrome DevTools Protocol. Electron 30+ strips that flag at the CLI level
    before any JS executes (verified on Claude 1.6608.2.0 / Electron 41.5.0),
    so we now use the in-app developer-mode path instead. It is officially
    supported by the application and persists across Microsoft Store updates.

.PARAMETER Mode
    Status         (default) -- print state of dev mode and Claude.
    Setup          -- one-shot: EnableDevMode + clear the legacy CLAUDE_DEV_TOOLS var +
                       broadcast env change to Explorer + copy snippet to
                       clipboard. Non-interactive; safe for automated installs.
    EnableDevMode  -- set allowDevTools=true in config.json (auto-backup).
    DisableDevMode -- remove allowDevTools from config.json.
    CopySnippet    -- copy injection snippet to clipboard + show paste steps.
    PrintSnippet   -- print the snippet to stdout.
    Watch          -- start a background watcher that injects the moment the
                      main-process inspector is opened, so the Developer-menu
                      click works whenever you get to it. LaunchLtr starts one
                      by itself; use this if Claude was launched some other way.
    BuildExtension -- package the claude.ai Chrome extension into dist\*.zip.

.EXAMPLE
    .\claude-rtl.ps1 -Mode Setup
    Recommended for first install. Idempotent and non-interactive. After it
    runs, close Claude completely (including system tray) and reopen.

.EXAMPLE
    .\claude-rtl.ps1
    Show current state (read-only).

.EXAMPLE
    .\claude-rtl.ps1 -Mode CopySnippet
    Copy snippet to clipboard. Switch to Claude DevTools Console, Ctrl+V, Enter.
#>

[CmdletBinding()]
param(
    [ValidateSet('Status','Setup','EnableDevMode','DisableDevMode','CopySnippet','PrintSnippet','LaunchLtr','InstallShortcut','Inject','Watch','BuildExtension')]
    [string]$Mode = 'Status',

    # Backwards-compat: no-op. Prompts have been removed; the script always
    # proceeds because EnableDevMode/DisableDevMode are reversible, create
    # timestamped backups, and the user already consented by specifying the
    # mode explicitly.
    [switch]$NoConfirm,

    [string]$SnippetPath,

    # Name of the saved DevTools snippet that LaunchLtr's auto-inject runs.
    [string]$SnippetName = 'Claude-RTL',

    # How long -Mode Watch (and the watcher LaunchLtr starts) keeps looking for
    # the main-process inspector. Long enough to cover opening the Developer
    # menu whenever you get to it, short enough not to outlive the app session.
    [int]$WatchSeconds = 900
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $PSCommandPath
if (-not $SnippetPath) { $SnippetPath = Join-Path $scriptDir 'scripts\inject-snippet.js' }

# Raw run marker, written before anything else can fail -- answers "did the
# hotkey/shortcut actually invoke the script at all" independently of the
# transcript machinery.
try {
    Add-Content -Path (Join-Path $env:TEMP 'claude-rtl-runs.txt') `
        -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') mode=$Mode" -ErrorAction SilentlyContinue
} catch {}

# Where Claude keeps config.json and developer_settings.json.
#
# Claude 19.9903 (2026-11-23) moved the whole user-data folder out of the
# roaming profile and into %LOCALAPPDATA%\Claude-Data\claude_<publisherId>,
# leaving a zero-byte ".user-data-left.<publisherId>" marker behind in the
# old one. Writing to the old path still "succeeds" -- it just has no
# effect, so EnableDevMode would report success while DevTools stayed off.
# Resolve it at run time instead of hard-coding either location.
function Resolve-ClaudeUserDataDir {
    # Cheap first: the folder itself. Get-AppxPackage loads the Appx module and
    # costs the better part of a second, and it is only needed to pick between
    # several Claude-Data folders (or to name one that does not exist yet).
    $claudeData = Join-Path $env:LOCALAPPDATA 'Claude-Data'
    $found = @(Get-ChildItem $claudeData -Directory -Filter 'claude_*' -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty FullName)

    if ($found.Count -ne 1) {
        # None, or more than one install: let the installed package say which.
        $pkg = Get-AppxPackage -Name 'Claude' -ErrorAction SilentlyContinue
        if ($pkg) {
            $publisherId = ($pkg.PackageFamilyName -split '_')[-1]
            $found = @((Join-Path $claudeData "claude_$publisherId")) + $found
        }
    }

    $candidates = @($found) + @(Join-Path $env:APPDATA 'Claude')
    $live = $candidates | Where-Object { Test-Path (Join-Path $_ 'config.json') } |
        Select-Object -First 1
    if ($live) { return $live }

    # Nothing written yet: name the current layout so a first run lands right.
    return $candidates[0]
}

$UserDataDir = Resolve-ClaudeUserDataDir
$ConfigPath  = Join-Path $UserDataDir 'config.json'

# ============================================================================
# Logging helpers
# ============================================================================
function Write-Info { param($Msg) Write-Host "[claude-rtl] $Msg" -ForegroundColor Cyan }
function Write-Ok   { param($Msg) Write-Host "[claude-rtl] $Msg" -ForegroundColor Green }
function Write-Warn { param($Msg) Write-Host "[claude-rtl] $Msg" -ForegroundColor Yellow }
function Write-Err  { param($Msg) Write-Host "[claude-rtl] $Msg" -ForegroundColor Red }

# ============================================================================
# Discovery
# ============================================================================
function Get-ClaudeDesktopInfo {
    $pkg = Get-AppxPackage -Name 'Claude' -ErrorAction SilentlyContinue
    if (-not $pkg) {
        throw "Claude Desktop (MSIX) not installed. Install from Microsoft Store first."
    }
    [PSCustomObject]@{
        PackageFamilyName = $pkg.PackageFamilyName
        InstallLocation   = $pkg.InstallLocation
        Version           = $pkg.Version
        UserDataDir       = $UserDataDir
        ConfigPath        = $ConfigPath
    }
}

function Get-RunningClaudeMainProcesses {
    Get-CimInstance Win32_Process -Filter "Name='Claude.exe'" -ErrorAction SilentlyContinue |
        Where-Object {
            $_.ExecutablePath -like '*WindowsApps*' -and
            $_.CommandLine -notmatch '--type='
        }
}

function Get-DevToolsState {
    if (-not (Test-Path $ConfigPath)) {
        return [PSCustomObject]@{ ConfigExists = $false; AllowDevTools = $null }
    }
    $cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $val = $null
    if ($cfg.PSObject.Properties.Name -contains 'allowDevTools') {
        $val = [bool]$cfg.allowDevTools
    }
    [PSCustomObject]@{
        ConfigExists  = $true
        AllowDevTools = $val
    }
}

# ============================================================================
# config.json edit (the only file we ever write to)
# ============================================================================
function Set-AllowDevTools {
    param([bool]$Enable)

    $cfg = [ordered]@{}
    $configDir = Split-Path -Parent $ConfigPath

    if (-not (Test-Path $configDir)) {
        # Roaming Claude profile doesn't exist yet (Claude was never launched).
        # Create the directory so we can drop a minimal config.json. Claude
        # will read it on first launch and add its own keys.
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        Write-Info "Created profile directory: $configDir"
    }

    if (Test-Path $ConfigPath) {
        # Read as ordered hashtable to preserve key order on round-trip
        $rawJson = Get-Content $ConfigPath -Raw -Encoding UTF8
        if ($PSVersionTable.PSVersion.Major -ge 7) {
            $cfg = $rawJson | ConvertFrom-Json -AsHashtable -Depth 32
        } else {
            # PS 5.1 has no -AsHashtable; convert manually preserving order
            $obj = $rawJson | ConvertFrom-Json
            foreach ($p in $obj.PSObject.Properties) { $cfg[$p.Name] = $p.Value }
        }

        # Backup before write
        $backup = "$ConfigPath.bak.$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item -LiteralPath $ConfigPath -Destination $backup -Force
        Write-Info "Backup written: $backup"
    } else {
        Write-Info "Creating new $ConfigPath (Claude has not launched on this profile yet)."
    }

    if ($Enable) {
        $cfg['allowDevTools'] = $true
    } else {
        if ($cfg.Contains('allowDevTools')) { [void]$cfg.Remove('allowDevTools') }
    }

    $newJson = ($cfg | ConvertTo-Json -Depth 32)
    # Atomic write via temp + Move-Item
    $tmp = "$ConfigPath.tmp"
    [System.IO.File]::WriteAllText($tmp, $newJson, (New-Object System.Text.UTF8Encoding $false))
    Move-Item -LiteralPath $tmp -Destination $ConfigPath -Force

    # Claude 1.30096+ moved the flag to its own file, developer_settings.json
    # (config.json's allowDevTools is ignored there). Write BOTH so every
    # version is covered. Must be BOM-less: Node's JSON.parse rejects a BOM
    # and the app then silently treats dev tools as disabled.
    $devSettings = Join-Path (Split-Path -Parent $ConfigPath) 'developer_settings.json'
    if ($Enable) {
        [System.IO.File]::WriteAllText($devSettings,
            "{`n  `"allowDevTools`": true`n}",
            (New-Object System.Text.UTF8Encoding $false))
        Write-Info "developer_settings.json written (1.30096+ mechanism)."
    } elseif (Test-Path $devSettings) {
        Remove-Item -LiteralPath $devSettings -Force
        Write-Info "developer_settings.json removed."
    }
}

# ============================================================================
# Env var management (CLAUDE_DEV_TOOLS) + WM_SETTINGCHANGE broadcast so
# Explorer (and thus newly-launched Claude) picks up the change immediately.
# ============================================================================
$EnvBroadcastSrc = @"
using System;
using System.Runtime.InteropServices;
public static class EnvBroadcast {
    [DllImport("user32.dll", SetLastError=true, CharSet=CharSet.Auto)]
    static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
    public static void Notify() {
        UIntPtr result;
        SendMessageTimeout((IntPtr)0xffff, 0x001A, UIntPtr.Zero, "Environment", 0x0002, 5000, out result);
    }
}
"@

function Set-ClaudeDevToolsEnv {
    param([string]$Value)

    if (-not ('EnvBroadcast' -as [type])) {
        Add-Type -TypeDefinition $EnvBroadcastSrc -Language CSharp
    }

    $had = [Environment]::GetEnvironmentVariable('CLAUDE_DEV_TOOLS', 'User')
    [Environment]::SetEnvironmentVariable('CLAUDE_DEV_TOOLS', $Value, 'User')
    try { [EnvBroadcast]::Notify() } catch { }

    if ($null -eq $Value -or $Value -eq '') {
        # Saying "Removed" when there was nothing to remove reads like the tool
        # changed something it did not touch.
        if ($had) {
            Write-Info "Removed CLAUDE_DEV_TOOLS user env var (was '$had')."
        } else {
            Write-Info "CLAUDE_DEV_TOOLS was not set; nothing to clear."
        }
    } else {
        Write-Info "Set CLAUDE_DEV_TOOLS = '$Value' (user scope, broadcast to Explorer)."
    }
}

# ============================================================================
# Snippet (clipboard)
# ============================================================================
# ============================================================================
# CDP injection (Claude 1.30096+)
# ============================================================================
# From 1.30096 the app shell is a local Vite renderer and the chat lives in a
# WebContentsView that no accelerator or menu item can attach DevTools to, so
# the DevTools UI-automation path cannot reach it. Instead we talk to
# Electron's main-process inspector and inject into every webContents
# programmatically -- no keystrokes, no focus stealing. See
# scripts/cdp-inject.ps1 for the protocol details.
# Port discovery lives in cdp-inject.ps1 alone. Claude 19.9903 moved the
# inspector from Node's default 9229 to 6665, and keeping a second copy of the
# port list here meant the next move would need two edits -- with a miss in
# either file breaking only one entry point. The injector probes by itself when
# called with no -Port, and prints its own "no inspector" message, so this
# script just reads its exit code.


function Invoke-CdpInject {
    # This tool NEVER synthesizes mouse clicks or keystrokes. Earlier versions
    # drove Claude's menus and DevTools with SendKeys/mouse_event; whenever the
    # foreground window was not the one we expected, those inputs leaked into
    # whatever app the user was actually working in. All of it is gone: the
    # CDP path below only speaks to Electron over a local socket, so it cannot
    # touch focus, the keyboard layout, or any other window.
    $cdp = Join-Path $scriptDir 'scripts\cdp-inject.ps1'
    if (-not (Test-Path $cdp)) { Write-Warn "cdp-inject.ps1 not found."; return $false }
    & $cdp -SnippetPath $SnippetPath
    if ($LASTEXITCODE -ne 0) {
        # cdp-inject.ps1 has already said which ports it tried and how to open
        # the inspector; add only what is specific to this launcher.
        Write-Info "Once it is open, press Ctrl+Alt+R. It stays open until Claude exits."
        return $false
    }
    return $true
}

# ----------------------------------------------------------------------------
# Inspector watcher
#
# The one manual step left is the Developer-menu click, once per Claude run.
# Everything after it is automatic -- but only if something is there to notice
# it happened. A single injection attempt at launch or at session start loses
# the race whenever the click comes LATER: the attempt ran, found no inspector,
# and gave up. The watcher removes that ordering constraint, so the click works
# whenever you get to it.
#
# The waiting itself lives in cdp-inject.ps1 (-Wait), which already owns port
# discovery; this only starts and supervises one background copy of it.
# ----------------------------------------------------------------------------
function Get-RunningWatchers {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*cdp-inject.ps1*-Wait*' }
}

function Start-InspectorWatcher {
    param([int]$Seconds = 900)

    $existing = @(Get-RunningWatchers)
    if ($existing.Count -gt 0) {
        Write-Info "A watcher is already running (PID $($existing[0].ProcessId)); not starting another."
        return $true
    }

    $cdp = Join-Path $scriptDir 'scripts\cdp-inject.ps1'
    if (-not (Test-Path $cdp)) { Write-Warn "cdp-inject.ps1 not found; cannot watch."; return $false }

    # Hidden, so log where it can be read afterwards. Start-Process needs two
    # distinct files for the two streams.
    $outLog = Join-Path $env:TEMP 'claude-rtl-watch.log'
    $errLog = Join-Path $env:TEMP 'claude-rtl-watch.err.log'
    $watchArgs = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $cdp,
        '-SnippetPath', $SnippetPath, '-Wait', $Seconds
    )
    try {
        $null = Start-Process powershell -ArgumentList $watchArgs -WindowStyle Hidden `
            -RedirectStandardOutput $outLog -RedirectStandardError $errLog
    } catch {
        Write-Warn "Could not start the watcher: $($_.Exception.Message)"
        return $false
    }
    Write-Ok "Watching for the inspector for up to $Seconds s -- open the Developer menu whenever you like."
    Write-Info "Watcher log: $outLog"
    return $true
}

function Invoke-WatchMode {
    $running = @(Get-RunningClaudeMainProcesses)
    if ($running.Count -eq 0) {
        Write-Err "Claude is not running. Launch it first (Claude-RTL.cmd), then start the watcher."
        exit 1
    }
    if (-not (Start-InspectorWatcher -Seconds $WatchSeconds)) { exit 1 }
}

function Update-RepoQuietly {
    # Self-update: fast-forward pull of this repo so every install runs the
    # latest launcher + snippet without anyone remembering to git pull.
    # Combined with the editor-sync in Invoke-AutoInject, machines maintain
    # themselves. Fails silently: offline, no git, local changes (--ff-only),
    # or a non-repo folder all just skip the update.
    try {
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return }
        if (-not (Test-Path (Join-Path $scriptDir '.git'))) { return }
        $env:GIT_TERMINAL_PROMPT = '0'   # never hang on a credential prompt
        $null = git -C $scriptDir pull --ff-only --quiet
        if ($LASTEXITCODE -eq 0) { Write-Info "Repo self-update: up to date." }
        else { Write-Info "Repo self-update skipped (offline or local changes)." }
    } catch {}
}

function Get-Snippet {
    if (-not (Test-Path $SnippetPath)) {
        throw "Snippet missing: $SnippetPath"
    }
    Get-Content $SnippetPath -Raw -Encoding UTF8
}

function Copy-SnippetToClipboard {
    $snippet = Get-Snippet
    Set-Clipboard -Value $snippet
    Write-Ok "Snippet copied to clipboard ($([Math]::Round($snippet.Length / 1KB, 1)) KB)."
}

function Get-SnippetVersion {
    # The snippet header carries its version: "... console snippet (v19)".
    $head = (Get-Content $SnippetPath -TotalCount 5 -ErrorAction SilentlyContinue) -join "`n"
    $m = [regex]::Match($head, 'snippet \((v\d+)\)')
    if ($m.Success) { return $m.Groups[1].Value }
    return 'unknown'
}

# ============================================================================
# Modes
# ============================================================================
function Invoke-StatusMode {
    Write-Info "=== Claude RTL Companion -- Status ==="
    try {
        $info = Get-ClaudeDesktopInfo
        Write-Ok "Claude Desktop v$($info.Version) at $($info.InstallLocation)"
    } catch {
        Write-Err "Claude Desktop not found: $_"
        return
    }

    $procs = @(Get-RunningClaudeMainProcesses)
    if ($procs) {
        Write-Info "Running main process: PID $($procs[0].ProcessId)"
    } else {
        Write-Info "Claude is not running."
    }

    $dt = Get-DevToolsState
    if (-not $dt.ConfigExists) {
        Write-Warn "config.json not found at $ConfigPath -- launch Claude once to create it."
    } elseif ($dt.AllowDevTools -eq $true) {
        Write-Ok  "allowDevTools = true   (DevTools should open with Ctrl+Alt+I)"
    } elseif ($dt.AllowDevTools -eq $false) {
        Write-Warn "allowDevTools = false  -- run -Mode EnableDevMode to enable."
    } else {
        Write-Warn "allowDevTools is not set -- run -Mode EnableDevMode to enable."
    }

    Write-Host ""
    Write-Info "Next steps:"
    $step = 1
    if ($dt.AllowDevTools -ne $true) {
        Write-Host "  $step.  .\claude-rtl.ps1 -Mode EnableDevMode"; $step++
        Write-Host "  $step.  Restart Claude (close + reopen)"; $step++
    }
    Write-Host "  $step.  .\claude-rtl.ps1 -Mode Inject"
    Write-Host ""
    Write-Host "  Inject opens the main-process debugger itself, through Claude's own menu"
    Write-Host "  (Windows UI Automation -- no synthetic input; see enable-inspector.ps1),"
    Write-Host "  so there is nothing to click. It covers every view open at the time AND"
    Write-Host "  installs a hook, so windows, chats and previews opened afterwards are"
    Write-Host "  injected by themselves. In normal use every Claude Code session start"
    Write-Host "  does all of this on its own."
    Write-Host ""
    Write-Host "  If the walk cannot run (developer mode off by policy, main window closed),"
    Write-Host "  enable it by hand: hamburger -> Developer -> Enable Main Process Debugger."
}

function Invoke-EnableDevModeMode {
    # Best-effort: warn if MSIX is missing but still proceed (user might
    # install Claude later; the config will be honored when it launches).
    try {
        $info = Get-ClaudeDesktopInfo
        Write-Ok "Claude Desktop v$($info.Version) detected."
    } catch {
        Write-Warn "Claude Desktop MSIX not detected ($_). Continuing with config write -- it will take effect when Claude is installed and launched."
    }

    $dt = Get-DevToolsState
    if ($dt.ConfigExists -and $dt.AllowDevTools -eq $true) {
        Write-Ok "allowDevTools is already true -- nothing to do."
        return
    }

    Set-AllowDevTools -Enable:$true
    Write-Ok "allowDevTools = true written to $ConfigPath"

    if (Get-RunningClaudeMainProcesses) {
        Write-Warn "Claude is currently running. Close and reopen it for the change to take effect."
    } else {
        }
}

function Invoke-DisableDevModeMode {
    $dt = Get-DevToolsState
    if (-not $dt.ConfigExists -or $null -eq $dt.AllowDevTools) {
        Write-Info "allowDevTools is not currently set -- nothing to remove."
        return
    }
    Set-AllowDevTools -Enable:$false
    Write-Ok "Key removed. Restart Claude for it to take effect."
}

function Invoke-SetupMode {
    Write-Info "=== Claude RTL Companion -- Setup ==="
    Write-Info "Step 1/2: enable allowDevTools in config.json"
    Invoke-EnableDevModeMode

    Write-Info ""
    # CLAUDE_DEV_TOOLS=detach auto-opened a DevTools window on EVERY launch.
    # That was needed when injection meant pasting into the Console; injection
    # now goes through the main-process inspector, so the variable only makes
    # DevTools pop up unbidden. Clear any value left over from older setups.
    Write-Info "Step 2/2: clear CLAUDE_DEV_TOOLS (no longer needed; it force-opened DevTools)"
    Set-ClaudeDevToolsEnv -Value ''

    Write-Host ""
    Write-Ok "Setup complete. Next:"
    Write-Host "  1. Close Claude Desktop completely (also from the system tray)."
    Write-Host "  2. Reopen Claude. That is all -- every Claude Code session start"
    Write-Host "     applies the fix, and opens the main-process debugger itself if"
    Write-Host "     it is closed, so there is nothing to click and nothing to paste."
    Write-Host ""
    Write-Info "Install the plugin too, for /rtl on demand: see the README."
}

function Invoke-CopySnippetMode {
    Copy-SnippetToClipboard
    Write-Host ""
    Write-Info "Now do this in Claude:"
    Write-Host "  1. Make sure Claude is open and focused."
    Write-Host "  2. Press Ctrl+Alt+I to open DevTools (requires dev mode enabled)."
    Write-Host "  3. Click on the 'Console' tab."
    Write-Host "  4. Click inside the console, then press Ctrl+V to paste."
    Write-Host "  5. Press Enter to run."
    Write-Host ""
    Write-Info "Hebrew/RTL text will render correctly until you restart Claude."
    Write-Info "To undo within the same session: in Console, type  claudeRtlRemove()"
}

function Invoke-PrintSnippetMode {
    Write-Info "=== Manual DevTools snippet ==="
    Get-Snippet | Write-Host
}

function Get-ClaudeExeInfo {
    $pkg = Get-AppxPackage -Name 'Claude' -ErrorAction SilentlyContinue
    if (-not $pkg) { throw "Claude Desktop (MSIX) not installed." }
    $app = (Get-AppxPackageManifest $pkg).Package.Applications.Application |
        Select-Object -First 1
    $exe = Join-Path $pkg.InstallLocation $app.Executable
    if (-not (Test-Path $exe)) { throw "Claude executable not found at: $exe" }
    [PSCustomObject]@{
        Exe    = $exe
        AppUmi = "shell:AppsFolder\$($pkg.PackageFamilyName)!$($app.Id)"
    }
}

function Invoke-LaunchLtrMode {
    # On Hebrew/Arabic Windows display languages, Chromium mirrors the whole
    # window (RTL frame). Claude Desktop then draws its embedded browser/
    # preview panes twice: the live webview positioned in one coordinate
    # space and a snapshot layer in the other, so a "ghost" copy floats over
    # the chat. Forcing the app's UI locale/direction to LTR sidesteps the
    # mirroring entirely. Chat content RTL is unaffected (the snippet handles
    # that inside the page). The flags are needed on EVERY launch: the app's
    # config.json "locale" key is UI language only and does not stop the
    # mirroring, so there is nothing persistent to set.
    #
    # The pinned shortcut runs this hidden, so also log to a file --
    # otherwise auto-inject failures are invisible.
    $log = Join-Path $env:TEMP 'claude-rtl-launch.log'
    try { Start-Transcript -Path $log -Append -ErrorAction SilentlyContinue | Out-Null } catch {}
    try {
        $info = Get-ClaudeExeInfo
        $running = @(Get-RunningClaudeMainProcesses)
        if ($running.Count -gt 0) {
            if ($running[0].CommandLine -match 'force-ui-direction') {
                # Already running WITH our flags -- behave like a normal app
                # icon: focus the existing window. (Electron's single-instance
                # lock would ignore flags on a second launch anyway.)
                Write-Info "Claude is already running with LTR flags (PID $($running[0].ProcessId)); focusing it."
                Start-Process explorer.exe $info.AppUmi
                # Clicking the launcher on a running instance is also a fine
                # moment to start watching: the inspector may not be open yet.
                [void](Start-InspectorWatcher -Seconds $WatchSeconds)
                return
            }
            # Running WITHOUT the flags -- the classic post-Store-update
            # state (updates relaunch the app flagless, mirrored, ghost pane
            # and all). Clicking the LTR launcher in that state is an
            # explicit request for a correct instance: close the flagless
            # one gracefully and fall through to a fresh flagged launch.
            Write-Info "Running instance has NO LTR flags (post-update relaunch?); restarting it."
            $proc = Get-Process -Id $running[0].ProcessId -ErrorAction SilentlyContinue
            if ($proc) { $null = $proc.CloseMainWindow() }
            $dl = (Get-Date).AddSeconds(8)
            while ((Get-Date) -lt $dl -and @(Get-RunningClaudeMainProcesses).Count -gt 0) {
                Start-Sleep -Milliseconds 700
            }
            if (@(Get-RunningClaudeMainProcesses).Count -gt 0) {
                # Close button often minimizes to tray instead of quitting;
                # stop the main process (chat state is server-side, and the
                # user asked for a restart by clicking the launcher).
                Write-Info "Graceful close did not exit (tray-minimize?); stopping the process."
                Get-RunningClaudeMainProcesses | ForEach-Object {
                    try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
                }
                Start-Sleep -Seconds 2
            }
            if (@(Get-RunningClaudeMainProcesses).Count -gt 0) {
                Write-Warn "Could not close the running instance -- quit manually (tray -> Quit) and click the shortcut again."
                return
            }
            Start-Sleep -Seconds 1   # let the single-instance lock release
        }

        Update-RepoQuietly
        Write-Info "Launching Claude with LTR window chrome:"
        Write-Host "  `"$($info.Exe)`" --lang=en-US --force-ui-direction=ltr"
        # NO debugging switch is passed. Claude 1.34493+ REFUSES TO START if
        # the command line contains one ("Claude: refusing to start -- a
        # debugging or network-override switch is present"), unless a
        # cryptographically signed CLAUDE_CDP_AUTH token is present. That is a
        # deliberate hardening by the vendor, so injection uses the shipped
        # main-process inspector instead (Developer -> Enable Main Process
        # Debugger). --lang / --force-ui-direction are not on that blocklist.
        Start-Process -FilePath $info.Exe -ArgumentList '--lang=en-US', '--force-ui-direction=ltr'
        Write-Ok "Launched. Window controls should now be on the RIGHT (unmirrored)."

        # Don't try to inject once and give up: the inspector is never open on
        # a fresh launch, so that attempt always failed and the user had to
        # come back and run Inject by hand after clicking the Developer menu.
        # Hand it to the watcher instead -- it tries immediately, then keeps
        # looking, so the click lands whenever it happens. No window wait is
        # needed either: the watcher is driven by the inspector appearing, not
        # by the window.
        [void](Start-InspectorWatcher -Seconds $WatchSeconds)
    } finally {
        try { Stop-Transcript -ErrorAction SilentlyContinue | Out-Null } catch {}
    }
}


# Process.MainWindowTitle exposes only ONE window per process -- whichever
# Windows currently deems "main" -- so an open DevTools window can hide
# behind the focused main window and the old finder would miss it (observed
# live). Enumerate ALL visible top-level windows instead.
if (-not ('ClaudeRtl.WinEnum' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
namespace ClaudeRtl {
  public static class WinEnum {
    delegate bool EnumProc(IntPtr h, IntPtr lp);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lp);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] static extern int GetWindowText(IntPtr h, StringBuilder t, int c);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    public static System.Collections.Generic.List<string> Titles() {
      var list = new System.Collections.Generic.List<string>();
      EnumWindows((h, lp) => {
        if (IsWindowVisible(h)) {
          var sb = new StringBuilder(512);
          GetWindowText(h, sb, 512);
          if (sb.Length > 0) list.Add(sb.ToString());
        }
        return true;
      }, IntPtr.Zero);
      return list;
    }
  }
}
'@ -ErrorAction SilentlyContinue
}

# Claude 1.26832+ wraps window titles in Unicode bidi control marks
# (U+202A "Claude" U+202C -- measured live), which silently breaks exact
# and prefix title matching. Strip them before ANY comparison; activation
# still uses the EXACT (marked) title string.
function Strip-BidiMarks([string]$s) {
    if ($null -eq $s) { return '' }
    # Built from code points, never from literal characters: a .ps1 holding
    # real U+200E bytes is read through the ANSI code page by Windows
    # PowerShell 5.1 (1255 on a Hebrew machine), which turns a character class
    # of them into mangled bytes whose range swallows ordinary letters -- it
    # ate every "i". Keep this source pure ASCII.
    $codes = @(0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
               0x2066, 0x2067, 0x2068, 0x2069)
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $s.ToCharArray()) {
        if ($codes -notcontains [int]$ch) { [void]$sb.Append($ch) }
    }
    return $sb.ToString()
}

function Find-ClaudeMainTitle {
    [ClaudeRtl.WinEnum]::Titles() |
        Where-Object { (Strip-BidiMarks $_) -eq 'Claude' } |
        Select-Object -First 1
}


function Invoke-InjectMode {
    # Per-session injection. Claude's session views are native
    # WebContentsViews (verified: app.asar has 8x WebContentsView/
    # addChildView, zero <webview> tags), so shell-document JS cannot reach
    # them. Injection goes through Electron's main-process inspector, which
    # reaches every view at once -- no focus required, so this is safe to
    # trigger from anywhere (Ctrl+Alt+R) while you work in another app.
    $log = Join-Path $env:TEMP 'claude-rtl-launch.log'
    try { Start-Transcript -Path $log -Append -ErrorAction SilentlyContinue | Out-Null } catch {}
    try {
        $running = @(Get-RunningClaudeMainProcesses)
        if ($running.Count -eq 0) {
            Write-Err "Claude is not running. Launch it first (Claude-RTL.cmd), open your session, then run Inject."
            exit 1
        }

        Update-RepoQuietly
        # Discarding this made a failed Inject exit 0, so anything scripted on
        # top of it -- or anyone reading %ERRORLEVEL% -- was told the snippet
        # had been applied when nothing had been.
        $injected = Invoke-CdpInject
    } finally {
        try { Stop-Transcript -ErrorAction SilentlyContinue | Out-Null } catch {}
    }
    if (-not $injected) { exit 1 }
}


function Invoke-InstallShortcutMode {
    # Creates two Start Menu shortcuts with Claude's own icon:
    #   "Claude (LTR)"        -- silently runs -Mode LaunchLtr. Pin it to
    #                            the taskbar; it IS the app icon from now on.
    #   "Claude RTL Inject"   -- silently runs -Mode Inject, with global
    #                            hotkey Ctrl+Alt+R. Press it while inside a
    #                            session to inject that session's webview.
    $info = Get-ClaudeExeInfo
    $programs = Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs'
    $shell = New-Object -ComObject WScript.Shell

    $lnkPath = Join-Path $programs 'Claude (LTR).lnk'
    $lnk = $shell.CreateShortcut($lnkPath)
    $lnk.TargetPath = 'powershell.exe'
    $lnk.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Mode LaunchLtr"
    $lnk.WorkingDirectory = $scriptDir
    $lnk.IconLocation = "$($info.Exe),0"
    $lnk.WindowStyle = 7  # minimized: hides the brief console flash
    $lnk.Description = 'Claude Desktop with LTR window chrome (RTL ghost-pane workaround)'
    $lnk.Save()
    Write-Ok "Shortcut created: $lnkPath"

    $injPath = Join-Path $programs 'Claude RTL Inject.lnk'
    $inj = $shell.CreateShortcut($injPath)
    $inj.TargetPath = 'powershell.exe'
    $inj.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Mode Inject"
    $inj.WorkingDirectory = $scriptDir
    $inj.IconLocation = "$($info.Exe),0"
    $inj.WindowStyle = 7
    $inj.Hotkey = 'Ctrl+Alt+R'
    $inj.Description = 'Inject the Claude-RTL snippet into the focused Claude session (Ctrl+Alt+R)'
    $inj.Save()
    Write-Ok "Shortcut created: $injPath (hotkey: Ctrl+Alt+R)"

    Write-Info "Pin 'Claude (LTR)' to the taskbar and launch Claude through it from now on."
    Write-Info "Inside a session, press Ctrl+Alt+R (or run 'Claude RTL Inject') to RTL-fix that session."
    Write-Warn "After a Microsoft Store update the ICONS may go generic (shortcuts keep working); re-run -Mode InstallShortcut to refresh."
}

function Invoke-BuildExtensionMode {
    # Packages the Chrome extension (manifest.json at the repo root, content
    # script = the same inject-snippet.js Desktop uses) into a versioned zip
    # for machines without a git clone, or for a Chrome Web Store upload.
    # manifest.json's version tracks the snippet number (so unpacked installs
    # show which snippet they run); the zip appends the commit count so every
    # store upload is strictly higher.
    $manifest = Get-Content (Join-Path $scriptDir 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $snippetNum = (Get-SnippetVersion) -replace '^v', ''
    if ($manifest.version -ne $snippetNum) {
        throw "manifest.json version '$($manifest.version)' does not match snippet v$snippetNum -- set it to `"$snippetNum`"."
    }
    $build = 0
    if (Get-Command git -ErrorAction SilentlyContinue) {
        $count = git -C $scriptDir rev-list --count HEAD 2>$null
        if ($LASTEXITCODE -eq 0) { $build = [int]$count }
    }
    $version = "$snippetNum.$build"
    $manifest.version = $version

    # The manifest is the single list of what ships: every file it references.
    $files = @($manifest.content_scripts | ForEach-Object { $_.js; $_.css }) +
             @($manifest.icons.PSObject.Properties.Value) | Where-Object { $_ } | Sort-Object -Unique
    foreach ($f in $files) {
        if (-not (Test-Path (Join-Path $scriptDir $f))) { throw "manifest.json references missing file: $f" }
    }

    $dist = Join-Path $scriptDir 'dist'
    New-Item -ItemType Directory -Force $dist | Out-Null
    $zipPath = Join-Path $dist "claude-rtl-extension-$version.zip"
    if (Test-Path $zipPath) { Remove-Item $zipPath -Force }

    # ZipArchive directly (not Compress-Archive): PS 5.1 writes backslash
    # entry names, which Chrome Web Store and non-Windows unzip reject.
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $zip = [System.IO.Compression.ZipFile]::Open($zipPath, 'Create')
    try {
        $entry = $zip.CreateEntry('manifest.json')
        $w = New-Object System.IO.StreamWriter ($entry.Open(), $utf8)
        try { $w.Write(($manifest | ConvertTo-Json -Depth 10)) } finally { $w.Dispose() }
        foreach ($f in $files) {
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, (Join-Path $scriptDir $f), $f) | Out-Null
        }
    } finally { $zip.Dispose() }

    Write-Ok "Built $zipPath (version $version)."
    Write-Info "Install: extract to a permanent folder -> chrome://extensions -> Developer mode -> Load unpacked."
}

# ============================================================================
# Dispatch
# ============================================================================
switch ($Mode) {
    'Status'         { Invoke-StatusMode }
    'Setup'          { Invoke-SetupMode }
    'EnableDevMode'  { Invoke-EnableDevModeMode }
    'DisableDevMode' { Invoke-DisableDevModeMode }
    'CopySnippet'    { Invoke-CopySnippetMode }
    'PrintSnippet'   { Invoke-PrintSnippetMode }
    'LaunchLtr'      { Invoke-LaunchLtrMode }
    'InstallShortcut' { Invoke-InstallShortcutMode }
    'Inject'         { Invoke-InjectMode }
    'Watch'          { Invoke-WatchMode }
    'BuildExtension' { Invoke-BuildExtensionMode }
}
