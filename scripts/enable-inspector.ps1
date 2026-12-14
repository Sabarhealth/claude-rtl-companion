<#
.SYNOPSIS
    Turn on Claude Desktop's main-process inspector without the menu click.

.DESCRIPTION
    The inspector is opened by a checkbox in Claude's own hamburger menu, and
    nothing in the app can open it any other way: there is no second opener, no
    accelerator, no CLI switch that survives the startup guard, and
    process._debugProcess cannot reach a packaged MSIX process. All verified
    against 19.9903.

    What IS reachable is the menu itself. Claude's window exposes its UI to
    Windows UI Automation -- the mechanism screen readers use -- and that
    exposure includes the Menu button (ExpandCollapse), the Developer item
    (ExpandCollapse) and the debugger checkbox (Toggle). This script walks that
    chain and flips the checkbox.

    This is NOT synthetic input. Nothing is posted to the keyboard or mouse
    queue; each element's own automation provider is called directly, addressed
    by element, so there is nothing that could land in another window. That
    distinction is the whole point: an earlier version of this tool drove the
    menu with SendKeys and leaked keystrokes into other applications. No code
    in this repo synthesizes input, and this script does not change that.

    Two caveats, both in the README:
      * The menu opens and closes on screen for about a second, and can take
        focus off the composer. So this runs only when the inspector is
        actually closed -- once per Claude run.
      * Querying UI Automation makes Electron turn on Chromium's accessibility
        tree, which then stays on for the life of the process and is not free.

.PARAMETER Port
    The inspector port to wait for. The menu label carries it, but matching is
    done on the label's prefix so a future port move does not break the walk.

.PARAMETER WaitMs
    How long to wait for the port after toggling.

.OUTPUTS
    Exit 0: the inspector is open (either it already was, or this opened it).
    Exit 1: it could not be opened; the caller should fall back to asking the
    user to click the menu item.
#>
[CmdletBinding()]
param(
    [int]$Port = 6665,
    [int]$WaitMs = 4000
)

$ErrorActionPreference = 'Stop'

function Write-Info { param([string]$m) Write-Host "[enable-inspector] $m" }

# The label the checkbox carries, without the "(localhost:NNNN)" tail.
$ITEM_PREFIX = 'Enable Main Process Debugger'

function Test-InspectorOpen {
    param([int]$CandidatePort)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $connect = $client.ConnectAsync('127.0.0.1', $CandidatePort)
        if (-not $connect.Wait(400)) { return $false }
        return (-not $connect.IsFaulted)
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

if (Test-InspectorOpen $Port) {
    Write-Info "Inspector is already open on $Port."
    exit 0
}

try {
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
} catch {
    Write-Info "UI Automation is unavailable: $($_.Exception.Message)"
    exit 1
}

$UIA = [System.Windows.Automation.AutomationElement]

# Window titles and menu labels arrive wrapped in bidi marks on a Hebrew or
# Arabic Windows, so nothing compares equal until they are stripped.
#
# Built from code points rather than from literal characters on purpose. A .ps1
# that holds real U+200E bytes is read through the ANSI code page by Windows
# PowerShell 5.1 -- 1255 on a Hebrew machine -- which turns a character class
# of them into mangled bytes whose range swallows ordinary letters. It ate
# every "i": the menu label came back as "Enable Man Process Debugger" and no
# name ever matched. Keep this source pure ASCII.
$BIDI_CODES = @(0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
                0x2066, 0x2067, 0x2068, 0x2069)

function Remove-BidiMarks {
    param([string]$Text)
    if (-not $Text) { return '' }
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $Text.ToCharArray()) {
        if ($BIDI_CODES -notcontains [int]$ch) { [void]$sb.Append($ch) }
    }
    return $sb.ToString()
}

# Find the node with this name that is really the menu control.
#
# A name on its own is ambiguous, and dangerously so: the main window's tree
# includes the OPEN CHAT. Any message that renders "Developer" or "Menu" as its
# own text run -- bold, or inline code -- becomes a Text element named exactly
# that, and it sits ahead of the menu in tree order, so FindFirst returns chat
# content and GetCurrentPattern throws "Unsupported Pattern". Reported from a
# clean install where 'Developer' matched Text, Text, MenuItem, the two Text
# nodes being inside `Chat messages`. The failure therefore depends on what the
# conversation happens to show, which is why it passed here and failed there --
# and people whose chat is ABOUT this plugin are the likeliest to be bitten.
#
# So require both: the control type the menu actually uses, and the pattern we
# are about to call. Either test alone would have fixed the report; together
# they also survive page content that holds a Button named "Menu" or a
# collapsible row named "Developer".
function Find-MenuControl {
    param($Element, [string]$Name, $ControlType)
    $cond = New-Object System.Windows.Automation.AndCondition(
        (New-Object System.Windows.Automation.PropertyCondition($UIA::NameProperty, $Name)),
        (New-Object System.Windows.Automation.PropertyCondition($UIA::ControlTypeProperty, $ControlType)))
    foreach ($candidate in @($Element.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond))) {
        foreach ($pattern in $candidate.GetSupportedPatterns()) {
            if ($pattern.ProgrammaticName -like 'ExpandCollapse*') { return $candidate }
        }
    }
    return $null
}

function Expand-Element {
    param($Element, [string]$What)
    try {
        $Element.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
        return $true
    } catch {
        Write-Info "Could not open $What : $($_.Exception.Message)"
        return $false
    }
}

# Chromium does not build the renderer's accessibility tree until a UI
# Automation client asks for it, and a freshly opened submenu lands in that
# tree a beat after it is drawn. Fixed sleeps got this wrong: 700 ms was enough
# once the tree was warm from an earlier probe and not enough on a cold one, so
# the walk found the Developer menu and then reported its contents missing.
# Poll instead.
function Wait-ForElement {
    param([ScriptBlock]$Find, [int]$TimeoutMs = 4000)
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    while ((Get-Date) -lt $deadline) {
        $found = & $Find
        if ($found) { return $found }
        Start-Sleep -Milliseconds 150
    }
    return $null
}

$claudePids = @(Get-Process -Name claude -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -like '*WindowsApps\Claude_*\app\claude.exe' } |
    Select-Object -ExpandProperty Id)
if ($claudePids.Count -eq 0) { Write-Info "Claude is not running."; exit 1 }

# The menu lives on the MAIN window. Session windows carry their own title and
# have no Menu button, so picking by MainWindowHandle finds the wrong one --
# that mistake is what made this route look closed in the first place.
$main = $UIA::RootElement.FindAll(
        [System.Windows.Automation.TreeScope]::Children,
        [System.Windows.Automation.Condition]::TrueCondition) |
    Where-Object { $claudePids -contains $_.Current.ProcessId -and (Remove-BidiMarks $_.Current.Name) -eq 'Claude' } |
    Select-Object -First 1

if (-not $main) {
    Write-Info "Claude's main window is not open (only session windows). Open it, or click the menu item by hand."
    exit 1
}

# One walk at a time. A session start can run the injector while the launcher's
# watcher is running its own -- both were seen in the same second in a run log.
# Two walks that each read the checkbox as Off would both toggle it, and the
# second toggle CLOSES the inspector the first one opened. The mutex is held
# for the whole walk, and whoever gets it second re-checks the port below and
# finds the work already done. Process exit releases it, so a crash cannot
# wedge the next run.
$walkLock = New-Object System.Threading.Mutex($false, 'Local\claude-rtl-inspector-walk')
$haveLock = $false
try { $haveLock = $walkLock.WaitOne(30000) } catch { $haveLock = $false }
if (-not $haveLock) {
    Write-Info "Another walk is already running and did not finish in time."
    exit 1
}

try {

# Re-check now that the lock is held: a walk that finished while we waited has
# already opened the inspector, and toggling again would close it.
if (Test-InspectorOpen $Port) {
    Write-Info "Inspector is already open on $Port (opened while waiting)."
    exit 0
}

$menuButton = Find-MenuControl $main 'Menu' ([System.Windows.Automation.ControlType]::Button)
if (-not $menuButton) { Write-Info "The Menu button is not exposed; cannot open the menu."; exit 1 }

try {
    if (-not (Expand-Element $menuButton 'the menu')) { exit 1 }

    $developer = Wait-ForElement {
        Find-MenuControl $main 'Developer' ([System.Windows.Automation.ControlType]::MenuItem)
    }
    if (-not $developer) {
        # Gated on the workspace.developerModeEnabled policy: a managed
        # workspace can remove the submenu outright, and then nothing here or
        # in the UI can open the inspector.
        Write-Info "No Developer menu. A managed workspace may have disabled developer mode."
        exit 1
    }
    if (-not (Expand-Element $developer 'the Developer submenu')) { exit 1 }

    # Match on the prefix: the full label ends in "(localhost:6665)", and the
    # port has moved once already.
    $item = Wait-ForElement {
        $main.FindAll(
            [System.Windows.Automation.TreeScope]::Descendants,
            (New-Object System.Windows.Automation.PropertyCondition(
                $UIA::ControlTypeProperty, [System.Windows.Automation.ControlType]::CheckBox))) |
            Where-Object { (Remove-BidiMarks $_.Current.Name).StartsWith($ITEM_PREFIX) } |
            Select-Object -First 1
    }

    if (-not $item) { Write-Info "The debugger item is not in the Developer menu."; exit 1 }

    $toggle = $item.GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern)
    # Toggle() flips, so the state has to be read first: calling it on an item
    # that is already On would close the inspector this came here to open.
    if ($toggle.Current.ToggleState -eq [System.Windows.Automation.ToggleState]::On) {
        Write-Info "The menu item is already on, but the port is not answering yet."
    } else {
        $toggle.Toggle()
        Write-Info "Enabled the main-process debugger."
    }
} finally {
    # Always put the menu back, including on a failure partway through.
    try {
        $menuButton.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Collapse()
    } catch { }
}

$deadline = (Get-Date).AddMilliseconds($WaitMs)
while ((Get-Date) -lt $deadline) {
    if (Test-InspectorOpen $Port) { Write-Info "Inspector is open on $Port."; exit 0 }
    Start-Sleep -Milliseconds 250
}

Write-Info "The item was toggled but port $Port never opened."
exit 1

} finally {
    # Hold the walk lock until the port has been waited for, not just until the
    # toggle: a second walk that started in between would read the state before
    # the inspector finished coming up.
    if ($haveLock) { try { $walkLock.ReleaseMutex() } catch { } }
    try { $walkLock.Dispose() } catch { }
}
