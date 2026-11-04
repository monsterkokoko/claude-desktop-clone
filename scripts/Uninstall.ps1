<#
.SYNOPSIS
    Removes the desktop shortcuts created by Setup.ps1. Optionally deletes the
    profile data (logins/history) too.

.PARAMETER Profile
    Profile names to remove. Default: Work, Personal.

.PARAMETER InstallDir
    Where the launcher scripts (bin\) were installed. Default:
    %USERPROFILE%\ClaudeProfiles. (Profile *data* lives under %APPDATA%\<name>.)

.PARAMETER RemoveData
    Also delete the isolated profile data directories (this signs you out and
    erases that profile's local history). The "Work" profile that reuses
    %APPDATA%\Claude is never deleted.
#>
[CmdletBinding()]
param(
    [string[]]$Profile = @('Work', 'Personal'),
    [string]$InstallDir = (Join-Path $env:USERPROFILE 'ClaudeProfiles'),
    [switch]$RemoveData
)

$desktop = [Environment]::GetFolderPath('Desktop')

foreach ($name in $Profile) {
    $lnk = Join-Path $desktop "Claude ($name).lnk"
    if (Test-Path $lnk) {
        Remove-Item $lnk -Force
        Write-Host "Removed shortcut: $lnk" -ForegroundColor Yellow
    }

    if ($RemoveData) {
        # Profile data lives under %APPDATA%\<name> (see Setup.ps1), not -InstallDir.
        $dataDir = Join-Path $env:APPDATA $name
        if ($name -ieq 'Work' -or $dataDir -ieq (Join-Path $env:APPDATA 'Claude')) {
            # %APPDATA%\Claude is the main login shared with the Start-menu app.
            Write-Host "Skipping data removal for '$name' (shared main login)." -ForegroundColor DarkYellow
        } elseif (Test-Path $dataDir) {
            Remove-Item $dataDir -Recurse -Force
            Write-Host "Removed profile data: $dataDir" -ForegroundColor Yellow
        }
    }
}

# Unregister the claude:// profile chooser (Setup.ps1's Register-ClaudeLinkHandler).
# Only our own keys and our one RegisteredApplications value are touched; if it
# was the default for claude://, Windows falls back to the app's own handler.
$removed = $false
foreach ($key in 'HKCU:\Software\Classes\ClaudeProfiles.Link', 'HKCU:\Software\ClaudeProfiles') {
    if (Test-Path $key) { Remove-Item $key -Recurse -Force; $removed = $true }
}
$registered = 'HKCU:\Software\RegisteredApplications'
if ((Test-Path $registered) -and $null -ne (Get-ItemProperty $registered -Name ClaudeProfiles -ErrorAction SilentlyContinue)) {
    Remove-ItemProperty $registered -Name ClaudeProfiles
    $removed = $true
}
if ($removed) { Write-Host "Removed the claude:// profile chooser." -ForegroundColor Yellow }

Write-Host "Done."
