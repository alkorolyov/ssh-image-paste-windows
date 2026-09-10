$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$failed = $false

foreach ($file in 'ssh-image-paste.ps1', 'install.ps1', 'uninstall.ps1') {
    $path = Join-Path $root $file
    $tokens = $null
    $errors = $null
    [void][Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
    if ($errors.Count) {
        $failed = $true
        Write-Error "$file has PowerShell parser errors: $($errors -join '; ')"
    }
    else {
        Write-Host "PASS syntax: $file"
    }
}

if (-not (Test-Path -LiteralPath (Join-Path $root 'start-hidden.vbs'))) {
    $failed = $true
    Write-Error 'start-hidden.vbs is missing'
}
else {
    Write-Host 'PASS launcher: start-hidden.vbs'
}

$config = Get-Content -Raw -LiteralPath (Join-Path $root 'config.example.json') | ConvertFrom-Json
foreach ($property in 'terminalProcessName', 'hotkey', 'targets') {
    if ($null -eq $config.$property) {
        $failed = $true
        Write-Error "config.example.json is missing $property"
    }
}
if (@($config.targets).Count -lt 1) {
    $failed = $true
    Write-Error 'config.example.json must have at least one target'
}
else {
    Write-Host 'PASS config: config.example.json'
}

if ($failed) { exit 1 }
