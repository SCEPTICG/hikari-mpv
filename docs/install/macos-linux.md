---
title: "Install the hikari mpv theme on macOS and Linux"
description: "Install hikari, a uosc-based theme for mpv, on macOS and Linux with one curl line, no sudo. Backs up your mpv config first and can be uninstalled."
---

# Install on macOS and Linux

On macOS there are two ways:

- **Rather click than type?** The [macOS installer](#macos-installer) asks the same questions as the Windows one and installs hikari, and mpv too if your Mac has none.
- **Using the Terminal, or on Linux?** The [one-line installer](#install-from-the-terminal) below, the same on macOS and Linux.

## macOS installer

Download `hikari-setup-X.Y.Z-macos.pkg` from the [latest release](https://github.com/SCEPTICG/hikari-mpv/releases/latest), the same for a Mac with Apple silicon (M1 and later) and an Intel Mac, and open it: it is a package for the macOS *Installer*, with its usual steps (*Introduction*, *License*, *Installation Type*, *Installation*, *Summary*), and asks the questions of the Windows installer in two windows during *Installation*. It needs macOS 15 or later (what the official mpv builds need) and an internet connection; on an older macOS, use the one-line installer with mpv from Homebrew.

!!! warning "Apple could not verify it"
    The package is not signed with an Apple certificate nor notarized by Apple (that needs a paid Apple developer account), so the first time macOS says that *Apple could not verify "hikari-setup-X.Y.Z-macos.pkg" is free of malware* and offers only **Done**. Click **Done**, open *System Settings, Privacy & Security*, scroll down to *Security*, where it says that the package *was blocked*, and click **Open Anyway** (macOS asks for your password or Touch ID to confirm that, not the installer). Then open the package again and choose **Open Anyway**. If you want to be sure the package is the one published here, check its signature first (see [Checking the macOS installer](#checking-the-macos-installer)).

The Installer shows its pages in the language of your Mac (the 14 languages of the Windows installer, English otherwise). It installs *for you only*, in your home folder, with no administrator password. During *Installation*, two windows with hikari's icon ask:

- **Interface**: the controls drawn over the video, **uosc** (recommended) or **suji**, hikari's own interface (see [hikari with suji](../compatibility.md#hikari-with-suji)). The one already selected is the one you have now (uosc if hikari is not installed yet). Run the package again and pick the other one to switch: your settings stay.
- **Open videos with hikari?** (**Yes** by default): mpv becomes the app that opens video files (`mkv`, `mp4`, `m4v`, `webm`, `avi`, `mov`, `wmv`, `flv`, `ts`, `m2ts`, `mts`, `ogv`, `mpg`, `mpeg`, `3gp`) when you double-click them. You can change it back for any kind of file in the Finder: *Get Info* on a file, *Open with*, *Change All*.

**Cancel** in either window stops the install before anything is changed, and the Installer says it failed. If no one answers a window in ten minutes, it goes on without asking: video files are left alone and, if it was the first window, it keeps the interface you have.

The package is meant to be opened from the Finder. Run with the `installer` command (in the Terminal or over SSH) it asks nothing and works like the one-line installer: it keeps the interface you have (uosc if none) and leaves video files alone. To install from the Terminal, the one-line installer below is the usual way.

Then, during *Installation*:

- **mpv**: if your Mac already has mpv (from Homebrew or MacPorts, or an `mpv.app` in *Applications*), hikari is added to that one and no other mpv is installed. Otherwise it downloads `mpv.app`, the official build of mpv for your Mac's processor, from [mpv's own release](https://github.com/mpv-player/mpv/releases), checks it against the SHA256 the installer pins and puts it in the *Applications* folder of your home folder (`~/Applications`). If the download fails or the file is not the expected one, it stops and changes nothing. A later run replaces that copy with the mpv the new installer pins, but never an mpv it did not install. The package itself holds no mpv.
- **hikari**: it runs the same installer as the one-line command, with the interface you chose, on the usual config folder (`~/.config/mpv`), so everything below about the config folder, backups, Anime4K and updates is the same. hikari gets the first language of *System Settings*. uosc or suji, thumbfast and Anime4K are downloaded during the install at the versions hikari pins, checked by SHA256.
- mpv must be closed: the Installer asks you to quit `mpv.app`, and an mpv started from the Terminal stops the install. If something stops it (mpv open, the download of mpv, the install of hikari), a message says why and the Installer then says the installation failed. If video files could not be set to open with mpv, a message says so and the rest is installed. The details are always in `~/Library/Logs/hikari-installer.log`.

To **update** hikari, run the one-line installer below (or a newer package): the update check inside mpv (see [Update check](../features/update-check.md)) tells you when a new version is out, but *Update now* is only for the Windows installer. The `mpv.app` the installer put in `~/Applications` is not updated by itself: a newer package downloads the mpv it pins. To **uninstall**, run the one-line uninstall command below, then drag `mpv.app` from `~/Applications` to the Trash if the installer put it there (and you do not use it for anything else).

### Checking the macOS installer

The package has its signature next to it in the release, `hikari-setup-X.Y.Z-macos.pkg.minisig`, made with the same key as the Windows installer. With [minisign](https://jedisct1.github.io/minisign/) (`brew install minisign`):

```
minisign -Vm hikari-setup-X.Y.Z-macos.pkg -P RWRQrNbFHRyNvAR3dM9cFqikZ9CoRPMvftRcgS3pbzTazidB5V3xjf49
```

It must say `Signature and comment signature verified` and `Trusted comment: ` with the name of the file you downloaded.

## Install from the Terminal

Open Terminal and run:

```
curl -fsSL https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.sh | bash
```

`curl` downloads the installer of the latest release and `bash` runs it. It is the same installer as on Windows, written for the `bash` 3.2 that comes with macOS: the same menus (`↑`/`↓`, `Enter`, `Esc`, `Space`, `Y`/`N`, `S`/`N` in Spanish), messages, backups and rotation, marked blocks, record, set-aside interfaces, *Interface* question (uosc or suji), Anime4K questions and uninstall (see [How the installer works](../install/windows.md#how-the-installer-works)). The questions are read from the terminal even though the script itself comes through the pipe. Messages are in Spanish when `LC_ALL`, `LC_MESSAGES` or `LANG` (the first one set) starts with `es`, in English otherwise. Inside mpv, hikari gets the system language if it is one of its [13 languages](../features/language.md): on macOS the first language of *System Settings* (mpv started from the Finder never sees the terminal's `LANG`), on Linux `LC_ALL`, `LC_MESSAGES` or `LANG`. What is different:

- **Config folder**. On macOS, `$MPV_HOME` if it is set, otherwise `~/.config/mpv`, the folder both Homebrew's mpv and mpv.app read. IINA keeps its own settings and is not touched (the installer says so if it finds IINA). On Linux, `$MPV_HOME` or `${XDG_CONFIG_HOME:-~/.config}/mpv` for a native mpv, plus `~/.var/app/io.mpv.Mpv/config/mpv` for the Flatpak and `~/snap/mpv/current/.config/mpv` for the Snap when those are installed; with more than one, you pick in a list. On both, without `$MPV_HOME`, an old `~/.mpv` is used when the folder above (`~/.config/mpv`, or `$XDG_CONFIG_HOME/mpv` on Linux) does not exist, as mpv does: creating that folder would hide `~/.mpv` from mpv.
- **No mpv**. On macOS with Homebrew it offers to run `brew install mpv` (asking first, never without questions); without Homebrew it explains how to get mpv and stops. On Linux it names the package of the usual distributions (`sudo apt install mpv`, `sudo dnf install mpv`...) and stops: it never runs `sudo` itself.
- **thumbfast**. It writes the full path of mpv (`mpv_path=/opt/homebrew/bin/mpv`, say) into `script-opts/thumbfast.conf`: an mpv started from Finder or from another app (Seanime...) does not have `/opt/homebrew/bin` in its `PATH`, and the thumbnails would come out black. Not for the Flatpak or Snap, where `mpv` inside the sandbox is the right one.
- **Graphics card**. The Anime4K quality comes from the chip on macOS (`Apple M… Pro`, `Max` and `Ultra`: *High*; the base M chips and Intel Macs: *Fast*) and from `lspci` on Linux (a dedicated NVIDIA or AMD card: *High*; anything else, or no `lspci`: *Fast*).
- No AnimeJaNai or mpv.net there, and no administrator questions: run it as your own user. As root (`sudo`) it warns and asks, and without questions it refuses.

Run the same line to update. To see which version you have, without changing anything:

```
curl -fsSL https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.sh | bash -s -- --version
```

It prints one line per config folder, such as `mpv (/Users/you/.config/mpv): hikari 0.6.0 (older than this installer)`: `older`, `the same as` or `newer than` compares it with the installer you ran (the latest release, with the line above), `dev` is a copy installed from the repository and `0.10.0+dev.…` a test build made on 0.10.0 (`preview-…` in older test builds). Paste that line when you report a problem.

To uninstall:

```
curl -fsSL https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.sh | bash -s -- --uninstall
```

| Option | Meaning |
| --- | --- |
| `--install` / `--uninstall` | Skip the first menu. |
| `--target <config folder>` | Work on that folder instead of choosing from the list (repeat it for several). |
| `--yes` | No questions: take the default answer to everything (and install when no action is given). Needs `--target` when more than one folder is found. |
| `--no-menu` | Ask with numbers and typed answers instead of the keyboard menus. |
| `--anime4k yes` / `--anime4k no` | Answer the Anime4K questions instead of asking, as `-Anime4K` on Windows. |
| `--interface uosc` / `--interface suji` | Answer the *Interface* question instead of asking, as `-Interface` on Windows: uosc, or [suji](../compatibility.md#hikari-with-suji). Without it and without questions, each folder keeps the one hikari installed there, uosc on a first install. |
| `--version` | Show the hikari version in each config folder found (and in each `--target`) and the installer's own, then leave. It only reads: nothing is installed, backed up or changed. Also in the menu, as *Show installed version*. |
| `--verbose` | Show every step on a line of its own (each download with its address, the backup folder, each file kept or moved...), without animations. Use it when you report a problem. |

Options go after `bash -s --`, as above. In a terminal the installer shows a short summary: a progress bar for each download, a spinner while it backs up and installs that turns into a tick when done, and one line at the end. Without a terminal (output to a file or a pipe, `TERM=dumb`, `NO_COLOR` or `CI` set) it shows the same summary as plain lines, with no animation and no escape sequence. Errors, warnings and questions always show in full; `--verbose` adds every detail. When uosc, thumbfast or Anime4K are already installed exactly as the release pins them (see [How the installer works](../install/windows.md#how-the-installer-works)), they are not downloaded again and the summary says *up to date*.

 With no terminal at all (a script, `ssh` without `-t`...) it runs as with `--yes`, and when an answer is really needed (several folders and no `--target`) it stops with a clear message. Exit codes: 0 done or cancelled, 1 a folder failed, 2 wrong usage or nothing to do. The whole script is inside one function that its last line calls, so a download cut short runs nothing.

To check it before running it, download `hikari.sh` and `SHA256SUMS` from the [release page](https://github.com/SCEPTICG/hikari-mpv/releases/latest), compare `shasum -a 256 hikari.sh` (`sha256sum hikari.sh` on Linux) with the line for `hikari.sh` in `SHA256SUMS`, and run `bash hikari.sh` (the options above work after it). The same caveat as for `hikari.ps1` applies (see [Checking the installer first](../install/windows.md#checking-the-installer-first)). From a copy of this repository, `bash install/hikari.sh` installs the hikari files of that copy.

<!-- Debian package: the first release with it is 0.16.0. Take this comment out once that release is out.

## Debian and Ubuntu package

For Debian, Ubuntu and the distributions based on them, each release from 0.16.0 on also has a package, `hikari-mpv.deb`. Download it:

```
curl -fLO https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari-mpv.deb
```

`apt` installs it as root, so check first that it is the one published here. Its signature is made with the same key as the installers; with [minisign](https://jedisct1.github.io/minisign/) (`sudo apt install minisign`):

```
curl -fLO https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari-mpv.deb.minisig
minisign -Vm hikari-mpv.deb -P RWRQrNbFHRyNvAR3dM9cFqikZ9CoRPMvftRcgS3pbzTazidB5V3xjf49
```

It must say `Signature and comment signature verified` and `Trusted comment: hikari-mpv.deb` with the version of the release. The SHA256 of the package is also in the `SHA256SUMS` of the release.

Then install it with `apt`, which brings mpv and what else it needs, and run `hikari` as your own user (not with `sudo`):

```
sudo apt install ./hikari-mpv.deb
hikari
```

A package cannot write in your home folder, so the package puts hikari in `/usr/share/hikari-mpv` and adds the `hikari` command, which runs the same installer from there into your mpv config folder. `hikari` takes the options above (`hikari --yes`, `hikari --version`, `hikari --uninstall`...). uosc or suji, thumbfast and Anime4K are not in the package: `hikari` downloads them at the pinned versions and checks their SHA256, as the `curl` line does.

It is not in an apt repository, so `apt upgrade` does not update it. When a new version is out, the [update check](../features/update-check.md) says so; to **update**, download, check and install the new package in the same way and run `hikari` again: it brings the new version to your mpv folder, keeping your choices.

To **remove** hikari, take it out of your mpv folder first, then remove the package. Removing the package alone leaves hikari in your mpv folder.

```
hikari --uninstall
sudo apt remove hikari-mpv
```
-->

<!-- Arch Linux (AUR): not published yet. Take this comment out once hikari-mpv is on the AUR.

## Arch Linux (AUR)

On Arch Linux and the distributions based on it, hikari is also on the [AUR](https://aur.archlinux.org/packages/hikari-mpv) as `hikari-mpv`. Install it with an AUR helper such as `yay` or `paru`, then run `hikari` as your own user (not with `sudo`):

```
yay -S hikari-mpv
hikari
```

A package cannot write in your home folder, so the package puts hikari in `/usr/share/hikari-mpv` and adds the `hikari` command, which runs the same installer from there into your mpv config folder. `hikari` takes the options above (`hikari --yes`, `hikari --version`, `hikari --uninstall`...). uosc and thumbfast are not separate packages: `hikari` downloads them at the pinned versions and checks their SHA256, as the `curl` line does.

To update, update the package and run `hikari` again: the package only updates its copy in `/usr/share/hikari-mpv`, and `hikari` brings it to your mpv folder, keeping your choices.

```
yay -Syu
hikari
```

When a new version is out, the [update check](../features/update-check.md) says to update this way instead of copying the `curl` line. To remove hikari, run `hikari --uninstall` first and then remove the package (`sudo pacman -R hikari-mpv`): removing the package alone leaves hikari in your mpv folder.
-->
