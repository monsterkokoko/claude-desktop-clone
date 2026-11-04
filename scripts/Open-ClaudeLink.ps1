<#
.SYNOPSIS
    Asks which profile should open a claude:// link, then hands it to that one.

.DESCRIPTION
    Buttons on claude.ai ("Open in desktop app", sign-in callbacks, ...) open
    claude:// links. Windows hands those to Claude.exe without --user-data-dir,
    so they always land in the default profile. Registered as the claude://
    handler (see Setup.ps1), this script shows a small chooser instead. The
    profile whose window was used last is preselected, so Enter is usually
    enough. The link is then passed to Launch-Claude.ps1. If that profile is
    already open, the app forwards the link to its window (second-instance).

    Profiles come from profiles.json next to this script, written by Setup.ps1.

.PARAMETER Url
    The claude:// link, as Windows passes it (%1).
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$Url
)

# Only plain claude:// links: the link ends up on Claude's command line, so
# anything with quotes, spaces or control characters is refused outright.
if ($Url.Length -gt 8192 -or $Url -notmatch '^claude://[^\s"<>]*$') { exit 1 }

. (Join-Path $PSScriptRoot 'TaskbarId.ps1')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

$profilesFile = Join-Path $PSScriptRoot 'profiles.json'
$profiles = @()
if (Test-Path $profilesFile) {
    # Windows PowerShell's ConvertFrom-Json emits a JSON array as one object;
    # piping it through ForEach-Object unrolls it into the profiles.
    $profiles = @(Get-Content $profilesFile -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ })
}
if ($profiles.Count -eq 0) {
    # Nothing to choose from: behave like the app's own handler would.
    & (Join-Path $PSScriptRoot 'Launch-Claude.ps1') -ProfileDir (Join-Path $env:APPDATA 'Claude') -Url $Url
    exit
}

# Preselect the profile whose window is highest in the Z-order, i.e. the one
# used last (EnumWindows walks top-level windows front to back).
$owner = @{}
foreach ($p in $profiles) {
    foreach ($id in Get-ClaudeInstancePids -ProfileDir $p.DataDir) { $owner[$id] = $p }
}
$preselect = $profiles[0]
if ($owner.Count) {
    foreach ($h in [ClaudeProfiles.Taskbar]::WindowsOf([int[]]@($owner.Keys))) {
        if ([ClaudeProfiles.Taskbar]::IsVisible($h) -and [ClaudeProfiles.Taskbar]::GetClass($h) -eq 'Chrome_WidgetWin_1') {
            $preselect = $owner[[ClaudeProfiles.Taskbar]::PidOf($h)]
            break
        }
    }
}

# The profile icons are PNG-in-ICO files; System.Drawing.Icon can't always
# decode those, so read the largest PNG frame directly.
function Read-IcoImage {
    param([string]$Path, [int]$Size)
    try {
        $bytes = [IO.File]::ReadAllBytes($Path)
        $best = -1; $bestW = 0
        for ($i = 0; $i -lt [BitConverter]::ToUInt16($bytes, 4); $i++) {
            $w = $bytes[6 + 16 * $i]; if ($w -eq 0) { $w = 256 }
            if ($w -gt $bestW) { $best = $i; $bestW = $w }
        }
        $len = [BitConverter]::ToInt32($bytes, 6 + 16 * $best + 8)
        $off = [BitConverter]::ToInt32($bytes, 6 + 16 * $best + 12)
        $img = [Drawing.Image]::FromStream((New-Object IO.MemoryStream(, $bytes[$off..($off + $len - 1)])))
        $bmp = New-Object Drawing.Bitmap $Size, $Size
        $g = [Drawing.Graphics]::FromImage($bmp)
        $g.InterpolationMode = 'HighQualityBicubic'
        $g.DrawImage($img, 0, 0, $Size, $Size)
        $g.Dispose(); $img.Dispose()
        $bmp
    } catch { $null }
}

$ru = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'ru'
$text = if ($ru) {
    @{ Title = 'Открыть ссылку в Claude'; Prompt = 'В каком профиле открыть ссылку?'; Running = 'открыт'; Cancel = 'Отмена' }
} else {
    @{ Title = 'Open link in Claude'; Prompt = 'Which profile should open this link?'; Running = 'open'; Cancel = 'Cancel' }
}

[Windows.Forms.Application]::EnableVisualStyles()
$form = New-Object Windows.Forms.Form
$form.Text = $text.Title
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false; $form.MinimizeBox = $false
$form.StartPosition = 'CenterScreen'
$form.TopMost = $true
$form.AutoSize = $true; $form.AutoSizeMode = 'GrowAndShrink'
$form.Padding = New-Object Windows.Forms.Padding 12
$form.Font = New-Object Drawing.Font 'Segoe UI', 10
$form.KeyPreview = $true

$layout = New-Object Windows.Forms.FlowLayoutPanel
$layout.FlowDirection = 'TopDown'; $layout.AutoSize = $true; $layout.WrapContents = $false
$form.Controls.Add($layout)

$prompt = New-Object Windows.Forms.Label
$prompt.Text = $text.Prompt; $prompt.AutoSize = $true
$prompt.Margin = New-Object Windows.Forms.Padding 0, 0, 0, 8
$layout.Controls.Add($prompt)

$link = New-Object Windows.Forms.Label
$link.Text = if ($Url.Length -gt 70) { $Url.Substring(0, 67) + '...' } else { $Url }
$link.AutoSize = $true; $link.ForeColor = [Drawing.SystemColors]::GrayText
$link.Margin = New-Object Windows.Forms.Padding 0, 0, 0, 10
$layout.Controls.Add($link)

$buttons = New-Object Windows.Forms.FlowLayoutPanel
$buttons.AutoSize = $true; $buttons.WrapContents = $false
$buttons.Margin = New-Object Windows.Forms.Padding 0
$layout.Controls.Add($buttons)

$script:chosen = $null
$defaultButton = $null
foreach ($p in $profiles) {
    $b = New-Object Windows.Forms.Button
    $isOpen = @($owner.Values | Where-Object { $_.DataDir -eq $p.DataDir }).Count -gt 0
    # Leading spaces keep the text clear of the icon's badge.
    $b.Text = if ($isOpen) { "  $($p.Name)`n  $($text.Running)" } else { "  $($p.Name)" }
    $b.Image = Read-IcoImage -Path $p.Icon -Size 40
    $b.TextImageRelation = 'ImageBeforeText'
    $b.ImageAlign = 'MiddleLeft'; $b.TextAlign = 'MiddleLeft'
    $b.Size = New-Object Drawing.Size 190, 64
    $b.Padding = New-Object Windows.Forms.Padding 8, 0, 8, 0
    $b.Tag = $p
    $b.Add_Click({ $script:chosen = $this.Tag; $form.Close() })
    $buttons.Controls.Add($b)
    if ($p.DataDir -eq $preselect.DataDir) { $defaultButton = $b }
}

$cancel = New-Object Windows.Forms.Button
$cancel.Text = $text.Cancel; $cancel.AutoSize = $true
$cancel.Anchor = 'Right'
$cancel.Margin = New-Object Windows.Forms.Padding 0, 10, 0, 0
$cancel.Add_Click({ $form.Close() })
$layout.Controls.Add($cancel)
$form.CancelButton = $cancel

# Number keys pick a profile directly (1 = first button, ...).
$form.Add_KeyDown({
    $n = [int]$_.KeyCode - [int][Windows.Forms.Keys]::D1
    if ($n -ge 0 -and $n -lt $buttons.Controls.Count) { $buttons.Controls[$n].PerformClick() }
})
$form.Add_Shown({
    $form.Activate()
    if ($defaultButton) { $form.AcceptButton = $defaultButton; $defaultButton.Focus() }
})

# open-link.vbs starts PowerShell hidden, and Windows applies that SW_HIDE to
# the first ShowWindow call of the process, which would be this form. Spend
# it on an explicit hide first so ShowDialog really shows the window.
Add-Type -Namespace ClaudeProfiles -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
'@
[void][ClaudeProfiles.Win]::ShowWindow($form.Handle, 0)
$form.Add_Shown({ [void][ClaudeProfiles.Win]::SetForegroundWindow($form.Handle) })

[void]$form.ShowDialog()
$form.Dispose()

if ($script:chosen) {
    $launchArgs = @{ ProfileDir = $script:chosen.DataDir; Url = $Url }
    if ($script:chosen.ConfigDir) { $launchArgs.ConfigDir = $script:chosen.ConfigDir }
    & (Join-Path $PSScriptRoot 'Launch-Claude.ps1') @launchArgs
}
