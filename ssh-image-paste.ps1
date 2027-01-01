param(
    [Parameter(Mandatory = $true)]
    [string]$ConfigPath
)

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class SshImagePasteNative {
    [StructLayout(LayoutKind.Sequential)]
    public struct POINT { public int X; public int Y; }

    [StructLayout(LayoutKind.Sequential)]
    public struct MSG {
        public IntPtr hwnd;
        public uint message;
        public UIntPtr wParam;
        public IntPtr lParam;
        public uint time;
        public POINT pt;
    }

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint modifiers, uint key);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool UnregisterHotKey(IntPtr hWnd, int id);

    [DllImport("user32.dll")]
    public static extern bool PeekMessage(out MSG message, IntPtr hWnd, uint min, uint max, uint remove);

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int count);

    [DllImport("user32.dll")]
    public static extern int GetWindowTextLength(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern short GetAsyncKeyState(int key);

    [DllImport("user32.dll")]
    public static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
}
'@

function Assert-Config {
    param($Value)

    if (-not $Value.targets -or @($Value.targets).Count -eq 0) {
        throw 'config.json must contain at least one target.'
    }

    foreach ($target in $Value.targets) {
        foreach ($property in 'name', 'terminalTitlePattern', 'sshHost', 'remoteDirectory') {
            if ([string]::IsNullOrWhiteSpace([string]$target.$property)) {
                throw "Target is missing required property: $property"
            }
        }
        if ([string]$target.sshHost -notmatch '^[A-Za-z0-9_.@:-]+$') {
            throw "Target '$($target.name)' has an unsafe sshHost value. Use an SSH config alias or user@host."
        }
        if ([string]$target.remoteDirectory -match "['\r\n\s]") {
            throw "Target '$($target.name)' remoteDirectory cannot contain quotes, whitespace, or newlines."
        }
        try { [void][regex]::new([string]$target.terminalTitlePattern) }
        catch { throw "Target '$($target.name)' has an invalid terminalTitlePattern regex." }
    }
}

$resolvedConfigPath = (Resolve-Path -LiteralPath $ConfigPath).Path
$config = Get-Content -Raw -LiteralPath $resolvedConfigPath | ConvertFrom-Json
Assert-Config $config

$terminalProcessName = if ($config.terminalProcessName) { [string]$config.terminalProcessName } else { 'WindowsTerminal' }
$pollIntervalMs = if ($config.pollIntervalMs) { [int]$config.pollIntervalMs } else { 25 }
$clipboardRestoreDelayMs = if ($config.clipboardRestoreDelayMs) { [int]$config.clipboardRestoreDelayMs } else { 350 }
$hotkeyModifiers = if ($null -ne $config.hotkey.modifiers) { [uint32]$config.hotkey.modifiers } else { 1 }
$hotkeyVirtualKey = if ($null -ne $config.hotkey.virtualKey) { [uint32]$config.hotkey.virtualKey } else { 86 }
$hotkeyDisplay = if ($config.hotkey.display) { [string]$config.hotkey.display } else { 'Alt+V' }

$createdNew = $false
$mutex = [Threading.Mutex]::new($true, 'Local\SshImagePasteWindows', [ref]$createdNew)
if (-not $createdNew) {
    $mutex.Dispose()
    exit 0
}

$notify = [System.Windows.Forms.NotifyIcon]::new()
$notify.Icon = [System.Drawing.SystemIcons]::Information
$notify.Text = "SSH image paste ($hotkeyDisplay)"
$notify.Visible = $true
$exitRequested = $false
$contextMenu = [System.Windows.Forms.ContextMenuStrip]::new()
$exitMenuItem = $contextMenu.Items.Add('Exit')
$exitMenuItem.add_Click({ $script:exitRequested = $true })
$notify.ContextMenuStrip = $contextMenu

function Show-Notice {
    param(
        [string]$Title,
        [string]$Message,
        [System.Windows.Forms.ToolTipIcon]$Icon
    )

    $notify.BalloonTipTitle = $Title
    $notify.BalloonTipText = $Message
    $notify.BalloonTipIcon = $Icon
    $notify.ShowBalloonTip(2500)
}

function Get-WindowTitle {
    param([IntPtr]$Window)

    $length = [SshImagePasteNative]::GetWindowTextLength($Window)
    $title = [Text.StringBuilder]::new($length + 1)
    [void][SshImagePasteNative]::GetWindowText($Window, $title, $title.Capacity)
    return $title.ToString()
}

function Get-ActiveTarget {
    param([IntPtr]$Window)

    if ($Window -eq [IntPtr]::Zero) { return $null }
    $title = Get-WindowTitle $Window
    $target = @($config.targets) | Where-Object { $title -match [string]$_.terminalTitlePattern } | Select-Object -First 1
    if (-not $target) { return $null }

    [uint32]$processId = 0
    [void][SshImagePasteNative]::GetWindowThreadProcessId($Window, [ref]$processId)
    try {
        if ((Get-Process -Id $processId -ErrorAction Stop).ProcessName -eq $terminalProcessName) {
            return $target
        }
    }
    catch {}
    return $null
}

function Invoke-NativeWithTimeout {
    param([string]$FileName, [string]$Arguments, [int]$TimeoutSeconds)

    # ssh can hang after its connection is gone, so never wait on it without a limit.
    $startInfo = [Diagnostics.ProcessStartInfo]::new($FileName, $Arguments)
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $process = [Diagnostics.Process]::Start($startInfo)
    try {
        $process.StandardInput.Close()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            # Kill the whole tree: scp runs its own ssh child.
            try { & taskkill.exe /PID $process.Id /T /F 2>&1 | Out-Null } catch {}
            throw "$FileName timed out after $TimeoutSeconds seconds."
        }
        if ($process.ExitCode -ne 0) {
            $details = ''
            if ($stderr.Wait(1000)) { $details = $stderr.Result.Trim() }
            throw "$FileName failed (exit $($process.ExitCode)): $details"
        }
    }
    finally { $process.Dispose() }
}

function Invoke-ImagePaste {
    $terminalWindow = [SshImagePasteNative]::GetForegroundWindow()
    $target = Get-ActiveTarget $terminalWindow
    if (-not $target) { return }

    if (-not [System.Windows.Forms.Clipboard]::ContainsImage()) {
        Show-Notice 'Nothing to upload' 'The clipboard does not contain an image.' ([System.Windows.Forms.ToolTipIcon]::Warning)
        return
    }

    $image = $null
    $tempFile = $null
    try {
        $clipboardImage = [System.Windows.Forms.Clipboard]::GetImage()
        $image = $clipboardImage.Clone()
        $fileName = 'paste-{0:yyyyMMdd-HHmmss}-{1}.png' -f (Get-Date), ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $tempFile = Join-Path ([IO.Path]::GetTempPath()) $fileName
        $image.Save($tempFile, [System.Drawing.Imaging.ImageFormat]::Png)

        $sshHost = [string]$target.sshHost
        $remoteDirectory = ([string]$target.remoteDirectory).TrimEnd('/')
        Invoke-NativeWithTimeout 'ssh' "-o BatchMode=yes -o ConnectTimeout=5 $sshHost `"mkdir -p '$remoteDirectory'`"" 10

        $remotePath = "$remoteDirectory/$fileName"
        Invoke-NativeWithTimeout 'scp' "-q -o BatchMode=yes -o ConnectTimeout=5 -- `"$tempFile`" `"${sshHost}:$remotePath`"" 30

        [System.Windows.Forms.Clipboard]::SetText($remotePath)
        [void][SshImagePasteNative]::SetForegroundWindow($terminalWindow)
        Start-Sleep -Milliseconds 80
        # Wait for Alt to be released, then send Ctrl+V by key code (SendKeys depends on the layout).
        $deadline = (Get-Date).AddSeconds(3)
        while ([SshImagePasteNative]::GetAsyncKeyState(0x12) -lt 0 -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 20 }
        [SshImagePasteNative]::keybd_event(0x11, 0x1D, 0, [UIntPtr]::Zero)
        [SshImagePasteNative]::keybd_event(0x56, 0x2F, 0, [UIntPtr]::Zero)
        [SshImagePasteNative]::keybd_event(0x56, 0x2F, 2, [UIntPtr]::Zero)
        [SshImagePasteNative]::keybd_event(0x11, 0x1D, 2, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds $clipboardRestoreDelayMs
        [System.Windows.Forms.Clipboard]::SetImage($image)
    }
    catch {
        if ($image) {
            try { [System.Windows.Forms.Clipboard]::SetImage($image) } catch {}
        }
        Show-Notice 'Image paste failed' $_.Exception.Message ([System.Windows.Forms.ToolTipIcon]::Error)
    }
    finally {
        if ($tempFile -and (Test-Path -LiteralPath $tempFile)) {
            Remove-Item -LiteralPath $tempFile -Force
        }
        if ($image) { $image.Dispose() }
    }
}

$hotkeyId = 0xC0DE
$hotkeyRegistered = $false
$registrationErrorShown = $false

try {
    $message = [SshImagePasteNative+MSG]::new()
    while (-not $exitRequested) {
        # Read WM_HOTKEY before DoEvents, which would otherwise discard it.
        while ([SshImagePasteNative]::PeekMessage([ref]$message, [IntPtr]::Zero, 0x0312, 0x0312, 1)) {
            if ($message.message -eq 0x0312 -and $message.wParam.ToUInt32() -eq $hotkeyId) {
                Invoke-ImagePaste
            }
        }
        [System.Windows.Forms.Application]::DoEvents()
        $activeTarget = Get-ActiveTarget ([SshImagePasteNative]::GetForegroundWindow())
        $shouldRegister = $null -ne $activeTarget

        if ($shouldRegister -and -not $hotkeyRegistered) {
            $hotkeyRegistered = [SshImagePasteNative]::RegisterHotKey(
                [IntPtr]::Zero,
                $hotkeyId,
                $hotkeyModifiers,
                $hotkeyVirtualKey
            )
            if (-not $hotkeyRegistered -and -not $registrationErrorShown) {
                Show-Notice "$hotkeyDisplay is unavailable" 'Another application already registered this shortcut.' ([System.Windows.Forms.ToolTipIcon]::Error)
                $registrationErrorShown = $true
            }
        }
        elseif (-not $shouldRegister -and $hotkeyRegistered) {
            [void][SshImagePasteNative]::UnregisterHotKey([IntPtr]::Zero, $hotkeyId)
            $hotkeyRegistered = $false
        }

        Start-Sleep -Milliseconds $pollIntervalMs
    }
}
finally {
    if ($hotkeyRegistered) {
        [void][SshImagePasteNative]::UnregisterHotKey([IntPtr]::Zero, $hotkeyId)
    }
    $notify.Visible = $false
    $notify.Dispose()
    $contextMenu.Dispose()
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}
