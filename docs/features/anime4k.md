---
title: "Automatic Anime4K upscaling in mpv"
description: "hikari installs Anime4K for mpv with an upscaling menu and an automatic mode that picks the Anime4K mode from each video's resolution and your graphics card."
---

# Anime4K upscaling

[Anime4K](https://github.com/bloc97/Anime4K) (by bloc97, MIT) is a set of mpv shaders that clean up and upscale anime on the graphics card. hikari does not include it: the installer downloads release v4.0.1 (`Anime4K_v4.0.zip`) from GitHub, checks its SHA256 and copies its `Anime4K_*.glsl` files, and nothing else, into `shaders/`. Once installed it starts in **Automatic** (see below); pick another mode, or *Off*, at any time.

The **Upscaling** button in the controls bar (sparkles icon, `auto_awesome`) opens a menu with two groups (in hikari's [language](language.md); *Escalado* in Spanish, as in the screenshots); picking an option applies it straight away and the menu stays open:

- **Mode**: *Off*, *Automatic* and Anime4K's six official modes. *Automatic* picks the mode from the height of each video, with the chosen quality: C up to 576 lines (480p, 576p), B up to 810 (720p), A+A up to 1100 (1080p), and no shaders for taller videos (1440p, 4K), which do not need upscaling. It works it out again for every file (and whenever the height changes), so a playlist that mixes resolutions gets the right mode for each one. The first time in a session that it leaves a tall video without shaders, it says so in a short message (*Anime4K: Automatic (no shaders, 2160p)*), so Anime4K staying off there does not look broken; for upscaling on every video, pick a fixed mode. The guide of Anime4K says the right mode is the one that looks best; roughly:

  | Mode | For |
  | --- | --- |
  | A | Most 1080p anime, blurry or with compression artifacts. |
  | B | Most 720p anime (and 1080p scaled down to 720p): less blur, more aliasing and ringing. |
  | C | SD (480p) without much damage, wallpapers and clean images. |
  | A+A, B+B, C+A | The same, sharper and slower. Only for scaling by 2× or more (720p and below on a 1080p screen). |

- **Quality**: *High* (Anime4K's *HQ* shader lists, for capable graphics cards) or *Fast* (its *Fast* lists).

`Ctrl+1` to `Ctrl+6` pick the modes in the same order and `Ctrl+0` turns Anime4K off, as in Anime4K's own instructions; `Ctrl+7` is *Automatic*. Each shows a short message such as *Anime4K: Mode A (Fast)* or *Anime4K: Automatic (B, 720p)*. The shader lists are exactly those of Anime4K's official mpv templates. If the shaders are missing, the menu says so (*Anime4K is not installed: run the installer*) and the button stays hidden.

The choice is saved to `~~/hikari-upscale.conf`, which `mpv.conf` includes, so a fixed mode is active from the first frame on the next start. With *Off* that file sets no `glsl-shaders` at all, so your own `glsl-shaders` line keeps working; with a mode on, the mode's Anime4K shaders replace the whole list (like Anime4K's own keys do), and *Off* puts your list back. *Automatic* cannot know the height before a file is open, so its file only says `mode=auto`: the script sets the shaders when each file loads, and with no mode for a video (too tall, or no video) your own list applies, as with *Off*. The shader list is set as a list, never as one joined string, so it does not depend on the path separator (`;` on Windows, `:` elsewhere). The button needs mpv 0.36 or newer (it is shown through a `user-data` property); with an older mpv use the keys.

What the installer does:

- **AnimeJaNai**: nothing. It already upscales with AI and uses `Ctrl+1` to `Ctrl+9` for it.
- **No Anime4K yet**: it explains what it is and asks *Install Anime4K?* (yes by default; with `-Yes`, yes). Installed, it starts in *Automatic*: `hikari-upscale.conf` is written with `mode=auto` and the quality for your card, even if an earlier one said *Off*. If you say no, it asks again on the next update, then with no as the default. If the download or its check fails, the installer says so and installs the rest of hikari; Anime4K is offered again next time, yes by default.
- **Already installed by hikari**: an update leaves it alone when it is the same version and every shader hikari needs is there; if one is missing or the version changed, it is downloaded and installed again. The mode you chose is kept.
- **Anime4K installed by hand** (`Anime4K_*.glsl` in `shaders/` that hikari did not put there): it offers to take it over (no by default; with `-Yes`, no). If you accept, hikari first downloads and checks its copy (if that fails, nothing of yours is touched), then your files are moved to `shaders-desactivados/` (nothing is deleted), hikari installs its own copy (in *Automatic*), and `Ctrl+0` to `Ctrl+6` lines of yours that change `glsl-shaders` (`CTRL+1` and `Ctrl+1` alike) can be turned off by putting `# hikari: ` in front of them, so the hikari keys can use those keys. A `glsl-shaders=` line with Anime4K shaders in your `mpv.conf` (Anime4K's templates have one; so do `[profile]`s that pick a mode by height, which *Automatic* replaces) is turned off the same way (yes by default, and with `-Yes`): otherwise that mode would be on at every start, even with *Off*. The same happens if hikari installs Anime4K where such a line was already waiting for the shaders. Uninstalling moves your files back and turns those lines on again. If you do not accept, nothing is touched: your keys keep working, but the *Upscaling* menu does not know what they turned on.
- `-Anime4K yes` installs it (and takes over one installed by hand) without asking; `-Anime4K no` leaves it out (an Anime4K that hikari installed earlier is left as it is).

The quality is chosen from your graphics card the first time `hikari-upscale.conf` is written, and the installer says so in one line (*Graphics card: NVIDIA GeForce RTX 3060 → quality High*). When there are several cards, the most capable one decides. The line follows [Anime4K's own guide](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Windows_MPV.md), which puts GTX 1080, RTX 2070, RTX 3060, RX 590, Vega 56, 5700 XT and 6600 XT among the higher-end cards and GTX 980, GTX 1060 and RX 570 among the lower-end ones; a card that is not clearly as fast as an RTX 2070 gets *Fast*:

| | *High* | *Fast* |
| --- | --- | --- |
| NVIDIA | GTX 1080 / 1080 Ti; RTX 2070 and up; RTX 3060, 4060, 5060 and up; TITAN Xp / V / RTX; professional RTX 4000 and up | GTX 1070, GTX 16xx, GTX 1060 and older; RTX 2060 (Super too); RTX 3050, 4050, 5050; RTX A2000 and smaller; MX, GT |
| AMD | RX 590; RX 5600, 5700; RX 6600 and up; RX 7600 and up; RX 9060 and up; RX Vega 56/64, Radeon VII | RX 580, 570 and older; RX 5500; RX 6400, 6500; RX 7400; integrated graphics (*Radeon Graphics*, *780M*...) |
| Intel | Arc A580, A750, A770, B570, B580 (and A770M) | *Arc Graphics* with no model number and Arc 140V (integrated in Core Ultra), Arc A380, laptop Arc below A770M, UHD, Iris, HD |
| Apple | M Pro, Max and Ultra | M base chips, Intel Macs |
| Linux (`hikari.sh`, from `lspci`) | a dedicated NVIDIA or AMD card | Intel, AMD integrated, no `lspci` |
| Other | | anything unknown |

It never changes the quality you picked afterwards: change it in the menu at any time. If the video stutters, use *Fast* or a mode without `+`.

The modes, qualities and shader lists are defined in `portable_config/scripts/hikari-upscale.lua`. To open the menu from the keyboard, bind `script-binding hikari_upscale/open-menu` in `input.conf`; to pick a mode, `script-message-to hikari_upscale set-mode <off|auto|a|b|c|aa|bb|ca>` (and `set-quality <hq|fast>`).

## On battery

On a laptop, Anime4K uses a lot of power. While the laptop runs on battery and Anime4K shaders are on, hikari runs a lighter version of your mode instead: quality *Fast* instead of *High*, and the single mode instead of a doubled one (*A* instead of *A+A*, *B* instead of *B+B*, *C* instead of *C+A*). With *Automatic*, the same happens to the mode it picks (a 1080p video gets *A* instead of *A+A*). When you plug it in again, your choice comes back. A short message says when this changes what runs (*Anime4K: on battery, lighter (Mode A, Fast)*, then *Anime4K: plugged in (Mode A+A, High quality)*); with *Mode A* at *Fast* there is nothing lighter, so nothing changes and nothing is said.

It only changes what runs, not your choice: the menu still marks the mode and quality you picked, with a line on top that says what runs on battery (*On battery: Mode A, Fast*), and `hikari-upscale.conf` keeps your choice. Whatever you pick on battery is saved as you picked it and runs lighter until the laptop is plugged in.

hikari looks at the battery when shaders come on and with each new file, then every minute on battery and every three minutes plugged in, only while Anime4K shaders are on and a file is open (never with *Off*, nor on *Automatic* with a tall video, nor on the start screen). If shaders come back on after a while without looking, the old answer is not trusted: they start with your choice until the next look says otherwise (on Linux hikari looks again right then).

- **Linux**: it reads `/sys/class/power_supply` directly. A charger counts whether it shows up as mains power or as a USB-C port; batteries of other devices (a wireless mouse or a gamepad) do not count.
- **macOS**: `pmset -g batt`.
- **Windows**: Windows PowerShell (`Win32_Battery`), started in the background, as it takes about a second to start: the video never waits for it.

On a computer without a battery, if the check cannot run, or if it says nothing useful three times in a row, it stops looking for the rest of the session and nothing changes. To keep your choice on battery too, set `battery=no` in `script-opts/hikari-upscale.conf` (the line is there, commented out). Updating hikari keeps that file as you left it; an older copy without the line works as `battery=yes`.

## Turning it off

Set `enabled=no` in `script-opts/hikari-upscale.conf` (not the `hikari-upscale.conf` next to `mpv.conf`, where your pick is saved): the *Upscaling* button goes away, and the menu and `Ctrl+0` to `Ctrl+7` do nothing. Updating hikari keeps that file as you left it. *Automatic* stops at once, but `mpv.conf` still loads a fixed mode you picked (A, B, C...), so first pick *Off* (`Ctrl+0`). The shaders stay in `shaders/`; uninstalling removes them.
