---
title: "Screenshots sorted by series in mpv with hikari"
description: "hikari puts each mpv screenshot of an episode in a folder of its series, named with the season and episode, for local files and Seanime streams alike."
---

# Screenshots by series

`hikari-screenshots.lua` sorts mpv's screenshots: those of an episode go to a folder of its series, named after the series, season and episode. You take them as always, with mpv's `s` key or *Utils > Screenshot* in uosc's menu, and the files land here:

```
~/Pictures/mpv/Sousou no Frieren/Sousou no Frieren E05 0001.png
~/Pictures/mpv/Show Name/Show Name S02E05 0001.png
~/Pictures/mpv/mpv-shot0001.png
```

- **An episode of a series**: one folder per series, with the season (when the file name has one) and the episode in the file name, not in sub-folders. An episode is read from its name as for the [titles](titles.md): `[SubsPlease] Sousou no Frieren - 05 (1080p).mkv`, `Show.Name.S02E05.1080p.WEB-DL.mkv`, and the streams of Seanime and similar apps that carry the file name in their link.
- **Anything else** (films, single videos, specials, OVAs, half episodes such as `12.5`, batches such as `01-12`, links without a useful name): straight into the folder, named as mpv names it (your `screenshot-template`, or mpv's own `mpv-shot0001`).

The number at the end goes up on its own, so screenshots never overwrite each other. It is mpv's counter, which carries on from one file to the next while mpv stays open: the first screenshot of the next episode may be `0004` rather than `0001`. mpv creates the folders the first time it saves a screenshot in them.

## Which folder

The first of these that is set:

1. The `folder` option of `script-opts/hikari-screenshots.conf` (see [Options](#options)).
2. Your own `screenshot-dir` in `mpv.conf`. The desktop that mpv uses on its own when you open it from Explorer, the Finder or your desktop's menu does not count (`screenshot-dir=~~desktop/` written by hand neither): to keep screenshots on the desktop, set `folder=~~desktop/` (Windows and macOS).
3. `mpv` in your Pictures folder: `C:\Users\<you>\Pictures\mpv` on Windows, `~/Pictures/mpv` on macOS, and on Linux the pictures folder of your desktop (`~/Imágenes/mpv` on a desktop in Spanish), or `~/Pictures/mpv`.

On Windows with OneDrive, the Pictures folder you see may be `OneDrive\Pictures` (`OneDrive\Imágenes` in Spanish) rather than the one above: set `folder` there to get the screenshots in it.

If you change `screenshot-dir` while mpv is open (from the console or another script), from the next file on your new value is your `screenshot-dir`: the folder for what is not an episode, and the base of the series folders, unless you set `folder`, which wins. A `screenshot-template` you change is used for what is not an episode; episodes keep hikari's names.

Series names come from file names and links, so hikari makes them safe as a folder name before using them: characters that Windows, macOS or Linux do not allow in a name (`/ \ : * ? " < > |`) become spaces, dots and spaces at either end go, names Windows reserves (`CON`, `NUL`, `COM1`...) get a `_` in front, and long names are cut at 80 bytes. A screenshot never ends up outside the folder above.

## Keys, and the message

mpv's own three keys, unless your `input.conf` uses them for something else:

| Key | What it saves | Command |
| --- | --- | --- |
| `s` | The video at its own resolution, with subtitles | `script-binding hikari_screenshots/screenshot` |
| `S` | The same without subtitles | `script-binding hikari_screenshots/screenshot-video` |
| `Ctrl+s` | The window as you see it | `script-binding hikari_screenshots/screenshot-window` |

mpv says where it saved each one, at the top left. With [suji](../compatibility.md#hikari-with-suji) that message does not show, so hikari puts it on one of suji's cards: *Screenshot saved* and the name of the file, or a red one if it could not be saved. The name is left out when your own `screenshot-template` could put a path or the address of a stream in it (`%{path}`, or `%f` on a stream). Better not use `%f` or `%{path}` with links at all: the address, which may hold a private token, stays in the name of the file and in mpv's log. In picture in picture, where suji has no cards, the message is mpv's own text at the top left. If you set `osd-level=0` yourself, the card still shows; `script-opts-append=suji-messages=no` in `mpv.conf` turns it off.

The card is never in a screenshot: a second `Ctrl+s` right after another one waits a moment (0.3 seconds) for it to go.

suji has no screenshot button. To add one, or to use another key, run the commands of the table instead of mpv's `screenshot`, which shows no card: `command:screenshot:script-binding hikari_screenshots/screenshot?Screenshot` in suji's `controls`, or `F12 script-binding hikari_screenshots/screenshot` in `input.conf`.

## Options

`script-opts/hikari-screenshots.conf`; updating hikari keeps your copy of this file. `folder` comes commented out with its default, `#folder=`: remove the `#` to set it.

| Option | Default | What it does |
| --- | --- | --- |
| `enabled` | `yes` | `no` turns it off: hikari leaves `screenshot-dir`, `screenshot-template` and mpv's screenshot keys as you set them, and screenshots go where mpv puts them, without a card in suji. |
| `folder` | empty | The folder for screenshots. `~/` is your home folder and `~~/` mpv's config folder: `folder=~/Capturas`. Empty: your `screenshot-dir`, or else Pictures as above. |

The format and quality are mpv's own options (`screenshot-format`, `screenshot-jpeg-quality`...), which hikari does not touch.
