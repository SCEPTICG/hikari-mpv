---
title: "What's new in hikari"
description: "The new features of each hikari version, newest first: Windows and macOS installers, subtitle search, Anime4K on battery, automatic skip of openings and endings, suji, continue watching, AniSkip, your language and more."
---

# What's new

The new features of each hikari version, newest first. Smaller versions in between (0.11.1, 0.11.2...) fix things and are listed with their notes on [GitHub releases](https://github.com/SCEPTICG/hikari-mpv/releases).

To update, run the same command you installed with (see [Windows](install/windows.md) or [macOS and Linux](install/macos-linux.md)): your choices are kept. hikari tells you when a new version is out (see [Update check](features/update-check.md)).

## 0.16: installers for Windows and macOS, and a Debian package

*December 2026*

- **Windows installer.** `hikari-setup-0.16.0.exe` puts mpv and hikari on your computer in one go, with no administrator rights, and *Update now* in hikari's update menu (`Alt+u`) brings the next versions. See [Windows installer](install/windows.md#windows-installer).
- **macOS installer.** A `.pkg` that installs hikari with a few clicks, and mpv too if your Mac has none. For macOS 15 or later. See [macOS installer](install/macos-linux.md#macos-installer).
- **Debian and Ubuntu package.** `hikari-mpv.deb`, installed with `apt`. See [Debian and Ubuntu package](install/macos-linux.md#debian-and-ubuntu-package).
- **Video settings for anime.** Hardware decoding, soft debanding and subtitle files found in a `subs` folder, in a file of their own. What your `mpv.conf` already sets stays as you have it. See [Video and subtitle settings](features/video.md).
- **suji 0.10.** hikari's messages show on suji's cards, with one when you take a screenshot, and the language menu has a flag for each language. The skip button also works with suji on mpv older than 0.40, such as the one in Ubuntu 24.04. See [Compatibility](compatibility.md#hikari-with-suji).
- **Settings files, easier to get right.** Spaces around the `=` in the `hikari-*.conf` files of `script-opts` now work, and when an update has to replace one of them, the installer names it and says where your old one is.

## 0.15: search the subtitles, and lighter upscaling on battery

*December 2026*

- **Subtitle search.** `Alt+f`, or the first entry of the subtitle style menu, lists every line of the subtitles with a search box: type a few words, pick the line and playback jumps there. With subtitles in their own file (`.srt`, `.ass`) the list is complete; with subtitles inside the video it is complete if [ffmpeg](https://ffmpeg.org) is installed, otherwise it shows the lines played so far. See [Subtitle search](features/subtitle-search.md).
- **Anime4K on battery.** When a laptop runs on battery, Anime4K switches to the lighter version of the same mode (fast quality, and A instead of A+A) and goes back when you plug it in. Your choice in the menu is kept, and desktops are left alone. See [On battery](features/anime4k.md#on-battery).

## 0.14: turn off what you don't use, and screenshots by series

*December 2026*

- **Turn off what you don't use.** Each part of hikari has its own switch: `enabled=no` in its file in `script-opts`. A part turned off has no keys and no menu, and its button leaves the controls bar, in uosc and in suji. Updating hikari now keeps those files as you left them, so what you turn off stays off. See [Turn off what you don't use](usage.md#turn-off-what-you-dont-use).
- **Screenshots by series.** mpv's screenshots of an episode go to a folder of its series, named like `Sousou no Frieren E05 0001.png`; anything else goes to `Pictures/mpv`. See [Screenshots by series](features/screenshots.md).
- **Jump 1:25.** For episodes with no skip button, `Ctrl+→` jumps the 1:25 of a typical opening and `Ctrl+←` goes back. See [No button? Jump 1:25](features/skip.md#no-button-jump-125).

## 0.13: retro palettes, and side bars for 4:3 episodes

*November 2026*

- **Retro palettes.** A new group in the palette menu, after the anime of the 80s and 90s: **Cel** (hand-painted celluloid), **City Pop** (the album covers and city nights of the 80s), **Phosphor** (the amber and green screens of 90s science fiction) and **Cel Light**, Cel by day. 18 palettes in all. See [Palettes](features/palettes.md).
- **Side bars for 4:3 episodes.** An older series in 4:3 leaves a bar at each side of the picture. The palette menu now decides what they look like: black as before, the palette's colour, or retro stripes like the spine of a VHS box. With the stripes, subtitles keep to the picture, as on a TV of the time. Widescreen episodes are left alone. See [Side bars](features/palettes.md#side-bars).

## 0.12: skip the recap, and the same tracks for the whole series

*November 2026*

- **Skip recap ›.** The "previously on..." at the start of an episode gets its own button, from chapters named `Recap`, `Previously on...` or `あらすじ`, and from AniSkip. Automatic skip takes recaps together with openings. See [Skip openings and endings](features/skip.md).
- **Tracks per series.** Change the audio or the subtitles yourself in an episode, and the next episodes of that series, of any season, start the same way: Japanese with English subtitles, the dub, only signs and songs... It works with Seanime too. See [The same tracks for the whole series](features/language.md#the-same-tracks-for-the-whole-series).
- **suji 0.8.** suji is no longer experimental, and it brings a picture-in-picture button, next to fullscreen: a small window that stays on top. uosc is still the recommended interface. See [Compatibility](compatibility.md#hikari-with-suji).

## 0.11: openings and endings skip themselves

*October 2026*

- **Automatic skip.** hikari can skip openings, endings or both without you pressing the button. It is off until you turn it on: with **`Alt+Shift+s`**, with its button in the controls or with `auto_skip` in `hikari-skip.conf`. It only skips when playback reaches the opening or ending, never when you go back to it yourself, and for 5 seconds afterwards the button reads **‹ Watch opening** to go back. See [Automatic skip](features/skip.md#automatic-skip).
- **Language and automatic-skip buttons** in the controls, so neither needs a key.

Since then: with the pointer on the skip button the controls show whole instead of half faded (0.11.3), and the skip button finds more series on AniSkip, also through Seanime (0.11.4 and 0.11.5).

## 0.10: hikari without uosc, and suji

*October 2026*

- **suji (experimental).** The installer asks which interface you want: uosc, as before, or [suji](https://github.com/SCEPTICG/suji), hikari's own controls bar for mpv. hikari's buttons, the skip button and the episode title all work in suji. See [Compatibility](compatibility.md).
- **hikari works without uosc.** If uosc is missing, hikari's menus open in mpv's own selector (mpv 0.39 or newer).

## 0.9: continue watching by series

*October 2026*

- **One row per series** in the Continue watching list. Once you finish an episode, the row offers the **Next** one from the same folder, or reads **Up to date** until it lands. See [Continue watching](features/resume.md#series).
- **Next episode.** At the end of an episode, hikari queues the next one from the folder, and the skip button becomes **Next episode ›** at the final ending.
- **Cleaner folder playlists:** posters and thumbnails in the folder no longer end up in the playlist.

## 0.8: continue where you left off

*October 2026*

- Open a file you left half-watched and mpv asks: **Continue from 12:34** or **Start from the beginning**. `Alt+r`, or the clock button, lists what you left half-watched. Files on your disk or a network share only, never streams. See [Continue watching](features/resume.md).

## 0.7: skip openings without chapters

*October 2026*

- **AniSkip.** The skip button also works on episodes with no chapters, with the times other viewers submitted to [AniSkip](https://aniskip.com). See [AniSkip](features/skip.md#aniskip) for what is sent and how to turn it off.
- **See your version.** The installer can show the hikari version in each mpv folder and whether a newer one exists, changing nothing.

## 0.6: audio and subtitles in your language

*October 2026*

- The language you pick in hikari also picks the tracks: your language when the episode is dubbed, otherwise Japanese with full subtitles in your language. Your own `alang` and `slang` settings still win. See [Languages](features/language.md).
- **Regional variants:** Spanish (Spain or Latin America) and Portuguese (Brazil or Portugal).

## 0.5: your language, and clean titles

*October 2026*

- hikari's buttons and menus in **13 languages**, picked from your system and changed with **`Alt+l`**. See [Languages](features/language.md).
- **Clean titles** for downloaded files too: `[SubsPlease] Sousou no Frieren - 05 (1080p) [ABCD1234].mkv` shows as *Sousou no Frieren · S1 E05*. See [Titles](features/titles.md).

## 0.4: sosc is now hikari

*October 2026*

- Same theme, new name. The installer moves a sosc install to hikari and keeps your choices.

## 0.1 to 0.3: the beginning

*October 2026*

- **0.3:** hikari tells you when a new version is out, and never updates by itself. See [Update check](features/update-check.md).
- **0.2:** the macOS installer, and Anime4K's automatic mode, which picks the upscaling from the video's height. See [Anime4K](features/anime4k.md).
- **0.1:** the first version, for Windows: the palette menu, the skip buttons, readable stream titles, the speed and subtitle style menus, and timeline thumbnails.
