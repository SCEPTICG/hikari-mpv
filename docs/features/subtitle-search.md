---
title: "Search the subtitles in mpv and jump to a line"
description: "hikari lists every line of the subtitle track in mpv with its time: type a few words to find a line and jump straight to it."
---

# Subtitle search

`Alt+f` opens a menu with every line of the subtitles that are on, each with the time it starts. Type a few words to find a line, then pick it: the video jumps there and the menu closes. The line on screen (or the last one before it) is marked when the menu opens, so you can also scroll back to a sentence you missed. While text subtitles are on, the [subtitle menu](subtitles.md) (`Alt+t`) has the same list as its first entry, *Search subtitle lines*.

The jump lands half a second before the line, so you hear the whole sentence: voices often start a moment before their subtitle. If you changed the subtitle delay (`z` and `Z` in mpv), the times and the jump follow it. A changed subtitle speed (`sub-speed`, `sub-fps`) is not taken into account: with it, the times and the jump are off.

Each line is one row: a line of two rows shows as one, and a line repeated right after itself (a song, a sign drawn in several layers) is listed once. Very long lines are cut, and a menu holds at most 5,000 lines.

With uosc, the search box is open as soon as the menu opens. Without it, the list opens in mpv's own selector (mpv 0.39 or newer), where typing also filters (see [hikari without uosc](../compatibility.md#hikari-without-uosc)).

## When the list is complete

- **Subtitle files** (`.srt`, `.ass` next to the video, or loaded by hand): every line, from the start.
- **Subtitles inside the video** (most `.mkv` files), **with ffmpeg installed**: every line. The first time, the menu says *Loading…* while ffmpeg reads the file in the background (a second or so for a local episode, longer from a NAS); after that, `Alt+f` opens at once until you change file. Closing the menu while it loads stops ffmpeg. If ffmpeg fails or takes more than two minutes, you get the list below instead. Files with ordered chapters or linked segments (one `.mkv` that plays parts of others, common in older fansubs) are not supported this way: the times would not match. In a file whose first frame is not at 0:00, the times read by ffmpeg may be off by that much, usually a few milliseconds.
- **Subtitles inside the video without ffmpeg, and streams** (Seanime and similar apps, links): mpv reads subtitles as the video plays, so only the lines up to where you have watched (and a little beyond) are there. The menu says so in its first row. Open it again later to see more. ffmpeg does not help with streams: hikari only hands it files on your computer or on a mounted network drive.
- **Picture subtitles** (PGS from Blu-rays, VobSub from DVDs) have no text, so there is nothing to search: hikari says so on screen. The same goes when no subtitles are on.

### ffmpeg

ffmpeg is optional. Install it once and hikari finds it on its own:

- **Windows**: `winget install Gyan.FFmpeg`, then restart mpv.
- **macOS**: `brew install ffmpeg`.
- **Linux**: your distribution's package, e.g. `sudo apt install ffmpeg`.

hikari looks for it in the folders of your `PATH` and, on macOS, in Homebrew's folders (`/opt/homebrew/bin`, `/usr/local/bin`), which a player opened from the Finder does not have in its `PATH`; on Linux also in `/usr/bin`. It never runs an `ffmpeg` that sits next to the video or in the current folder. To use another one, write its full path in `script-opts/hikari-sublines.conf`:

```
ffmpeg_path=C:\ffmpeg\bin\ffmpeg.exe
```

A path that is not absolute, where there is no file or, on Windows, that is not an `.exe` turns ffmpeg off (the log says why).

### Without ffmpeg

On mpv 0.42 and newer, hikari reads the lines mpv has straight from it. On older versions (0.40 of Debian, the 0.41 development builds of mpv.net and AnimeJaNai) it walks through them with mpv's `sub-step` command, with the subtitles hidden for that instant, and then puts back your subtitle delay and visibility. With subtitles that show several lines at once (a sign at the top while people talk), a row on those versions holds only the text that is new at that moment.

## Another key, or turning it off

To use another key, bind `script-binding hikari_sublines/open-menu` in `input.conf`.

To turn it off, set `enabled=no` in `script-opts/hikari-sublines.conf`: `Alt+f` does nothing and the subtitle menu has no entry for it. Updating hikari keeps that file as you left it.
