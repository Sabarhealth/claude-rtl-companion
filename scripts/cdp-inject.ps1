<#
.SYNOPSIS
    Inject the RTL snippet through Electron's main-process inspector (CDP).

.DESCRIPTION
    Claude Desktop 1.30096 rebuilt the shell as a local Vite renderer and the
    chat content lives in a separate WebContentsView that no menu item and no
    accelerator can attach DevTools to. The app does, however, ship
    "Enable Main Process Debugger" (Developer menu), which opens Node's
    inspector on 127.0.0.1 (port 6665 on 19.9903+, 9229 before it; the menu
    label shows the port). From there we can talk to the main process
    directly and call webContents.executeJavaScript() on EVERY view -- no UI
    automation, no focus stealing, no keystrokes. This is both simpler and far
    more resilient than driving the DevTools UI.

    Requires the debugger to be enabled once per app run:
        hamburger -> Developer -> Enable Main Process Debugger

.PARAMETER SnippetPath
    Path to inject-snippet.js (defaults to ../scripts/inject-snippet.js).

.PARAMETER Port
    Inspector port. Omit it to probe the known ports (6665, then 9229).

.PARAMETER Wait
    Seconds to keep watching for the inspector to appear before giving up.
    0 (default) tries once. Exit codes: 0 injected, 1 no inspector,
    2 Claude exited while waiting.

.PARAMETER ListOnly
    Only list the app's webContents (id, type, url) and exit.
#>
[CmdletBinding()]
param(
    [string]$SnippetPath,
    [int]$Port = 0,
    [switch]$ListOnly,

    # Seconds to keep watching for the inspector before giving up. 0 (the
    # default) means one attempt. Used by the launcher's background watcher so
    # the Developer-menu click works whenever it happens, not only before the
    # first session opens.
    [int]$Wait = 0,
    [int]$WatchIntervalSeconds = 2,

    # Do not try to open the inspector via Claude's own menu (see
    # enable-inspector.ps1) -- just report that it is closed. The walk opens
    # that menu on screen for about a second and can take focus off the
    # composer, so there is a way to say no to it.
    [switch]$NoAutoEnable,

    # Evaluate an arbitrary expression in the MAIN process and print the
    # result. Debugging aid for probing Electron APIs across versions.
    # Use -EvalFile for multi-line expressions (avoids shell quoting).
    [string]$Eval,
    [string]$EvalFile
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $PSCommandPath
if (-not $SnippetPath) { $SnippetPath = Join-Path $scriptDir 'inject-snippet.js' }

function Write-Info { param($Msg) Write-Host "[cdp-inject] $Msg" -ForegroundColor Cyan }
function Write-Ok   { param($Msg) Write-Host "[cdp-inject] $Msg" -ForegroundColor Green }
function Write-Err  { param($Msg) Write-Host "[cdp-inject] $Msg" -ForegroundColor Red }

# --------------------------------------------------------------------------
# Locate the main-process inspector target
# --------------------------------------------------------------------------
# Claude 19.9903 moved the inspector from Node's default 9229 to 6665. With no
# -Port, probe the known ports so one script serves both builds.
#
# Knock with a raw TCP connect before spending an HTTP request. Measured on
# this machine: a closed loopback port costs 2202 ms through
# Invoke-RestMethod but 356 ms through TcpClient, and the session-start
# auto-run pays that for every closed port before it can give up.
function Test-PortOpen {
    param([int]$CandidatePort, [int]$TimeoutMs = 400)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $connect = $client.ConnectAsync('127.0.0.1', $CandidatePort)
        if (-not $connect.Wait($TimeoutMs)) { return $false }
        return (-not $connect.IsFaulted)
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

$portsToTry = if ($Port -gt 0) { @($Port) } else { @(6665, 9229) }

function Find-InspectorTargets {
    foreach ($candidate in $portsToTry) {
        if (-not (Test-PortOpen $candidate)) { continue }
        try {
            $found = Invoke-RestMethod -Uri "http://127.0.0.1:$candidate/json/list" -TimeoutSec 5
            if ($found) { return [PSCustomObject]@{ Port = $candidate; Targets = $found } }
        } catch { }
    }
    return $null
}

# Is Claude Desktop itself still up? The MSIX path is what distinguishes it
# from the Claude Code CLI, which is also called claude.exe.
function Test-ClaudeRunning {
    $procs = @(Get-Process -Name claude -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -like '*WindowsApps\Claude_*\app\claude.exe' })
    return ($procs.Count -gt 0)
}

# Open the inspector ourselves rather than asking for the menu click. The
# walk is in enable-inspector.ps1 and is bounded: it is a no-op when the
# inspector is already open, and it opens Claude's own menu for about a second
# when it is not, so the tries are capped rather than run on every poll.
$autoEnableTries = 0
$MAX_AUTO_ENABLE = 3

function Invoke-AutoEnable {
    if ($NoAutoEnable) { return $false }
    if ($script:autoEnableTries -ge $MAX_AUTO_ENABLE) { return $false }
    $script:autoEnableTries++
    $enabler = Join-Path $PSScriptRoot 'enable-inspector.ps1'
    if (-not (Test-Path $enabler)) { return $false }
    & $enabler -Port $portsToTry[0]
    return ($LASTEXITCODE -eq 0)
}

$hit = Find-InspectorTargets

if (-not $hit) {
    if (Invoke-AutoEnable) { $hit = Find-InspectorTargets }
}

# -Wait: sit and watch for the inspector instead of giving up.
#
# Two things can still leave it closed: the automated walk failing (a managed
# workspace with developer mode off, say), and the main window not existing
# yet -- the launcher starts this watcher right after launching Claude, when
# there is nothing to open a menu on. So the loop retries the walk a couple of
# times as the app comes up, and otherwise waits for a human click, which it
# then picks up whenever it happens. No input is synthesized either way.
if (-not $hit -and $Wait -gt 0) {
    Write-Info "Waiting up to $Wait s for the inspector (hamburger -> Developer -> Enable Main Process Debugger)."
    $deadline = (Get-Date).AddSeconds($Wait)
    $nextAutoEnable = (Get-Date).AddSeconds(15)
    while (-not $hit -and (Get-Date) -lt $deadline) {
        if (-not (Test-ClaudeRunning)) {
            Write-Info "Claude is no longer running; stopping the watch."
            exit 2
        }
        Start-Sleep -Seconds $WatchIntervalSeconds
        $hit = Find-InspectorTargets
        if (-not $hit -and (Get-Date) -ge $nextAutoEnable) {
            $nextAutoEnable = (Get-Date).AddSeconds(15)
            if (Invoke-AutoEnable) { $hit = Find-InspectorTargets }
        }
    }
    if (-not $hit) { Write-Info "Gave up after $Wait s; the inspector was never opened." }
}

if (-not $hit) {
    Write-Err "No inspector on 127.0.0.1 ($($portsToTry -join ', '))."
    Write-Info "Enable it once per app run: hamburger menu -> Developer -> Enable Main Process Debugger."
    Write-Info "The menu label shows the port it opens."
    exit 1
}
$Port = $hit.Port
$targets = $hit.Targets
Write-Info "Inspector found on port $Port."
$wsUrl = ($targets | Select-Object -First 1).webSocketDebuggerUrl
if (-not $wsUrl) { Write-Err "Inspector target has no webSocketDebuggerUrl."; exit 1 }

# --------------------------------------------------------------------------
# Minimal CDP client over WebSocket
# --------------------------------------------------------------------------
$cts = New-Object System.Threading.CancellationTokenSource

function Connect-Cdp {
    $socket = New-Object System.Net.WebSockets.ClientWebSocket
    $null = $socket.ConnectAsync([Uri]$wsUrl, $cts.Token).GetAwaiter().GetResult()
    return $socket
}

# Evaluating in a webContents that has no renderer behind it tears down the
# main-process inspector connection itself. We filter those out below, but the
# socket is cheap to rebuild and one bad view must not cost us the rest of the
# run -- before 7b7ef38 a single such view aborted the socket and every view
# after it in the iteration order was skipped, the chat session included.
function Restore-Cdp {
    if ($script:ws -and $script:ws.State -eq [System.Net.WebSockets.WebSocketState]::Open) { return $true }
    try { if ($script:ws) { $script:ws.Dispose() } } catch { }
    try {
        $script:ws = Connect-Cdp
        return $true
    } catch {
        Write-Err "Could not reopen the inspector connection: $($_.Exception.Message)"
        return $false
    }
}

$script:ws = Connect-Cdp

$script:cdpId = 0
function Invoke-Cdp {
    param([string]$Expression)
    $script:cdpId++
    $msg = @{
        id     = $script:cdpId
        method = 'Runtime.evaluate'
        params = @{
            expression    = $Expression
            returnByValue = $true
            awaitPromise  = $true
            includeCommandLineAPI = $false
        }
    } | ConvertTo-Json -Depth 10 -Compress

    $bytes = [System.Text.Encoding]::UTF8.GetBytes($msg)
    $seg = New-Object System.ArraySegment[byte] -ArgumentList @(,$bytes)
    $null = $script:ws.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $cts.Token).GetAwaiter().GetResult()

    # Read until we see our id (inspector also emits unsolicited events).
    $deadline = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $deadline) {
        $sb = New-Object System.Text.StringBuilder
        do {
            $buf = New-Object byte[] 65536
            $rseg = New-Object System.ArraySegment[byte] -ArgumentList @(,$buf)
            $res = $script:ws.ReceiveAsync($rseg, $cts.Token).GetAwaiter().GetResult()
            [void]$sb.Append([System.Text.Encoding]::UTF8.GetString($buf, 0, $res.Count))
        } while (-not $res.EndOfMessage)

        $obj = $sb.ToString() | ConvertFrom-Json
        if ($obj.id -eq $script:cdpId) {
            if ($obj.error) { throw "CDP error: $($obj.error.message)" }
            if ($obj.result.exceptionDetails) {
                throw "JS exception: $($obj.result.exceptionDetails.exception.description)"
            }
            return $obj.result.result.value
        }
    }
    throw "CDP timeout waiting for response id $($script:cdpId)"
}

# `require` is not exposed in the inspector's default context; reach the app's
# module system through the main module instead.
$req = "process.mainModule.require('electron')"

try {
    if ($EvalFile) { $Eval = Get-Content $EvalFile -Raw -Encoding UTF8 }
    if ($Eval) {
        $out = Invoke-Cdp $Eval
        Write-Host $out
        exit 0
    }

    # ---------------------------------------------------------------------
    # Enumerate webContents
    # ---------------------------------------------------------------------
    # getOSProcessId() is the one that matters: a webContents with no renderer
    # behind it reports 0, and evaluating in it kills the inspector connection.
    # The title is what identifies a session window, whose own frame is
    # about:blank until the session is shown.
    $listExpr = @"
JSON.stringify($req.webContents.getAllWebContents().map(w => ({
  id: w.id, type: w.getType(), url: (w.getURL()||'').slice(0, 120),
  title: (w.getTitle()||'').slice(0, 40),
  pid: w.getOSProcessId(), destroyed: w.isDestroyed()
})))
"@
    $list = (Invoke-Cdp $listExpr) | ConvertFrom-Json
    Write-Info "webContents found: $($list.Count)"
    foreach ($wc in $list) {
        # No ternary: these scripts run under Windows PowerShell 5.1.
        $label = $wc.url
        if (-not $label) { $label = $wc.title }
        Write-Host ("  [{0}] {1,-10} pid={2,-6} {3}" -f $wc.id, $wc.type, $wc.pid, $label)
    }

    if ($ListOnly) { exit 0 }

    # ---------------------------------------------------------------------
    # Inject into every non-devtools, non-destroyed view.
    # The snippet is idempotent, so injecting broadly is safe and covers the
    # shell, the content view, and any future extra views automatically.
    # ---------------------------------------------------------------------
    if (-not (Test-Path $SnippetPath)) { Write-Err "Snippet not found: $SnippetPath"; exit 1 }
    # ReadAllText, NOT Get-Content: Get-Content decorates its output string
    # with PS note-properties, and ConvertTo-Json then serializes the whole
    # decorated object ({"value":"...","Home":...}) instead of a JSON string
    # literal -- which the debugger rejects as "Invalid parameters".
    $snippet = [System.IO.File]::ReadAllText($SnippetPath, [System.Text.Encoding]::UTF8)
    # Ship the source as a JS string literal via JSON encoding, then eval it
    # inside each renderer.
    $snippetJson = ConvertTo-Json -InputObject $snippet -Compress

    # ---------------------------------------------------------------------
    # Persistent hook: inject every view that appears LATER, by itself.
    #
    # Injecting the views that exist right now covers only this moment. Claude
    # opens new WebContentsViews constantly -- a session in its own window, a
    # new chat, an incognito chat, a preview pane -- and each arrives after the
    # run that injected the others, which is why new windows looked untouched.
    #
    # Installing an app-level 'web-contents-created' listener in the MAIN
    # process fixes that class of problem rather than one instance of it: the
    # listener lives as long as Claude does, so every view created from here
    # on is injected on its own dom-ready, with nothing to re-run. dom-ready
    # also fires again after a navigation, so a view that reloads is re-covered.
    # ---------------------------------------------------------------------
    $hookExpr = @"
(() => {
  const e = $req;
  globalThis.__rtlSource = $snippetJson;

  const run = async wc => {
    if (!wc || wc.isDestroyed()) return;
    const url = wc.getURL() || '';
    if (url.startsWith('devtools://')) return;
    let attached = false;
    try { wc.debugger.attach('1.3'); attached = true; }
    catch (err) { if (!wc.debugger.isAttached()) return; }
    try {
      await wc.debugger.sendCommand('Runtime.evaluate', {
        expression: globalThis.__rtlSource,
        returnByValue: true,
        allowUnsafeEvalBlockedByCSP: true,
      });
    } catch (err) { /* a view that went away mid-flight is not an error */ }
    if (attached) { try { wc.debugger.detach(); } catch (_) {} }
  };

  // Bind a view once; dom-ready repeats per navigation, which is what we want.
  const bind = wc => {
    if (!wc || wc.__rtlBound) return;
    wc.__rtlBound = true;
    wc.on('dom-ready', () => run(wc));
  };

  for (const wc of e.webContents.getAllWebContents()) bind(wc);

  if (!globalThis.__rtlHooked) {
    globalThis.__rtlHooked = true;
    e.app.on('web-contents-created', (_ev, wc) => bind(wc));
  }
  return 'ok';
})()
"@
    try {
        $null = Invoke-Cdp $hookExpr
        Write-Ok "Future views will be injected automatically (new windows, chats, previews)."
    } catch {
        Write-Info "Could not install the auto-inject hook: $($_.Exception.Message)"
        Write-Info "Views open right now are still injected below; new ones will need another run."
    }

    # Views worth evaluating in.
    #
    # pid 0 is the filter that matters: such a webContents has no renderer
    # process behind it, and evaluating in it aborts the inspector connection
    # -- which used to take every view after it in the iteration order down
    # with it, the chat session included.
    #
    # about:blank is NOT skipped any more. A session opened in its own window
    # keeps about:blank as its frame URL until the session is shown (its title
    # is already the session name), so skipping it skipped exactly the windows
    # that were reported as not picking the snippet up. Injecting a genuinely
    # blank frame is harmless: the snippet tags nothing and leaves an observer
    # that catches the content when it arrives.
    $targetsToInject = $list | Where-Object {
        -not $_.destroyed -and $_.type -ne 'remote' -and $_.pid -gt 0 -and
        $_.url -notlike 'devtools://*' -and $_.url -notlike 'data:*'
    }
    $okCount = 0
    foreach ($wc in $targetsToInject) {
        # webContents.executeJavaScript() is subject to the renderer's CSP and
        # fails on Claude's sandboxed views ("Script failed to execute").
        # webContents.debugger + Runtime.evaluate is the same channel the
        # DevTools console uses, so it is NOT CSP-restricted. Fall back to
        # executeJavaScript only if the debugger cannot attach (e.g. DevTools
        # is already open on that view).
        $injectExpr = @"
(async () => {
  const wc = $req.webContents.fromId($($wc.id));
  if (!wc || wc.isDestroyed()) return 'gone';
  let attached = false;
  try {
    try { wc.debugger.attach('1.3'); attached = true; }
    catch (e) { if (!wc.debugger.isAttached()) throw e; }
    // Keep the parameter set minimal -- Electron's debugger rejects some
    // optional CDP fields with "Invalid parameters".
    // allowUnsafeEvalBlockedByCSP is what lets this bypass the renderer CSP
    // that blocks webContents.executeJavaScript().
    const r = await wc.debugger.sendCommand('Runtime.evaluate', {
      expression: $snippetJson, returnByValue: true, allowUnsafeEvalBlockedByCSP: true
    });
    if (r && r.exceptionDetails) return 'ERR: ' + (r.exceptionDetails.exception && r.exceptionDetails.exception.description || 'exception');
    return String((r && r.result && r.result.value) ?? 'ok');
  } catch (e) {
    try {
      const r2 = await wc.executeJavaScript($snippetJson, true);
      return String(r2) + ' (via executeJavaScript)';
    } catch (e2) { return 'ERR: ' + e.message; }
  } finally {
    if (attached) { try { wc.debugger.detach(); } catch (_) {} }
  }
})()
"@
        try {
            $r = Invoke-Cdp $injectExpr
            if ($r -like 'ERR:*' -or $r -eq 'gone') {
                Write-Info ("  [{0}] {1}" -f $wc.id, $r)
            } else {
                Write-Ok ("  [{0}] {1}" -f $wc.id, $r)
                $okCount++
            }
        } catch {
            Write-Info ("  [{0}] failed: {1}" -f $wc.id, $_.Exception.Message)
            # A view that takes the socket down with it must cost us that view
            # and nothing else: reopen and carry on with the remaining ones.
            if (-not (Restore-Cdp)) { break }
        }
    }
    Write-Ok "Injected into $okCount view(s)."
} finally {
    try { $null = $script:ws.CloseAsync([System.Net.WebSockets.WebSocketCloseStatus]::NormalClosure, 'done', $cts.Token).GetAwaiter().GetResult() } catch {}
    $script:ws.Dispose()
}
