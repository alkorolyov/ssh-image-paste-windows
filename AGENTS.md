# Agent implementation guide

This repository bridges a local Windows image clipboard into a CLI running on a remote SSH host. Read this file and `README.md` before changing code.

## Desired behavior

When a configured Windows Terminal SSH tab is focused and the user presses `Alt+V`:

1. Read an image from the local Windows clipboard.
2. Save it temporarily as PNG.
3. Create the configured directory on the remote host over `ssh`.
4. Upload the PNG with `scp`.
5. Temporarily put the absolute remote path in the local text clipboard.
6. synthesize `Ctrl+V` so Windows Terminal inserts that path in the remote CLI composer.
7. Restore the original image clipboard and delete the local temporary file.

Codex, Claude Code, and similar agents can read the inserted remote path. This is a path bridge, not terminal inline-image rendering.

## Critical invariant

Never intercept or alter paste behavior in local sessions. The runtime registers the hotkey only while both conditions hold:

- the foreground process is the configured terminal process; and
- its active window title matches a configured SSH target regex.

The Windows Terminal profile therefore needs a stable `tabTitle` and `suppressApplicationTitle: true`. Do not replace this isolation with a permanently global hotkey plus key replay.

## Configuration model

All machine-specific values belong in `config.json`, never in `ssh-image-paste.ps1`. `targets` is an array so one listener can support several SSH hosts. Each target contains:

- `name`: label used in notifications;
- `terminalTitlePattern`: regex matched against the foreground terminal title;
- `sshHost`: alias or `user@host` accepted by OpenSSH;
- `remoteDirectory`: absolute, whitespace-free remote directory.

The installer discovers the remote home directory using SSH and writes the initial config. Users can add more targets manually.

`start-hidden.vbs` launches the PowerShell listener through `wscript.exe` with window style `0`. Both the Startup shortcut and the Start menu shortcut must target this launcher so boot and manual restarts never leave a console window visible.

## Security and reliability rules

- Require key-based, non-interactive SSH (`BatchMode=yes`).
- Reject unsafe host and remote-directory values before shelling out.
- Never upload unless a configured remote terminal is foreground.
- Restore the image clipboard on both success and failure when possible.
- Delete only the local temporary PNG. Do not automatically delete remote images because an agent may still need them.
- Read `WM_HOTKEY` with `PeekMessage` before calling `DoEvents()`, which discards thread hotkey messages.
- Send the final `Ctrl+V` by virtual key code. `SendKeys` cannot type `v` on non-Latin layouts.
- Keep Windows PowerShell 5.1 compatibility and run the listener in STA mode for clipboard APIs.
- Preserve the tray icon's `Exit` command and the Start menu shortcut used to launch it again.
- Do not rewrite a user's complete Windows Terminal settings file. Give the two required profile properties explicitly.

## Validation

Run from the repository root:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\validate.ps1
```

For a manual end-to-end test, use a disposable clipboard image and a dedicated SSH tab. Verify the path exists remotely, then verify that `Alt+V` remains untouched in local terminals and other applications.
