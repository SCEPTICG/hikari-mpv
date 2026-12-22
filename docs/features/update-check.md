---
title: "Update check for the hikari mpv theme"
description: "hikari tells you inside mpv when a new version is out. It never updates anything on its own and can be turned off."
---

# Update check

`hikari-update.lua` tells you when a new version of hikari is out. It never downloads or installs anything on its own: with the PowerShell or shell installer it only tells you, and with the [Windows installer](../install/windows.md#windows-installer) it can also install the new version, but only when you choose *Update now*.

When there is one, opening a file shows *hikari 0.5.1 is out · Alt+u* for a few seconds (in hikari's [language](language.md)), and an *Update hikari* button (download icon) appears in the controls bar, before *fullscreen*. The button, or `Alt+u`, opens a menu with:

- **What's new in 0.5.1**: opens that version's release page on GitHub in your browser.
- **Copy the update command**: copies the update command, the same one as in [Install](../install/windows.md): `irm https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.ps1 | iex` on Windows (paste it into PowerShell), `curl -fsSL https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.sh | bash` on macOS and Linux (paste it into a terminal). If the clipboard cannot be reached, the command is shown on screen to type it by hand.
- **Update now** (instead of *Copy the update command*, only in hikari installed with the [Windows installer](../install/windows.md#windows-installer)): downloads `hikari-setup-X.Y.Z.exe` and its signature from that version's release on GitHub into `%LOCALAPPDATA%\hikari\update`, checks the signature with the `minisign.exe` that came with the installer and hikari's public key (see [Checking the Windows installer](../install/windows.md#checking-the-windows-installer)), and only if it is good saves where you are in the video, closes mpv and runs the installer without questions, over that same copy. hikari opens again when it is done, with no video; open the video again and it continues where it was. If mpv does not close within 30 seconds, the installer says so in a window and changes nothing. If the download fails or the signature is not right, nothing is run and hikari says so. Each update deletes the downloads of earlier versions, and the uninstaller deletes them all.
- **Don't remind me of this version**: no more notice or button for that version. The next one is announced as usual, and `Alt+u` still opens the menu.

How it checks: on the first file you open after starting mpv (never at start-up, so nothing waits for it), and at most once a day, hikari runs `curl` in the background to ask `https://github.com/SCEPTICG/hikari-mpv/releases/latest` where it points, and reads the version from the answer. That is the only request: no GitHub API, no account, nothing about you or your files is sent beyond what any visit to that page sends (your IP address and curl's name). Without `curl` or without network nothing is shown, and it tries again the next day. The installed version comes from `hikari-installed.txt`, which the installer writes; a copy installed by hand or from the repository (`dev`) is never checked. A test build such as `0.10.0+dev.d5af920` counts as the release it is made on (0.10.0): you are told about any newer release. The time of the last check, the latest version found and the one you dismissed are kept in `hikari-update.txt` in the config folder. If that file cannot be written (a read-only config folder), it still asks only once per mpv session, but every new session asks again. On Windows it runs `curl.exe` (and, from the menu, `cmd.exe`, `clip.exe` and PowerShell) only from the `System32` folder of Windows, never from mpv's folder or the video's.

It is on by default. To turn it off, set `enabled=no` in `script-opts/hikari-update.conf`: no request at all, no notice, no button, and `Alt+u` does nothing. Updating hikari keeps that file as you left it. A line in your own `mpv.conf` (outside the hikari block) works too, and wins over the file:

```
script-opts-append=hikari-update-enabled=no
```

`interval_hours` in the same file sets the hours between checks (24 by default, at least 1; remove the `#` in front of `#interval_hours=24` to change it). To use another key, bind `script-binding hikari_update/open-menu` in `input.conf`.

<!-- AUR: not published yet. Take this comment out once hikari-mpv is on the AUR (as in install/macos-linux.md).

Installed from the AUR package `hikari-mpv` (Arch Linux), the menu has **Update with the package manager** instead of *Copy the update command*: it shows on screen how to update, first the package with your AUR helper (`yay -Syu` or `paru`), then `hikari` in a terminal to bring the new version to your mpv folder. The check itself is the same. The package may reach the AUR a little after the release is out on GitHub.
-->

<!-- Debian package: the first release with it is 0.16.0. Take this comment out once that release is out (as in install/macos-linux.md).

Installed from the Debian package `hikari-mpv.deb` (Debian, Ubuntu), the menu has **Update with the new .deb package** instead of *Copy the update command*: it shows on screen how to update, first the package, with the new `.deb` from the release page, then `hikari` in a terminal to bring the new version to your mpv folder. The check itself is the same, and nothing is downloaded for you.
-->
