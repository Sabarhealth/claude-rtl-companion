# Helpers shared by claude-rtl.ps1, scripts/cdp-inject.ps1 and
# scripts/enable-inspector.ps1.
#
# Each of those runs as its own process -- the mod and the launcher spawn them
# -- so this file is DOT-SOURCED, not imported as a module:
#
#     . (Join-Path $PSScriptRoot 'common.ps1')
#
# Everything here must stay pure ASCII. Windows PowerShell 5.1 reads a BOM-less
# .ps1 through the ANSI code page (1255 on a Hebrew machine), so a literal
# non-ASCII character in the source is mangled before the parser sees it. That
# is not theoretical: it once turned a character class of bidi marks into byte
# ranges that swallowed every letter "i", and the only symptom was a menu item
# that could never be found.
#
# PowerShell 5.1 only: no ternary, no &&/||, no null-coalescing.

# The Unicode bidi control marks, as code points.
#
# A regex class of \uXXXX escapes would be shorter, and .NET would resolve the
# escapes itself. It was tried and rejected: the editing tools in this project
# turned the escape text back into the real characters on the way to disk, so
# the file stopped being ASCII and the code-page bug above returned on the
# spot. Numbers cannot be transformed that way, which is the whole point.
$BIDI_CODES = @(0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
                0x2066, 0x2067, 0x2068, 0x2069)

function Remove-BidiMarks {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $Text.ToCharArray()) {
        if ($BIDI_CODES -notcontains [int]$ch) { [void]$sb.Append($ch) }
    }
    return $sb.ToString()
}

# Is anything listening on this loopback port?
#
# Reads the TCP listener table instead of dialling the port. A connect to a
# CLOSED loopback port is not refused instantly on Windows: measured at ~350 ms
# through TcpClient and ~2200 ms through Invoke-RestMethod. The listener table
# answers in ~2 ms and never emits a SYN. That matters because the watcher
# polls every couple of seconds and the closed port is the normal case.
function Test-PortOpen {
    param([int]$CandidatePort)
    try {
        $listeners = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    } catch {
        return $false
    }
    foreach ($listener in $listeners) {
        if ($listener.Port -eq $CandidatePort) { return $true }
    }
    return $false
}

# Claude Desktop's own processes.
#
# The MSIX install path is what tells them apart from the Claude Code CLI,
# which is also called claude.exe. Callers that need the main process rather
# than the renderers filter further themselves.
function Get-ClaudeDesktopProcess {
    return @(Get-Process -Name claude -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -like '*WindowsApps\Claude_*\app\claude.exe' })
}
