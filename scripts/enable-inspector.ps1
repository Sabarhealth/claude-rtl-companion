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

# Window titles arrive wrapped in bidi isolates on a Hebrew/Arabic Windows, so
# 'Claude' never compares equal until they are stripped.
function Remove-BidiMarks {
    param([string]$Text)
    return ($Text -replace '[‎‏‪-‮]', '')
}

function Find-ByName {
    param($Element, [string]$Name)
    $cond = New-Object System.Windows.Automation.PropertyCondition($UIA::NameProperty, $Name)
    return $Element.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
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

$menuButton = Find-ByName $main 'Menu'
if (-not $menuButton) { Write-Info "The Menu button is not exposed; cannot open the menu."; exit 1 }

try {
    if (-not (Expand-Element $menuButton 'the menu')) { exit 1 }
    Start-Sleep -Milliseconds 700

    $developer = Find-ByName $main 'Developer'
    if (-not $developer) {
        # Gated on the workspace.developerModeEnabled policy: a managed
        # workspace can remove the submenu outright, and then nothing here or
        # in the UI can open the inspector.
        Write-Info "No Developer menu. A managed workspace may have disabled developer mode."
        exit 1
    }
    if (-not (Expand-Element $developer 'the Developer submenu')) { exit 1 }
    Start-Sleep -Milliseconds 700

    # Match on the prefix: the full label ends in "(localhost:6665)", and the
    # port has moved once already.
    $checkboxes = $main.FindAll(
        [System.Windows.Automation.TreeScope]::Descendants,
        (New-Object System.Windows.Automation.PropertyCondition(
            $UIA::ControlTypeProperty, [System.Windows.Automation.ControlType]::CheckBox)))
    $item = $checkboxes |
        Where-Object { (Remove-BidiMarks $_.Current.Name).StartsWith($ITEM_PREFIX) } |
        Select-Object -First 1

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
