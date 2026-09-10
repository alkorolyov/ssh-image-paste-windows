[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param()

$installDirectory = Join-Path $env:LOCALAPPDATA 'SshImagePasteWindows'
$startupPath = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup\SSH Image Paste Windows.lnk'
$startMenuPath = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\SSH Image Paste Windows.lnk'

if ($PSCmdlet.ShouldProcess('SSH Image Paste Windows listener', 'Stop')) {
    $existing = Get-CimInstance Win32_Process | Where-Object {
        $_.Name -eq 'powershell.exe' -and $_.CommandLine -like '*SshImagePasteWindows*ssh-image-paste.ps1*'
    }
    foreach ($process in $existing) { Stop-Process -Id $process.ProcessId -Force }
}

if ((Test-Path -LiteralPath $startupPath) -and $PSCmdlet.ShouldProcess($startupPath, 'Remove startup shortcut')) {
    Remove-Item -LiteralPath $startupPath -Force
}
if ((Test-Path -LiteralPath $startMenuPath) -and $PSCmdlet.ShouldProcess($startMenuPath, 'Remove Start menu shortcut')) {
    Remove-Item -LiteralPath $startMenuPath -Force
}
if ((Test-Path -LiteralPath $installDirectory) -and $PSCmdlet.ShouldProcess($installDirectory, 'Remove installed files')) {
    Remove-Item -LiteralPath $installDirectory -Recurse -Force
}

Write-Host 'Windows Terminal profile changes are intentionally left untouched.'
