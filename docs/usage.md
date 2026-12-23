---
title: "hikari keys and configuration for mpv"
description: "Keyboard shortcuts and configuration files of hikari, a theme for the mpv video player built on uosc."
---

# Usage and configuration

## Keys and buttons

| Key | Action |
| --- | --- |
| `Alt+p` | Palette menu |
| `Alt+s` | Skip the current opening, intro or ending (while the button is on screen) |
| `Alt+S` | Automatic skip: off, openings, endings, or both (see [Automatic skip](features/skip.md#automatic-skip)) |
| `Alt+t` | Subtitle menu (style, size, height) |
| `Alt+f` | Subtitle lines: search them and jump to one (see [Subtitle search](features/subtitle-search.md)) |
| `Alt+r` | Continue watching: the files you left half-watched, and your series with their next episode (see [Continue watching](features/resume.md)) |
| `Alt+u` | New hikari version: release notes, update command (see [Update check](features/update-check.md)) |
| `Alt+l` | Language of hikari (and of uosc after a restart) (see [Languages](features/language.md)) |
| `Ctrl+→` / `Ctrl+←` | Jump 1:25 forward or back, what a typical opening lasts: for when the skip button has nothing to go on (see [Skip openings and endings](features/skip.md#no-button-jump-125)). In stock mpv these keys jump to the next or previous subtitle line |
| `s` / `S` / `Ctrl+s` | mpv's own screenshot keys: with subtitles, without them, or the window as it is (see [Screenshots by series](features/screenshots.md#keys-and-the-message)) |
| `Ctrl+1` … `Ctrl+6` | Anime4K modes A, B, C, A+A, B+B, C+A (when hikari installed Anime4K) |
| `Ctrl+7` | Anime4K *Automatic*: the mode from each video's resolution |
| `Ctrl+0` | Anime4K off |

The controls bar has up to eight hikari buttons before *fullscreen*: subtitle style (text icon), *Upscaling* (sparkles icon, only for videos and only when Anime4K is installed), speed, *Automatic skip* (fast-forward icon; with [suji](compatibility.md#hikari-with-suji), marked while it is on), *Continue watching* (clock icon, only when its list has something), palettes, *Language* (globe icon) and *Update hikari* (download icon, only when a new hikari version is out). The automatic skip and language buttons open the same menus as `Alt+S` and `Alt+l`, so they are there even where those keys are not set. Their tooltips, like every hikari text, are in your [language](features/language.md). The *Skip opening ›* button appears at the bottom right during openings, intros, recaps and endings (*Next episode ›* at the end of an episode whose next one is queued); click it or press `Alt+s`. A key you already use for something else is left to you: the installer says so, and you can bind another key to the same command (the commands are listed in each section below).

## Configuration

Everything lives in the player's config folder (the one the installer showed you):

| File | What it sets |
| --- | --- |
| `script-opts/uosc.conf` | uosc: timeline style and the buttons of the controls bar. |
| `script-opts/thumbfast.conf` | Thumbnails: on streams, GPU decoding, size. |
| `script-opts/hikari-skip.conf` | Skip button: on/off, which chapters, extra title patterns, AniSkip, the *Next episode* button, automatic skip, position, size, opacity. Kept on update. |
| `script-opts/hikari-title.conf` | Titles: on/off and tidying of release names. Kept on update. |
| `script-opts/hikari-update.conf` | Update check: on/off and hours between checks. Kept on update. |
| `script-opts/hikari-resume.conf` | Continue watching: on/off, whether to ask, how many rows, playing the next episode on its own. Kept on update. |
| `script-opts/hikari-screenshots.conf` | [Screenshots by series](features/screenshots.md): on/off and the folder. Kept on update. |
| `script-opts/hikari-sublines.conf` | [Subtitle search](features/subtitle-search.md): on/off and the ffmpeg that reads subtitles inside the video. Kept on update. |
| `script-opts/hikari-speed.conf`, `hikari-subs.conf`, `hikari-upscale.conf`, `hikari-palettes.conf`, `hikari-media-language.conf` | On/off for the speed menu, subtitle styles, Anime4K upscaling, palettes and audio and subtitles by language (see [Turn off what you don't use](#turn-off-what-you-dont-use)). Kept on update. |
| `hikari-palette.conf`, `hikari-subs.conf`, `hikari-upscale.conf`, `hikari-language.conf` | Your chosen palette, subtitle style, Anime4K mode and quality, and language, saved by the menus. Kept on update. |
| `hikari-video.conf` | [Video and subtitle settings](features/video.md): hardware decoding, debanding, subtitles after a seek and in subtitle folders. Yours to edit; kept on update. |
| `hikari-skip.txt` | The automatic skip picked with `Alt+S`. Wins over `hikari-skip.conf` while it exists; kept on update, deleted on uninstall. |
| `hikari-resume.json` | The continue watching list: where you left each file and series. Not in the installer's backups; deleted on uninstall. |
| `hikari-tracks.json` | The audio and subtitles you picked by hand for each series (see [Languages](features/language.md#the-same-tracks-for-the-whole-series)). Not in the installer's backups; deleted on uninstall. |
| `script-modules/hikari-i18n.lua`, `script-modules/hikari-chapters.lua`, `script-modules/hikari-release.lua`, `script-modules/hikari-files.lua`, `script-modules/hikari-notice.lua`, `script-modules/hikari-options.lua` | hikari's texts in its 13 languages, how chapter titles are read (openings, endings), how release names are read (series, season, episode), how its choices are saved, where its messages show and how its options are read, shared by its scripts (replaced on update). |

Updating hikari keeps the `script-opts/hikari-*.conf` files as you left them (a file that is missing comes back with hikari's defaults). It replaces `uosc.conf`, `thumbfast.conf` and suji's `suji.conf` with hikari's (your earlier `uosc.conf` and `thumbfast.conf` are kept in `hikari-originales` and put back on uninstall), so keep a copy of any change you make to those three. Your own `mpv.conf` and `input.conf` lines are never changed: only the marked hikari block is.

In those files as shipped, only `enabled=yes` is an active line. Every other option comes commented out with its default, as `#ask=yes`: to change one, remove the `#` and set your value (`ask=no`; `ask = no` works too). A line left commented follows hikari's default, so if a later version changes a default, your install gets it too. Lines that start with `# ` and a space are explanations.

A `hikari-*.conf` kept from an older hikari has no line for an option added since: the default applies, as written in each page. Before 0.14.0 every update replaced `hikari-skip.conf`, `hikari-title.conf` and `hikari-update.conf`, so the first update from such a version replaces them once more, with the new commented layout (the installer says so, and its backup keeps the old copies); from then on they are kept like the rest.

## Turn off what you don't use

Each part of hikari you may not want has a switch: set `enabled=no` in its file, in the `script-opts` folder of your config folder, and restart mpv. Updating hikari keeps the file, so it stays off.

| Part | File in `script-opts/` | Line |
| --- | --- | --- |
| [Skip button](features/skip.md), automatic skip and AniSkip | `hikari-skip.conf` | `enabled=no` |
| [Speed menu](features/speed.md) | `hikari-speed.conf` | `enabled=no` |
| [Subtitle styles](features/subtitles.md) | `hikari-subs.conf` | `enabled=no` |
| [Subtitle search](features/subtitle-search.md) | `hikari-sublines.conf` | `enabled=no` |
| [Anime4K upscaling](features/anime4k.md) | `hikari-upscale.conf` | `enabled=no` |
| [Palettes](features/palettes.md) and side bars | `hikari-palettes.conf` | `enabled=no` |
| [Audio and subtitles by language](features/language.md#audio-and-subtitles), and the tracks per series | `hikari-media-language.conf` | `enabled=no` |
| [Continue watching](features/resume.md) | `hikari-resume.conf` | `enabled=no` |
| [Titles](features/titles.md) | `hikari-title.conf` | `enabled=no` |
| [Update check](features/update-check.md) | `hikari-update.conf` | `enabled=no` |
| [Screenshots by series](features/screenshots.md) (mpv's own screenshots stay) | `hikari-screenshots.conf` | `enabled=no` |

A part turned off does nothing at all: no button in the controls bar (uosc or [suji](compatibility.md#hikari-with-suji)), no menu, and its keys do nothing, without an error. On an mpv older than 0.36 the subtitle style, speed, automatic skip and palette buttons still show, but do nothing.

Three of them save a choice in a file that `mpv.conf` loads at start, so that choice still applies when the part is off. Before turning them off, go back to the default in their menu: *Original* style and *Normal* size and height for subtitles, *Off* (`Ctrl+0`) for Anime4K, the *uosc* palette for uosc's own colours.

The language menu (`Alt+l`) has no switch: the other parts take their texts from it, and on its own it only changes the language of hikari's and uosc's texts.

## Example: audio and subtitle languages

hikari already picks audio and subtitle languages from its own [language](features/language.md#audio-and-subtitles): the dub in your language when there is one, otherwise Japanese with subtitles in your language. You only need your own lines for a different preference, and each line you write wins over hikari for that option. For example, to always play the Japanese audio and still get hikari's subtitle language:

```
alang=ja,jpn
```

`alang` and `slang` list the preferred audio and subtitle languages in order; `subs-with-matching-audio` says what to do when the audio is already in the subtitle language: `no` turns no subtitles on, `forced` only the forced ones (signs and song lyrics), `yes` (mpv's default) turns them on as usual. hikari uses `forced`. A `slang` line of yours also takes `subs-with-matching-audio` out of hikari's hands, so write both if you want a value other than `yes`. Put your lines before the hikari block. If you used the old recipe of this page (`alang=spa,es,es-ES,ja,jpn`, `slang=spa,es,es-ES`, `subs-with-matching-audio=no`), you can delete those lines and let hikari do the same, with the regional codes too, with the signs and songs of a Spanish dub kept, and telling the Spanish of Spain from the Latin American one when both tracks are tagged `es`.
