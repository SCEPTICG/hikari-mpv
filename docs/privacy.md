---
title: "Privacy: what hikari sends over the network"
description: "hikari has no accounts, no analytics and no telemetry. This page lists every request it makes, what each one sends, and how to turn it off."
---

# Privacy

hikari has no accounts, no analytics and no telemetry, and it never sends your files, file names, folders or watch history anywhere. It does make a few requests over the network, listed here with what each one sends and how to turn it off. Like any visit to a website, every request also tells the server your IP address and that it comes from `curl`.

## The update check

Once a day at most, on the first file you open after starting mpv, [the update check](features/update-check.md) asks `https://github.com/SCEPTICG/hikari-mpv/releases/latest` where it points, to read the newest version number. It sends nothing else: no version of yours, no ID, nothing about your files.

To turn it off, set `enabled=no` in `script-opts/hikari-update.conf` (or add `script-opts-append=hikari-update-enabled=no` to your own `mpv.conf`): no request at all, no notice and no button.

## Update now (Windows installer only)

In hikari installed with the [Windows installer](install/windows.md#windows-installer), the update menu has *Update now*. Only when you choose it, hikari downloads the new installer and its signature from that release on GitHub (`github.com`, which sends the files from its own download servers), checks the signature and runs it. Nothing is downloaded until you choose it, and nothing is sent besides the request for those two files.

## Skip openings and endings (AniSkip)

For files whose name looks like an anime episode and that have no opening or ending chapters, the [skip button](features/skip.md#aniskip) looks up the times on AniSkip. It sends the series name as hikari reads it from the file name to AniList (or, if that fails, Kitsu, then Jikan) to find its MyAnimeList number, and then that number, the episode number and the length of the episode to AniSkip. Not the file name, the folder, the release group or the file itself. The answers are kept in `hikari-aniskip.json` in the config folder, so the same series is not asked again for a while.

To turn it off, set `aniskip=no` in `script-opts/hikari-skip.conf` (or add `script-opts-append=hikari-skip-aniskip=no` to your own `mpv.conf`). Chapters in the file keep working.

## Installing

The installers download what they install from GitHub: the PowerShell and shell installers download hikari, uosc, thumbfast and Anime4K, each checked against its SHA256 before use. The Windows installer carries everything inside and downloads nothing while it installs. The macOS installer carries hikari inside; the shell installer inside it downloads uosc or suji, thumbfast and Anime4K, and on a Mac without mpv it downloads the official build of mpv from mpv's own release on GitHub, each checked against its SHA256. None of them sends anything about you or your system.

## Everything else

The rest of hikari works on your computer only: palettes, subtitle styles, the continue watching list and the tracks per series are kept in files in your mpv config folder, screenshots where mpv saves them, and none of it leaves your computer. mpv itself only goes online when you open an address (a stream or a video page) instead of a file.
