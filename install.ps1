[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[A-Za-z0-9_.@:-]+$')]
    [string]$SshHost,

    [string]$TargetName = $SshHost,

    [string]$TerminalTitle = $SshHost,

    [string]$RemoteDirectory,

    [switch]$NoStart
)

$ErrorActionPreference = 'Stop'

$sourceScript = Join-Path $PSScriptRoot 'ssh-image-paste.ps1'
$installDirectory = Join-Path $env:LOCALAPPDATA 'SshImagePasteWindows'
$installedScript = Join-Path $installDirectory 'ssh-image-paste.ps1'
$configPath = Join-Path $installDirectory 'config.json'
$startupPath = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup\SSH Image Paste Windows.lnk'
$powershellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

foreach ($command in 'ssh', 'scp') {
    if (-not (Get-Command $command -ErrorAction SilentlyContinue)) {
        throw "$command was not found. Install the Windows OpenSSH Client first."
    }
}

$remoteHomeOutput = & ssh -o BatchMode=yes $SshHost 'printf %s "$HOME"' 2>&1
if ($LASTEXITCODE -ne 0) {
    throw "Cannot connect non-interactively to '$SshHost'. Configure SSH keys first. $($remoteHomeOutput -join ' ')"
}
$remoteHome = ($remoteHomeOutput -join '').Trim()
if ([string]::IsNullOrWhiteSpace($RemoteDirectory)) {
    $RemoteDirectory = "$remoteHome/.cache/ssh-image-paste-windows"
}
if ($RemoteDirectory -match "['\r\n\s]") {
    throw 'RemoteDirectory cannot contain quotes, whitespace, or newlines.'
}

New-Item -ItemType Directory -Path $installDirectory -Force | Out-Null
Copy-Item -LiteralPath $sourceScript -Destination $installedScript -Force

$config = [ordered]@{
    terminalProcessName = 'WindowsTerminal'
    pollIntervalMs = 25
    clipboardRestoreDelayMs = 350
    hotkey = [ordered]@{
        display = 'Alt+V'
        modifiers = 1
        virtualKey = 86
    }
    targets = @(
        [ordered]@{
            name = $TargetName
            terminalTitlePattern = '^{0}$' -f [regex]::Escape($TerminalTitle)
            sshHost = $SshHost
            remoteDirectory = $RemoteDirectory.TrimEnd('/')
        }
    )
}
$config | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $configPath -Encoding UTF8

$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($startupPath)
$shortcut.TargetPath = $powershellPath
$shortcut.Arguments = "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$installedScript`" -ConfigPath `"$configPath`""
$shortcut.WorkingDirectory = $installDirectory
$shortcut.Description = 'Paste clipboard images into SSH terminal sessions with Alt+V'
$shortcut.Save()

if (-not $NoStart) {
    $existing = Get-CimInstance Win32_Process | Where-Object {
        $_.Name -eq 'powershell.exe' -and $_.CommandLine -like '*SshImagePasteWindows*ssh-image-paste.ps1*'
    }
    foreach ($process in $existing) { Stop-Process -Id $process.ProcessId -Force }
    $listenerArguments = "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$installedScript`" -ConfigPath `"$configPath`""
    Start-Process -FilePath $powershellPath -ArgumentList $listenerArguments -WindowStyle Hidden
}

Write-Host ''
Write-Host 'Installed SSH Image Paste for Windows.' -ForegroundColor Green
Write-Host "Config: $configPath"
Write-Host ''
Write-Host "Add these properties to the Windows Terminal profile used for '$SshHost':"
Write-Host ('  "tabTitle": "{0}",' -f $TerminalTitle)
Write-Host '  "suppressApplicationTitle": true'
Write-Host ''
Write-Host 'Reopen that terminal profile, copy an image, and press Alt+V.'
