---
title: "Screenshots sorted by series in mpv with hikari"
description: "hikari puts each mpv screenshot of an episode in a folder of its series, named with the season and episode, for local files and Seanime streams alike."
---

# Screenshots by series

`hikari-screenshots.lua` sorts mpv's screenshots: those of an episode go to a folder of its series, named after the series, season and episode. It has no key or button of its own: mpv's `s` key and the screenshot button of uosc or suji work as always, and the files land here:

```
~/Pictures/mpv/Sousou no Frieren/Sousou no Frieren E05 0001.png
~/Pictures/mpv/Show Name/Show Name S02E05 0001.png
~/Pictures/mpv/mpv-shot0001.png
```

- **An episode of a series**: one folder per series, with the season (when the file name has one) and the episode in the file name, not in sub-folders. An episode is read from its name as for the [titles](titles.md): `[SubsPlease] Sousou no Frieren - 05 (1080p).mkv`, `Show.Name.S02E05.1080p.WEB-DL.mkv`, and the streams of Seanime and similar apps that carry the file name in their link.
- **Anything else** (films, single videos, OVAs without a number, links without a useful name): straight into the folder, named as mpv names it (your `screenshot-template`, or mpv's own `mpv-shot0001`).

The number at the end goes up on its own, so screenshots never overwrite each other. mpv creates the folders the first time it saves a screenshot in them.

## Which folder

The first of these that is set:

1. The `folder` option of `script-opts/hikari-screenshots.conf` (see [Options](#options)).
2. Your own `screenshot-dir` in `mpv.conf`.
3. `mpv` in your Pictures folder: `C:\Users\<you>\Pictures\mpv` on Windows, `~/Pictures/mpv` on macOS, and on Linux the pictures folder of your desktop (`~/Imágenes/mpv` on a desktop in Spanish), or `~/Pictures/mpv`.

If you change `screenshot-dir` or `screenshot-template` while mpv is open (from the console or another script), hikari takes your new value as yours from the next file on and does not undo it.

Series names come from file names and links, so hikari makes them safe as a folder name before using them: characters that Windows, macOS or Linux do not allow in a name (`/ \ : * ? " < > |`) become spaces, dots and spaces at either end go, names Windows reserves (`CON`, `NUL`, `COM1`...) get a `_` in front, and long names are cut at 80 bytes. A screenshot never ends up outside the folder above.

## Options

`script-opts/hikari-screenshots.conf`; updating hikari keeps your copy of this file.

| Option | Default | What it does |
| --- | --- | --- |
| `enabled` | `yes` | `no` turns it off: hikari leaves `screenshot-dir` and `screenshot-template` as you set them, and screenshots go where mpv puts them. |
| `folder` | empty | The folder for screenshots. `~/` is your home folder and `~~/` mpv's config folder: `folder=~/Capturas`. Empty: your `screenshot-dir`, or else Pictures as above. |

The format and quality are mpv's own options (`screenshot-format`, `screenshot-jpeg-quality`...), which hikari does not touch.
