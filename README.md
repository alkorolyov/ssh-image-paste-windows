# SSH Image Paste for Windows

> Fork of [paulomanrique/ssh-image-paste-windows](https://github.com/paulomanrique/ssh-image-paste-windows) with these changes:
>
> - `Alt+V` presses are no longer lost: the listener reads `WM_HOTKEY` before `DoEvents()`, which discarded it.
> - The path is pasted on any keyboard layout (such as Russian): `Ctrl+V` is sent by key code, after `Alt` is released, instead of through `SendKeys`.
> - No notification after a successful upload. Errors are still shown.

Paste an image from the Windows clipboard into Codex, Claude Code, or another CLI running over SSH in Windows Terminal.

`Alt+V` in a configured SSH tab performs this bridge:

```text
Windows image clipboard -> temporary PNG -> SCP upload -> remote path pasted into the CLI
```

Outside configured SSH tabs, the hotkey is not registered. Local Codex/Claude sessions and normal `Ctrl+V` behavior remain unchanged.

> **For coding agents and LLMs:** read [`AGENTS.md`](AGENTS.md) first. It contains the complete behavior contract, architecture, configuration schema, security boundaries, and validation procedure needed to implement or modify this project without machine-specific assumptions.

## Why this exists

SSH transports terminal bytes, not bitmap clipboard contents. A remote CLI cannot directly read an image held by the local Windows clipboard. This project uploads the image and inserts its absolute remote path, which coding agents can then read as context.

The design is a Windows/Windows Terminal counterpart to [ssh-paste-image-for-claude](https://github.com/barjakuzu/ssh-paste-image-for-claude).

## Requirements

- Windows 10 or 11
- Windows Terminal
- Windows PowerShell 5.1
- Windows OpenSSH client (`ssh` and `scp`)
- Key-based SSH access to the remote host

## Install

### Let Claude or Codex install it

The easiest option is to paste this into Claude, Codex, or another coding agent running on your Windows machine:

```text
Install and configure this for my Windows Terminal SSH profile:
https://github.com/alkorolyov/ssh-image-paste-windows

Read README.md and AGENTS.md before making changes. Preserve normal clipboard and hotkey behavior outside the configured SSH tab. Ask me for the SSH host or Windows Terminal profile only if you cannot infer them safely.
```

The repository includes an [`AGENTS.md`](AGENTS.md) implementation guide so an agent can understand the architecture, safety boundaries, configuration, and validation steps immediately.

### Install manually

Clone the repository and run:

```powershell
.\install.ps1 -SshHost my-server
```

`my-server` may be an alias from `%USERPROFILE%\.ssh\config` or a value such as `user@example.com`.

The installer:

1. verifies non-interactive SSH access;
2. discovers the remote home directory;
3. installs the listener under `%LOCALAPPDATA%\SshImagePasteWindows`;
4. writes `config.json`;
5. creates per-user Startup and Start menu shortcuts; and
6. starts the listener invisibly through `wscript.exe`.

Then add these properties to the matching profile in Windows Terminal's `settings.json`:

```json
{
  "name": "my-server",
  "commandline": "ssh my-server",
  "tabTitle": "my-server",
  "suppressApplicationTitle": true
}
```

The title must equal the `-TerminalTitle` passed to the installer. By default it is the SSH host value.

Close and reopen that terminal profile after changing its settings.

## Use

1. Copy a screenshot or image to the Windows clipboard.
2. Focus the configured SSH tab.
3. Press `Alt+V`.
4. A remote path such as `/home/user/.cache/ssh-image-paste-windows/paste-20260825-193000-a1b2c3d4.png` is inserted into the active CLI prompt.
5. Add any instructions and submit the prompt normally.

The original image remains in the Windows clipboard after the path is inserted.

## Closing and reopening

The listener runs without a console window. To close it, right-click its icon in the notification area and choose **Exit**.

To start it again, open the Windows Start menu, search for **SSH Image Paste Windows**, and launch it. It also starts automatically at the next Windows login.

## Installer options

```powershell
.\install.ps1 `
  -SshHost user@example.com `
  -TargetName production `
  -TerminalTitle production-ssh `
  -RemoteDirectory /home/user/.cache/agent-images
```

- `SshHost`: required OpenSSH destination.
- `TargetName`: notification label; defaults to `SshHost`.
- `TerminalTitle`: stable Windows Terminal tab title; defaults to `SshHost`.
- `RemoteDirectory`: upload location; defaults to `$HOME/.cache/ssh-image-paste-windows` on the remote host.
- `NoStart`: install without immediately starting the listener.

## Multiple SSH hosts

Edit `%LOCALAPPDATA%\SshImagePasteWindows\config.json` and add entries to `targets`:

```json
{
  "targets": [
    {
      "name": "server-a",
      "terminalTitlePattern": "^server-a$",
      "sshHost": "server-a",
      "remoteDirectory": "/home/alice/.cache/ssh-image-paste-windows"
    },
    {
      "name": "server-b",
      "terminalTitlePattern": "^server-b$",
      "sshHost": "bob@server-b.example.com",
      "remoteDirectory": "/home/bob/.cache/ssh-image-paste-windows"
    }
  ]
}
```

Restart the listener or sign out and back in after editing the config.

## How it works

`wscript.exe` launches the STA PowerShell listener with no console window. The listener polls the foreground window and registers `Alt+V` only while the foreground process and title match a configured target. On the hotkey:

1. `System.Windows.Forms.Clipboard` reads the bitmap.
2. `System.Drawing` encodes it as a temporary PNG.
3. `ssh` creates the remote directory.
4. `scp` uploads the PNG.
5. The listener temporarily replaces the clipboard with the remote path and sends `Ctrl+V` to Windows Terminal.
6. The original bitmap clipboard is restored.

The title gate is deliberate: a permanently global hotkey could change local application behavior. See [`AGENTS.md`](AGENTS.md) for implementation invariants and maintainer guidance.

## Troubleshooting

### `Cannot connect non-interactively`

Configure SSH keys so this succeeds without a password prompt:

```powershell
ssh -o BatchMode=yes my-server true
```

### `Alt+V` does nothing

- Confirm the active tab title exactly matches the configured regex.
- Set `suppressApplicationTitle` to `true` so the remote shell cannot replace the title.
- Check the tray notification area for an error.
- Confirm no other application owns `Alt+V`.

### Upload succeeds but the path is not inserted

Confirm Windows Terminal still maps `Ctrl+V` to its paste action. The listener uses that action after temporarily placing the remote path in the text clipboard.

### Remote files accumulate

They are intentionally retained because the remote agent may still need them. Remove old files with your own retention policy, for example a scheduled `find` command on the remote host.

## Uninstall

```powershell
.\uninstall.ps1
```

The uninstaller stops the listener and removes its installed files, Startup shortcut, and Start menu shortcut. It intentionally leaves Windows Terminal profile settings and remote images untouched.

## Development

Run the dependency-free validation script:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\validate.ps1
```

The runtime targets Windows PowerShell 5.1. Keep machine-specific values in `config.json` and preserve the foreground SSH-title gate.

## License

Released into the public domain under the [Unlicense](LICENSE).
