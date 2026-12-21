---
title: "Video and subtitle settings for anime in mpv: hardware decoding, debanding, subtitles"
description: "hikari turns on a few mpv settings that suit anime: hardware decoding, soft debanding, subtitles shown after a seek and subtitle files found in their folders. What each one does and how to change or remove it."
---

# Video and subtitle settings

mpv's own defaults play it safe. hikari turns on a few settings that suit anime (and do no harm to anything else) in a file of their own, `hikari-video.conf`, in your config folder. Nothing in it changes colours, fonts or the style of ASS subtitles, and nothing goes full screen on its own.

| Setting | What it does | mpv's own default |
| --- | --- | --- |
| `hwdec=auto-safe` | Hardware decoding: the graphics card decodes the video, so the processor works less and a laptop's battery lasts longer. Only the methods mpv's developers support are tried; when the card cannot decode a video, mpv goes back to the processor on its own. `Ctrl+h` turns it off and on while playing. | `no` |
| `deband=yes`, `deband-threshold=32`, `deband-grain=16` | Debanding: smooths the steps ("bands") that compression leaves in gradients, skies and dark scenes, where flat anime colours show them the most. Softer than mpv's own debanding (threshold 48, grain 32), because it applies to every video, not only anime: fine lines and film grain keep their detail, and flat colours stay clean. | off |
| `demuxer-mkv-subtitle-preroll=yes`, `demuxer-mkv-subtitle-preroll-secs=2` | After a seek in an MKV file, mpv reads a little before the target, so a subtitle line that started just before it shows up too, instead of the screen staying empty until the next line. Up to 2 seconds back (10 when the file has an index of its subtitles); more would make every seek slower. | only for files with that index, 1 second |
| `sub-auto=fuzzy` | Subtitle files next to the video are loaded when their name contains the video's name, such as `Show - 01 - Signs.ass` for `Show - 01.mkv`, not only when it is the same name with a language. | `exact` |
| `sub-file-paths-append=subs`, `sub-file-paths-append=subtitles` | Subtitle files are also looked for in a `subs` or `subtitles` folder next to the video, as many releases ship them. Added to your own `sub-file-paths`, if you have one. | none |

Dithering is left as mpv does it (`dither-depth=auto`, the depth of your screen), and so is `sub-ass-override=scale`: ASS subtitles keep their own style (see [Subtitle styles](subtitles.md)).

## Change or remove a setting

Open `hikari-video.conf` in your config folder (the one the installer showed you) with any text editor:

- To go back to mpv's own value for a setting, put a `#` at the start of its line.
- To change a value, edit it: for stronger debanding, `deband-threshold=48`; for a 10-bit screen, remove the `#` from `#dither-depth=10`.
- To turn them all off, leave the file empty. Do not delete it: `mpv.conf` loads it, and mpv would log an error for that line (and the next update would copy it back).

Updating hikari keeps the file as you left it: it is only copied when it is missing. Uninstalling asks whether to delete it, together with your other saved choices.

## Your own mpv.conf comes first

`mpv.conf` loads `hikari-video.conf` from the hikari block at its end, and in mpv the last line for an option wins. So that a line of your own `mpv.conf` is not overridden, the installer turns off in `hikari-video.conf` every setting your `mpv.conf` already has at the top level (not inside a `[profile]`): the line stays, with `# off, your mpv.conf sets it:` in front. With `hwdec=no` in your `mpv.conf`, for example, mpv keeps decoding on the processor. It does this on every install and update, and the Windows installer too. When your `mpv.conf` no longer sets that option, the next run takes the mark away and the line is on again; only hikari writes that mark, so a `#` of your own stays. The `sub-file-paths-append` lines are never turned off: they add `subs` and `subtitles` to your own `sub-file-paths` instead of replacing it.

A line you add to `mpv.conf` later only counts from the next update. Until then, put a `#` in front of that setting in `hikari-video.conf`, or change it there instead. The installer does not see these either, so do the same for them:

- settings in files your `mpv.conf` includes;
- settings inside a profile of your own that your `mpv.conf` turns on at the top level with `profile=<name>` (only the `profile` line is seen, not what the profile sets).

To turn a setting back on by hand, delete the `# off, your mpv.conf sets it: ` in front of it (or the `#` you put there).

## Notes

- `sub-file-paths` names folders in lower case only: Windows and macOS do not tell `Subs` from `subs`, and naming both would load every subtitle twice. On Linux, where they are different folders, add `sub-file-paths-append=Subs` (the file has that line ready, with a `#` in front) if your folders are named so.
- Thumbnails on the timeline (thumbfast) decode with their own setting in `script-opts/thumbfast.conf` (`hwdec=yes`), not with this one.
- Not a setting of this file, but of the same release: chapters named `アバン` or `アバンタイトル` (the scene before the opening, like `Avant`) count as an intro, so the [automatic skip](skip.md#automatic-skip) skips them with *Openings* on. Turn intros off with `intros=no` in `script-opts/hikari-skip.conf` to watch them.
- [Anime4K](anime4k.md) works the same with hardware decoding on, and on battery it still switches to its lighter shaders.
