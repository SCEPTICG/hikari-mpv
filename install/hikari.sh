#!/usr/bin/env bash
# shellcheck shell=bash
#
# hikari installer for macOS and Linux (mpv).
#
# Installs, updates or removes hikari (https://github.com/SCEPTICG/hikari-mpv), together
# with uosc (or suji, if chosen) and thumbfast (and Anime4K if wanted), in an
# mpv config folder. It
# does the same as install/hikari.ps1 on Windows, with the same messages.
#
# From a published release (this file then downloads that release's hikari.zip
# and checks its SHA256 before using it):
#     curl -fsSL https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.sh | bash
#     curl -fsSL https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.sh | bash -s -- --uninstall
#     curl -fsSL https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.sh | bash -s -- --version
# From a copy of the repository (the hikari files then come from that copy):
#     bash install/hikari.sh
# From a package (the hikari command of the AUR and Debian packages runs its copy
# in /usr/share/hikari-mpv with HIKARI_PACKAGE=aur or deb and
# HIKARI_PACKAGE_VERSION=X.Y.Z, see package_setup).
#
# Options:
#     --install, --uninstall   skip the first menu
#     --target <folder>        mpv config folder to work on (repeat it for several)
#     --yes                    no questions: take the default answer to everything
#     --no-menu                ask with numbers and typed answers, not keyboard menus
#     --anime4k yes|no         answer the Anime4K questions instead of asking
#     --interface uosc|suji    the interface to install instead of asking:
#                              uosc (the usual one) or suji (hikari's
#                              own). Without it and without
#                              questions, each folder keeps the one hikari
#                              installed there (uosc on a first install)
#     --version                show the hikari version in each mpv config folder
#                              found (and in --target folders) and this
#                              installer's, then leave without changing anything
#     --verbose                every step on a line of its own, without
#                              animations (what to paste in a bug report)
#     --help
#
# On a terminal it shows a short summary: a progress bar for each download and
# a spinner while it backs up and installs. Without one (output to a file or a
# pipe, TERM=dumb, NO_COLOR, CI) the same summary comes as plain lines, with no
# animation or escape sequence. Errors, warnings and questions always show.
#
# Questions are read from the terminal (/dev/tty), also when this file comes
# through a pipe as above. With no terminal at all it runs as with --yes: the
# default (safe) answer to every question, and install when no action is given.
#
# Exit codes: 0 done (or cancelled), 1 at least one folder failed, 2 wrong usage
# or nothing to work on.
#
# Written for the bash 3.2 of macOS and for BSD and GNU tools alike: no
# associative arrays, no sed -i, no GNU-only options. Everything is inside
# functions and the last line calls main, so a download cut short runs nothing.
# No sudo: it only touches the config folder, the backups next to it and a
# temporary folder that it deletes when it ends (and, only if you say yes when
# mpv is missing on macOS, runs "brew install mpv").

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------

hikari_defaults() {
    # Release markers. tools/make-release.sh replaces these three lines, matched
    # whole and exactly once each, with the tag, the URL of that release's
    # hikari.zip and its SHA256. Keep them exactly as they are. In the repository
    # they stay empty: the hikari files then come from the repository copy this
    # file sits in, and run on its own (curl | bash) it says there is no release.
    HIKARI_VERSION='dev'
    HIKARI_RELEASE_URL=''
    HIKARI_RELEASE_SHA256=''
    # A preview build (version X.Y.Z+dev.<commit>, see tools/make-release.sh;
    # preview-<commit> before) says so when it starts, with this line to go
    # back to the stable version.
    HIKARI_STABLE_INSTALL='curl -fsSL https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.sh | bash'

    # uosc, thumbfast and Anime4K: fixed versions, verified by SHA256 (the same
    # ones as install/hikari.ps1).
    UOSC_VERSION='5.13.0'
    UOSC_URL='https://github.com/tomasklaen/uosc/releases/download/5.13.0/uosc.zip'
    UOSC_SHA256='4be9da3289285300fa374496c3f1bfd7bb20ac08e890d25bd5a06b28eebe4882'
    UOSC_FONTS=('uosc_icons.otf' 'uosc_textures.ttf')
    # suji, hikari's own interface, installed instead of uosc
    # when chosen (--interface suji or the Interface question). Its zip holds
    # LICENSE and suji/, which goes to scripts/suji.
    SUJI_VERSION='0.10.0'
    SUJI_URL='https://github.com/SCEPTICG/suji/releases/download/v0.10.0/suji.zip'
    SUJI_SHA256='53322ace68379ab49a9954cc3e5ebdf07fe8d117c7c20a1d30dfa1ff7b2f292e'
    # hikari's row of controls for suji: in portable_config, only installed with suji.
    SUJI_CONF='suji.conf'
    THUMBFAST_COMMIT='330d25ff55c749046051370a2afe5cd045e8f9fe'
    THUMBFAST_URL='https://raw.githubusercontent.com/po5/thumbfast/330d25ff55c749046051370a2afe5cd045e8f9fe/thumbfast.lua'
    THUMBFAST_SHA256='ff7ce48f324044af84d3e351bdba3b26507260d0057368e532175db142b99d99'
    ANIME4K_VERSION='4.0.1'
    ANIME4K_URL='https://github.com/bloc97/Anime4K/releases/download/v4.0.1/Anime4K_v4.0.zip'
    ANIME4K_SHA256='139cd282086457c5adc79caf7b75b8b825091d71c9b54958c18745fea62d7ed7'
    ANIME4K_PATTERN='^Anime4K_[A-Za-z0-9_]+\.glsl$'
    # The shaders hikari-upscale.lua uses (its required_shaders()); the zip must have them all.
    ANIME4K_REQUIRED=(
        'Anime4K_AutoDownscalePre_x2.glsl' 'Anime4K_AutoDownscalePre_x4.glsl' 'Anime4K_Clamp_Highlights.glsl'
        'Anime4K_Restore_CNN_M.glsl' 'Anime4K_Restore_CNN_S.glsl' 'Anime4K_Restore_CNN_Soft_M.glsl'
        'Anime4K_Restore_CNN_Soft_S.glsl' 'Anime4K_Restore_CNN_Soft_VL.glsl' 'Anime4K_Restore_CNN_VL.glsl'
        'Anime4K_Upscale_CNN_x2_M.glsl' 'Anime4K_Upscale_CNN_x2_S.glsl' 'Anime4K_Upscale_CNN_x2_VL.glsl'
        'Anime4K_Upscale_Denoise_CNN_x2_M.glsl' 'Anime4K_Upscale_Denoise_CNN_x2_VL.glsl'
    )
    # key|command. Only added to input.conf when hikari installed (and manages) Anime4K.
    ANIME4K_BINDINGS=(
        'Ctrl+1|script-message-to hikari_upscale set-mode a'
        'Ctrl+2|script-message-to hikari_upscale set-mode b'
        'Ctrl+3|script-message-to hikari_upscale set-mode c'
        'Ctrl+4|script-message-to hikari_upscale set-mode aa'
        'Ctrl+5|script-message-to hikari_upscale set-mode bb'
        'Ctrl+6|script-message-to hikari_upscale set-mode ca'
        'Ctrl+7|script-message-to hikari_upscale set-mode auto'
        'Ctrl+0|script-message-to hikari_upscale set-mode off'
    )
    INPUT_BINDINGS=(
        'Alt+p|script-binding hikari_palettes/open-menu'
        'Alt+s|script-binding hikari_skip/skip'
        'Alt+S|script-binding hikari_skip/open-menu'
        'Alt+t|script-binding hikari_subs/open-menu'
        'Alt+f|script-binding hikari_sublines/open-menu'
        'Alt+r|script-binding hikari_resume/open-menu'
        'Alt+u|script-binding hikari_update/open-menu'
        'Alt+l|script-binding hikari_language/open-menu'
        'Ctrl+RIGHT|seek 85 exact'
        'Ctrl+LEFT|seek -85 exact'
    )
    MPV_CONF_LINES=(
        'osc=no'
        'osd-bar=no'
        'include="~~/hikari-video.conf"'
        'include="~~/hikari-palette.conf"'
        'include="~~/hikari-subs.conf"'
        'include="~~/hikari-upscale.conf"'
        'include="~~/hikari-language.conf"'
    )
    SHADERS_DIR='shaders'
    SHADERS_DISABLED_DIR='shaders-desactivados'
    UPSCALE_CONF='hikari-upscale.conf'
    LANGUAGE_CONF='hikari-language.conf'
    # Video and subtitle settings (hwdec, deband, subtitles), copied when
    # missing like the choice files. What hikari puts in front of a setting of
    # it that the user's own mpv.conf also sets (update_video_conf): the
    # include comes last in mpv.conf, and in mpv the last line for an option wins.
    VIDEO_CONF='hikari-video.conf'
    VIDEO_OFF_PREFIX='# off, your mpv.conf sets it: '
    # The languages of hikari in mpv: those of uosc 5.13, Spanish and Portuguese
    # once per regional variant (VARIANTS in script-modules/hikari-i18n.lua).
    MPV_LANGUAGES=('en' 'es-ES' 'es-419' 'de' 'fr' 'it' 'pl' 'pt-BR' 'pt-PT' 'ro' 'ru' 'tr' 'uk' 'zh-HK' 'zh-hans')
    # What hikari puts in front of a line of the user's it turns off (never deleted).
    COMMENT_PREFIX='# hikari: '
    # mpv.conf lines (outside the hikari block, also inside profiles) of an Anime4K
    # installed by hand that turn it on, as Anime4K's templates do.
    ANIME4K_CONF_RE='^[[:space:]]*glsl-shaders(-append|-set|-add)?[[:space:]]*=.*Anime4K_'
    BACKUP_ORIGINAL_MARK='hikari-backup-original.txt'
    BACKUP_KEEP=3
    BLOCK_BEGIN='# >>> hikari (managed block, do not edit) >>>'
    BLOCK_END='# <<< hikari <<<'
    # Files of hikari that hold the user's choices: only copied when missing.
    # hikari-upscale.conf and hikari-language.conf are written by the installer
    # itself (graphics card quality, system language).
    USER_CHOICE_FILES=('hikari-palette.conf' 'hikari-subs.conf' 'hikari-upscale.conf' 'hikari-language.conf' 'hikari-video.conf')
    # script-opts not named hikari-*: removed on uninstall only if hikari put them there.
    SHARED_CONFS=('uosc.conf' 'thumbfast.conf')
    # script-opts of hikari that hold the user's own settings (enabled=no among
    # them): only copied when missing, so an update keeps them (removed on
    # uninstall like the others). All of hikari's; uosc.conf, thumbfast.conf and
    # suji.conf stay hikari's and are replaced.
    KEPT_CONFS=('hikari-resume.conf' 'hikari-title.conf' 'hikari-update.conf' 'hikari-skip.conf' 'hikari-speed.conf'
        'hikari-sublines.conf' 'hikari-subs.conf' 'hikari-upscale.conf' 'hikari-palettes.conf' 'hikari-media-language.conf'
        'hikari-screenshots.conf')
    # Of those, the ones every update replaced until CONFS_KEPT_SINCE (only
    # hikari-resume.conf was kept before; the others are new in it): a copy that
    # such a version wrote is hikari's, never the user's, and is replaced once
    # more on the first update from it (the backup holds it). Kept from then on.
    REPLACED_BEFORE_KEPT=('hikari-title.conf' 'hikari-update.conf' 'hikari-skip.conf')
    CONFS_KEPT_SINCE='0.14.0'
    RECORD_NAME='hikari-installed.txt'
    # What hikari-update.lua saves (last check, latest version, dismissed one):
    # state, not a choice. Kept on update, removed on uninstall like the record.
    UPDATE_STATE='hikari-update.txt'
    # What hikari-skip.lua keeps of its AniSkip lookups: a cache, removed on
    # uninstall like the update state.
    ANISKIP_CACHE='hikari-aniskip.json'
    # The automatic skip picked in hikari-skip.lua's menu: read by that script
    # only (not included from mpv.conf), kept on update, removed on uninstall
    # like the update state.
    SKIP_STATE='hikari-skip.txt'
    # The files left half-watched that hikari-resume.lua remembers (paths and
    # positions): never in a backup, removed on uninstall with the temporary
    # files of its writes (<list>.<pid>-<n>.tmp, RESUME_TMP_RE).
    RESUME_LIST='hikari-resume.json'
    RESUME_TMP_RE='^hikari-resume\.json\.[0-9]+-[0-9]+\.tmp$'
    # The audio and subtitles picked per series that hikari-media-language.lua
    # remembers (series names and languages): like the continue watching list,
    # never in a backup, removed on uninstall with the temporary files of its
    # writes (TRACKS_TMP_RE).
    TRACKS_LIST='hikari-tracks.json'
    TRACKS_TMP_RE='^hikari-tracks\.json\.[0-9]+-[0-9]+\.tmp$'
    DISABLED_DIR='scripts-desactivados'
    ORIGINALS_DIR='hikari-originales'
    # What the backup copies: only what the installer can change (and the files
    # of sosc, which a migration changes).
    BACKUP_ITEMS=(
        'mpv.conf' 'input.conf' 'scripts' 'script-opts' 'script-modules' 'fonts'
        'hikari-palette.conf' 'hikari-subs.conf' 'hikari-upscale.conf' 'hikari-language.conf' 'hikari-video.conf' 'hikari-installed.txt'
        'scripts-desactivados' 'hikari-originales' 'shaders-desactivados'
        'sosc-palette.conf' 'sosc-subs.conf' 'sosc-upscale.conf' 'sosc-installed.txt' 'sosc-originales' 'sosc-update.txt'
    )
    MPV_CONFIG_FILES=('mpv.conf' 'input.conf' 'hikari-installed.txt' 'hikari-palette.conf' 'hikari-subs.conf' 'hikari-upscale.conf' 'hikari-language.conf' 'hikari-video.conf')
    MPV_CONFIG_DIRS=('scripts' 'script-opts')
    # Scripts that replace mpv's on-screen controller and clash with uosc
    # (file names in scripts/, case-insensitive), and the fonts of some of them.
    CONFLICT_PATTERNS=(
        'osc.lua' 'osc_*.lua' 'osc-*.lua' 'oscc.lua' 'oscc_*.lua' 'oscc-*.lua'
        'modernx*.lua' 'modernz*.lua' 'mordenx*.lua' 'mpv-osc-*.lua'
        'mfpbar.lua' 'mpv_thumbnail_script_client_osc*.lua'
    )
    CONFLICT_FONT_PATTERNS=('modernx*' 'modernz*' 'mordenx*')
    UOSC_LEGACY=('uosc.lua' 'uosc_shared')
    # What hikari's uosc and suji are in the folder (one at a time: with both,
    # two rows of controls would be drawn). The other one is set aside.
    UOSC_ITEMS=('scripts/uosc' 'fonts/uosc_icons.otf' 'fonts/uosc_textures.ttf')
    SUJI_ITEMS=('scripts/suji')
    # hikari-upscale.conf as hikari-upscale.lua writes it for "Apagado" and
    # "Automático" (mode, quality, mode, quality).
    UPSCALE_CONF_FORMAT='# Generated by hikari-upscale.lua. Mode: %s, quality: %s\nscript-opts-append=hikari_upscale-mode=%s\nscript-opts-append=hikari_upscale-quality=%s\n'
    RECORD_HEADER='# Written by the hikari installer (install/hikari.sh). Used to update and uninstall; do not edit.'
    # hikari was called sosc until v0.3.0. These names are only used to recognise
    # an installation of sosc and carry it over to hikari (see migrate_sosc).
    SOSC_RECORD='sosc-installed.txt'
    SOSC_BLOCK_BEGIN='# >>> sosc (managed block, do not edit) >>>'
    SOSC_BLOCK_END='# <<< sosc <<<'
    SOSC_COMMENT_PREFIX='# sosc: '
    SOSC_ORIGINALS_DIR='sosc-originales'
    SOSC_UPDATE_STATE='sosc-update.txt'
    # The part after sosc-/sosc_ of its choice files (sosc-<name>.conf).
    SOSC_CHOICES=('palette' 'subs' 'upscale')
    # Names of its scripts (sosc_<name> in input.conf, sosc-<name> in options).
    SOSC_SCRIPTS=('palettes' 'palette' 'skip' 'subs' 'speed' 'upscale' 'update' 'title')
    # What sosc 0.3.0 installed: scripts/sosc-<name>.lua and script-opts/sosc-<name>.conf.
    # Only these are recognised and removed (a sosc-other.lua of someone else stays).
    SOSC_LUA_FILES=('palettes' 'skip' 'speed' 'subs' 'title' 'update' 'upscale')
    SOSC_CONF_FILES=('skip' 'title' 'update')
    GLYPH_POINTER='›'
    GLYPH_ELLIPSIS='…'
}

# ---------------------------------------------------------------------------
# Messages (English and Spanish, the same as install/hikari.ps1). %s is replaced
# by the arguments, in order.
# ---------------------------------------------------------------------------

hikari_text_en() {
    local s=''
    case $1 in
        title) s='hikari installer' ;;
        preview_note) s='Preview build (%s). To go back to the stable version: %s' ;;
        menu) s='1) Install or update\n2) Uninstall\n3) Show installed version\n0) Exit' ;;
        menu_prompt) s='Choose an option' ;;
        invalid) s='Invalid option.' ;;
        detecting) s='Looking for mpv...' ;;
        found_header) s='Config folders found:' ;;
        found_header_uninst) s='Folders with hikari:' ;;
        cand_exe) s='     Player: %s' ;;
        cand_config) s='     Config: %s' ;;
        kind_folder) s='config folder' ;;
        kind_flatpak) s='mpv (Flatpak)' ;;
        kind_snap) s='mpv (Snap)' ;;
        tag_installed) s='[hikari %s installed]' ;;
        tag_manual) s='[hikari files present, no installer record]' ;;
        tag_readonly) s='[no write permission]' ;;
        tag_new) s='[will be created]' ;;
        opt_other) s='O) Other folder' ;;
        opt_quit) s='0) Exit' ;;
        select_prompt) s='Choose one or more, separated by commas (e.g. 1,3)' ;;
        ask_folder) s='Full path of the mpv config folder (where mpv.conf is or should go)' ;;
        folder_missing) s='The folder %s does not exist and neither does its parent.' ;;
        readonly_warn) s='Cannot write to %s.' ;;
        readonly_skip) s='Skipping %s.' ;;
        none_found) s='mpv was not found.' ;;
        brew_offer) s='Install mpv with Homebrew now ("brew install mpv")?' ;;
        brew_failed) s='brew finished with code %s.' ;;
        none_mac_help) s='Install mpv first and run this installer again: with Homebrew (https://brew.sh), "brew install mpv"; or download mpv.app (https://mpv.io/installation/) into Applications.' ;;
        none_linux_help) s='Install mpv with your distribution'"'"'s package manager and run this installer again, for example:\n  Debian, Ubuntu, Mint: sudo apt install mpv\n  Fedora: sudo dnf install mpv\n  Arch, Manjaro: sudo pacman -S mpv\n  openSUSE: sudo zypper install mpv\n  Flatpak: flatpak install flathub io.mpv.Mpv' ;;
        none_link) s='Ways to get mpv: https://mpv.io/installation/' ;;
        iina_note) s='IINA is installed: it has its own settings and is not touched. hikari is for mpv.' ;;
        mpv_found) s='mpv: %s' ;;
        yes_no_default_yes) s=' [Y/n] ' ;;
        yes_no_default_no) s=' [y/N] ' ;;
        backup_done) s='Backup: %s' ;;
        backup_size) s='Backing up the files hikari touches (%s MB)...' ;;
        backup_failed) s='Could not back up %s: %s. Nothing was changed in that folder.' ;;
        conflicts_found) s='These scripts replace the mpv controls and clash with uosc:' ;;
        conflicts_confirm) s='Move them to %s? Nothing is deleted.' ;;
        conflicts_kept) s='Left in place: uosc and that interface will both draw controls.' ;;
        broken_found) s='These files in scripts are not scripts but the error page of a failed download (mpv logs an error for each one):' ;;
        broken_confirm) s='Move them to %s? Nothing is deleted, and they come back when you uninstall.' ;;
        broken_kept) s='Left in place: mpv keeps logging an error for each one at start-up.' ;;
        moved) s='Moved %s -> %s' ;;
        shaders_moved) s='Moved %s Anime4K shaders from shaders to %s.' ;;
        shaders_restored) s='Moved %s Anime4K shaders back from %s to shaders.' ;;
        downloading) s='Downloading %s...' ;;
        download_failed) s='Could not download %s.' ;;
        hash_bad) s='The download of %s does not match its expected SHA256 (expected %s, got %s). Nothing was installed from it.' ;;
        url_bad) s='Refusing to download %s: only HTTPS from GitHub is allowed.' ;;
        release_unpublished) s='hikari has no published release yet, so this installer cannot run on its own. Download the repository and run install/hikari.sh from that copy.' ;;
        source_missing) s='hikari files not found in %s.' ;;
        installing_to) s='Installing hikari into %s' ;;
        uosc_done) s='uosc %s installed.' ;;
        thumbfast_done) s='thumbfast installed.' ;;
        hikari_files_done) s='hikari files copied (%s).' ;;
        kept_user_file) s='%s already exists: kept (it holds your choice).' ;;
        replaced_old_conf) s='%s replaced: hikari %s wrote it and replaced it on every update. From now on it is kept.' ;;
        replaced_old_confs) s='Replaced this once, coming from hikari %s: %s. From now on updates keep them. Your old ones are in %s' ;;
        language_set) s='hikari language in mpv: %s (the system'"'"'s; change it in mpv with Alt+l).' ;;
        video_setting_off) s='%s: turned off %s, as your mpv.conf sets it.' ;;
        video_setting_on) s='%s: turned %s back on, as your mpv.conf no longer sets it.' ;;
        removed_stale) s='Removed old hikari file %s.' ;;
        mpvpath_set) s='thumbfast.conf: mpv_path=%s' ;;
        block_updated) s='%s: hikari block written.' ;;
        default_section) s='%s ends inside a [profile]: the hikari block starts with [default] so its options apply to every file.' ;;
        key_taken) s='%s is already bound in input.conf (%s). hikari leaves it alone; bind another key to "%s" if you want.' ;;
        key_same) s='%s already runs "%s" in your input.conf: left as it is.' ;;
        install_ok) s='hikari installed in %s.' ;;
        target_failed) s='%s: %s' ;;
        restore_hint) s='Your previous config is in %s.' ;;
        restore_how) s='To undo the changes, copy what is in that backup back into %s.' ;;
        summary) s='Done: %s of %s folders.' ;;
        restart) s='Restart the player to see the changes.' ;;
        uninstalling_from) s='Removing hikari from %s' ;;
        ask_remove_uosc) s='Remove uosc too?' ;;
        ask_remove_thumbfast) s='Remove thumbfast too?' ;;
        ask_restore) s='Move back the interfaces hikari set aside (%s)?' ;;
        ask_restore_broken) s='Move back the broken scripts hikari set aside (%s)?' ;;
        ask_delete_choices) s='Delete your saved palette, subtitle, upscaling and language choices and your video settings (hikari-palette.conf, hikari-subs.conf, hikari-upscale.conf, hikari-language.conf, hikari-video.conf)?' ;;
        restore_skipped) s='%s not moved back: %s already exists.' ;;
        conf_restored) s='%s: your version from before hikari was put back.' ;;
        conf_left) s='%s was there before hikari and is left as it is now. Your earlier version is in %s.' ;;
        conf_unknown) s='%s left in place (no installer record says who put it there).' ;;
        includes_outside) s='mpv.conf still includes %s outside the hikari block: remove that line, or mpv will log an error at start-up.' ;;
        uninstall_ok) s='hikari removed from %s.' ;;
        nothing_to_uninstall) s='hikari does not seem to be installed in any detected folder.' ;;
        usage_many) s='Several folders found; without questions, choose with --target:' ;;
        usage_none) s='Nothing to work on.' ;;
        error_generic) s='Error: %s' ;;
        malformed_block) s='%s has an incomplete or repeated hikari block (a start or end marker is missing). Fix it by hand and run the installer again.' ;;
        outside_target) s='Refusing to delete %s: it is outside %s.' ;;
        cancelled) s='Cancelled.' ;;
        link_skipped) s='Not copied to the backup: %s is a symbolic link.' ;;
        read_only) s='%s cannot be written (it is read-only, or a link to a read-only place).' ;;
        path_bad) s='%s is not a valid folder path.' ;;
        target_root) s='Refusing %s: the root folder or your home folder is not an mpv config folder.' ;;
        not_mpv_folder) s='%s does not look like an mpv config folder: no mpv.conf, input.conf, scripts or script-opts in it.' ;;
        not_mpv_confirm) s='Use it anyway?' ;;
        not_mpv_yes) s='Without questions such a folder is refused: run it in a terminal to confirm it.' ;;
        mpv_home_note) s='MPV_HOME is set: mpv reads its config from %s.' ;;
        root_warn) s='The installer is running as root (sudo). It does not need it, and what it creates would belong to root.' ;;
        root_confirm) s='Continue as root?' ;;
        root_refused) s='As root and without questions nothing is done: run it as your own user, without sudo.' ;;
        record_bad) s='Ignored an invalid entry in hikari-installed.txt: %s' ;;
        menu_help) s='↑/↓ to move · Enter to choose · Esc to exit' ;;
        multi_help) s='↑/↓ to move · Space to tick or untick · Esc to exit' ;;
        multi_help2) s='Enter to confirm (with nothing ticked, the highlighted one is chosen)' ;;
        yesno_help) s='←/→ to change · Enter to confirm · Y/N · Esc = No' ;;
        menu_help_short) s='↑/↓ · Enter · Esc' ;;
        multi_help_short) s='↑/↓ · Space · Enter · Esc' ;;
        answer_yes) s='Yes' ;;
        answer_no) s='No' ;;
        anime4k_intro) s='Anime4K sharpens and upscales anime on the graphics card. It starts in Automático mode, which picks a mode from the resolution of each video; change it in the Escalado menu or with Ctrl+1 to Ctrl+7 (Ctrl+0 turns it off).' ;;
        anime4k_confirm) s='Install Anime4K (anime upscaling on the graphics card)?' ;;
        anime4k_done) s='Anime4K %s installed (%s shaders in %s).' ;;
        anime4k_animejanai) s='AnimeJaNai already upscales with AI (Ctrl+1 to Ctrl+9): Anime4K is not installed here.' ;;
        anime4k_declined) s='Anime4K not installed. Run the installer again to install it.' ;;
        anime4k_kept) s='Anime4K left as it is (--anime4k no).' ;;
        anime4k_manual) s='There is already an Anime4K installed by hand in %s (files: %s).' ;;
        anime4k_manage) s='Let hikari take care of it? Your files go to %s (nothing is deleted, they come back on uninstall) and hikari installs its own copy, with the Escalado menu and the Ctrl+0 to Ctrl+7 keys.' ;;
        anime4k_manual_kept) s='Your Anime4K is left as it is, with its own keys. The hikari Escalado menu changes the same shaders and does not know what those keys turned on.' ;;
        anime4k_keys_found) s='input.conf binds these Anime4K keys outside the hikari block:' ;;
        anime4k_comment) s='Turn those lines off by putting "# hikari: " in front of them, so the hikari keys can use them? They are turned back on when you uninstall.' ;;
        anime4k_commented) s='input.conf: lines turned off with "# hikari: ": %s.' ;;
        anime4k_bad_zip) s='The Anime4K download does not have the shaders hikari needs (%s).' ;;
        anime4k_conf_found) s='mpv.conf turns Anime4K on at start-up outside the hikari block:' ;;
        anime4k_conf_comment) s='Turn those lines off by putting "# hikari: " in front of them? Otherwise Anime4K would always be on, even with Apagado. They are turned back on when you uninstall.' ;;
        anime4k_conf_commented) s='mpv.conf: lines turned off with "# hikari: ": %s.' ;;
        anime4k_failed) s='Could not get Anime4K: %s The rest of hikari is installed; run the installer again to install Anime4K.' ;;
        anime4k_uptodate) s='Anime4K %s is already installed, with every shader hikari needs.' ;;
        ask_uncomment_conf) s='Turn your Anime4K lines in mpv.conf back on?' ;;
        uncommented_conf) s='mpv.conf: lines turned back on: %s.' ;;
        backup_original_note) s='This backup holds the mpv configuration from before hikari was first installed here. The hikari installer never deletes it.' ;;
        gpu_line) s='Graphics card: %s → quality %s' ;;
        gpu_unknown) s='unknown' ;;
        quality_hq) s='High' ;;
        quality_fast) s='Fast' ;;
        backup_pruned) s='Old backup deleted: %s' ;;
        backup_prune_failed) s='Could not delete the old backup %s.' ;;
        ask_restore_anime4k) s='Move your earlier Anime4K back from %s?' ;;
        ask_uncomment) s='Turn your Anime4K keys in input.conf back on?' ;;
        uncommented) s='input.conf: lines turned back on: %s.' ;;
        osc_orphan) s='mpv.conf has "%s" outside the hikari block: without uosc the player would have no on-screen controls.' ;;
        ask_restore_osc) s='Move back the interfaces hikari set aside (%s), so there are controls?' ;;
        ask_comment_osc) s='Turn that line off by putting "# hikari: " in front of it, so mpv shows its own controls?' ;;
        osc_commented) s='mpv.conf: "%s" turned off with "# hikari: ".' ;;
        osc_left) s='Left as it is: remove that line or install an on-screen controller to get controls back.' ;;
        unsupported_os) s='This installer is for macOS and Linux (this system is %s). On Windows use hikari.ps1: see the README.' ;;
        missing_tool) s='%s is needed and was not found.' ;;
        package_bad) s='Not a package this installer knows: HIKARI_PACKAGE=%s, HIKARI_PACKAGE_VERSION=%s.' ;;
        bad_option) s='Unknown option: %s (see --help).' ;;
        no_input) s='No terminal to ask on: every question takes its default answer.' ;;
        usage) s='Usage: hikari.sh [--install | --uninstall | --version] [--target <folder>]... [--yes] [--no-menu] [--anime4k yes|no] [--interface uosc|suji] [--verbose]' ;;
        version_installer) s='This installer: hikari %s' ;;
        version_folder) s='%s (%s): %s' ;;
        version_installed) s='hikari %s' ;;
        version_older) s='hikari %s (older than this installer)' ;;
        version_same) s='hikari %s (the same as this installer)' ;;
        version_newer) s='hikari %s (newer than this installer)' ;;
        version_dev_older) s='hikari %s (a test build of %s, older than this installer)' ;;
        version_dev_same) s='hikari %s (a test build of %s, the same version as this installer)' ;;
        version_dev_newer) s='hikari %s (a test build of %s, newer than this installer)' ;;
        version_unknown) s='hikari, unknown version' ;;
        version_manual) s='hikari files without an installer record' ;;
        version_sosc) s='sosc (the name of hikari until v0.3.0)' ;;
        version_none) s='not installed' ;;
        version_nothing) s='No mpv config folder found.' ;;
        tag_sosc) s='[sosc installed: it becomes hikari]' ;;
        sosc_found) s='sosc is installed here (the name of hikari until v0.3.0): it becomes hikari, with your choices.' ;;
        sosc_line_changed) s='%s: line of yours changed from sosc to hikari: %s' ;;
        sosc_choice_moved) s='%s -> %s (your choice is kept).' ;;
        sosc_done) s='sosc removed: hikari takes its place. Uninstalling hikari puts everything back as it was before sosc.' ;;
        sosc_old_backups) s='There are %s old sosc backups (%s-respaldo-sosc-*). They are not deleted: delete them yourself when you no longer need them.' ;;
        sosc_link_left) s='Left as it is: %s is a symbolic link, nothing is written or moved through it.' ;;
        uosc_uptodate) s='uosc %s is already installed, unchanged: not downloaded or copied again.' ;;
        thumbfast_uptodate) s='thumbfast is already installed, unchanged: not downloaded or copied again.' ;;
        ui_uptodate) s='up to date' ;;
        ui_downloaded) s='downloaded' ;;
        ui_backup) s='Backup' ;;
        ui_installing) s='Installing' ;;
        ui_removing) s='Removing' ;;
        ui_installed) s='hikari %s installed in %s' ;;
        ui_removed) s='hikari removed from %s' ;;
        interface_title) s='Interface' ;;
        interface_uosc) s='uosc (recommended)' ;;
        interface_suji) s='suji' ;;
        interface_suji_note) s='hikari'"'"'s own interface' ;;
        interface_prompt) s='Choose an option (Enter: %s)' ;;
        conflicts_found_suji) s='These scripts replace the mpv controls and clash with suji:' ;;
        conflicts_kept_suji) s='Left in place: suji and that interface will both draw controls.' ;;
        suji_done) s='suji %s installed.' ;;
        suji_uptodate) s='suji %s is already installed, unchanged: not downloaded or copied again.' ;;
        ask_remove_suji) s='Remove suji too?' ;;
    esac
    printf '%s' "$s"
}

hikari_text_es() {
    local s=''
    case $1 in
        title) s='Instalador de hikari' ;;
        preview_note) s='Versión de prueba (%s). Para volver a la estable: %s' ;;
        menu) s='1) Instalar o actualizar\n2) Desinstalar\n3) Ver versión instalada\n0) Salir' ;;
        menu_prompt) s='Elige una opción' ;;
        invalid) s='Opción no válida.' ;;
        detecting) s='Buscando mpv...' ;;
        found_header) s='Carpetas de configuración encontradas:' ;;
        found_header_uninst) s='Carpetas con hikari:' ;;
        cand_exe) s='     Reproductor: %s' ;;
        cand_config) s='     Configuración: %s' ;;
        kind_folder) s='carpeta de configuración' ;;
        kind_flatpak) s='mpv (Flatpak)' ;;
        kind_snap) s='mpv (Snap)' ;;
        tag_installed) s='[hikari %s instalado]' ;;
        tag_manual) s='[hay ficheros de hikari, sin registro del instalador]' ;;
        tag_readonly) s='[sin permiso de escritura]' ;;
        tag_new) s='[se creará]' ;;
        opt_other) s='O) Otra carpeta' ;;
        opt_quit) s='0) Salir' ;;
        select_prompt) s='Elige uno o varios separados por comas (p. ej. 1,3)' ;;
        ask_folder) s='Ruta completa de la carpeta de configuración de mpv (donde está o irá mpv.conf)' ;;
        folder_missing) s='No existe la carpeta %s ni la que la contiene.' ;;
        readonly_warn) s='No se puede escribir en %s.' ;;
        readonly_skip) s='Se omite %s.' ;;
        none_found) s='No se ha encontrado mpv.' ;;
        brew_offer) s='¿Instalar ahora mpv con Homebrew ("brew install mpv")?' ;;
        brew_failed) s='brew ha terminado con el código %s.' ;;
        none_mac_help) s='Instala primero mpv y vuelve a ejecutar este instalador: con Homebrew (https://brew.sh), "brew install mpv"; o descarga mpv.app (https://mpv.io/installation/) en Aplicaciones.' ;;
        none_linux_help) s='Instala mpv con el gestor de paquetes de tu distribución y vuelve a ejecutar este instalador, por ejemplo:\n  Debian, Ubuntu, Mint: sudo apt install mpv\n  Fedora: sudo dnf install mpv\n  Arch, Manjaro: sudo pacman -S mpv\n  openSUSE: sudo zypper install mpv\n  Flatpak: flatpak install flathub io.mpv.Mpv' ;;
        none_link) s='Formas de conseguir mpv: https://mpv.io/installation/' ;;
        iina_note) s='IINA está instalado: tiene su propia configuración y no se toca. hikari es para mpv.' ;;
        mpv_found) s='mpv: %s' ;;
        yes_no_default_yes) s=' [S/n] ' ;;
        yes_no_default_no) s=' [s/N] ' ;;
        backup_done) s='Copia de seguridad: %s' ;;
        backup_size) s='Copia de seguridad de los ficheros que toca hikari (%s MB)...' ;;
        backup_failed) s='No se ha podido hacer la copia de seguridad de %s: %s. No se ha cambiado nada en esa carpeta.' ;;
        conflicts_found) s='Estos scripts sustituyen los controles de mpv y chocan con uosc:' ;;
        conflicts_confirm) s='¿Moverlos a %s? No se borra nada.' ;;
        conflicts_kept) s='Se quedan donde están: uosc y esa interfaz dibujarán controles a la vez.' ;;
        broken_found) s='Estos ficheros de scripts no son scripts sino la página de error de una descarga fallida (mpv da un error por cada uno):' ;;
        broken_confirm) s='¿Moverlos a %s? No se borra nada y vuelven a su sitio al desinstalar.' ;;
        broken_kept) s='Se quedan donde están: mpv sigue dando un error por cada uno al arrancar.' ;;
        moved) s='Movido %s -> %s' ;;
        shaders_moved) s='Movidos %s shaders de Anime4K de shaders a %s.' ;;
        shaders_restored) s='Devueltos %s shaders de Anime4K de %s a shaders.' ;;
        downloading) s='Descargando %s...' ;;
        download_failed) s='No se ha podido descargar %s.' ;;
        hash_bad) s='La descarga de %s no coincide con su SHA256 esperado (esperado %s, obtenido %s). No se ha instalado nada de ella.' ;;
        url_bad) s='No se descarga %s: solo se admite HTTPS desde GitHub.' ;;
        release_unpublished) s='hikari aún no tiene ninguna versión publicada, así que este instalador no puede funcionar suelto. Descarga el repositorio y ejecuta install/hikari.sh desde esa copia.' ;;
        source_missing) s='No se encuentran los ficheros de hikari en %s.' ;;
        installing_to) s='Instalando hikari en %s' ;;
        uosc_done) s='uosc %s instalado.' ;;
        thumbfast_done) s='thumbfast instalado.' ;;
        hikari_files_done) s='Ficheros de hikari copiados (%s).' ;;
        kept_user_file) s='%s ya existe: se conserva (guarda tu elección).' ;;
        replaced_old_conf) s='%s sustituido: lo escribió hikari %s, que lo sustituía en cada actualización. A partir de ahora se conserva.' ;;
        replaced_old_confs) s='Sustituidos por esta vez, al venir de hikari %s: %s. A partir de ahora se conservan. Los tuyos de antes están en %s' ;;
        language_set) s='Idioma de hikari en mpv: %s (el del sistema; cámbialo en mpv con Alt+l).' ;;
        video_setting_off) s='%s: se desactiva %s, porque tu mpv.conf ya lo fija.' ;;
        video_setting_on) s='%s: se vuelve a activar %s, porque tu mpv.conf ya no lo fija.' ;;
        removed_stale) s='Borrado el fichero antiguo de hikari %s.' ;;
        mpvpath_set) s='thumbfast.conf: mpv_path=%s' ;;
        block_updated) s='%s: bloque de hikari escrito.' ;;
        default_section) s='%s termina dentro de un [perfil]: el bloque de hikari empieza con [default] para que sus opciones valgan siempre.' ;;
        key_taken) s='%s ya está asignada en input.conf (%s). hikari no la toca; si quieres, asigna otra tecla a "%s".' ;;
        key_same) s='%s ya ejecuta "%s" en tu input.conf: se deja como está.' ;;
        install_ok) s='hikari instalado en %s.' ;;
        target_failed) s='%s: %s' ;;
        restore_hint) s='Tu configuración anterior está en %s.' ;;
        restore_how) s='Para deshacer los cambios, copia lo que hay en esa copia de seguridad de vuelta a %s.' ;;
        summary) s='Hecho: %s de %s carpetas.' ;;
        restart) s='Reinicia el reproductor para ver los cambios.' ;;
        uninstalling_from) s='Quitando hikari de %s' ;;
        ask_remove_uosc) s='¿Quitar también uosc?' ;;
        ask_remove_thumbfast) s='¿Quitar también thumbfast?' ;;
        ask_restore) s='¿Devolver a su sitio las interfaces que hikari apartó (%s)?' ;;
        ask_restore_broken) s='¿Devolver a su sitio los scripts rotos que hikari apartó (%s)?' ;;
        ask_delete_choices) s='¿Borrar tus elecciones guardadas de paleta, subtítulos, escalado e idioma y tus ajustes de vídeo (hikari-palette.conf, hikari-subs.conf, hikari-upscale.conf, hikari-language.conf, hikari-video.conf)?' ;;
        restore_skipped) s='%s no se devuelve: ya existe %s.' ;;
        conf_restored) s='%s: se ha devuelto tu versión de antes de hikari.' ;;
        conf_left) s='%s ya existía antes de hikari y se deja como está ahora. Tu versión anterior está en %s.' ;;
        conf_unknown) s='%s se deja en su sitio (no hay registro del instalador que diga quién lo puso).' ;;
        includes_outside) s='mpv.conf sigue incluyendo %s fuera del bloque de hikari: quita esa línea o mpv dará un error al arrancar.' ;;
        uninstall_ok) s='hikari quitado de %s.' ;;
        nothing_to_uninstall) s='No parece que hikari esté instalado en ninguna de las carpetas encontradas.' ;;
        usage_many) s='Hay varias carpetas; sin preguntas, elige con --target:' ;;
        usage_none) s='No hay nada sobre lo que trabajar.' ;;
        error_generic) s='Error: %s' ;;
        malformed_block) s='%s tiene un bloque de hikari incompleto o repetido (falta una marca de inicio o de fin). Arréglalo a mano y vuelve a ejecutar el instalador.' ;;
        outside_target) s='No se borra %s: está fuera de %s.' ;;
        cancelled) s='Cancelado.' ;;
        link_skipped) s='No se copia a la copia de seguridad: %s es un enlace simbólico.' ;;
        read_only) s='No se puede escribir %s (es de solo lectura, o un enlace a un sitio de solo lectura).' ;;
        path_bad) s='%s no es una ruta de carpeta válida.' ;;
        target_root) s='No se usa %s: la carpeta raíz o tu carpeta personal no son una carpeta de configuración de mpv.' ;;
        not_mpv_folder) s='%s no parece una carpeta de configuración de mpv: no tiene mpv.conf, input.conf, scripts ni script-opts.' ;;
        not_mpv_confirm) s='¿Usarla de todos modos?' ;;
        not_mpv_yes) s='Sin preguntas se rechaza una carpeta así: ejecútalo en un terminal para confirmarla.' ;;
        mpv_home_note) s='MPV_HOME está definida: mpv lee su configuración de %s.' ;;
        root_warn) s='El instalador se está ejecutando como root (sudo). No le hace falta, y lo que cree pertenecería a root.' ;;
        root_confirm) s='¿Seguir como root?' ;;
        root_refused) s='Como root y sin preguntas no se hace nada: ejecútalo con tu usuario, sin sudo.' ;;
        record_bad) s='Se ignora una entrada no válida de hikari-installed.txt: %s' ;;
        menu_help) s='↑/↓ para moverte · Intro para elegir · Esc para salir' ;;
        multi_help) s='↑/↓ para moverte · Espacio para marcar o desmarcar · Esc para salir' ;;
        multi_help2) s='Intro para confirmar (si no marcas ninguna, se elige la resaltada)' ;;
        yesno_help) s='←/→ para cambiar · Intro para confirmar · S/N · Esc = No' ;;
        menu_help_short) s='↑/↓ · Intro · Esc' ;;
        multi_help_short) s='↑/↓ · Espacio · Intro · Esc' ;;
        answer_yes) s='Sí' ;;
        answer_no) s='No' ;;
        anime4k_intro) s='Anime4K mejora y reescala el anime en la tarjeta gráfica. Empieza en modo Automático, que elige el modo según la resolución de cada vídeo; cámbialo en el menú Escalado o con Ctrl+1 a Ctrl+7 (Ctrl+0 lo apaga).' ;;
        anime4k_confirm) s='¿Instalar Anime4K (reescalado de anime en la gráfica)?' ;;
        anime4k_done) s='Anime4K %s instalado (%s shaders en %s).' ;;
        anime4k_animejanai) s='AnimeJaNai ya reescala con IA (Ctrl+1 a Ctrl+9): aquí no se instala Anime4K.' ;;
        anime4k_declined) s='Anime4K no se instala. Vuelve a ejecutar el instalador para instalarlo.' ;;
        anime4k_kept) s='Anime4K se deja como está (--anime4k no).' ;;
        anime4k_manual) s='Ya hay un Anime4K instalado a mano en %s (ficheros: %s).' ;;
        anime4k_manage) s='¿Quieres que lo gestione hikari? Tus ficheros van a %s (no se borra nada y vuelven al desinstalar) y hikari instala su propia copia, con el menú Escalado y los atajos Ctrl+0 a Ctrl+7.' ;;
        anime4k_manual_kept) s='Tu Anime4K se queda como está, con sus atajos. El menú Escalado de hikari cambia los mismos shaders y no sabe lo que hayan activado esos atajos.' ;;
        anime4k_keys_found) s='input.conf tiene estos atajos de Anime4K fuera del bloque de hikari:' ;;
        anime4k_comment) s='¿Desactivar esas líneas poniéndoles delante "# hikari: ", para que los atajos de hikari puedan usar esas teclas? Se vuelven a activar al desinstalar.' ;;
        anime4k_commented) s='input.conf: líneas desactivadas con "# hikari: ": %s.' ;;
        anime4k_bad_zip) s='La descarga de Anime4K no tiene los shaders que necesita hikari (%s).' ;;
        anime4k_conf_found) s='mpv.conf enciende Anime4K al arrancar fuera del bloque de hikari:' ;;
        anime4k_conf_comment) s='¿Desactivar esas líneas poniéndoles delante "# hikari: "? Si no, Anime4K estaría siempre encendido, incluso con Apagado. Se vuelven a activar al desinstalar.' ;;
        anime4k_conf_commented) s='mpv.conf: líneas desactivadas con "# hikari: ": %s.' ;;
        anime4k_failed) s='No se ha podido obtener Anime4K: %s El resto de hikari se instala; vuelve a ejecutar el instalador para instalar Anime4K.' ;;
        anime4k_uptodate) s='Anime4K %s ya está instalado, con todos los shaders que necesita hikari.' ;;
        ask_uncomment_conf) s='¿Volver a activar tus líneas de Anime4K de mpv.conf?' ;;
        uncommented_conf) s='mpv.conf: líneas activadas de nuevo: %s.' ;;
        backup_original_note) s='Esta copia guarda la configuración de mpv de antes de la primera instalación de hikari en esta carpeta. El instalador de hikari nunca la borra.' ;;
        gpu_line) s='Gráfica: %s → calidad %s' ;;
        gpu_unknown) s='desconocida' ;;
        quality_hq) s='Alta' ;;
        quality_fast) s='Rápida' ;;
        backup_pruned) s='Borrada la copia de seguridad antigua %s' ;;
        backup_prune_failed) s='No se ha podido borrar la copia de seguridad antigua %s.' ;;
        ask_restore_anime4k) s='¿Devolver a su sitio tu Anime4K anterior, que está en %s?' ;;
        ask_uncomment) s='¿Volver a activar tus atajos de Anime4K de input.conf?' ;;
        uncommented) s='input.conf: líneas activadas de nuevo: %s.' ;;
        osc_orphan) s='mpv.conf tiene "%s" fuera del bloque de hikari: sin uosc, el reproductor se quedaría sin controles en pantalla.' ;;
        ask_restore_osc) s='¿Devolver a su sitio las interfaces que hikari apartó (%s), para tener controles?' ;;
        ask_comment_osc) s='¿Desactivar esa línea poniéndole delante "# hikari: ", para que mpv muestre sus propios controles?' ;;
        osc_commented) s='mpv.conf: "%s" desactivada con "# hikari: ".' ;;
        osc_left) s='Se deja como está: quita esa línea o instala otra interfaz para recuperar los controles.' ;;
        unsupported_os) s='Este instalador es para macOS y Linux (este sistema es %s). En Windows usa hikari.ps1: mira el README.' ;;
        missing_tool) s='Hace falta %s y no se encuentra.' ;;
        package_bad) s='No es un paquete que este instalador conozca: HIKARI_PACKAGE=%s, HIKARI_PACKAGE_VERSION=%s.' ;;
        bad_option) s='Opción desconocida: %s (mira --help).' ;;
        no_input) s='No hay terminal en el que preguntar: cada pregunta toma su respuesta por defecto.' ;;
        usage) s='Uso: hikari.sh [--install | --uninstall | --version] [--target <carpeta>]... [--yes] [--no-menu] [--anime4k yes|no] [--interface uosc|suji] [--verbose]' ;;
        version_installer) s='Este instalador: hikari %s' ;;
        version_folder) s='%s (%s): %s' ;;
        version_installed) s='hikari %s' ;;
        version_older) s='hikari %s (más antigua que este instalador)' ;;
        version_same) s='hikari %s (la misma que este instalador)' ;;
        version_newer) s='hikari %s (más nueva que este instalador)' ;;
        version_dev_older) s='hikari %s (versión de prueba de la %s, más antigua que este instalador)' ;;
        version_dev_same) s='hikari %s (versión de prueba de la %s, la misma versión que este instalador)' ;;
        version_dev_newer) s='hikari %s (versión de prueba de la %s, más nueva que este instalador)' ;;
        version_unknown) s='hikari, versión desconocida' ;;
        version_manual) s='ficheros de hikari sin registro del instalador' ;;
        version_sosc) s='sosc (el nombre de hikari hasta la v0.3.0)' ;;
        version_none) s='no instalado' ;;
        version_nothing) s='No se ha encontrado ninguna carpeta de configuración de mpv.' ;;
        tag_sosc) s='[sosc instalado: pasa a ser hikari]' ;;
        sosc_found) s='Aquí está instalado sosc (el nombre de hikari hasta la v0.3.0): pasa a ser hikari, con tus elecciones.' ;;
        sosc_line_changed) s='%s: línea tuya cambiada de sosc a hikari: %s' ;;
        sosc_choice_moved) s='%s -> %s (se conserva tu elección).' ;;
        sosc_done) s='sosc quitado: hikari ocupa su lugar. Al desinstalar hikari todo vuelve a como estaba antes de sosc.' ;;
        sosc_old_backups) s='Hay %s copias de seguridad antiguas de sosc (%s-respaldo-sosc-*). No se borran: bórralas tú cuando ya no te hagan falta.' ;;
        sosc_link_left) s='Se deja como está: %s es un enlace simbólico, no se escribe ni se mueve nada a través de él.' ;;
        uosc_uptodate) s='uosc %s ya está instalado y sin cambios: no se vuelve a descargar ni a copiar.' ;;
        thumbfast_uptodate) s='thumbfast ya está instalado y sin cambios: no se vuelve a descargar ni a copiar.' ;;
        ui_uptodate) s='ya está al día' ;;
        ui_downloaded) s='descargado' ;;
        ui_backup) s='Copia de seguridad' ;;
        ui_installing) s='Instalando' ;;
        ui_removing) s='Quitando' ;;
        ui_installed) s='hikari %s instalado en %s' ;;
        ui_removed) s='hikari quitado de %s' ;;
        interface_title) s='Interfaz' ;;
        interface_uosc) s='uosc (recomendada)' ;;
        interface_suji) s='suji' ;;
        interface_suji_note) s='la interfaz propia de hikari' ;;
        interface_prompt) s='Elige una opción (Intro: %s)' ;;
        conflicts_found_suji) s='Estos scripts sustituyen los controles de mpv y chocan con suji:' ;;
        conflicts_kept_suji) s='Se quedan donde están: suji y esa interfaz dibujarán controles a la vez.' ;;
        suji_done) s='suji %s instalado.' ;;
        suji_uptodate) s='suji %s ya está instalado y sin cambios: no se vuelve a descargar ni a copiar.' ;;
        ask_remove_suji) s='¿Quitar también suji?' ;;
    esac
    printf '%s' "$s"
}

# T <key> [args...]: the message in the current language, with %s replaced.
T() {
    local key=$1 fmt
    shift
    if [ "$HIKARI_LANG_CODE" = es ]; then fmt=$(hikari_text_es "$key"); else fmt=$(hikari_text_en "$key"); fi
    [ -n "$fmt" ] || fmt=$key
    # shellcheck disable=SC2059 # the messages above are the format strings.
    printf -- "$fmt" "$@"
}

# The system's preferred languages on macOS ("es-ES", ...), one per line.
hikari_apple_languages() { defaults read -g AppleLanguages 2>/dev/null; }

# es when LC_ALL, LC_MESSAGES or LANG (the first one set, as the C library
# does) starts with "es"; en otherwise. On macOS the system language comes
# before LANG: terminals often set LANG=en_US.UTF-8 on a Mac set to Spanish.
# HIKARI_LANG=es|en wins (tests).
hikari_language() {
    case ${HIKARI_LANG:-} in es | en) printf '%s' "$HIKARI_LANG"; return 0 ;; esac
    local v=${LC_ALL:-} first
    [ -n "$v" ] || v=${LC_MESSAGES:-}
    if [ -z "$v" ] && [ "$(hikari_uname)" = Darwin ]; then
        # First entry of the list: the line after "(", without blanks or quotes.
        first=$(hikari_apple_languages | tr -d ' \t"' | grep -v '^($' | head -n 1)
        case $first in es*) printf es; return 0 ;; ?*) printf en; return 0 ;; esac
    fi
    [ -n "$v" ] || v=${LANG:-}
    case $v in es*) printf es ;; *) printf en ;; esac
}

# The region subtag of a lower-cased language tag (es-mx -> mx, es-419 -> 419,
# es-latn-co -> co), as region_of() in script-modules/hikari-i18n.lua: script
# subtags (4 letters) are skipped. Prints nothing when it has none.
tag_region() {
    local rest=$1 sub
    while [ "${rest#*-}" != "$rest" ]; do
        rest=${rest#*-}
        sub=${rest%%-*}
        case $sub in
            [a-z][a-z] | [0-9][0-9][0-9]) printf '%s' "$sub"; return 0 ;;
            [a-z][a-z][a-z][a-z]) ;;
            *) return 0 ;;
        esac
    done
}

# The hikari language for mpv (one of MPV_LANGUAGES) of a locale name or a
# language tag, the same rules as variant_of() in script-modules/hikari-i18n.lua:
# es_ES.UTF-8 / es -> es-ES, es_MX / es-419 / any other region -> es-419,
# pt_BR / pt -> pt-BR, pt_PT / any other region -> pt-PT, de_DE@euro -> de,
# zh_CN / zh_SG / zh-Hans -> zh-hans, zh_TW / zh_HK / zh-Hant -> zh-HK. Fails
# (prints nothing) for C, POSIX and any other language.
mpv_language_code() {
    local tag lang
    tag=$(lower "$1" | tr '_' '-')
    tag=${tag#"${tag%%[![:space:]]*}"}
    tag=${tag%%[!a-z0-9-]*}
    case $tag in '' | c | posix) return 1 ;; esac
    lang=${tag%%[!a-z]*}
    if [ "$lang" = zh ]; then
        case "-$tag-" in
            *-hans-*) printf zh-hans ;;
            *-hant-* | *-tw-* | *-hk-* | *-mo-*) printf zh-HK ;;
            *) printf zh-hans ;;
        esac
        return 0
    fi
    case $lang in
        es) case $(tag_region "$tag") in '' | es) printf es-ES ;; *) printf es-419 ;; esac ;;
        pt) case $(tag_region "$tag") in '' | br) printf pt-BR ;; *) printf pt-PT ;; esac ;;
        en | de | fr | it | pl | ro | ru | tr | uk) printf '%s' "$lang" ;;
        *) return 1 ;;
    esac
}

# The language hikari speaks in mpv after a first install: HIKARI_MPV_LANG when
# set (tests, or whoever wants another one), else the system's. On macOS that
# is the first preferred language of the system (mpv started from the Finder
# never sees the terminal's LANG); elsewhere LC_ALL, LC_MESSAGES or LANG, the
# first one set. English when it is none of MPV_LANGUAGES.
hikari_mpv_language() {
    local v first
    if [ -n "${HIKARI_MPV_LANG:-}" ]; then
        mpv_language_code "$HIKARI_MPV_LANG" || printf en
        return 0
    fi
    if [ "$(hikari_uname)" = Darwin ]; then
        # First entry of the list: the line after "(", without blanks, quotes or commas.
        first=$(hikari_apple_languages | tr -d ' \t",' | grep -v '^($' | head -n 1)
        if [ -n "$first" ] && [ "$first" != ')' ]; then
            mpv_language_code "$first" || printf en
            return 0
        fi
    fi
    v=${LC_ALL:-}
    [ -n "$v" ] || v=${LC_MESSAGES:-}
    [ -n "$v" ] || v=${LANG:-}
    mpv_language_code "$v" || printf en
}

# ---------------------------------------------------------------------------
# Output and input
# ---------------------------------------------------------------------------

# Three ways to show what happens:
# - verbose (--verbose): every step on a line of its own, as the installer has
#   always done, without animations: what to paste in a bug report;
# - fancy (FANCY=1): on a real terminal, a short summary, with a progress bar
#   for each download and a spinner for each long step that ends in a tick;
# - plain: the same short summary as plain lines, one per step, with no
#   animation and no escape sequence (output to a file or a pipe, TERM=dumb,
#   NO_COLOR, CI).
# Errors, warnings, questions and menus show in all three. Escape sequences
# (colours, the spinner) only go to a terminal (COLOR=1).

# Sets COLOR, FANCY, UNICODE and the glyphs. Run before anything is shown and
# again once the terminal is known (io_setup).
ui_setup() {
    local loc=${LC_ALL:-${LC_CTYPE:-${LANG:-}}}
    COLOR=0
    FANCY=0
    UNICODE=0
    if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ] && [ -z "${NO_COLOR:-}" ] && [ -z "${CI:-}" ]; then COLOR=1; fi
    if [ "$COLOR" = 1 ] && [ "$VERBOSE" != 1 ] && [ "$(term_cols)" -ge 50 ]; then FANCY=1; fi
    case $loc in
        *[Uu][Tt][Ff]-8* | *[Uu][Tt][Ff]8*) UNICODE=1 ;;
        '') [ "$(hikari_uname)" = Darwin ] && UNICODE=1 ;;
    esac
    if [ "$UNICODE" = 1 ]; then
        G_OK='✓'; G_FAIL='✗'; G_BAR='━'; G_BAR_EMPTY='━'; G_ARROW='›'; G_DOTS='…'
        SPIN_FRAMES=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
    else
        G_OK='+'; G_FAIL='x'; G_BAR='#'; G_BAR_EMPTY='-'; G_ARROW='>'; G_DOTS='...'
        SPIN_FRAMES=('|' '/' '-' "\\")
    fi
}

# paint <code> <text>: the text in colour when escape sequences are allowed.
paint() {
    if [ "$COLOR" = 1 ]; then printf '\033[%sm%s\033[0m' "$1" "$2"; else printf '%s' "$2"; fi
}

# The spinner of the step in progress (STEP_LABEL) runs in the background and
# only on a terminal. Anything else written while it runs (a warning, a
# question, a menu) first takes it off the screen (spin_hold) and puts it back
# after (spin_release). Only the main shell drives it: never a $( ) or a pipe.
spin_start() {
    [ "$BASH_SUBSHELL" = 0 ] && [ "$FANCY" = 1 ] && [ -n "$STEP_LABEL" ] && [ -z "$SPIN_PID" ] && [ "$SPIN_HOLD" = 0 ] || return 0
    spin_loop &
    SPIN_PID=$!
}
# Ends with the installer ($$ is its process, also in here): a spinner is never
# left drawing after it, even when it is killed.
spin_loop() {
    trap 'exit 0' TERM
    local i=0 n=${#SPIN_FRAMES[@]}
    while kill -0 "$$" 2>/dev/null; do
        printf '\r  \033[36m%s\033[0m %s' "${SPIN_FRAMES[i]}" "$STEP_LABEL$G_DOTS"
        i=$(((i + 1) % n))
        # A sleep without fractions of a second waits a whole one instead.
        sleep 0.08 2>/dev/null || sleep 1
    done
}
spin_stop() {
    [ "$BASH_SUBSHELL" = 0 ] && [ -n "$SPIN_PID" ] || return 0
    kill "$SPIN_PID" 2>/dev/null
    wait "$SPIN_PID" 2>/dev/null
    SPIN_PID=''
    printf '\r\033[K'
}
spin_hold() {
    [ "$BASH_SUBSHELL" = 0 ] || return 0
    SPIN_HOLD=$((SPIN_HOLD + 1))
    spin_stop
}
spin_release() {
    [ "$BASH_SUBSHELL" = 0 ] || return 0
    [ "$SPIN_HOLD" -le 0 ] || SPIN_HOLD=$((SPIN_HOLD - 1))
    spin_start
}

# A step of the summary: a spinner while it runs (on a terminal), then
# "✓ label" or "✗ label". Nothing in verbose mode, which says it all already.
step_begin() {
    STEP_LABEL=$1
    spin_start
}
step_end() { # step_end ok|fail|quiet
    local label=$STEP_LABEL mark
    STEP_LABEL=''
    spin_stop
    [ "$VERBOSE" != 1 ] && [ "$1" != quiet ] || return 0
    if [ "$1" = ok ]; then mark=$(paint 32 "$G_OK"); else mark=$(paint 31 "$G_FAIL"); fi
    printf '  %s %s\n' "$mark" "$label"
    UI_BLANK=0
}

# A line of the summary, as it is (not in verbose mode).
ui_line() {
    [ "$VERBOSE" != 1 ] || return 0
    spin_hold
    printf '%s\n' "$1"
    if [ -n "$1" ]; then UI_BLANK=0; else UI_BLANK=1; fi
    spin_release
}

# A download row of the summary: "  uosc        ✓ up to date".
row_done() { # row_done <label> <ok|fail> [text]
    [ "$VERBOSE" != 1 ] || return 0
    local mark
    if [ "$2" = ok ]; then mark=$(paint 32 "$G_OK"); else mark=$(paint 31 "$G_FAIL"); fi
    [ "$FANCY" != 1 ] || printf '\r\033[K'
    BAR_ACTIVE=0
    printf '  %-12s%s%s\n' "$1" "$mark" "${3:+ $3}"
    UI_BLANK=0
}

# repeat <n> <text>
repeat() {
    local i=0 out=''
    while [ "$i" -lt "$1" ]; do out=$out$2; i=$((i + 1)); done
    printf '%s' "$out"
}

# The progress bar of a download (terminal only): draw_bar <label> <percent>, or
# draw_bar <label> '' <step> when the size is not known (a block going back and
# forth).
draw_bar() {
    local label=$1 pct=$2 width=20 fill rest bar suffix at
    if [ -n "$pct" ]; then
        fill=$((pct * width / 100))
        rest=$((width - fill))
        bar="\033[36m$(repeat "$fill" "$G_BAR")\033[90m$(repeat "$rest" "$G_BAR_EMPTY")\033[0m"
        suffix=$(printf '%3d %%' "$pct")
    else
        at=$(($3 % (2 * (width - 4))))
        [ "$at" -lt $((width - 4)) ] || at=$((2 * (width - 4) - at))
        bar="\033[90m$(repeat "$at" "$G_BAR_EMPTY")\033[36m$(repeat 4 "$G_BAR")\033[90m$(repeat $((width - 4 - at)) "$G_BAR_EMPTY")\033[0m"
        suffix='    '
    fi
    # shellcheck disable=SC2059 # the bar is built above, with its colours.
    printf "\r  %-12s$bar  %s" "$label" "$suffix"
}

# Reads curl's --progress-bar (lines ended by \r) on stdin and draws the bar
# of $1. Anything else curl says (an error) goes to the file $2.
progress_reader() {
    local label=$1 err=$2 chunk line pct step=0 re='([0123456789]{1,3})(\.[0123456789])?%' bars='^[-#=O[:space:]]+$'
    draw_bar "$label" 0
    while IFS= read -r -d $'\r' chunk || [ -n "$chunk" ]; do
        while [ -n "$chunk" ]; do
            case $chunk in
                *$'\n'*) line=${chunk%%$'\n'*}; chunk=${chunk#*$'\n'} ;;
                *) line=$chunk; chunk='' ;;
            esac
            # curl's own message may follow the bar on the same line.
            case $line in
                *'curl: '*)
                    printf 'curl: %s\n' "${line#*curl: }" >>"$err"
                    line=${line%%curl: *}
                    ;;
            esac
            if [[ $line =~ $re ]]; then
                pct=$((10#${BASH_REMATCH[1]}))
                [ "$pct" -le 100 ] || pct=100
                draw_bar "$label" "$pct"
            elif [[ $line =~ $bars ]]; then
                step=$((step + 1))
                draw_bar "$label" '' "$step"
            elif [ -n "$line" ]; then
                printf '%s\n' "$line" >>"$err"
            fi
        done
    done
}

# UI_BLANK: the last line written is blank (on the summary, a blank line goes
# before the first folder only when something came after the title's).
info() {
    spin_hold
    printf '%s\n' "$1"
    if [ -n "$1" ]; then UI_BLANK=0; else UI_BLANK=1; fi
    spin_release
}
# A line the user should read in the summary, indented as the summary is; as
# it is in verbose mode and without a terminal.
say() { if [ "$FANCY" = 1 ]; then info "  $1"; else info "$1"; fi; }
# Details: only in verbose mode.
detail() { [ "$VERBOSE" != 1 ] || info "$1"; }
detail_ok() { [ "$VERBOSE" != 1 ] || ok "$1"; }
# Something the user should know, shown in every mode (indented in the summary).
notice() { if [ "$VERBOSE" = 1 ]; then info "$1"; else ui_line "  $1"; fi; }
ok() {
    spin_hold
    printf '%s\n' "$(paint 32 "$1")"
    UI_BLANK=0
    spin_release
}
warn() {
    spin_hold
    if [ "$VERBOSE" = 1 ]; then printf '%s\n' "$(paint 33 "$1")"; else printf '  %s\n' "$(paint 33 "$1")"; fi
    UI_BLANK=0
    spin_release
}
error() {
    local pre=''
    spin_hold
    [ "$VERBOSE" = 1 ] || pre='  '
    if [ "$COLOR" = 1 ] && [ -t 2 ]; then printf '%s\033[31m%s\033[0m\n' "$pre" "$1" >&2; else printf '%s%s\n' "$pre" "$1" >&2; fi
    UI_BLANK=0
    spin_release
}

# The home folder as ~ (paths in the summary).
# Only to be shown: without control characters (see clean_text), as the folder
# can come from $MPV_HOME, $XDG_CONFIG_HOME or be typed.
short_path() {
    # shellcheck disable=SC2088 # a ~ to read, not to expand.
    case $1 in "$HOME"/*) clean_text "~/${1#"$HOME"/}" ;; *) clean_text "$1" ;; esac
}
# The name of a candidate in the summary: its player, or its folder.
folder_label() {
    if [ "${C_KIND[$1]}" = folder ]; then short_path "${C_DIR[$1]}"; else kind_label "${C_KIND[$1]}"; fi
}
# "  › mpv  ~/.config/mpv", above the steps of a folder.
ui_folder() {
    local i=$1 path
    path=$(short_path "${C_DIR[i]}")
    if [ "${C_KIND[i]}" = folder ]; then
        ui_line "  $(paint 36 "$G_ARROW") $path"
    else
        ui_line "  $(paint 36 "$G_ARROW") $(kind_label "${C_KIND[i]}")  $(paint 90 "$path")"
    fi
}

# Replaceable in tests: the terminal questions are read from.
hikari_tty_path() { printf '%s' /dev/tty; }

# Where answers come from: stdin when it is a terminal, otherwise the terminal
# itself (curl ... | bash: stdin is the script), opened as fd 3. Without one,
# every question takes its default answer.
io_setup() {
    HAVE_INPUT=0
    MENU=0
    if [ -t 0 ]; then
        exec 3<&0
        HAVE_INPUT=1
    else
        local tty
        tty=$(hikari_tty_path)
        if [ -n "$tty" ] && (: <"$tty") 2>/dev/null; then
            if { exec 3<"$tty"; } 2>/dev/null; then HAVE_INPUT=1; fi
        fi
    fi
    if [ "$HAVE_INPUT" = 1 ] && [ -t 3 ] && [ -t 1 ] && [ "$OPT_NO_MENU" != 1 ] && [ "$OPT_YES" != 1 ] &&
        [ "${TERM:-dumb}" != dumb ] && [ "$(term_cols)" -ge 20 ]; then
        MENU=1
    fi
}

# Keys pressed before a question was asked (during a download, say) never
# answer it: what is waiting on the terminal is thrown away, a bounded amount
# (a key held down keeps it coming), and its settings are left as they were.
# Not when the answers come from a pipe or a file: those are the answers.
# Outside a menu the settings are kept in STTY_SAVED while it lasts, so that
# Ctrl+C in the middle (hikari_cleanup) puts them back too.
drop_pending_keys() {
    [ -t 3 ] || return 0
    local saved own=0
    saved=$(stty -g <&3 2>/dev/null) || return 0
    [ -n "$saved" ] || return 0
    if [ -z "${STTY_SAVED:-}" ]; then STTY_SAVED=$saved; own=1; fi
    if stty -icanon min 0 time 0 <&3 2>/dev/null; then
        dd bs=256 count=8 <&3 >/dev/null 2>&1
    fi
    stty "$saved" <&3 2>/dev/null
    [ "$own" = 0 ] || STTY_SAVED=''
}

# Reads a line into REPLY_LINE (fails at the end of the input).
read_line() {
    REPLY_LINE=''
    UI_BLANK=0
    if [ "$HAVE_INPUT" = 1 ]; then drop_pending_keys; fi
    # In the summary the question is indented as the rest of it.
    if [ "$FANCY" = 1 ]; then printf '  %s: ' "$1"; else printf '%s: ' "$1"; fi
    if [ "$HAVE_INPUT" != 1 ]; then printf '\n'; return 1; fi
    if IFS= read -r REPLY_LINE <&3; then
        [ -t 3 ] || printf '%s\n' "$REPLY_LINE"
        return 0
    fi
    printf '\n'
    [ -n "$REPLY_LINE" ]
}

# ASCII only, byte by byte: with LC_ALL=C, BSD tr does not complain ("Illegal
# byte sequence") about bytes that are not UTF-8 (a broken script, a key name).
lower() { printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]'; }

# Sets TRIMMED to $1 without leading and trailing blanks.
trim() {
    local s=$1
    s=${s#"${s%%[![:space:]]*}"}
    s=${s%"${s##*[![:space:]]}"}
    TRIMMED=$s
}

# confirm <question> <default yes|no>: 0 for yes, 1 for no. Without questions
# (--yes or no terminal) the default answer. The spinner of the step in
# progress stays off the screen while it asks.
confirm() {
    local r
    if [ "$NONINTERACTIVE" = 1 ]; then [ "$2" = yes ]; return; fi
    spin_hold
    confirm_ask "$@"
    r=$?
    spin_release
    return "$r"
}
confirm_ask() {
    local question=$1 default=$2 answer
    if [ "$NONINTERACTIVE" = 1 ]; then [ "$default" = yes ]; return; fi
    if [ "$MENU" = 1 ]; then
        yesno_menu "$question" "$default"
        case $? in 0) return 0 ;; 1) return 1 ;; esac
        MENU=0
    fi
    local suffix
    if [ "$default" = yes ]; then suffix=$(T yes_no_default_yes); else suffix=$(T yes_no_default_no); fi
    local pre=''
    [ "$FANCY" != 1 ] || pre='  '
    while :; do
        drop_pending_keys
        printf '%s%s' "$pre" "$question$suffix"
        REPLY_LINE=''
        if ! IFS= read -r REPLY_LINE <&3 && [ -z "$REPLY_LINE" ]; then
            printf '\n'
            [ "$default" = yes ]
            return
        fi
        [ -t 3 ] || printf '%s\n' "$REPLY_LINE"
        trim "$REPLY_LINE"
        answer=$(lower "$TRIMMED")
        case $answer in
            '') [ "$default" = yes ]; return ;;
            s | si | sí | y | yes) return 0 ;;
            n | no) return 1 ;;
        esac
        warn "$(T invalid)"
    done
}

# ---------------------------------------------------------------------------
# Keyboard menus (arrows, Space, Enter, Esc), drawn with ANSI codes. Used only
# on a real terminal; otherwise, or when a menu does not fit, questions are
# asked with numbers and typed answers.
# ---------------------------------------------------------------------------

term_size() {
    local size=''
    if [ "$HAVE_INPUT" = 1 ]; then size=$(stty size <&3 2>/dev/null); fi
    case $size in *[0-9]' '[0-9]*) printf '%s' "$size" ;; *) printf '24 80' ;; esac
}
term_cols() { local s; s=$(term_size); printf '%s' "${s#* }"; }
term_rows() { local s; s=$(term_size); printf '%s' "${s%% *}"; }

menu_enter() {
    STTY_SAVED=$(stty -g <&3 2>/dev/null)
    stty -icanon -echo -isig min 1 time 0 <&3 2>/dev/null
    printf '\033[?25l'
    drop_pending_keys
}
menu_exit() {
    if [ -n "$STTY_SAVED" ]; then stty "$STTY_SAVED" <&3 2>/dev/null; fi
    STTY_SAVED=''
    printf '\033[?25h'
}

# One key into KEY: up, down, left, right, home, end, enter, space, tab, esc,
# cancel (Ctrl+C) or the character itself. dd, not read: bash's read -n would
# change the terminal settings the Esc timeout relies on.
read_key() {
    local c rest
    c=$(dd bs=1 count=1 <&3 2>/dev/null; printf x)
    c=${c%x}
    case $c in
        $'\033')
            stty min 0 time 1 <&3 2>/dev/null
            rest=$(dd bs=1 count=4 <&3 2>/dev/null)
            stty min 1 time 0 <&3 2>/dev/null
            case $rest in
                '[A' | 'OA') KEY=up ;;
                '[B' | 'OB') KEY=down ;;
                '[C' | 'OC') KEY=right ;;
                '[D' | 'OD') KEY=left ;;
                '[H' | 'OH' | '[1~' | '[7~') KEY=home ;;
                '[F' | 'OF' | '[4~' | '[8~') KEY=end ;;
                '') KEY=esc ;;
                *) KEY=other ;;
            esac
            ;;
        $'\n' | $'\r') KEY=enter ;;
        ' ') KEY=space ;;
        $'\t') KEY=tab ;;
        $'\003' | '') KEY=cancel ;;
        *) KEY=$c ;;
    esac
}

# Text cut to $2 characters with an ellipsis.
fit() {
    local text=$1 max=$2
    if [ "${#text}" -le "$max" ]; then printf '%s' "$text"; return; fi
    if [ "$max" -le 1 ]; then printf '%s' "$GLYPH_ELLIPSIS"; return; fi
    printf '%s%s' "${text:0:$((max - 1))}" "$GLYPH_ELLIPSIS"
}

# Path cut in the middle (the last folders matter most).
fit_middle() {
    local text=$1 max=$2 head tail
    if [ "${#text}" -le "$max" ]; then printf '%s' "$text"; return; fi
    if [ "$max" -le 1 ]; then printf '%s' "$GLYPH_ELLIPSIS"; return; fi
    head=$(((max - 1) / 3))
    tail=$((max - 1 - head))
    printf '%s%s%s' "${text:0:$head}" "$GLYPH_ELLIPSIS" "${text:$((${#text} - tail))}"
}

# Frame lines: FRAME_TEXT (plain text, already cut to the width) and FRAME_COLOR.
frame_add() {
    FRAME_TEXT[${#FRAME_TEXT[@]}]=$1
    FRAME_COLOR[${#FRAME_COLOR[@]}]=${2:-}
}

# Help lines, split between their " · " parts to fit the width.
frame_help() {
    local text=$1 max=$2 line='' part rest
    rest=$text
    while [ -n "$rest" ]; do
        case $rest in
            *' · '*) part=${rest%%' · '*}; rest=${rest#*' · '} ;;
            *) part=$rest; rest='' ;;
        esac
        if [ -z "$line" ]; then
            line=$part
        elif [ $((${#line} + 3 + ${#part})) -le "$max" ]; then
            line="$line · $part"
        else
            frame_add "  $(fit "$line" "$max")" 90
            line=$part
        fi
    done
    [ -z "$line" ] || frame_add "  $(fit "$line" "$max")" 90
}

# Draws FRAME_* over the previous frame, which took DRAWN lines.
frame_draw() {
    local i=0 n=${#FRAME_TEXT[@]}
    if [ "$DRAWN" -gt 0 ]; then printf '\033[%sA' "$DRAWN"; fi
    printf '\r\033[J'
    while [ "$i" -lt "$n" ]; do
        if [ -n "${FRAME_COLOR[i]}" ]; then
            printf '\033[%sm%s\033[0m\n' "${FRAME_COLOR[i]}" "${FRAME_TEXT[i]}"
        else
            printf '%s\n' "${FRAME_TEXT[i]}"
        fi
        i=$((i + 1))
    done
    DRAWN=$n
}

# Builds the list menu frame (full, or compact when $1 = 1).
list_frame() {
    local compact=$1 cols i n=${#M_LABEL[@]} pointer box head color dcolor room
    cols=$(term_cols)
    FRAME_TEXT=()
    FRAME_COLOR=()
    for head in ${M_HEADER[@]+"${M_HEADER[@]}"}; do frame_add "$(fit "  $head" $((cols - 1)))"; done
    i=0
    while [ "$i" -lt "$n" ]; do
        pointer='  '
        color=''
        dcolor=90
        if [ "$i" = "$M_CUR" ]; then pointer="$GLYPH_POINTER "; color=36; dcolor=36
        elif [ "${M_DISABLED[i]}" = 1 ]; then color=90; fi
        box=''
        if [ "$M_MULTI" = 1 ] && [ "${M_ACTION[i]}" != 1 ]; then
            if [ "${M_CHECKED[i]}" = 1 ]; then box='[x] '; else box='[ ] '; fi
        fi
        head="$pointer$box${M_LABEL[i]}"
        if [ "$compact" = 1 ]; then
            room=$((cols - 1 - ${#head} - 2))
            if [ -n "${M_DETAIL[i]}" ] && [ "$room" -ge 12 ]; then
                head="$head  $(fit_middle "${M_DETAIL[i]}" "$room")"
            fi
            frame_add "$(fit "$head" $((cols - 1)))" "$color"
        else
            frame_add "$(fit "$head" $((cols - 1)))" "$color"
            if [ -n "${M_DETAIL[i]}" ]; then
                frame_add "    $(fit_middle "${M_DETAIL[i]}" $((cols - 5)))" "$dcolor"
            fi
        fi
        i=$((i + 1))
    done
    if [ "$compact" = 1 ]; then
        if [ "$M_MULTI" = 1 ]; then frame_help "$(T multi_help_short)" $((cols - 3)); else frame_help "$(T menu_help_short)" $((cols - 3)); fi
    else
        frame_add ''
        if [ "$M_MULTI" = 1 ]; then
            frame_help "$(T multi_help)" $((cols - 3))
            frame_help "$(T multi_help2)" $((cols - 3))
        else
            frame_help "$(T menu_help)" $((cols - 3))
        fi
    fi
}

# Picks the frame that fits (one line free below it); fails when none does.
list_frame_fit() {
    local rows
    rows=$(term_rows)
    list_frame 0
    [ "${#FRAME_TEXT[@]}" -lt $((rows - 1)) ] && return 0
    list_frame 1
    [ "${#FRAME_TEXT[@]}" -lt $((rows - 1)) ]
}

menu_next() { # menu_next <from> <step>: next entry that is not disabled, wrapping around
    local n=${#M_LABEL[@]} i=$1 k=0
    while [ "$k" -lt "$n" ]; do
        i=$(((i + $2 + n) % n))
        if [ "${M_DISABLED[i]}" != 1 ]; then printf '%s' "$i"; return; fi
        k=$((k + 1))
    done
    printf '%s' "$1"
}

# menu_reset: empties the entry list. menu_item <label> [detail] [action]
# [disabled] [summary] [quit] [hotkey] adds one.
menu_reset() {
    M_LABEL=(); M_DETAIL=(); M_ACTION=(); M_DISABLED=(); M_SUMMARY=(); M_QUIT=(); M_HOTKEY=(); M_CHECKED=()
}
menu_item() {
    local i=${#M_LABEL[@]}
    M_LABEL[i]=$1
    M_DETAIL[i]=${2:-}
    M_ACTION[i]=${3:-0}
    M_DISABLED[i]=${4:-0}
    M_SUMMARY[i]=${5:-$1}
    M_QUIT[i]=${6:-0}
    M_HOTKEY[i]=${7:-}
    M_CHECKED[i]=0
}

# list_menu <multi 0|1> [header lines...]: runs the menu built with menu_item.
# Sets M_CANCELLED (1/0), M_INDEX (entry Enter was pressed on, -1 for ticked
# ones) and M_PICKED (indexes of the chosen entries that are not actions).
# Returns 3, with nothing written, when the menu does not fit.
# In the summary (FANCY=1) the header lines are part of the menu and all of it
# goes once answered: the summary says the folders already. Otherwise the
# header stays above it and the menu is replaced by a line with the choice.
# The cursor starts on entry M_START (0 when unset), which is then reset.
list_menu() {
    M_MULTI=$1
    shift
    local n=${#M_LABEL[@]} i done=0 summary=''
    M_CUR=$(menu_next $((${M_START:-0} - 1)) 1)
    M_START=0
    M_CANCELLED=0
    M_INDEX=-1
    M_PICKED=()
    M_HEADER=()
    [ "$FANCY" != 1 ] || M_HEADER=(${1+"$@"})
    list_frame_fit || { M_HEADER=(); return 3; }
    [ "$FANCY" = 1 ] || for i in ${1+"$@"}; do info "$i"; done
    DRAWN=0
    menu_enter
    while [ "$done" = 0 ]; do
        list_frame_fit
        frame_draw
        read_key
        case $KEY in
            esc | cancel) M_CANCELLED=1; done=1 ;;
            up) M_CUR=$(menu_next "$M_CUR" -1) ;;
            down | tab) M_CUR=$(menu_next "$M_CUR" 1) ;;
            home) M_CUR=$(menu_next -1 1) ;;
            end) M_CUR=$(menu_next "$n" -1) ;;
            space)
                if [ "$M_MULTI" = 1 ] && [ "${M_ACTION[M_CUR]}" != 1 ]; then
                    if [ "${M_CHECKED[M_CUR]}" = 1 ]; then M_CHECKED[M_CUR]=0; else M_CHECKED[M_CUR]=1; fi
                fi
                ;;
            enter)
                i=0
                while [ "$i" -lt "$n" ]; do
                    [ "${M_CHECKED[i]}" = 1 ] && M_PICKED[${#M_PICKED[@]}]=$i
                    i=$((i + 1))
                done
                if [ "$M_MULTI" = 1 ] && [ "${M_ACTION[M_CUR]}" != 1 ]; then
                    [ "${#M_PICKED[@]}" -gt 0 ] || M_PICKED=("$M_CUR")
                else
                    M_INDEX=$M_CUR
                fi
                done=1
                ;;
            [0-9])
                if [ "$M_MULTI" != 1 ]; then
                    i=0
                    while [ "$i" -lt "$n" ]; do
                        if [ "${M_HOTKEY[i]}" = "$KEY" ] && [ "${M_DISABLED[i]}" != 1 ]; then
                            M_CUR=$i; M_INDEX=$i; done=1; break
                        fi
                        i=$((i + 1))
                    done
                fi
                ;;
        esac
    done
    # The menu is replaced by one line with the choice (nothing when cancelled
    # or in the summary).
    FRAME_TEXT=()
    FRAME_COLOR=()
    M_HEADER=()
    if [ "$M_CANCELLED" = 0 ] && [ "$FANCY" != 1 ]; then
        for i in ${M_PICKED[@]+"${M_PICKED[@]}"}; do summary="$summary${summary:+, }${M_SUMMARY[i]}"; done
        if [ "$M_INDEX" -ge 0 ]; then
            [ "${M_QUIT[M_INDEX]}" = 1 ] && summary=''
            summary="$summary${summary:+, }${M_SUMMARY[M_INDEX]}"
        fi
        frame_add "$(fit "$GLYPH_POINTER $summary" $(($(term_cols) - 1)))" 36
    fi
    frame_draw
    menu_exit
    return 0
}

# Yes/No on one line. Returns 0 (yes), 1 (no) or 3 when it does not fit.
# Esc and Ctrl+C always answer No: every question is asked so that No is safe.
yesno_menu() {
    local question=$1 yes=0 result='' cols rows
    [ "$2" = yes ] && yes=1
    rows=$(term_rows)
    cols=$(term_cols)
    [ "$rows" -ge 3 ] || return 3
    say "$question"
    DRAWN=0
    menu_enter
    while [ -z "$result" ]; do
        FRAME_TEXT=()
        FRAME_COLOR=()
        # Only the highlighted answer in colour (the codes go in the text).
        if [ "$yes" = 1 ]; then
            frame_add "  "$'\033[36m'"$GLYPH_POINTER $(T answer_yes)"$'\033[0m'"      $(T answer_no)"
        else
            frame_add "    $(T answer_yes)    "$'\033[36m'"$GLYPH_POINTER $(T answer_no)"$'\033[0m'
        fi
        [ "$rows" -lt 4 ] || frame_help "$(T yesno_help)" $((cols - 3))
        frame_draw
        read_key
        case $KEY in
            esc | cancel) result=no ;;
            left) yes=1 ;;
            right) yes=0 ;;
            up | down | tab) yes=$((1 - yes)) ;;
            enter) if [ "$yes" = 1 ]; then result=yes; else result=no; fi ;;
            s | S | y | Y) result=yes ;;
            n | N) result=no ;;
        esac
    done
    FRAME_TEXT=()
    FRAME_COLOR=()
    if [ "$result" = yes ]; then frame_add "  $GLYPH_POINTER $(T answer_yes)" 36; else frame_add "  $GLYPH_POINTER $(T answer_no)" 36; fi
    frame_draw
    menu_exit
    [ "$result" = yes ]
}

# ---------------------------------------------------------------------------
# Paths and files
# ---------------------------------------------------------------------------

# Absolute, lexically normalised path (~ expanded, . and .. resolved, no
# trailing /). Links are not resolved. Prints nothing for an empty path.
abs_path() {
    local p=$1 out='' seg
    case $p in '') return 1 ;; \~) p=$HOME ;; \~/*) p=$HOME/${p#\~/} ;; esac
    case $p in /*) ;; *) p=$PWD/$p ;; esac
    local IFS=/
    local parts
    read -r -a parts <<<"$p"
    local stack
    stack=()
    for seg in ${parts[@]+"${parts[@]}"}; do
        case $seg in
            '' | .) ;;
            ..) [ "${#stack[@]}" -gt 0 ] && unset "stack[$((${#stack[@]} - 1))]" ;;
            *) stack[${#stack[@]}]=$seg ;;
        esac
    done
    for seg in ${stack[@]+"${stack[@]}"}; do out="$out/$seg"; done
    printf '%s' "${out:-/}"
}

# True when $1 is strictly inside $2 (never $2 itself).
is_inside() {
    local p r
    p=$(abs_path "$1") || return 1
    r=$(abs_path "$2") || return 1
    [ "$r" = / ] && r=''
    case $p in "$r"/?*) return 0 ;; esac
    return 1
}

# Deletes a file, link or folder inside $2. A link is removed as a link.
remove_item() {
    local p=$1 root=$2
    if ! is_inside "$p" "$root"; then
        HIKARI_ERR=$(T outside_target "$p" "$root")
        return 1
    fi
    if [ -L "$p" ] || [ -f "$p" ]; then
        rm -f "$p" || return 1
    elif [ -d "$p" ]; then
        rm -rf "$p" || return 1
    fi
    return 0
}

# Path of $1 relative to the folder $2 ('/'-separated).
rel_path() {
    local p r
    p=$(abs_path "$1")
    r=$(abs_path "$2")
    printf '%s' "${p#"$r"/}"
}

# Can the folder (or, if missing, its nearest existing parent) be written to?
dir_writable() {
    local p=$1
    while [ ! -d "$p" ]; do
        local parent=${p%/*}
        [ -n "$parent" ] || parent=/
        [ "$parent" != "$p" ] || return 1
        p=$parent
    done
    [ -w "$p" ]
}

# The SHA256 of each file given (relative to the current folder), one per line
# and in the same order, in a single run. A name the tool has to escape gives
# a line that is no hash, so it never matches.
sha256_list() {
    [ $# -gt 0 ] || return 0
    if command -v sha256sum >/dev/null 2>&1; then sha256sum -- "$@"; else shasum -a 256 -- "$@"; fi | cut -c1-64
}

# Do the files SUM_PATHS (relative to folder $1) have the hashes SUM_WANT?
sums_match() {
    local got i=0 line
    [ "${#SUM_PATHS[@]}" -gt 0 ] || return 1
    got=()
    while IFS= read -r line; do got[${#got[@]}]=$line; done < <(cd "$1" && sha256_list "${SUM_PATHS[@]}" 2>/dev/null)
    [ "${#got[@]}" = "${#SUM_PATHS[@]}" ] || return 1
    while [ "$i" -lt "${#SUM_PATHS[@]}" ]; do
        [ "${got[i]}" = "${SUM_WANT[i]}" ] || return 1
        i=$((i + 1))
    done
}

# Writes stdin to $1 through a temporary file next to it and a rename, so a
# failure never leaves half a file. The temporary file is made by mktemp (a
# new file with an unpredictable name, never an existing file or link). The
# file keeps its permissions (a new one gets the usual ones for the umask); a
# link is written through (dotfile managers link mpv.conf), not replaced.
write_file() {
    local path=$1 tmp
    tmp=$(mktemp "$1.hikari-tmp.XXXXXX") || return 1
    if [ -f "$path" ]; then
        cp -p "$path" "$tmp" 2>/dev/null || :
    else
        chmod "$(printf '%o' $((0666 & ~0$(umask))))" "$tmp" 2>/dev/null || :
    fi
    if ! cat >"$tmp"; then rm -f "$tmp"; return 1; fi
    if [ -L "$path" ]; then
        cat "$tmp" >"$path" || { rm -f "$tmp"; return 1; }
        rm -f "$tmp"
    else
        mv -f "$tmp" "$path" || { rm -f "$tmp"; return 1; }
    fi
}

# The lines of a text file: F_LINE (content, without line break), F_EOL (crlf,
# lf, or empty for a last line without line break) and F_COUNT. Bytes are kept
# as they are, so writing it back gives the same file (NUL bytes aside, which
# no mpv config has).
load_file() {
    F_LINE=()
    F_EOL=()
    F_COUNT=0
    [ -f "$1" ] || return 0
    local line n=0
    while :; do
        if IFS= read -r line; then
            case $line in
                *$'\r') F_LINE[n]=${line%$'\r'}; F_EOL[n]=crlf ;;
                *) F_LINE[n]=$line; F_EOL[n]=lf ;;
            esac
            n=$((n + 1))
        else
            if [ -n "$line" ]; then F_LINE[n]=$line; F_EOL[n]=''; n=$((n + 1)); fi
            break
        fi
    done <"$1"
    F_COUNT=$n
}

print_lines() {
    local i=0
    while [ "$i" -lt "$F_COUNT" ]; do
        case ${F_EOL[i]} in
            crlf) printf '%s\r\n' "${F_LINE[i]}" ;;
            lf) printf '%s\n' "${F_LINE[i]}" ;;
            *) printf '%s' "${F_LINE[i]}" ;;
        esac
        i=$((i + 1))
    done
}

save_file() { print_lines | write_file "$1"; }

# Line break used for new lines: CRLF when the file has any, LF otherwise.
file_eol() {
    local i=0
    while [ "$i" -lt "$F_COUNT" ]; do
        [ "${F_EOL[i]}" = crlf ] && { printf crlf; return; }
        i=$((i + 1))
    done
    printf lf
}

# ---------------------------------------------------------------------------
# Managed blocks in mpv.conf / input.conf
# ---------------------------------------------------------------------------

# Sets BLOCK_BEGIN_AT and BLOCK_END_AT (-1 when there is no block). Fails, with
# HIKARI_ERR set, when the markers do not pair up.
find_block() {
    local i=0 name=$1
    BLOCK_BEGIN_AT=-1
    BLOCK_END_AT=-1
    while [ "$i" -lt "$F_COUNT" ]; do
        trim "${F_LINE[i]}"
        if [ "$TRIMMED" = "$BLOCK_BEGIN" ]; then
            if [ "$BLOCK_BEGIN_AT" -ge 0 ]; then HIKARI_ERR=$(T malformed_block "$name"); return 1; fi
            BLOCK_BEGIN_AT=$i
        elif [ "$TRIMMED" = "$BLOCK_END" ]; then
            if [ "$BLOCK_BEGIN_AT" -lt 0 ] || [ "$BLOCK_END_AT" -ge 0 ]; then HIKARI_ERR=$(T malformed_block "$name"); return 1; fi
            BLOCK_END_AT=$i
        fi
        i=$((i + 1))
    done
    if [ "$BLOCK_BEGIN_AT" -ge 0 ] && [ "$BLOCK_END_AT" -lt 0 ]; then HIKARI_ERR=$(T malformed_block "$name"); return 1; fi
    return 0
}

# Is line $1 outside the block found last?
outside_block() {
    [ "$BLOCK_BEGIN_AT" -lt 0 ] || [ "$1" -lt "$BLOCK_BEGIN_AT" ] || [ "$1" -gt "$BLOCK_END_AT" ]
}

# remove_block <name> <no final eol: 1|0>. When the file had no line break at
# its end before hikari added the block and the block is still last, that line
# break goes too.
remove_block() {
    find_block "$1" || return 1
    [ "$BLOCK_BEGIN_AT" -ge 0 ] || return 0
    local i=0 n=0 last=0
    local lines eols
    lines=()
    eols=()
    [ "$BLOCK_END_AT" -eq $((F_COUNT - 1)) ] && last=1
    while [ "$i" -lt "$F_COUNT" ]; do
        if outside_block "$i"; then lines[n]=${F_LINE[i]}; eols[n]=${F_EOL[i]}; n=$((n + 1)); fi
        i=$((i + 1))
    done
    if [ "$2" = 1 ] && [ "$last" = 1 ] && [ "$n" -gt 0 ] && [ "$BLOCK_BEGIN_AT" -eq "$n" ]; then
        eols[n - 1]=''
    fi
    F_LINE=(${lines[@]+"${lines[@]}"})
    F_EOL=(${eols[@]+"${eols[@]}"})
    F_COUNT=$n
}

# set_block <name> <eol> <lines...>: puts the block (markers added here) in
# place of the old one, or at the end.
set_block() {
    local name=$1 eol=$2 i=0 n=0
    shift 2
    find_block "$name" || return 1
    local lines eols new
    lines=()
    eols=()
    new=("$BLOCK_BEGIN" ${1+"$@"} "$BLOCK_END")
    if [ "$BLOCK_BEGIN_AT" -ge 0 ]; then
        local end_eol=${F_EOL[BLOCK_END_AT]} j
        while [ "$i" -lt "$F_COUNT" ]; do
            if [ "$i" -eq "$BLOCK_BEGIN_AT" ]; then
                j=0
                while [ "$j" -lt "${#new[@]}" ]; do
                    lines[n]=${new[j]}
                    if [ "$j" -eq $((${#new[@]} - 1)) ]; then eols[n]=$end_eol; else eols[n]=$eol; fi
                    n=$((n + 1)); j=$((j + 1))
                done
            elif outside_block "$i"; then
                lines[n]=${F_LINE[i]}; eols[n]=${F_EOL[i]}; n=$((n + 1))
            fi
            i=$((i + 1))
        done
        F_LINE=(${lines[@]+"${lines[@]}"})
        F_EOL=(${eols[@]+"${eols[@]}"})
        F_COUNT=$n
        return 0
    fi
    if [ "$F_COUNT" -gt 0 ] && [ -z "${F_EOL[F_COUNT - 1]}" ]; then F_EOL[F_COUNT - 1]=$eol; fi
    for i in "${new[@]}"; do
        F_LINE[F_COUNT]=$i
        F_EOL[F_COUNT]=$eol
        F_COUNT=$((F_COUNT + 1))
    done
}

# Profile name of an mpv.conf line into PROFILE_NAME; fails when the line is
# not a profile header (mpv's rules: blanks first are skipped, the name is what
# lies between '[' and the first ']', then only blanks and a comment).
profile_header() {
    local re='^[[:space:]]*\[([^]]*)\][[:space:]]*(#.*)?$'
    PROFILE_NAME=''
    [[ $1 =~ $re ]] || return 1
    PROFILE_NAME=${BASH_REMATCH[1]}
}

# Writes the hikari block at the end of mpv.conf (created when missing),
# starting with [default] when the file ends inside a [profile].
update_mpv_conf() {
    local path=$1 eol last='' found=0 i=0
    load_file "$path"
    eol=$(file_eol)
    remove_block mpv.conf 0 || return 1
    while [ "$i" -lt "$F_COUNT" ]; do
        if profile_header "${F_LINE[i]}"; then last=$PROFILE_NAME; found=1; fi
        i=$((i + 1))
    done
    local block
    block=()
    if [ "$found" = 1 ] && [ "$last" != default ] && [ -n "$last" ]; then
        block=('[default]')
        detail "$(T default_section mpv.conf)"
    fi
    block=(${block[@]+"${block[@]}"} "${MPV_CONF_LINES[@]}")
    set_block mpv.conf "$eol" "${block[@]}" || return 1
    save_file "$path" || return 1
    detail "$(T block_updated mpv.conf)"
}

# Normalised key name, as install/hikari.ps1 does: modifiers lower-cased and
# sorted, a named key (more than one character) lower-cased, a single
# character kept (in mpv, Alt+p and Alt+P are different keys). So CTRL+1 and
# Ctrl+1 are the same key.
norm_key() {
    local k=$1 plus=0 parts mods last i j t
    case $k in *++) k=${k%++}; plus=1 ;; esac
    local IFS=+
    read -r -a parts <<<"$k"
    IFS=' '
    local clean
    clean=()
    for t in ${parts[@]+"${parts[@]}"}; do [ -n "$t" ] && clean[${#clean[@]}]=$t; done
    [ "$plus" = 1 ] && clean[${#clean[@]}]=+
    if [ "${#clean[@]}" -eq 0 ]; then printf '%s' "$1"; return; fi
    last=${clean[${#clean[@]} - 1]}
    [ "${#last}" -gt 1 ] && last=$(lower "$last")
    mods=()
    i=0
    while [ "$i" -lt $((${#clean[@]} - 1)) ]; do mods[i]=$(lower "${clean[i]}"); i=$((i + 1)); done
    # Insertion sort of the modifiers.
    i=1
    while [ "$i" -lt "${#mods[@]}" ]; do
        t=${mods[i]}
        j=$((i - 1))
        while [ "$j" -ge 0 ] && [[ ${mods[j]} > $t ]]; do mods[j + 1]=${mods[j]}; j=$((j - 1)); done
        mods[j + 1]=$t
        i=$((i + 1))
    done
    local out=''
    for t in ${mods[@]+"${mods[@]}"}; do out="$out$t+"; done
    printf '%s' "$out$last"
}

# Collapses blanks into single spaces (SQUEEZED).
squeeze() {
    local IFS=$' \t'
    set -f
    # shellcheck disable=SC2086 # splitting on blanks is the point.
    set -- $1
    set +f
    SQUEEZED="$*"
}

# Splits an input.conf line into LINE_KEY (as written) and LINE_CMD; fails for
# blank lines and comments.
split_binding() {
    trim "$1"
    local c=$TRIMMED
    case $c in '' | '#'*) return 1 ;; esac
    LINE_KEY=${c%%[[:space:]]*}
    trim "${c#"$LINE_KEY"}"
    LINE_CMD=$TRIMMED
}

# Writes the hikari block into input.conf (created when missing). A key the user
# already bound outside the block is left alone (and reported); the same key
# with the same command is not repeated. Extra bindings ("key|command") after
# the path.
update_input_conf() {
    local path=$1 i=0 b key cmd norm j existing
    shift
    load_file "$path"
    find_block input.conf || return 1
    local bound_keys bound_cmds lines
    bound_keys=()
    bound_cmds=()
    lines=()
    while [ "$i" -lt "$F_COUNT" ]; do
        if outside_block "$i" && split_binding "${F_LINE[i]}"; then
            norm=$(norm_key "$LINE_KEY")
            squeeze "$LINE_CMD"
            j=0
            while [ "$j" -lt "${#bound_keys[@]}" ] && [ "${bound_keys[j]}" != "$norm" ]; do j=$((j + 1)); done
            bound_keys[j]=$norm
            bound_cmds[j]=$SQUEEZED
        fi
        i=$((i + 1))
    done
    for b in "${INPUT_BINDINGS[@]}" ${1+"$@"}; do
        key=${b%%|*}
        cmd=${b#*|}
        norm=$(norm_key "$key")
        j=0
        existing=''
        local hit=0
        while [ "$j" -lt "${#bound_keys[@]}" ]; do
            if [ "${bound_keys[j]}" = "$norm" ]; then hit=1; existing=${bound_cmds[j]}; break; fi
            j=$((j + 1))
        done
        if [ "$hit" = 1 ]; then
            case $existing in
                "$cmd" | "$cmd "* | "$cmd#"*) detail "$(T key_same "$key" "$cmd")" ;;
                *) warn "$(T key_taken "$key" "$existing" "$cmd")" ;;
            esac
            continue
        fi
        lines[${#lines[@]}]="$key  $cmd"
    done
    set_block input.conf "$(file_eol)" ${lines[@]+"${lines[@]}"} || return 1
    save_file "$path" || return 1
    detail "$(T block_updated input.conf)"
}

# remove_managed <path> <root> <created by hikari 1|0> <no final eol 1|0>:
# removes the block; a file that only held it and was created by hikari goes.
remove_managed() {
    local path=$1 name
    [ -f "$path" ] || return 0
    name=${path##*/}
    load_file "$path"
    find_block "$name" || return 1
    [ "$BLOCK_BEGIN_AT" -ge 0 ] || return 0
    remove_block "$name" "$4" || return 1
    if [ "$3" = 1 ]; then
        local i=0 empty=1
        while [ "$i" -lt "$F_COUNT" ]; do
            trim "${F_LINE[i]}"
            [ -z "$TRIMMED" ] || { empty=0; break; }
            i=$((i + 1))
        done
        if [ "$empty" = 1 ]; then remove_item "$path" "$2"; return; fi
    fi
    save_file "$path"
}

# Sets key=value in a script-opts file, replacing the last line for that key,
# or adding it (after a comment) at the end.
set_conf_option() {
    local path=$1 key=$2 value=$3 comment=${4:-} i eol
    load_file "$path"
    eol=$(file_eol)
    i=$((F_COUNT - 1))
    while [ "$i" -ge 0 ]; do
        trim "${F_LINE[i]}"
        case $TRIMMED in
            "$key"=* | "$key "*=* | "$key	"*=*)
                F_LINE[i]="$key=$value"
                save_file "$path"
                return
                ;;
        esac
        i=$((i - 1))
    done
    if [ "$F_COUNT" -gt 0 ] && [ -z "${F_EOL[F_COUNT - 1]}" ]; then F_EOL[F_COUNT - 1]=$eol; fi
    if [ -n "$comment" ]; then
        if [ "$F_COUNT" -gt 0 ]; then F_LINE[F_COUNT]=''; F_EOL[F_COUNT]=$eol; F_COUNT=$((F_COUNT + 1)); fi
        F_LINE[F_COUNT]="# $comment"; F_EOL[F_COUNT]=$eol; F_COUNT=$((F_COUNT + 1))
    fi
    F_LINE[F_COUNT]="$key=$value"; F_EOL[F_COUNT]=$eol; F_COUNT=$((F_COUNT + 1))
    save_file "$path"
}

# ---------------------------------------------------------------------------
# Installer record (hikari-installed.txt)
# ---------------------------------------------------------------------------

# The record can be edited by anyone, so its paths are checked before use:
# relative, '/'-separated, no '.', '..' or empty segment, no backslash, colon,
# wildcard or control character, no segment ending in a dot or a space.
record_path_ok() {
    local rel=$1 seg
    [ -n "$rel" ] || return 1
    case $rel in /* | *\\* | *:* | *'*'* | *'?'* | *'"'* | *'<'* | *'>'* | *'|'* | *[[:cntrl:]]*) return 1 ;; esac
    local IFS=/
    local segs
    read -r -a segs <<<"$rel"
    case $rel in */) return 1 ;; esac
    for seg in ${segs[@]+"${segs[@]}"}; do
        case $seg in '' | *. | *' ') return 1 ;; esac
    done
    return 0
}

# A line of the user's that can be kept in the record: not empty, at most 4000
# characters, no control characters but tabs.
recordable_line() {
    [ -n "$1" ] && [ "${#1}" -le 4000 ] || return 1
    local t=${1//$'\t'/}
    case $t in *[[:cntrl:]]*) return 1 ;; esac
    return 0
}

# Reads the record of folder $1 (fails when there is none): REC_KEYS/REC_VALS
# and the lists REC_FILES, REC_DISABLED, REC_BROKEN, REC_MOVED, REC_COMMENTED,
# REC_COMMENTED_MPV, REC_SUMS and REC_ASIDE. $2 = quiet: no warnings for bad
# entries.
read_record() {
    REC_KEYS=(); REC_VALS=(); REC_FILES=(); REC_DISABLED=(); REC_BROKEN=(); REC_MOVED=(); REC_COMMENTED=(); REC_COMMENTED_MPV=()
    REC_SUMS=(); REC_ASIDE=()
    local path="$1/$RECORD_NAME" quiet=${2:-0} line key value i=0
    [ -f "$path" ] || return 1
    load_file "$path"
    while [ "$i" -lt "$F_COUNT" ]; do
        line=${F_LINE[i]}
        i=$((i + 1))
        trim "$line"
        case $TRIMMED in '#'* | '') continue ;; *=*) ;; *) continue ;; esac
        trim "${line%%=*}"
        key=$TRIMMED
        trim "${line#*=}"
        value=$TRIMMED
        case $key in
            file)
                if record_path_ok "$value"; then REC_FILES[${#REC_FILES[@]}]=$value
                elif [ "$quiet" != 1 ]; then warn "$(T record_bad "$(clean_text "$line")")"; fi
                ;;
            disabled | broken)
                if pair_ok "$value"; then
                    if [ "$key" = disabled ]; then REC_DISABLED[${#REC_DISABLED[@]}]=$value; else REC_BROKEN[${#REC_BROKEN[@]}]=$value; fi
                elif [ "$quiet" != 1 ]; then warn "$(T record_bad "$(clean_text "$line")")"; fi
                ;;
            aside)
                # hikari's own uosc or suji, set aside when the other one was
                # chosen: scripts-desactivados/...|<one of UOSC_ITEMS or SUJI_ITEMS>.
                if pair_ok "$value" && [ "${value#"$DISABLED_DIR"/}" != "$value" ] && interface_item "${value#*|}"; then
                    REC_ASIDE[${#REC_ASIDE[@]}]=$value
                elif [ "$quiet" != 1 ]; then warn "$(T record_bad "$(clean_text "$line")")"; fi
                ;;
            a4k_moved)
                # shaders-desactivados/<file>|shaders/<file>: never anything else.
                if pair_ok "$value" && [ "${value#"$SHADERS_DISABLED_DIR"/}" != "$value" ] &&
                    [ "${value#*|"$SHADERS_DIR"/}" != "$value" ]; then
                    REC_MOVED[${#REC_MOVED[@]}]=$value
                elif [ "$quiet" != 1 ]; then warn "$(T record_bad "$(clean_text "$line")")"; fi
                ;;
            a4k_commented | a4k_commented_mpv)
                if recordable_line "$value"; then
                    if [ "$key" = a4k_commented ]; then REC_COMMENTED[${#REC_COMMENTED[@]}]=$value
                    else REC_COMMENTED_MPV[${#REC_COMMENTED_MPV[@]}]=$value; fi
                elif [ "$quiet" != 1 ]; then warn "$(T record_bad "$(clean_text "$line")")"; fi
                ;;
            sha256)
                if sum_entry_ok "$value"; then REC_SUMS[${#REC_SUMS[@]}]=$value
                elif [ "$quiet" != 1 ]; then warn "$(T record_bad "$(clean_text "$line")")"; fi
                ;;
            *)
                REC_KEYS[${#REC_KEYS[@]}]=$key
                REC_VALS[${#REC_VALS[@]}]=$value
                ;;
        esac
    done
    return 0
}

# "path|sha256" of a file hikari installed: a clean record path and 64 hex digits.
sum_entry_ok() {
    case $1 in *'|'*'|'*) return 1 ;; *'|'*) ;; *) return 1 ;; esac
    record_path_ok "${1%%|*}" && [[ ${1#*|} =~ ^[0123456789abcdef]{64}$ ]]
}

# "moved|original", both clean record paths.
pair_ok() {
    case $1 in *'|'*'|'*) return 1 ;; *'|'*) ;; *) return 1 ;; esac
    record_path_ok "${1%%|*}" && record_path_ok "${1#*|}"
}

# rec_get <key>: REC_VALUE, and success when the record has that key.
rec_get() {
    local i=${#REC_KEYS[@]}
    REC_VALUE=''
    while [ "$i" -gt 0 ]; do
        i=$((i - 1))
        if [ "${REC_KEYS[i]}" = "$1" ]; then REC_VALUE=${REC_VALS[i]}; return 0; fi
    done
    return 1
}

# Adds "key=value" lines to the record just before the change they describe
# is made, so a failure later in the run never leaves a moved shader or a
# turned-off line unrecorded. Starts a record when there is none.
add_record_entries() {
    local dir=$1 path="$1/$RECORD_NAME" e
    shift
    [ $# -gt 0 ] || return 0
    {
        if [ -f "$path" ]; then
            cat "$path"
            [ ! -s "$path" ] || [ "$(tail -c 1 "$path" | wc -l | tr -d ' ')" != 0 ] || printf '\n'
        else
            printf '%s\n' "$RECORD_HEADER"
        fi
        for e in "$@"; do printf '%s\n' "$e"; done
    } | write_file "$path"
}

# ---------------------------------------------------------------------------
# Sources and downloads
# ---------------------------------------------------------------------------

# Replaceable in tests: downloads $1 to $2. Only HTTPS, TLS 1.2 or newer, and
# no redirect (resolve_url has followed them already), at most 200 MB; a
# connection that takes over 20 s to open or stays under 1 KB/s for a minute
# is given up. With
# FETCH_PROGRESS=1 curl draws its progress bar on stderr (read by
# progress_reader); otherwise it only says what failed.
hikari_fetch() {
    if [ "${FETCH_PROGRESS:-0}" = 1 ]; then
        curl -fL --progress-bar --proto '=https' --proto-redir '=https' --tlsv1.2 --max-redirs 0 --max-filesize 209715200 --retry 2 --connect-timeout 20 --speed-limit 1024 --speed-time 60 -o "$2" "$1"
    else
        curl -fsSL --proto '=https' --proto-redir '=https' --tlsv1.2 --max-redirs 0 --max-filesize 209715200 --retry 2 --connect-timeout 20 --speed-limit 1024 --speed-time 60 -o "$2" "$1"
    fi
}

# Replaceable in tests: where $1 redirects to ('' when it does not), asked
# with a request for its first byte only, without following it.
hikari_redirect_of() {
    curl -sS --proto '=https' --tlsv1.2 --max-redirs 0 --retry 2 --connect-timeout 20 --max-time 60 -r 0-0 -o /dev/null -w '%{redirect_url}' "$1"
}

# May a download be redirected to $1? Only to HTTPS on GitHub: github.com,
# raw.githubusercontent.com or a host under githubusercontent.com (GitHub
# serves release files from release-assets.githubusercontent.com), with no
# port or user name in the address.
redirect_ok() {
    local rest host
    case $1 in https://*) ;; *) return 1 ;; esac
    rest=${1#https://}
    host=${rest%%[/?#]*}
    case $host in '' | *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-]*) return 1 ;; esac
    host=$(lower "$host")
    case $host in
        github.com | raw.githubusercontent.com) return 0 ;;
        *.*.githubusercontent.com) return 1 ;;
        ?*.githubusercontent.com) return 0 ;;
    esac
    return 1
}

# $1 without control characters: C0, DEL and, written as UTF-8, C1 (U+0080 to
# U+009F, which some terminals take as escape sequences too).
clean_text() {
    local c1
    c1=$(printf '\302[\200-\237]')
    # C0 first: removing it could otherwise join the bytes of a C1 back together.
    printf '%s' "$1" | LC_ALL=C tr -d '[:cntrl:]' | LC_ALL=C sed "s/$c1//g"
}

# $1 cut to $2 characters (200 by default) to be shown, with "..." when cut.
shorten() {
    local max=${2:-200}
    if [ "${#1}" -gt "$max" ]; then printf '%s...' "${1:0:max}"; else printf '%s' "$1"; fi
}

# FINAL_URL: where $1 leads once its redirects (at most 5) are followed, each
# checked by redirect_ok. Fails, with HIKARI_ERR set, on a redirect elsewhere.
resolve_url() {
    local url=$1 next n=0
    while :; do
        if ! next=$(hikari_redirect_of "$url"); then HIKARI_ERR=$(T download_failed "$1"); return 1; fi
        if [ -z "$next" ]; then FINAL_URL=$url; return 0; fi
        # What a server sent is never used or shown with its control
        # characters. The address is kept whole: GitHub's are signed and
        # ~900 characters long, and a cut one fails. Only messages shorten it.
        next=$(clean_text "$next")
        if [ "${#next}" -gt 8192 ] || ! redirect_ok "$next"; then HIKARI_ERR=$(T url_bad "$(shorten "$next")"); return 1; fi
        n=$((n + 1))
        if [ "$n" -gt 5 ]; then HIKARI_ERR=$(T download_failed "$1"); return 1; fi
        url=$next
    done
}

# hikari_fetch with a progress bar for row $3 on a terminal. What curl says
# when it fails is kept in FETCH_NOTE (control characters taken out).
fetch_file() {
    local url=$1 out=$2 label=$3 rc msgs
    FETCH_NOTE=''
    if [ "$FANCY" != 1 ] || [ -z "$label" ]; then
        hikari_fetch "$url" "$out"
        return
    fi
    msgs="$TEMP_DIR/fetch-messages.txt"
    : >"$msgs"
    # The bar stays on its line, unfinished, until verified_download ends
    # the row (row_done or a newline).
    BAR_ACTIVE=1
    { FETCH_PROGRESS=1; hikari_fetch "$url" "$out"; } 2>&1 >/dev/null | progress_reader "$label" "$msgs"
    rc=${PIPESTATUS[0]}
    if [ "$rc" != 0 ] && [ -s "$msgs" ]; then
        FETCH_NOTE=" $(shorten "$(clean_text "$(head -n 3 "$msgs" | tr '\n' ' ')")" 300)"
    fi
    rm -f "$msgs"
    return "$rc"
}

# Downloads $1 to $3 and checks its SHA256 ($2). On mismatch the file is
# deleted: nothing unverified is ever used. $4: the row of the summary
# (hikari, uosc...), with its progress bar on a terminal.
verified_download() {
    local url=$1 sha=$2 out=$3 label=${4:-} actual
    case $url in
        https://github.com/* | https://raw.githubusercontent.com/*) ;;
        *) HIKARI_ERR=$(T url_bad "$url"); return 1 ;;
    esac
    if [ -z "$sha" ]; then HIKARI_ERR=$(T hash_bad "$url" '?' '?'); return 1; fi
    detail "$(T downloading "$url")"
    rm -f "$out"
    if ! resolve_url "$url"; then
        [ -z "$label" ] || row_done "$label" fail
        return 1
    fi
    if ! fetch_file "$FINAL_URL" "$out" "$label" || [ ! -f "$out" ]; then
        rm -f "$out"
        HIKARI_ERR=$(T download_failed "$url")$FETCH_NOTE
        [ -z "$label" ] || row_done "$label" fail
        return 1
    fi
    actual=$(sha256_list "$out")
    if [ "$actual" != "$(lower "$sha")" ]; then
        rm -f "$out"
        HIKARI_ERR=$(T hash_bad "$url" "$(lower "$sha")" "$actual")
        [ -z "$label" ] || row_done "$label" fail
        return 1
    fi
    [ -n "$label" ] || return 0
    if [ "$FANCY" = 1 ]; then
        draw_bar "$label" 100
        printf '\n'
        BAR_ACTIVE=0
    else
        row_done "$label" ok "$(T ui_downloaded)"
    fi
}

unzip_to() { mkdir -p "$2" && unzip -q -o "$1" -d "$2" >/dev/null; }

# Commit of the repository copy this file sits in ('' when unknown).
repo_commit() {
    local git="$1/.git" ref
    [ -f "$git/HEAD" ] || return 0
    ref=$(head -n 1 "$git/HEAD")
    case $ref in
        'ref: '*)
            ref=${ref#ref: }
            if [ -f "$git/$ref" ]; then head -n 1 "$git/$ref"
            elif [ -f "$git/packed-refs" ]; then grep " $ref\$" "$git/packed-refs" | head -n 1 | cut -d' ' -f1
            fi
            ;;
        *) printf '%s\n' "$ref" ;;
    esac
}

# Where the hikari files come from: SRC_CONFIG, SRC_VERSION, SRC_COMMIT. A
# release build always uses its own hikari.zip, downloaded and checked; the
# repository version uses the portable_config of its copy.
get_source() {
    SRC_VERSION=$HIKARI_VERSION
    SRC_COMMIT=''
    if [ -n "$HIKARI_RELEASE_URL" ]; then
        verified_download "$HIKARI_RELEASE_URL" "$HIKARI_RELEASE_SHA256" "$TEMP_DIR/hikari.zip" hikari || return 1
        unzip_to "$TEMP_DIR/hikari.zip" "$TEMP_DIR/hikari" || { HIKARI_ERR=$(T source_missing "$TEMP_DIR/hikari"); return 1; }
        local d
        for d in "$TEMP_DIR/hikari" "$TEMP_DIR"/hikari/*; do
            if [ -f "$d/portable_config/scripts/hikari-palettes.lua" ]; then SRC_CONFIG="$d/portable_config"; return 0; fi
        done
        HIKARI_ERR=$(T source_missing "$TEMP_DIR/hikari")
        return 1
    fi
    if [ -n "$SCRIPT_FILE" ] && [ -f "$SCRIPT_FILE" ]; then
        local repo
        repo=$(cd "$(dirname "$SCRIPT_FILE")/.." && pwd)
        if [ -f "$repo/portable_config/scripts/hikari-palettes.lua" ]; then
            SRC_CONFIG="$repo/portable_config"
            SRC_COMMIT=$(repo_commit "$repo")
            return 0
        fi
    fi
    HIKARI_ERR=$(T release_unpublished)
    return 1
}

# A packaged copy (INSTALL_KIND). The hikari command of the AUR package
# (packaging/aur/hikari) and of the Debian one (made from it by
# tools/build-deb.sh) runs the copy of this file in /usr/share/hikari-mpv,
# next to its portable_config, with HIKARI_PACKAGE=aur or deb and
# HIKARI_PACKAGE_VERSION=<the package's X.Y.Z>. That version is then this
# installer's (shown, compared and recorded as hikari_version) and the record
# says hikari_install=aur or deb, so hikari-update.lua checks for new releases
# and tells how to update the package. Only a copy of the repository
# (release markers as in the repository: dev, no URL) takes them; a release or
# preview build ignores them. The Debian package also has preview builds
# (X.Y.Z+dev.<commit>). Any other package or version fails (exit 2).
package_setup() {
    local n='[0123456789]{1,9}' pattern=''
    INSTALL_KIND=''
    if [ -z "${HIKARI_PACKAGE:-}" ] || [ "$HIKARI_VERSION" != dev ] || [ -n "$HIKARI_RELEASE_URL" ]; then return 0; fi
    case $HIKARI_PACKAGE in
        aur) pattern="^$n\\.$n\\.$n\$" ;;
        deb)
            pattern="^$n\\.$n\\.$n(\\+dev\\.[0123456789abcdef]{7,40})?\$"
            # The stable package is older than a preview made on it.
            # shellcheck disable=SC2016 # a command to show, not to expand.
            HIKARI_STABLE_INSTALL='d=$(mktemp -d) && curl -fL -o "$d/hikari-mpv.deb" https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari-mpv.deb && sudo apt install --allow-downgrades "$d/hikari-mpv.deb" && hikari'
            ;;
    esac
    if [ -z "$pattern" ] || ! [[ ${HIKARI_PACKAGE_VERSION:-} =~ $pattern ]]; then
        error "$(T package_bad "$(clean_text "$(shorten "$HIKARI_PACKAGE" 40)")" "$(clean_text "$(shorten "${HIKARI_PACKAGE_VERSION:-}" 40)")")"
        return 1
    fi
    HIKARI_VERSION=$HIKARI_PACKAGE_VERSION
    INSTALL_KIND=$HIKARI_PACKAGE
}

# Downloads and verifies uosc, suji and thumbfast (once for every folder),
# unless every folder has them already, exactly as pinned, or no folder uses
# them (plan_downloads).
get_artifacts() {
    UOSC_SUMS=()
    SUJI_SUMS=()
    if [ "$NEED_UOSC" = 1 ]; then
        verified_download "$UOSC_URL" "$UOSC_SHA256" "$TEMP_DIR/uosc.zip" uosc || return 1
        unzip_to "$TEMP_DIR/uosc.zip" "$TEMP_DIR/uosc" || { HIKARI_ERR=$(T source_missing "$UOSC_URL"); return 1; }
        [ -f "$TEMP_DIR/uosc/scripts/uosc/main.lua" ] || { HIKARI_ERR=$(T source_missing "$UOSC_URL"); return 1; }
        uosc_manifest
    elif [ "$USES_UOSC" = 1 ]; then
        row_done uosc ok "$(T ui_uptodate)"
    fi
    if [ "$NEED_SUJI" = 1 ]; then
        verified_download "$SUJI_URL" "$SUJI_SHA256" "$TEMP_DIR/suji.zip" suji || return 1
        unzip_to "$TEMP_DIR/suji.zip" "$TEMP_DIR/suji" || { HIKARI_ERR=$(T source_missing "$SUJI_URL"); return 1; }
        [ -f "$TEMP_DIR/suji/suji/main.lua" ] || { HIKARI_ERR=$(T source_missing "$SUJI_URL"); return 1; }
        suji_manifest
    elif [ "$USES_SUJI" = 1 ]; then
        row_done suji ok "$(T ui_uptodate)"
    fi
    if [ "$NEED_THUMB" = 1 ]; then
        verified_download "$THUMBFAST_URL" "$THUMBFAST_SHA256" "$TEMP_DIR/thumbfast.lua" thumbfast || return 1
    else
        row_done thumbfast ok "$(T ui_uptodate)"
    fi
}

# UOSC_SUMS: "path|sha256" of each file of the verified uosc zip that
# install_uosc copies (paths as in the config folder). Empty when a name is
# odd: such a uosc is then never taken as up to date.
uosc_manifest() {
    local src="$TEMP_DIR/uosc" f paths sums i font
    UOSC_SUMS=()
    paths=()
    while IFS= read -r f; do paths[${#paths[@]}]=$f; done < <(cd "$src" && find scripts/uosc -type f -print | LC_ALL=C sort)
    for font in "${UOSC_FONTS[@]}"; do [ -f "$src/fonts/$font" ] && paths[${#paths[@]}]="fonts/$font"; done
    for f in ${paths[@]+"${paths[@]}"}; do record_path_ok "$f" || return 0; done
    sums=()
    while IFS= read -r f; do sums[${#sums[@]}]=$f; done < <(cd "$src" && sha256_list "${paths[@]}")
    [ "${#sums[@]}" = "${#paths[@]}" ] || return 0
    i=0
    while [ "$i" -lt "${#paths[@]}" ]; do
        sum_entry_ok "${paths[i]}|${sums[i]}" || { UOSC_SUMS=(); return 0; }
        UOSC_SUMS[i]="${paths[i]}|${sums[i]}"
        i=$((i + 1))
    done
}

# Is the uosc of folder $1 exactly the pinned one, as hikari installed it? Its
# record (read already) says this version and this zip, and lists the hash of
# every file it copied: all of them there, unchanged, not links, and nothing
# else in scripts/uosc; no uosc 4 leftovers. Any doubt: no (it is installed
# again).
uosc_uptodate() {
    local cfg=$1 legacy
    rec_get uosc_version && [ "$REC_VALUE" = "$UOSC_VERSION" ] || return 1
    rec_get uosc_sha256 && [ "$REC_VALUE" = "$(lower "$UOSC_SHA256")" ] || return 1
    for legacy in "${UOSC_LEGACY[@]}"; do
        if [ -e "$cfg/scripts/$legacy" ] || [ -L "$cfg/scripts/$legacy" ]; then return 1; fi
    done
    copy_intact "$cfg" scripts/uosc "${UOSC_FONTS[@]/#/fonts/}"
}

# SUJI_SUMS: "path|sha256" of each file of the verified suji zip that
# install_suji copies (scripts/suji/..., as in the config folder). Empty when a
# name is odd: such a suji is then never taken as up to date.
suji_manifest() {
    local src="$TEMP_DIR/suji" f paths sums i
    SUJI_SUMS=()
    paths=()
    while IFS= read -r f; do paths[${#paths[@]}]=$f; done < <(cd "$src" && find suji -type f -print | LC_ALL=C sort)
    [ "${#paths[@]}" -gt 0 ] || return 0
    for f in "${paths[@]}"; do record_path_ok "scripts/$f" || return 0; done
    sums=()
    while IFS= read -r f; do sums[${#sums[@]}]=$f; done < <(cd "$src" && sha256_list "${paths[@]}")
    [ "${#sums[@]}" = "${#paths[@]}" ] || return 0
    i=0
    while [ "$i" -lt "${#paths[@]}" ]; do
        sum_entry_ok "scripts/${paths[i]}|${sums[i]}" || { SUJI_SUMS=(); return 0; }
        SUJI_SUMS[i]="scripts/${paths[i]}|${sums[i]}"
        i=$((i + 1))
    done
}

# Is the suji of folder $1 exactly the pinned one, as hikari installed it? The
# same checks as uosc_uptodate: its record (read already) says this version
# and this zip and lists the hash of every file it copied, all of them there,
# unchanged, not links, and nothing else in scripts/suji.
suji_uptodate() {
    local cfg=$1
    rec_get suji_version && [ "$REC_VALUE" = "$SUJI_VERSION" ] || return 1
    rec_get suji_sha256 && [ "$REC_VALUE" = "$(lower "$SUJI_SHA256")" ] || return 1
    copy_intact "$cfg" scripts/suji
}

# copy_intact <folder> <dir> [prefix...]: is <dir> (scripts/uosc or
# scripts/suji, relative) exactly what hikari copied there, by the hashes of
# the record read last? Every file it lists under <dir>/ (and under the other
# prefixes: fonts/uosc_) is there, unchanged, not a link, and <dir> holds
# nothing else. The version is not checked: only whether it is hikari's copy.
# Returns 0 (intact), 1 (not: changed, someone else's) or 2 (the record has
# no hashes for it, as one written before hikari 0.8: it cannot tell).
copy_intact() {
    local cfg=$1 dir=$2 e rel p n=0 all=0 pre own
    shift 2
    SUM_PATHS=()
    SUM_WANT=()
    for e in ${REC_SUMS[@]+"${REC_SUMS[@]}"}; do
        rel=${e%%|*}
        own=0
        case $rel in "$dir"/*) own=1; n=$((n + 1)) ;; esac
        for pre in ${1+"$@"}; do case $rel in "$pre"*) own=1 ;; esac; done
        [ "$own" = 1 ] || continue
        all=$((all + 1))
        for p in ${SUM_PATHS[@]+"${SUM_PATHS[@]}"}; do [ "$p" != "$rel" ] || return 1; done
        [ -f "$cfg/$rel" ] && [ ! -L "$cfg/$rel" ] || return 1
        SUM_PATHS[${#SUM_PATHS[@]}]=$rel
        SUM_WANT[${#SUM_WANT[@]}]=${e#*|}
    done
    [ "$all" -gt 0 ] || return 2
    [ "$n" -gt 0 ] && [ -d "$cfg/$dir" ] && [ ! -L "$cfg/$dir" ] || return 1
    [ -z "$(find "$cfg/$dir" ! -type d ! -type f -print 2>/dev/null | head -n 1)" ] || return 1
    [ "$(find "$cfg/$dir" -type f -print 2>/dev/null | wc -l | tr -d ' ')" = "$n" ] || return 1
    sums_match "$cfg"
}

# The "path|sha256" entries of the record read last whose path starts with
# one of the prefixes given (scripts/uosc/, fonts/uosc_...), into PICKED_SUMS.
pick_sums() {
    local e pre
    PICKED_SUMS=()
    for e in ${REC_SUMS[@]+"${REC_SUMS[@]}"}; do
        for pre in "$@"; do
            case ${e%%|*} in "$pre"*) PICKED_SUMS[${#PICKED_SUMS[@]}]=$e; break ;; esac
        done
    done
}

# Is the thumbfast of folder $1 the pinned file, byte for byte?
thumbfast_uptodate() {
    local f="$1/scripts/thumbfast.lua"
    [ -f "$f" ] && [ ! -L "$f" ] && [ "$(sha256_list "$f")" = "$(lower "$THUMBFAST_SHA256")" ]
}

# What the downloads must bring, decided before anything is downloaded or
# touched: USES_UOSC and USES_SUJI (1 when a folder gets that interface, see
# target_interface), NEED_UOSC, NEED_SUJI and NEED_THUMB (1 when such a folder
# lacks it as pinned), NEED_A4K (1 when a folder may install Anime4K) and
# A4K_ALL_UPTODATE (every folder has hikari's Anime4K as pinned already).
plan_downloads() {
    local t cfg
    NEED_UOSC=0
    NEED_SUJI=0
    USES_UOSC=0
    USES_SUJI=0
    NEED_THUMB=0
    NEED_A4K=0
    A4K_ALL_UPTODATE=1
    for t in "${TARGETS[@]}"; do
        cfg=${C_DIR[t]}
        read_record "$cfg" 1 || :
        if [ "$(target_interface)" = suji ]; then
            USES_SUJI=1
            suji_uptodate "$cfg" || NEED_SUJI=1
        else
            USES_UOSC=1
            uosc_uptodate "$cfg" || NEED_UOSC=1
        fi
        thumbfast_uptodate "$cfg" || NEED_THUMB=1
        a4k_plan "$cfg"
        case $PLAN_A4K in
            need) NEED_A4K=1; A4K_ALL_UPTODATE=0 ;;
            uptodate) ;;
            *) A4K_ALL_UPTODATE=0 ;;
        esac
    done
}

# Downloads, checks and extracts Anime4K into A4K_SRC: only the entries named
# like Anime4K_*.glsl at the root of the zip. Done before any folder is touched
# (unless --anime4k no), so nothing is moved before every download is checked.
# A failure is kept in A4K_ERROR: Anime4K is then left out, the rest installed.
get_anime4k() {
    A4K_SRC=''
    A4K_ERROR=''
    A4K_SRC_SUMS=()
    local zip="$TEMP_DIR/anime4k.zip" dest="$TEMP_DIR/anime4k" names name missing='' sums i
    if ! verified_download "$ANIME4K_URL" "$ANIME4K_SHA256" "$zip" Anime4K; then A4K_ERROR=$HIKARI_ERR; return 1; fi
    names=()
    while IFS= read -r name; do
        [[ $name =~ $ANIME4K_PATTERN ]] && names[${#names[@]}]=$name
    done < <(unzip -Z1 "$zip" 2>/dev/null)
    mkdir -p "$dest"
    if [ "${#names[@]}" -gt 0 ]; then unzip -q -o "$zip" "${names[@]}" -d "$dest" >/dev/null 2>&1; fi
    for name in "${ANIME4K_REQUIRED[@]}"; do
        [ -f "$dest/$name" ] || missing="$missing${missing:+, }$name"
    done
    if [ -n "$missing" ]; then A4K_ERROR=$(T anime4k_bad_zip "$missing"); return 1; fi
    A4K_SRC=$dest
    # The hash of each shader, for the record (anime4k_complete).
    names=()
    for name in "$dest"/Anime4K_*.glsl; do
        [ -f "$name" ] || continue
        name=${name##*/}
        [[ $name =~ $ANIME4K_PATTERN ]] && names[${#names[@]}]=$name
    done
    sums=()
    while IFS= read -r name; do sums[${#sums[@]}]=$name; done < <(cd "$dest" && sha256_list "${names[@]}")
    [ "${#sums[@]}" = "${#names[@]}" ] || return 0
    i=0
    while [ "$i" -lt "${#names[@]}" ]; do
        sum_entry_ok "shaders/${names[i]}|${sums[i]}" && A4K_SRC_SUMS[${#A4K_SRC_SUMS[@]}]="shaders/${names[i]}|${sums[i]}"
        i=$((i + 1))
    done
}

# ---------------------------------------------------------------------------
# Detection
# ---------------------------------------------------------------------------

# Replaceable in tests.
hikari_uname() { uname -s; }
hikari_cpu_brand() { sysctl -n machdep.cpu.brand_string 2>/dev/null; }
hikari_lspci() { if command -v lspci >/dev/null 2>&1; then lspci 2>/dev/null; fi; }
hikari_brew() { # path of brew, or nothing
    local b
    for b in "$(command -v brew 2>/dev/null)" /opt/homebrew/bin/brew /usr/local/bin/brew; do
        [ -n "$b" ] && [ -x "$b" ] && { printf '%s' "$b"; return; }
    done
}
hikari_iina() { [ -d /Applications/IINA.app ] || [ -d "$HOME/Applications/IINA.app" ]; }
hikari_flatpak_mpv() {
    [ -d "$HOME/.var/app/io.mpv.Mpv" ] && return 0
    command -v flatpak >/dev/null 2>&1 && flatpak info io.mpv.Mpv >/dev/null 2>&1
}
hikari_snap_mpv() { [ -e /snap/bin/mpv ] || [ -d "$HOME/snap/mpv" ]; }

# Absolute path of the mpv binary (not the Flatpak or Snap one), or nothing.
# On macOS also where Homebrew, MacPorts and mpv.app put it: launched from
# Finder (or Seanime) mpv does not get the shell's PATH.
hikari_find_mpv() {
    local p
    p=$(command -v mpv 2>/dev/null)
    case $p in /snap/*) p='' ;; /*) ;; *) p='' ;; esac
    if [ -n "$p" ] && [ -x "$p" ]; then printf '%s' "$p"; return; fi
    if [ "$OS" = Darwin ]; then
        for p in /opt/homebrew/bin/mpv /usr/local/bin/mpv /opt/local/bin/mpv /Applications/mpv.app/Contents/MacOS/mpv \
            "$HOME/Applications/mpv.app/Contents/MacOS/mpv"; do
            if [ -x "$p" ]; then printf '%s' "$p"; return; fi
        done
    else
        for p in /usr/bin/mpv /usr/local/bin/mpv; do
            if [ -x "$p" ]; then printf '%s' "$p"; return; fi
        done
    fi
}

# Candidates: C_KIND (mpv, flatpak, snap, folder), C_DIR and C_EXE.
add_candidate() {
    local dir i=0
    dir=$(abs_path "$2") || return 0
    while [ "$i" -lt "${#C_DIR[@]}" ]; do
        [ "${C_DIR[i]}" = "$dir" ] && return 0
        i=$((i + 1))
    done
    C_KIND[i]=$1
    C_DIR[i]=$dir
    C_EXE[i]=$3
}

# macOS: $MPV_HOME, or ~/.config/mpv (Homebrew's mpv and mpv.app), or ~/.mpv
# when only that one exists, as mpv does. Linux: the
# same for a native mpv (with $XDG_CONFIG_HOME), plus the Flatpak and Snap
# folders when those are installed.
find_candidates() {
    C_KIND=(); C_DIR=(); C_EXE=()
    local xdg=${XDG_CONFIG_HOME:-$HOME/.config}
    [ "$OS" = Darwin ] && xdg=$HOME/.config
    # mpv still reads the old ~/.mpv while the new folder does not exist.
    local home_dir="$xdg/mpv"
    if [ ! -d "$home_dir" ] && [ -d "$HOME/.mpv" ]; then home_dir=$HOME/.mpv; fi
    if [ "$OS" = Darwin ]; then
        if [ -n "${MPV_HOME:-}" ]; then add_candidate mpv "$MPV_HOME" "$MPV_EXE"; else add_candidate mpv "$home_dir" "$MPV_EXE"; fi
        return 0
    fi
    if [ -n "$MPV_EXE" ] || [ -d "$home_dir" ] || [ -n "${MPV_HOME:-}" ]; then
        if [ -n "${MPV_HOME:-}" ]; then add_candidate mpv "$MPV_HOME" "$MPV_EXE"; else add_candidate mpv "$home_dir" "$MPV_EXE"; fi
    fi
    if hikari_flatpak_mpv; then add_candidate flatpak "$HOME/.var/app/io.mpv.Mpv/config/mpv" ''; fi
    if hikari_snap_mpv; then add_candidate snap "$HOME/snap/mpv/current/.config/mpv" ''; fi
    return 0
}

kind_label() {
    case $1 in
        flatpak) T kind_flatpak ;;
        snap) T kind_snap ;;
        folder) T kind_folder ;;
        *) printf mpv ;;
    esac
}

# Tags of a candidate: installed (version), files without record, read-only, new.
candidate_tags() {
    local dir=${C_DIR[$1]} tags='' f
    if read_record "$dir" 1; then
        rec_get hikari_version
        tags=$(T tag_installed "$(clean_text "$REC_VALUE")")
    elif sosc_present "$dir"; then
        tags=$(T tag_sosc)
    else
        for f in "$dir"/scripts/hikari-*.lua; do
            if [ -f "$f" ]; then tags=$(T tag_manual); break; fi
        done
    fi
    dir_writable "$dir" || tags="$tags${tags:+ }$(T tag_readonly)"
    [ -d "$dir" ] || tags="$tags${tags:+ }$(T tag_new)"
    printf '%s' "$tags"
}

candidate_installed() {
    local f
    [ -f "${C_DIR[$1]}/$RECORD_NAME" ] && return 0
    for f in "${C_DIR[$1]}"/scripts/hikari-*.lua; do [ -f "$f" ] && return 0; done
    sosc_present "${C_DIR[$1]}"

}

# The root folder and the bare home folder are never config folders.
forbidden_target() {
    local p
    p=$(abs_path "$1")
    [ "$p" = / ] && return 0
    [ "$p" = "$(abs_path "$HOME")" ] && return 0
    return 1
}

# False only for a folder that exists, is not empty and shows no sign of mpv.
looks_like_mpv_config() {
    local d=$1 n
    [ -d "$d" ] || return 0
    [ -n "$(ls -A "$d" 2>/dev/null)" ] || return 0
    for n in "${MPV_CONFIG_FILES[@]}"; do [ -f "$d/$n" ] && return 0; done
    for n in "${MPV_CONFIG_DIRS[@]}"; do [ -d "$d/$n" ] && return 0; done
    case $(abs_path "$d") in */mpv) return 0 ;; esac
    return 1
}

# Quality for Anime4K without asking, as the official guide suggests: GPU_NAME
# and GPU_QUALITY (hq or fast). macOS: Apple M Pro, Max and Ultra -> hq; the
# base M chips and Intel Macs -> fast. Linux: a dedicated NVIDIA or AMD card
# (lspci) -> hq; Intel, others or no lspci -> fast.
gpu_detect() {
    GPU_NAME=''
    GPU_QUALITY=fast
    if [ "$OS" = Darwin ]; then
        GPU_NAME=$(hikari_cpu_brand)
        trim "$GPU_NAME"
        GPU_NAME=$TRIMMED
        local re='^Apple[[:space:]]+M[0-9]+[[:space:]]+(Pro|Max|Ultra)([[:space:]]|$)'
        [[ $GPU_NAME =~ $re ]] && GPU_QUALITY=hq
        return 0
    fi
    local line name first='' lines
    lines=$(hikari_lspci | grep -iE 'vga|3d controller|display controller')
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        name=${line#*: }
        [ -n "$first" ] || first=$name
        if printf '%s' "$name" | grep -qi 'nvidia'; then GPU_NAME=$name; GPU_QUALITY=hq; return 0; fi
        if printf '%s' "$name" | grep -qiE '(AMD|ATI).*(Navi|Radeon RX|Vega (56|64)|Radeon VII)'; then
            GPU_NAME=$name; GPU_QUALITY=hq; return 0
        fi
    done <<EOF
$lines
EOF
    GPU_NAME=$first
}

# ---------------------------------------------------------------------------
# Anime4K
# ---------------------------------------------------------------------------

is_own_shader() { record_path_ok "$1" && [[ $1 =~ ^shaders/Anime4K_[A-Za-z0-9_]+\.glsl$ ]]; }

# Anime4K_*.glsl files in shaders/ that hikari did not put there (MANUAL_A4K);
# own shaders are in OWN (record paths).
find_manual_anime4k() {
    MANUAL_A4K=()
    local f name o mine
    for f in "$1/$SHADERS_DIR"/*; do
        [ -f "$f" ] || continue
        name=${f##*/}
        [[ $name =~ $ANIME4K_PATTERN ]] || continue
        mine=0
        for o in ${OWN[@]+"${OWN[@]}"}; do [ "$o" = "shaders/$name" ] && { mine=1; break; }; done
        [ "$mine" = 1 ] || MANUAL_A4K[${#MANUAL_A4K[@]}]=$f
    done
}

# Is hikari's Anime4K in folder $1 exactly the pinned one? The record says
# this version and this zip, every required shader is recorded as hikari's
# (OWN), and every shader of hikari's is there, not a link, with the hash the
# record has for it (A4K_OLD_SUMS). Uses A4K_VERSION and A4K_ZIP_SHA.
anime4k_complete() {
    local cfg=$1 name o found e want
    [ "$A4K_VERSION" = "$ANIME4K_VERSION" ] || return 1
    [ "$A4K_ZIP_SHA" = "$(lower "$ANIME4K_SHA256")" ] || return 1
    for name in "${ANIME4K_REQUIRED[@]}"; do
        found=0
        for o in ${OWN[@]+"${OWN[@]}"}; do [ "$o" = "shaders/$name" ] && { found=1; break; }; done
        [ "$found" = 1 ] && [ -f "$cfg/$SHADERS_DIR/$name" ] || return 1
    done
    SUM_PATHS=()
    SUM_WANT=()
    for o in ${OWN[@]+"${OWN[@]}"}; do
        want=''
        for e in ${A4K_OLD_SUMS[@]+"${A4K_OLD_SUMS[@]}"}; do [ "${e%%|*}" = "$o" ] && want=${e#*|}; done
        [ -n "$want" ] && [ -f "$cfg/$o" ] && [ ! -L "$cfg/$o" ] || return 1
        SUM_PATHS[${#SUM_PATHS[@]}]=$o
        SUM_WANT[${#SUM_WANT[@]}]=$want
    done
    sums_match "$cfg"
}

# Before any download: may folder $1 need the Anime4K zip? The same choices as
# anime4k_step, without asking (its record read already): PLAN_A4K is need
# (it may install it, or will ask), uptodate (hikari's, exactly as pinned) or
# none (--anime4k no, AnimeJaNai, one installed by hand that stays, or a "no"
# that --yes or no terminal keeps).
a4k_plan() {
    local cfg=$1 prev='' f
    PLAN_A4K=none
    [ "$OPT_ANIME4K" != no ] || return 0
    for f in "$cfg"/scripts/animejanai*.lua; do [ -f "$f" ] && return 0; done
    rec_get anime4k && prev=$REC_VALUE
    a4k_load_record
    find_manual_anime4k "$cfg"
    if [ "${#MANUAL_A4K[@]}" -gt 0 ]; then
        if [ "$OPT_ANIME4K" = yes ]; then PLAN_A4K=need
        elif [ "$prev" != manual ] && [ "$NONINTERACTIVE" != 1 ]; then PLAN_A4K=need; fi
    elif [ "$prev" = hikari ] && [ "${#OWN[@]}" -gt 0 ]; then
        if anime4k_complete "$cfg"; then PLAN_A4K=uptodate; else PLAN_A4K=need; fi
    elif [ "$OPT_ANIME4K" = yes ] || [ "$NONINTERACTIVE" != 1 ] || [ "$prev" != declined ]; then
        PLAN_A4K=need
    fi
}

# From the record read last: OWN (hikari's shaders), A4K_VERSION, A4K_ZIP_SHA
# and A4K_OLD_SUMS (the recorded hashes of OWN).
a4k_load_record() {
    local f e
    OWN=()
    for f in ${REC_FILES[@]+"${REC_FILES[@]}"}; do is_own_shader "$f" && OWN[${#OWN[@]}]=$f; done
    A4K_VERSION=''
    rec_get anime4k_version && A4K_VERSION=$REC_VALUE
    A4K_ZIP_SHA=''
    rec_get anime4k_sha256 && A4K_ZIP_SHA=$REC_VALUE
    A4K_OLD_SUMS=()
    for e in ${REC_SUMS[@]+"${REC_SUMS[@]}"}; do
        for f in ${OWN[@]+"${OWN[@]}"}; do
            if [ "${e%%|*}" = "$f" ]; then A4K_OLD_SUMS[${#A4K_OLD_SUMS[@]}]=$e; break; fi
        done
    done
}

# input.conf line binding Ctrl+0..Ctrl+6 to something that changes
# glsl-shaders, as Anime4K's templates do (CTRL+1 and Ctrl+1 alike).
anime4k_key_line() {
    split_binding "$1" || return 1
    case $(norm_key "$LINE_KEY") in ctrl+[0-6]) ;; *) return 1 ;; esac
    case $LINE_CMD in *glsl-shaders*) return 0 ;; esac
    return 1
}
anime4k_conf_line() { [[ $1 =~ $ANIME4K_CONF_RE ]]; }
osc_off_line() {
    local re='^[[:space:]]*(osc[[:space:]]*=[[:space:]]*"?(no|false)"?|no-osc)[[:space:]]*(#.*)?$'
    [[ $1 =~ $re ]]
}

# Indexes (FOUND) of the lines of the loaded file, outside the hikari block, for
# which the test function $2 is true.
find_lines() {
    local i=0
    FOUND=()
    find_block "$1" || return 1
    while [ "$i" -lt "$F_COUNT" ]; do
        if outside_block "$i" && "$2" "${F_LINE[i]}"; then FOUND[${#FOUND[@]}]=$i; fi
        i=$((i + 1))
    done
}

# comment_lines <path> <record key> <name> <test>: turns off (with the hikari
# prefix) the lines of FOUND, after adding them to the record; lines that could
# not be read back from the record are left on. Appends to COMMENTED_OUT.
comment_lines() {
    local path=$1 key=$2 i t entries c known
    entries=()
    load_file "$path"
    for i in ${FOUND[@]+"${FOUND[@]}"}; do
        trim "${F_LINE[i]}"
        t=$TRIMMED
        recordable_line "$t" || continue
        known=0
        for c in ${COMMENTED_OUT[@]+"${COMMENTED_OUT[@]}"}; do [ "$c" = "$t" ] && { known=1; break; }; done
        if [ "$known" = 0 ]; then
            COMMENTED_OUT[${#COMMENTED_OUT[@]}]=$t
            entries[${#entries[@]}]="$key=$t"
        fi
        F_LINE[i]="$COMMENT_PREFIX${F_LINE[i]}"
    done
    add_record_entries "$CFG" ${entries[@]+"${entries[@]}"} || return 1
    save_file "$path"
}

# Lines (FOUND) that hikari turned off outside the block and recorded (the list
# after $3), still there with the prefix and still passing $2.
find_commented() {
    local name=$1 test=$2 i=0 rest r
    shift 2
    FOUND=()
    find_block "$name" || return 1
    while [ "$i" -lt "$F_COUNT" ]; do
        if outside_block "$i"; then
            case ${F_LINE[i]} in
                "$COMMENT_PREFIX"*)
                    rest=${F_LINE[i]#"$COMMENT_PREFIX"}
                    trim "$rest"
                    for r in ${1+"$@"}; do
                        if [ "$r" = "$TRIMMED" ] && "$test" "$rest"; then FOUND[${#FOUND[@]}]=$i; break; fi
                    done
                    ;;
            esac
        fi
        i=$((i + 1))
    done
}

uncomment_found() { # on the loaded file
    local i
    for i in ${FOUND[@]+"${FOUND[@]}"}; do F_LINE[i]=${F_LINE[i]#"$COMMENT_PREFIX"}; done
}

# Moves an Anime4K shader installed by hand into shaders-desactivados, after
# adding it to the record. Appends "moved|original" to A4K_MOVED. Prints
# nothing: the caller sums them up in one line.
move_shader_aside() {
    local p=$1 rel name dest destrel
    rel=$(rel_path "$p" "$CFG")
    name=${p##*/}
    mkdir -p "$CFG/$SHADERS_DISABLED_DIR" || return 1
    dest="$CFG/$SHADERS_DISABLED_DIR/$name"
    [ ! -e "$dest" ] || dest="$CFG/$SHADERS_DISABLED_DIR/${name%.glsl}-$STAMP.glsl"
    destrel=$(rel_path "$dest" "$CFG")
    add_record_entries "$CFG" "a4k_moved=$destrel|$rel" || return 1
    mv "$p" "$dest" || return 1
    A4K_MOVED[${#A4K_MOVED[@]}]="$destrel|$rel"
}

# Decides what to do with Anime4K in the folder and does it. Sets A4K_STATE
# (hikari: installed and managed by hikari; declined; failed: the download or its
# check failed, asked again next time; manual: one installed by hand left
# alone; animejanai), A4K_FILES (record paths of hikari's shaders), A4K_MOVED,
# A4K_COMMENTED, A4K_COMMENTED_MPV, A4K_VERSION, A4K_ZIP_SHA and A4K_SUMS (the
# zip and the hashes of A4K_FILES, for the record) and A4K_FRESH (hikari
# installed it in this run and it was not hikari's before). Uses the record
# read by install_steps.
anime4k_step() {
    local prev='' choice=$OPT_ANIME4K take_over=0 update=0 keep_manual install f
    A4K_FRESH=0
    rec_get anime4k && prev=$REC_VALUE
    a4k_load_record
    A4K_SUMS=(${A4K_OLD_SUMS[@]+"${A4K_OLD_SUMS[@]}"})
    A4K_FILES=(${OWN[@]+"${OWN[@]}"})
    A4K_MOVED=(${OLD_MOVED[@]+"${OLD_MOVED[@]}"})
    A4K_COMMENTED=(${OLD_COMMENTED[@]+"${OLD_COMMENTED[@]}"})
    A4K_COMMENTED_MPV=(${OLD_COMMENTED_MPV[@]+"${OLD_COMMENTED_MPV[@]}"})

    for f in "$CFG"/scripts/animejanai*.lua; do
        if [ -f "$f" ]; then notice "$(T anime4k_animejanai)"; A4K_STATE=animejanai; return 0; fi
    done

    find_manual_anime4k "$CFG"
    if [ "${#MANUAL_A4K[@]}" -gt 0 ]; then
        warn "$(T anime4k_manual "$SHADERS_DIR" "${#MANUAL_A4K[@]}")"
        keep_manual=1
        if [ "$choice" = yes ]; then keep_manual=0
        elif [ "$choice" != no ] && [ "$prev" != manual ]; then
            confirm "$(T anime4k_manage "$SHADERS_DISABLED_DIR")" no && keep_manual=0
        fi
        if [ "$keep_manual" = 1 ]; then
            warn "$(T anime4k_manual_kept)"
            A4K_STATE=manual
            return 0
        fi
        take_over=1
    elif [ "$prev" = hikari ] && [ "${#OWN[@]}" -gt 0 ]; then
        update=1
        if [ "$choice" = no ]; then detail "$(T anime4k_kept)"; A4K_STATE=hikari; return 0; fi
        if anime4k_complete "$CFG"; then
            detail "$(T anime4k_uptodate "$ANIME4K_VERSION")"
            A4K_STATE=hikari
            return 0
        fi
    else
        install=1
        [ "$choice" = no ] && install=0
        if [ -z "$choice" ]; then
            # Only when it is really asked (always in verbose mode).
            if [ "$VERBOSE" = 1 ] || [ "$NONINTERACTIVE" != 1 ]; then say "$(T anime4k_intro)"; fi
            local def=yes
            [ "$prev" = declined ] && def=no
            confirm "$(T anime4k_confirm)" "$def" || install=0
        fi
        if [ "$install" = 0 ]; then
            detail "$(T anime4k_declined)"
            A4K_STATE=declined
            return 0
        fi
    fi

    # Anime4K was downloaded and checked before anything was touched. If that
    # failed, the rest of hikari is still installed: an earlier copy of hikari's
    # stays, and otherwise Anime4K is left out and offered again.
    if [ -z "$A4K_SRC" ]; then
        warn "$(T anime4k_failed "${A4K_ERROR:-?}")"
        if [ "$update" = 1 ]; then A4K_STATE=hikari; else A4K_STATE=failed; fi
        return 0
    fi

    local answer
    if [ "$take_over" = 1 ]; then
        for f in "${MANUAL_A4K[@]}"; do move_shader_aside "$f" || return 1; done
        detail "$(T shaders_moved "${#MANUAL_A4K[@]}" "$SHADERS_DISABLED_DIR")"
        if [ -f "$CFG/input.conf" ]; then
            load_file "$CFG/input.conf"
            find_lines input.conf anime4k_key_line || return 1
            if [ "${#FOUND[@]}" -gt 0 ]; then
                warn "$(T anime4k_keys_found)"
                for f in "${FOUND[@]}"; do trim "${F_LINE[f]}"; warn "  $TRIMMED"; done
                answer=1
                if [ "$choice" = yes ] || confirm "$(T anime4k_comment)" yes; then answer=0; fi
                if [ "$answer" = 0 ]; then
                    COMMENTED_OUT=(${A4K_COMMENTED[@]+"${A4K_COMMENTED[@]}"})
                    comment_lines "$CFG/input.conf" a4k_commented || return 1
                    A4K_COMMENTED=(${COMMENTED_OUT[@]+"${COMMENTED_OUT[@]}"})
                    detail "$(T anime4k_commented "${#FOUND[@]}")"
                fi
            fi
        fi
    fi

    # An Anime4K line in mpv.conf (Anime4K's templates have one, and so do
    # profiles that pick a mode by height) would keep a mode on even with
    # "Apagado", now that the shaders are there. Asked when hikari starts
    # managing Anime4K, not on updates.
    if [ "$update" = 0 ] && [ -f "$CFG/mpv.conf" ]; then
        load_file "$CFG/mpv.conf"
        find_lines mpv.conf anime4k_conf_line || return 1
        if [ "${#FOUND[@]}" -gt 0 ]; then
            warn "$(T anime4k_conf_found)"
            for f in "${FOUND[@]}"; do trim "${F_LINE[f]}"; warn "  $TRIMMED"; done
            answer=1
            if [ "$choice" = yes ] || confirm "$(T anime4k_conf_comment)" yes; then answer=0; fi
            if [ "$answer" = 0 ]; then
                COMMENTED_OUT=(${A4K_COMMENTED_MPV[@]+"${A4K_COMMENTED_MPV[@]}"})
                comment_lines "$CFG/mpv.conf" a4k_commented_mpv || return 1
                A4K_COMMENTED_MPV=(${COMMENTED_OUT[@]+"${COMMENTED_OUT[@]}"})
                detail "$(T anime4k_conf_commented "${#FOUND[@]}")"
            fi
        fi
    fi

    # Copy hikari's shaders, recording the new ones first.
    local files entries known o name
    files=()
    entries=()
    for f in "$A4K_SRC"/Anime4K_*.glsl; do
        [ -f "$f" ] || continue
        name=${f##*/}
        [[ $name =~ $ANIME4K_PATTERN ]] || continue
        files[${#files[@]}]="shaders/$name"
        known=0
        for o in ${OWN[@]+"${OWN[@]}"}; do [ "$o" = "shaders/$name" ] && { known=1; break; }; done
        [ "$known" = 1 ] || entries[${#entries[@]}]="file=shaders/$name"
    done
    mkdir -p "$CFG/$SHADERS_DIR" || return 1
    add_record_entries "$CFG" ${entries[@]+"${entries[@]}"} || return 1
    for f in "${files[@]}"; do
        rm -f "$CFG/$f"
        cp "$A4K_SRC/${f#shaders/}" "$CFG/$f" || return 1
    done
    # Files of an earlier Anime4K of hikari's that this one no longer has.
    for o in ${OWN[@]+"${OWN[@]}"}; do
        known=0
        for f in "${files[@]}"; do [ "$f" = "$o" ] && { known=1; break; }; done
        if [ "$known" = 0 ] && [ -f "$CFG/$o" ]; then remove_item "$CFG/$o" "$CFG" || return 1; fi
    done
    detail_ok "$(T anime4k_done "$ANIME4K_VERSION" "${#files[@]}" "$SHADERS_DIR")"
    A4K_STATE=hikari
    A4K_FILES=("${files[@]}")
    A4K_VERSION=$ANIME4K_VERSION
    A4K_ZIP_SHA=$(lower "$ANIME4K_SHA256")
    A4K_SUMS=()
    for f in "${files[@]}"; do
        for o in ${A4K_SRC_SUMS[@]+"${A4K_SRC_SUMS[@]}"}; do
            if [ "${o%%|*}" = "$f" ]; then A4K_SUMS[${#A4K_SUMS[@]}]=$o; break; fi
        done
    done
    [ "$update" = 1 ] || A4K_FRESH=1
    return 0
}

# Writes hikari-upscale.conf with mode $1 (off or auto) and the quality of the
# graphics card when it is missing, or always when $2 = 1 (hikari has just
# installed Anime4K here: it starts in "Automático"). Otherwise an existing one
# holds the user's choice and is kept. $3 = 1: say which card was found.
init_upscale_conf() {
    local mode=$1 overwrite=$2 announce=$3 path="$CFG/$UPSCALE_CONF"
    if [ "$overwrite" != 1 ] && [ -f "$path" ]; then
        detail "$(T kept_user_file "$UPSCALE_CONF")"
        return 0
    fi
    gpu_detect
    upscale_conf_text "$GPU_QUALITY" "$mode" | write_file "$path" || return 1
    if [ "$announce" = 1 ]; then
        local name=$GPU_NAME
        [ -n "$name" ] || name=$(T gpu_unknown)
        detail "$(T gpu_line "$name" "$(T "quality_$GPU_QUALITY")")"
    fi
}

upscale_conf_text() { # <quality> <mode>: what hikari-upscale.lua writes for them
    local q=$1 m=$2
    case $q in hq | fast) ;; *) q=fast ;; esac
    case $m in off | auto) ;; *) m=off ;; esac
    # shellcheck disable=SC2059 # the format is the constant above.
    printf "$UPSCALE_CONF_FORMAT" "$m" "$q" "$m" "$q"
}

# hikari-language.conf for a language code, byte for byte what
# hikari-language.lua writes for it (the tests compare both). uosc gets the
# same language, without the region of a variant (uosc has none); zh-HK also
# by the path of its file (uosc looks for it in lower case, which a
# case-sensitive file system does not find).
language_conf_text() {
    local code=$1 uosc c ok=0
    for c in "${MPV_LANGUAGES[@]}"; do [ "$c" = "$code" ] && ok=1; done
    [ "$ok" = 1 ] || code=en
    case $code in
        en) uosc=en ;;
        zh-HK) uosc='~~/scripts/uosc/intl/zh-HK.json,zh-HK,en' ;;
        es-* | pt-*) uosc="${code%%-*},en" ;;
        *) uosc="$code,en" ;;
    esac
    printf '# Generated by hikari-language.lua. Language: %s\nscript-opts-append=hikari-language=%s\nscript-opts-append=uosc-languages=%s\n' \
        "$code" "$code" "$uosc"
}

# Writes hikari-language.conf with the system language when it holds no
# choice yet: missing, or the copy that comes with the hikari files (only
# comments). One with a hikari-language= line is the user's and is kept.
init_language_conf() {
    local path="$CFG/$LANGUAGE_CONF" code
    if [ -f "$path" ] && grep -q '^script-opts-append=hikari-language=' "$path"; then
        detail "$(T kept_user_file "$LANGUAGE_CONF")"
        return 0
    fi
    code=$(hikari_mpv_language)
    language_conf_text "$code" | write_file "$path" || return 1
    detail "$(T language_set "$code")"
}

# The option a line of mpv.conf sets into CONF_OPTION, in the form
# update_video_conf compares (as Get-HikariConfOption in hikari.ps1): lower
# case, without a leading -- or no- or a list suffix (sub-file-paths-append
# is sub-file-paths). Fails for an empty line, a comment or a [profile] header.
conf_option() {
    local re='^[[:space:]]*(--)?([A-Za-z0-9][A-Za-z0-9_-]*)([[:space:]]*[=#]|[[:space:]]|$)' name
    CONF_OPTION=''
    [[ $1 =~ $re ]] || return 1
    name=${BASH_REMATCH[2]}
    case $name in *[A-Z]*) name=$(lower "$name") ;; esac
    name=${name#no-}
    case $name in
        *-append | *-add | *-set | *-pre | *-clr | *-remove | *-del | *-toggle) name=${name%-*} ;;
    esac
    CONF_OPTION=$name
}

# Turns off, in hikari-video.conf, each setting that the user's mpv.conf also
# sets at the top level (outside the hikari block, and outside any [profile]
# but [default]): the hikari block, with the include of hikari-video.conf, is
# the last thing in mpv.conf, and in mpv the last line for an option wins, so
# without this the user's own line would lose. Such a line gets
# VIDEO_OFF_PREFIX in front (nothing is deleted); one with that prefix whose
# option the user no longer sets gets it back without the prefix (only hikari
# writes that prefix). A list append of hikari's (sub-file-paths-append) is
# never turned off: it adds to the user's list, it does not replace it. The
# first line of either file is read without its BOM, as mpv reads it (and the
# BOM is kept). As Update-HikariVideoConf in hikari.ps1. Runs on every install
# and update (a later line of the user's is found on the next one).
update_video_conf() {
    local path="$CFG/$VIDEO_CONF" own=' ' in_profile=0 changed=0 i=0 line bom setting off mine
    [ -f "$path" ] || return 0
    load_file "$CFG/mpv.conf"
    find_block mpv.conf || return 1
    while [ "$i" -lt "$F_COUNT" ]; do
        if outside_block "$i"; then
            line=${F_LINE[i]}
            [ "$i" != 0 ] || line=${line#$'\357\273\277'}
            if profile_header "$line"; then
                in_profile=1
                if [ "$PROFILE_NAME" = default ] || [ -z "$PROFILE_NAME" ]; then in_profile=0; fi
            elif [ "$in_profile" = 0 ] && conf_option "$line"; then
                own="$own$CONF_OPTION "
            fi
        fi
        i=$((i + 1))
    done
    load_file "$path"
    i=0
    while [ "$i" -lt "$F_COUNT" ]; do
        line=${F_LINE[i]}
        bom=''
        if [ "$i" = 0 ] && [ "${line#$'\357\273\277'}" != "$line" ]; then bom=$'\357\273\277'; line=${line#"$bom"}; fi
        trim "$line"
        setting=$TRIMMED
        off=0
        case $setting in "$VIDEO_OFF_PREFIX"*) off=1; setting=${setting#"$VIDEO_OFF_PREFIX"} ;; esac
        if conf_option "$setting"; then
            mine=0
            case $own in *" $CONF_OPTION "*) mine=1 ;; esac
            [[ $setting =~ ^[[:space:]]*(--)?[A-Za-z0-9_-]+-[Aa][Pp][Pp][Ee][Nn][Dd][[:space:]]*= ]] && mine=0
            if [ "$mine" = 1 ] && [ "$off" = 0 ]; then
                detail "$(T video_setting_off "$VIDEO_CONF" "$setting")"
                F_LINE[i]=$bom$VIDEO_OFF_PREFIX$setting
                changed=1
            elif [ "$off" = 1 ] && [ "$mine" = 0 ]; then
                detail "$(T video_setting_on "$VIDEO_CONF" "$setting")"
                F_LINE[i]=$bom$setting
                changed=1
            fi
        fi
        i=$((i + 1))
    done
    [ "$changed" = 0 ] || save_file "$path"
}

# ---------------------------------------------------------------------------
# Migration from sosc (the name of hikari until v0.3.0)
# ---------------------------------------------------------------------------

# Is there anything of sosc in folder $1? Its record, scripts, options, choice
# files or managed blocks.
sosc_present() {
    local d=$1 f n
    [ -e "$d/$SOSC_RECORD" ] && return 0
    sosc_installed_files "$d"
    for f in ${SOSC_FILES[@]+"${SOSC_FILES[@]}"}; do
        if [ -f "$f" ] || [ -L "$f" ]; then return 0; fi
    done
    for n in "${SOSC_CHOICES[@]}"; do [ -f "$d/sosc-$n.conf" ] && return 0; done
    for f in mpv.conf input.conf; do
        [ -f "$d/$f" ] && grep -qF -- "$SOSC_BLOCK_BEGIN" "$d/$f" && return 0
    done
    return 1
}

# The paths in folder $1 of the scripts and options sosc 0.3.0 installed, into
# SOSC_FILES (whether they are there or not).
sosc_installed_files() {
    local n
    SOSC_FILES=()
    for n in "${SOSC_LUA_FILES[@]}"; do SOSC_FILES[${#SOSC_FILES[@]}]="$1/scripts/sosc-$n.lua"; done
    for n in "${SOSC_CONF_FILES[@]}"; do SOSC_FILES[${#SOSC_FILES[@]}]="$1/script-opts/sosc-$n.conf"; done
}

# $1 with the names of sosc's scripts, options and files changed to hikari's
# (sosc_palettes/open-menu, script-message-to sosc_upscale, sosc-subs.conf,
# sosc-update-enabled=...), into SOSC_CONVERTED. Only whole names: at the start
# of the line or after a character that is not a letter, digit, _ or - (so
# mysosc_skipper stays as it is).
sosc_convert() {
    local rest=$1 out='' before after n hit
    while :; do
        case $rest in *sosc*) ;; *) break ;; esac
        before=${rest%%sosc*}
        after=${rest#*sosc}
        out=$out$before
        hit=0
        case ${out: -1} in
            [ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-]) ;;
            *)
                for n in "${SOSC_SCRIPTS[@]}"; do
                    case $after in "_$n"* | "-$n"*) hit=1; break ;; esac
                done
                ;;
        esac
        if [ "$hit" = 1 ]; then out=${out}hikari; else out=${out}sosc; fi
        rest=$after
    done
    SOSC_CONVERTED=$out$rest
}

# read_record for sosc's record (quiet: it is checked like hikari's own).
sosc_read_record() { local RECORD_NAME=$SOSC_RECORD; read_record "$CFG" 1; }

# find_block and remove_block for sosc's markers (the loaded file).
sosc_find_block() { local BLOCK_BEGIN=$SOSC_BLOCK_BEGIN BLOCK_END=$SOSC_BLOCK_END; find_block "$1 (sosc)"; }
sosc_remove_block() { local BLOCK_BEGIN=$SOSC_BLOCK_BEGIN BLOCK_END=$SOSC_BLOCK_END; remove_block "$1 (sosc)" 0; }

# Checks the blocks of mpv.conf and input.conf before anything is changed.
sosc_check_blocks() {
    local name
    for name in mpv.conf input.conf; do
        [ -f "$CFG/$name" ] || continue
        load_file "$CFG/$name"
        find_block "$name" || return 1
        sosc_find_block "$name" || return 1
    done
}

# sosc_migrate_file <name> <recorded lines...>: in mpv.conf or input.conf, the
# sosc block becomes the hikari block, in the same place (or goes, when there
# is a hikari block already); the lines sosc turned off and recorded get the
# hikari prefix, so uninstalling hikari turns them back on; and lines of the
# user's own that use sosc's names are changed to hikari's, one warning each.
sosc_migrate_file() {
    local name=$1 path="$CFG/$1" i line rest r changed=0 known
    shift
    [ -f "$path" ] || return 0
    load_file "$path"
    find_block "$name" || return 1
    local hikari_block=$BLOCK_BEGIN_AT
    sosc_find_block "$name" || return 1
    if [ "$BLOCK_BEGIN_AT" -ge 0 ]; then
        if [ "$hikari_block" -ge 0 ]; then
            sosc_remove_block "$name" || return 1
        else
            F_LINE[BLOCK_BEGIN_AT]=$BLOCK_BEGIN
            F_LINE[BLOCK_END_AT]=$BLOCK_END
        fi
        changed=1
    fi
    find_block "$name" || return 1
    i=0
    while [ "$i" -lt "$F_COUNT" ]; do
        if outside_block "$i"; then
            line=${F_LINE[i]}
            case $line in
                "$SOSC_COMMENT_PREFIX"*)
                    rest=${line#"$SOSC_COMMENT_PREFIX"}
                    trim "$rest"
                    known=0
                    for r in ${1+"$@"}; do [ "$r" = "$TRIMMED" ] && { known=1; break; }; done
                    if [ "$known" = 1 ]; then F_LINE[i]="$COMMENT_PREFIX$rest"; changed=1; fi
                    ;;
                *)
                    trim "$line"
                    case $TRIMMED in
                        '' | '#'*) ;;
                        *)
                            sosc_convert "$line"
                            if [ "$SOSC_CONVERTED" != "$line" ]; then
                                F_LINE[i]=$SOSC_CONVERTED
                                changed=1
                                trim "$SOSC_CONVERTED"
                                # Control characters of the line are not sent to the terminal.
                                warn "$(T sosc_line_changed "$name" "${TRIMMED//[[:cntrl:]]/}")"
                            fi
                            ;;
                    esac
                    ;;
            esac
        fi
        i=$((i + 1))
    done
    [ "$changed" = 0 ] || save_file "$path"
}

# Carries an installation of sosc in $CFG over to hikari, after the backup and
# before anything else. The record of sosc becomes the record of hikari (what
# sosc set aside, turned off or found there before it), so uninstalling hikari
# puts everything back as it was before sosc; sosc's choices are kept under
# hikari's names; then everything of sosc goes. Each step can run again: a
# migration cut short is finished by the next run. Old sosc backups are left
# alone (hikari's rotation only counts its own).
migrate_sosc() {
    local f n old new i key value count=0
    sosc_present "$CFG" || return 0
    notice "$(T sosc_found)"
    sosc_check_blocks || return 1

    # What sosc recorded (an empty record without a file).
    local has_rec=0 s_keys s_vals s_files s_disabled s_broken s_moved s_commented s_commented_mpv
    s_keys=(); s_vals=(); s_files=(); s_disabled=(); s_broken=(); s_moved=(); s_commented=(); s_commented_mpv=()
    if [ -f "$CFG/$SOSC_RECORD" ]; then
        if sosc_read_record; then
            has_rec=1
            s_keys=(${REC_KEYS[@]+"${REC_KEYS[@]}"}); s_vals=(${REC_VALS[@]+"${REC_VALS[@]}"})
            s_files=(${REC_FILES[@]+"${REC_FILES[@]}"}); s_disabled=(${REC_DISABLED[@]+"${REC_DISABLED[@]}"})
            s_broken=(${REC_BROKEN[@]+"${REC_BROKEN[@]}"}); s_moved=(${REC_MOVED[@]+"${REC_MOVED[@]}"})
            s_commented=(${REC_COMMENTED[@]+"${REC_COMMENTED[@]}"}); s_commented_mpv=(${REC_COMMENTED_MPV[@]+"${REC_COMMENTED_MPV[@]}"})
        fi
    fi

    sosc_migrate_file mpv.conf ${s_commented_mpv[@]+"${s_commented_mpv[@]}"} || return 1
    sosc_migrate_file input.conf ${s_commented[@]+"${s_commented[@]}"} || return 1

    # The user's choices, with their keys under hikari's names.
    for n in "${SOSC_CHOICES[@]}"; do
        old="$CFG/sosc-$n.conf"
        new="$CFG/hikari-$n.conf"
        [ -f "$old" ] || continue
        if [ ! -e "$new" ] && [ ! -L "$new" ]; then
            load_file "$old"
            i=0
            while [ "$i" -lt "$F_COUNT" ]; do
                sosc_convert "${F_LINE[i]}"
                F_LINE[i]=$SOSC_CONVERTED
                i=$((i + 1))
            done
            save_file "$new" || return 1
            detail "$(T sosc_choice_moved "sosc-$n.conf" "hikari-$n.conf")"
        fi
        remove_item "$old" "$CFG" || return 1
    done

    # The user's uosc.conf and thumbfast.conf from before sosc.
    # Nothing is moved through a symbolic link (it could lead out of the folder):
    # with one in the way, sosc-originales is left as it is.
    if [ -d "$CFG/$SOSC_ORIGINALS_DIR" ] && [ ! -L "$CFG/$SOSC_ORIGINALS_DIR" ]; then
        if [ ! -e "$CFG/$ORIGINALS_DIR" ] && [ ! -L "$CFG/$ORIGINALS_DIR" ]; then
            mv "$CFG/$SOSC_ORIGINALS_DIR" "$CFG/$ORIGINALS_DIR" || return 1
        elif [ -L "$CFG/$SOSC_ORIGINALS_DIR/script-opts" ]; then
            warn "$(T sosc_link_left "$(clean_text "$CFG/$SOSC_ORIGINALS_DIR/script-opts")")"
        elif [ -L "$CFG/$ORIGINALS_DIR" ]; then
            warn "$(T sosc_link_left "$(clean_text "$CFG/$ORIGINALS_DIR")")"
        elif [ -L "$CFG/$ORIGINALS_DIR/script-opts" ]; then
            warn "$(T sosc_link_left "$(clean_text "$CFG/$ORIGINALS_DIR/script-opts")")"
        else
            for f in "$CFG/$SOSC_ORIGINALS_DIR"/script-opts/*; do
                [ -L "$f" ] && continue
                [ -f "$f" ] || continue
                n=${f##*/}
                if [ ! -e "$CFG/$ORIGINALS_DIR/script-opts/$n" ] && [ ! -L "$CFG/$ORIGINALS_DIR/script-opts/$n" ]; then
                    mkdir -p "$CFG/$ORIGINALS_DIR/script-opts" || return 1
                    mv "$f" "$CFG/$ORIGINALS_DIR/script-opts/$n" || return 1
                fi
            done
            remove_item "$CFG/$SOSC_ORIGINALS_DIR" "$CFG" || return 1
        fi
    fi

    # The record. When hikari has one already (a migration cut short after
    # writing it), that one has everything. Never written through a link
    # (broken or not).
    if [ "$has_rec" = 1 ] && [ -L "$CFG/$RECORD_NAME" ]; then
        warn "$(T sosc_link_left "$(clean_text "$CFG/$RECORD_NAME")")"
    elif [ "$has_rec" = 1 ] && [ ! -e "$CFG/$RECORD_NAME" ]; then
        {
            printf '%s\n' "$RECORD_HEADER"
            i=0
            while [ "$i" -lt "${#s_keys[@]}" ]; do
                key=${s_keys[i]}
                value=${s_vals[i]}
                case $key in
                    sosc_version) key=hikari_version ;;
                    sosc_commit) key=hikari_commit ;;
                    anime4k) [ "$value" = sosc ] && value=hikari ;;
                esac
                printf '%s=%s\n' "$key" "$value"
                i=$((i + 1))
            done
            for f in ${s_disabled[@]+"${s_disabled[@]}"}; do printf 'disabled=%s\n' "$f"; done
            for f in ${s_broken[@]+"${s_broken[@]}"}; do printf 'broken=%s\n' "$f"; done
            for f in ${s_moved[@]+"${s_moved[@]}"}; do printf 'a4k_moved=%s\n' "$f"; done
            for f in ${s_commented[@]+"${s_commented[@]}"}; do printf 'a4k_commented=%s\n' "$f"; done
            for f in ${s_commented_mpv[@]+"${s_commented_mpv[@]}"}; do printf 'a4k_commented_mpv=%s\n' "$f"; done
            for f in ${s_files[@]+"${s_files[@]}"}; do
                case $f in scripts/sosc-* | script-opts/sosc-*) continue ;; esac
                printf 'file=%s\n' "$f"
            done
        } | write_file "$CFG/$RECORD_NAME" || return 1
    fi

    # Everything else of sosc goes (it is all in the backup).
    sosc_installed_files "$CFG"
    for f in ${SOSC_FILES[@]+"${SOSC_FILES[@]}"} "$CFG/$SOSC_UPDATE_STATE" "$CFG/$SOSC_UPDATE_STATE.tmp" "$CFG/$SOSC_RECORD"; do
        if [ -f "$f" ] || [ -L "$f" ]; then remove_item "$f" "$CFG" || return 1; fi
    done
    if [ "$VERBOSE" = 1 ]; then ok "$(T sosc_done)"; else notice "$(T sosc_done)"; fi

    for f in "$CFG"-respaldo-sosc-*; do
        if [ -d "$f" ] && [ ! -L "$f" ]; then count=$((count + 1)); fi
    done
    [ "$count" = 0 ] || notice "$(T sosc_old_backups "$count" "$(clean_text "$CFG")")"
    return 0
}

# ---------------------------------------------------------------------------
# Install steps
# ---------------------------------------------------------------------------

# Copies what the installer may change to <config>-respaldo-hikari-<stamp>, next
# to it (BACKUP; '' when there is nothing to copy). A linked item (dotfiles) is
# copied with what it holds, since the installer writes inside it; links further
# in stay links, and a broken link is skipped. A copy that fails half-way is
# deleted.
make_backup() {
    local cfg=$1 parent name p items kb=0 k base n
    BACKUP=''
    parent=${cfg%/*}
    [ -n "$parent" ] || { HIKARI_ERR=$(T target_root "$cfg"); return 1; }
    items=()
    for name in "${BACKUP_ITEMS[@]}"; do
        p="$cfg/$name"
        [ -e "$p" ] || [ -L "$p" ] || continue
        if [ -L "$p" ] && [ ! -e "$p" ]; then warn "$(T link_skipped "$(clean_text "$p")")"; continue; fi
        items[${#items[@]}]=$name
    done
    [ "${#items[@]}" -gt 0 ] || return 0
    base="$cfg-respaldo-hikari-$STAMP"
    BACKUP=$base
    n=2
    while [ -e "$BACKUP" ] || [ -L "$BACKUP" ]; do BACKUP="$base-$n"; n=$((n + 1)); done
    for name in "${items[@]}"; do
        k=$(du -skH "$cfg/$name" 2>/dev/null | cut -f1)
        kb=$((kb + ${k:-0}))
    done
    detail "$(T backup_size "$((kb / 1024)).$(((kb % 1024) * 10 / 1024))")"
    if ! mkdir "$BACKUP"; then HIKARI_ERR=$BACKUP; BACKUP=''; return 1; fi
    for name in "${items[@]}"; do
        if [ -d "$cfg/$name" ]; then
            # -H: a linked folder (dotfiles) is copied with what it holds, since
            # the installer writes and deletes inside it; links further in stay links.
            cp -pRH "$cfg/$name" "$BACKUP/$name" || { rm -rf "$BACKUP"; HIKARI_ERR=$name; BACKUP=''; return 1; }
        else
            cp -p "$cfg/$name" "$BACKUP/$name" || { rm -rf "$BACKUP"; HIKARI_ERR=$name; BACKUP=''; return 1; }
        fi
    done
    return 0
}

# Keeps the newest BACKUP_KEEP backups of the folder and deletes older ones.
# Only folders named exactly <config>-respaldo-hikari-<stamp>[-n] next to it
# count; links are never touched; the backup from before hikari's first install
# (it holds the mark file, or is the record's first_backup) is never deleted.
prune_backups() {
    local cfg=$1 protect=${2:-} parent leaf d name re list stamp num path kept=0
    parent=${cfg%/*}
    leaf=${cfg##*/}
    [ -d "$parent" ] || return 0
    re='^-respaldo-hikari-([0-9]{8}-[0-9]{6})(-([0-9]+))?$'
    list=''
    for d in "$parent/$leaf"-respaldo-hikari-*; do
        if [ ! -d "$d" ] || [ -L "$d" ]; then continue; fi
        name=${d##*/}
        name=${name#"$leaf"}
        [[ $name =~ $re ]] || continue
        stamp=${BASH_REMATCH[1]}
        num=${BASH_REMATCH[3]:-1}
        list="$list$stamp $num $d"$'\n'
    done
    [ -n "$list" ] || return 0
    while IFS=' ' read -r stamp num path; do
        [ -n "$path" ] || continue
        kept=$((kept + 1))
        [ "$kept" -gt "$BACKUP_KEEP" ] || continue
        [ -n "$protect" ] && [ "$(abs_path "$protect")" = "$(abs_path "$path")" ] && continue
        [ -f "$path/$BACKUP_ORIGINAL_MARK" ] && continue
        if is_inside "$path" "$parent" && rm -rf "$path"; then
            detail "$(T backup_pruned "$(clean_text "$path")")"
        else
            warn "$(T backup_prune_failed "$(clean_text "$path")")"
        fi
    done <<EOF
$(printf '%s' "$list" | sort -k1,1r -k2,2nr)
EOF
}

# Is there a backup of this folder, other than $2, marked as the original?
other_original_backup() {
    local d
    for d in "$1"-respaldo-hikari-*; do
        [ -d "$d" ] && [ ! -L "$d" ] && [ "$d" != "$2" ] && [ -f "$d/$BACKUP_ORIGINAL_MARK" ] && return 0
    done
    return 1
}

# Conflicting interfaces (CONFLICTS: paths), as install/hikari.ps1.
find_conflicts() {
    local cfg=$1 f name pat stem names
    CONFLICTS=()
    names=()
    shopt -s nocasematch
    for f in "$cfg"/scripts/*; do
        [ -f "$f" ] || continue
        name=${f##*/}
        for pat in "${CONFLICT_PATTERNS[@]}"; do
            # shellcheck disable=SC2053 # $pat is a glob on purpose.
            if [[ $name == $pat ]]; then CONFLICTS[${#CONFLICTS[@]}]=$f; names[${#names[@]}]=${name%.*}; break; fi
        done
    done
    # Their options, named after the script (any case: Linux file systems care).
    for f in "$cfg"/script-opts/*.conf; do
        [ -f "$f" ] || continue
        name=${f##*/}
        for stem in ${names[@]+"${names[@]}"}; do
            if [[ $name == "$stem.conf" ]]; then CONFLICTS[${#CONFLICTS[@]}]=$f; break; fi
        done
    done
    if [ "${#names[@]}" -gt 0 ]; then
        for f in "$cfg"/fonts/*; do
            [ -f "$f" ] || continue
            name=${f##*/}
            for pat in "${CONFLICT_FONT_PATTERNS[@]}"; do
                # shellcheck disable=SC2053
                [[ $name == $pat ]] || continue
                for stem in "${names[@]}"; do
                    # shellcheck disable=SC2053
                    if [[ $stem == $pat ]]; then CONFLICTS[${#CONFLICTS[@]}]=$f; break 2; fi
                done
            done
        done
    fi
    shopt -u nocasematch
}

# A .lua in scripts/ whose first line shows it is the page a failed download
# saved instead of the script: "404: Not Found" (GitHub raw), "Not Found", or
# an HTML page. mpv logs an error for each one at start-up.
broken_script() {
    local first=''
    IFS= read -r first <"$1" || [ -n "$first" ] || return 1
    first=${first#$'\357\273\277'}
    trim "$first"
    first=$(lower "$TRIMMED")
    local re='^(404:?[[:space:]]*)?not found$'
    [[ $first =~ $re ]] && return 0
    case $first in '<!doctype'* | '<html'*) return 0 ;; esac
    return 1
}

find_broken_scripts() {
    local f
    BROKEN=()
    for f in "$1"/scripts/*.lua; do
        if [ ! -f "$f" ] || [ -L "$f" ]; then continue; fi
        broken_script "$f" && BROKEN[${#BROKEN[@]}]=$f
    done
}

# Moves a file or folder of the config into scripts-desactivados, keeping its
# sub-folder (scripts/, script-opts/, fonts/). Sets MOVED_PAIR "moved|original".
move_to_disabled() {
    local p=$1 rel sub dest_dir name dest
    is_inside "$p" "$CFG" || { HIKARI_ERR=$(T outside_target "$p" "$CFG"); return 1; }
    rel=$(rel_path "$p" "$CFG")
    sub=''
    case $rel in */*) sub=${rel%/*} ;; esac
    dest_dir="$CFG/$DISABLED_DIR"
    if [ -n "$sub" ] && [ "$sub" != scripts ]; then dest_dir="$dest_dir/$sub"; fi
    mkdir -p "$dest_dir" || return 1
    name=${p##*/}
    dest="$dest_dir/$name"
    if [ -e "$dest" ] || [ -L "$dest" ]; then
        if [ -d "$p" ] || [ "${name%.*}" = "$name" ]; then dest="$dest_dir/$name-$STAMP"
        else dest="$dest_dir/${name%.*}-$STAMP.${name##*.}"; fi
    fi
    mv "$p" "$dest" || return 1
    MOVED_PAIR="$(rel_path "$dest" "$CFG")|$rel"
    detail "$(T moved "$(clean_text "$rel")" "$(clean_text "${MOVED_PAIR%%|*}")")"
}

uosc_present() { [ -d "$1/scripts/uosc" ] || [ -f "$1/scripts/uosc.lua" ]; }

install_uosc() {
    local legacy font
    mkdir -p "$CFG/scripts" || return 1
    for legacy in "${UOSC_LEGACY[@]}"; do
        if [ -e "$CFG/scripts/$legacy" ] || [ -L "$CFG/scripts/$legacy" ]; then
            move_to_disabled "$CFG/scripts/$legacy" || return 1
            DISABLED[${#DISABLED[@]}]=$MOVED_PAIR
        fi
    done
    remove_item "$CFG/scripts/uosc" "$CFG" || return 1
    cp -R "$TEMP_DIR/uosc/scripts/uosc" "$CFG/scripts/uosc" || return 1
    mkdir -p "$CFG/fonts" || return 1
    for font in "${UOSC_FONTS[@]}"; do
        if [ -f "$TEMP_DIR/uosc/fonts/$font" ]; then
            rm -f "$CFG/fonts/$font"
            cp "$TEMP_DIR/uosc/fonts/$font" "$CFG/fonts/$font" || return 1
        fi
    done
}

suji_present() { [ -e "$1/scripts/suji" ] || [ -L "$1/scripts/suji" ]; }

install_suji() {
    mkdir -p "$CFG/scripts" || return 1
    remove_item "$CFG/scripts/suji" "$CFG" || return 1
    cp -R "$TEMP_DIR/suji/suji" "$CFG/scripts/suji" || return 1
}

# Is $1 one of the paths of hikari's uosc or suji (UOSC_ITEMS, SUJI_ITEMS)?
interface_item() {
    local i
    for i in "${UOSC_ITEMS[@]}" "${SUJI_ITEMS[@]}"; do [ "$i" = "$1" ] && return 0; done
    return 1
}

# The interface hikari installed in the folder whose record was read last:
# suji, or uosc (also for a record from before suji, or an odd value).
recorded_interface() {
    if rec_get interface && [ "$REC_VALUE" = suji ]; then printf suji; else printf uosc; fi
}

# The interface for the folder whose record was read last: the one chosen for
# this run (--interface or the Interface question), else the one hikari
# installed there, else uosc.
target_interface() {
    if [ -n "$CHOSEN_IFACE" ]; then printf '%s' "$CHOSEN_IFACE"; else recorded_interface; fi
}

# set_aside <path...>: moves those paths of the folder (relative, those that
# are there) into scripts-desactivados and records each in ASIDE (and in the
# record at once, so a failure later in the run never loses one). Nothing is
# deleted: they come back when that interface is chosen again, or on uninstall.
set_aside() {
    local rel
    for rel in "$@"; do
        [ -e "$CFG/$rel" ] || [ -L "$CFG/$rel" ] || continue
        move_to_disabled "$CFG/$rel" || return 1
        ASIDE[${#ASIDE[@]}]=$MOVED_PAIR
        add_record_entries "$CFG" "aside=$MOVED_PAIR" || return 1
    done
}

# bring_back <path...>: puts back in place what ASIDE has for those paths
# (when nothing is there now) and keeps in ASIDE only what is still set aside.
bring_back() {
    local e rel mine keep
    mine=()
    for e in ${ASIDE[@]+"${ASIDE[@]}"}; do
        for rel in "$@"; do [ "${e#*|}" = "$rel" ] && mine[${#mine[@]}]=$e; done
    done
    [ "${#mine[@]}" -gt 0 ] || return 0
    restore_pairs "${mine[@]}" || return 1
    # The sub-folder the set aside fonts went to (scripts-desactivados/fonts),
    # when putting them back left it empty: rmdir only takes an empty folder.
    for e in "${mine[@]}"; do
        rel=${e%%|*}
        rel=${rel%/*}
        [ "$rel" != "$DISABLED_DIR" ] || continue
        if [ -d "$CFG/$rel" ] && [ ! -L "$CFG/$rel" ] && [ -z "$(ls -A "$CFG/$rel" 2>/dev/null)" ]; then rmdir "$CFG/$rel" 2>/dev/null || :; fi
    done
    keep=()
    for e in ${ASIDE[@]+"${ASIDE[@]}"}; do
        if [ -e "$CFG/${e%%|*}" ] || [ -L "$CFG/${e%%|*}" ]; then keep[${#keep[@]}]=$e; fi
    done
    ASIDE=(${keep[@]+"${keep[@]}"})
}

yesno() { if [ "$1" = 1 ]; then printf yes; else printf no; fi; }

# prev_flag <record key> <now 1|0>: what the first install saw (from the
# record), or what is there now on a first install.
prev_flag() {
    if [ "$FIRST" = 0 ] && rec_get "$1"; then
        [ "$REC_VALUE" = yes ] && { printf 1; return; }
        printf 0
        return
    fi
    printf '%s' "$2"
}

final_eol_state() { # no when the file exists, is not empty and lacks a final line break
    if [ -s "$1" ] && [ "$(tail -c 1 "$1" | wc -l | tr -d ' ')" = 0 ]; then printf no; else printf yes; fi
}

# Backs up folder CFG (when it has anything to copy) as the "Backup" step of
# the summary. Fails, with HIKARI_ERR set, when the backup cannot be made.
backup_step() {
    step_begin "$(T ui_backup)"
    if ! make_backup "$CFG"; then
        step_end fail
        HIKARI_ERR=$(T backup_failed "$CFG" "$HIKARI_ERR")
        return 1
    fi
    if [ -n "$BACKUP" ]; then step_end ok; else step_end quiet; fi
    [ -z "$BACKUP" ] || detail "$(T backup_done "$(clean_text "$BACKUP")")"
}

# What to add to an error once the folder has been changed: where the backup
# is, and how to go back to it.
restore_note() {
    [ -z "$BACKUP" ] || HIKARI_ERR="$HIKARI_ERR $(T restore_hint "$BACKUP") $(T restore_how "$CFG")"
}

# mpv.conf and input.conf are written last: one that cannot be written (a link
# into a read-only store, say) is found before anything in the folder changes,
# a sosc migration included.
confs_writable() {
    local f
    for f in "$CFG/mpv.conf" "$CFG/input.conf"; do
        if [ -e "$f" ] && [ ! -w "$f" ]; then HIKARI_ERR=$(T read_only "$(clean_text "$f")"); return 1; fi
    done
}

# Installs into the candidate $1 (index).
install_target() {
    CFG=${C_DIR[$1]}
    local kind=${C_KIND[$1]} exe=${C_EXE[$1]} had_record=0
    detail ''
    detail "$(T installing_to "$(clean_text "$CFG")")"
    BACKUP=''
    if [ -d "$CFG" ]; then
        # A record of sosc counts too: its first backup, from before sosc, is the original.
        if [ -e "$CFG/$RECORD_NAME" ] || [ -e "$CFG/$SOSC_RECORD" ]; then had_record=1; fi
        backup_step || return 1
        if [ -n "$BACKUP" ] && [ "$had_record" = 0 ] && ! other_original_backup "$CFG" "$BACKUP"; then
            printf '%s\n' "$(T backup_original_note)" >"$BACKUP/$BACKUP_ORIGINAL_MARK" || warn "$(clean_text "$BACKUP/$BACKUP_ORIGINAL_MARK")"
        fi
    else
        mkdir -p "$CFG" || { HIKARI_ERR=$CFG; return 1; }
    fi
    step_begin "$(T ui_installing)"
    if ! confs_writable || ! migrate_sosc || ! install_steps "$kind" "$exe"; then
        step_end fail
        restore_note
        return 1
    fi
    step_end ok
    detail_ok "$(T install_ok "$(clean_text "$CFG")")"
    ui_line ''
    ui_line "  $(paint 32 "$G_OK") $(T ui_installed "$SRC_VERSION" "$(folder_label "$1")")"
}

install_steps() {
    local kind=$1 exe=$2 f name c
    FIRST=1
    OLD_FILES=(); OLD_DISABLED=(); OLD_BROKEN=(); OLD_MOVED=(); OLD_COMMENTED=(); OLD_COMMENTED_MPV=(); OLD_ASIDE=()
    UOSC_UPTODATE=0
    SUJI_UPTODATE=0
    THUMB_UPTODATE=0
    UOSC_REC_VERSION=$UOSC_VERSION
    UOSC_REC_SHA=$(lower "$UOSC_SHA256")
    UOSC_REC_SUMS=(${UOSC_SUMS[@]+"${UOSC_SUMS[@]}"})
    # The interface hikari installed here before ('' on a first install).
    OLD_IFACE=''
    # The recorded version when it is older than CONFS_KEPT_SINCE ('' otherwise).
    CONFS_REPLACED_FROM=''
    if read_record "$CFG"; then
        FIRST=0
        if rec_get hikari_version && version_before "$REC_VALUE" "$CONFS_KEPT_SINCE"; then CONFS_REPLACED_FROM=$REC_VALUE; fi
        # Only a whole record says what hikari installed (one cut short by a
        # failed first run only has the entries added on the way).
        if rec_get hikari_version; then OLD_IFACE=$(recorded_interface); fi
        OLD_ASIDE=(${REC_ASIDE[@]+"${REC_ASIDE[@]}"})
        suji_uptodate "$CFG" && SUJI_UPTODATE=1
        # Checked before anything in the folder changes.
        if uosc_uptodate "$CFG"; then
            UOSC_UPTODATE=1
            UOSC_REC_SUMS=()
            for f in ${REC_SUMS[@]+"${REC_SUMS[@]}"}; do
                case ${f%%|*} in scripts/uosc/* | fonts/uosc_*) UOSC_REC_SUMS[${#UOSC_REC_SUMS[@]}]=$f ;; esac
            done
        fi
        OLD_FILES=(${REC_FILES[@]+"${REC_FILES[@]}"})
        OLD_DISABLED=(${REC_DISABLED[@]+"${REC_DISABLED[@]}"})
        OLD_BROKEN=(${REC_BROKEN[@]+"${REC_BROKEN[@]}"})
        OLD_MOVED=(${REC_MOVED[@]+"${REC_MOVED[@]}"})
        OLD_COMMENTED=(${REC_COMMENTED[@]+"${REC_COMMENTED[@]}"})
        OLD_COMMENTED_MPV=(${REC_COMMENTED_MPV[@]+"${REC_COMMENTED_MPV[@]}"})
    fi
    if [ -n "$BACKUP" ]; then
        local protect=''
        rec_get first_backup && protect=$REC_VALUE
        prune_backups "$CFG" "$protect"
    fi

    local uosc_before thumb_before mpv_before input_before shaders_before uconf_before tconf_before
    local mpv_eol input_eol now
    now=0; uosc_present "$CFG" && now=1
    uosc_before=$(prev_flag uosc_preexisting "$now")
    now=0; [ -f "$CFG/scripts/thumbfast.lua" ] && now=1
    thumb_before=$(prev_flag thumbfast_preexisting "$now")
    now=0; [ -f "$CFG/mpv.conf" ] && now=1
    mpv_before=$(prev_flag mpv_conf_preexisting "$now")
    now=0; [ -f "$CFG/input.conf" ] && now=1
    input_before=$(prev_flag input_conf_preexisting "$now")
    now=0; [ -d "$CFG/$SHADERS_DIR" ] && now=1
    shaders_before=$(prev_flag shaders_preexisting "$now")
    now=0; [ -f "$CFG/script-opts/uosc.conf" ] && now=1
    uconf_before=$(prev_flag uosc_conf_preexisting "$now")
    now=0; [ -f "$CFG/script-opts/thumbfast.conf" ] && now=1
    tconf_before=$(prev_flag thumbfast_conf_preexisting "$now")
    # The interface installed now, and suji and its suji.conf: recorded once
    # hikari has installed suji here.
    IFACE=$(target_interface)
    local suji_before sconf_before sconf_known=0 suji_known=0
    [ "$FIRST" = 0 ] && rec_get suji_preexisting && suji_known=1
    [ "$FIRST" = 0 ] && rec_get suji_conf_preexisting && sconf_known=1
    now=0; suji_present "$CFG" && now=1
    suji_before=$(prev_flag suji_preexisting "$now")
    now=0; [ -f "$CFG/script-opts/$SUJI_CONF" ] && now=1
    sconf_before=$(prev_flag suji_conf_preexisting "$now")
    # What the record says of the uosc or suji hikari installed, for the one
    # not installed now: kept, it describes the copy set aside.
    local suji_rec_version='' suji_rec_sha=''
    rec_get suji_version && suji_rec_version=$REC_VALUE
    rec_get suji_sha256 && suji_rec_sha=$REC_VALUE
    pick_sums scripts/suji/
    SUJI_REC_SUMS=(${PICKED_SUMS[@]+"${PICKED_SUMS[@]}"})
    if [ "$IFACE" = suji ]; then
        UOSC_REC_VERSION=''
        UOSC_REC_SHA=''
        rec_get uosc_version && UOSC_REC_VERSION=$REC_VALUE
        rec_get uosc_sha256 && UOSC_REC_SHA=$REC_VALUE
        pick_sums scripts/uosc/ fonts/uosc_
        UOSC_REC_SUMS=(${PICKED_SUMS[@]+"${PICKED_SUMS[@]}"})
    fi
    if [ "$FIRST" = 0 ] && rec_get mpv_conf_final_eol; then mpv_eol=$REC_VALUE; else mpv_eol=$(final_eol_state "$CFG/mpv.conf"); fi
    if [ "$FIRST" = 0 ] && rec_get input_conf_final_eol; then input_eol=$REC_VALUE; else input_eol=$(final_eol_state "$CFG/input.conf"); fi

    # What was here before hikari, recorded before the first change: a first
    # run that fails later must not leave the retry to take hikari's own uosc,
    # thumbfast and their .conf files for the user's.
    if [ "$FIRST" = 1 ]; then
        local early=("uosc_preexisting=$(yesno "$uosc_before")" "thumbfast_preexisting=$(yesno "$thumb_before")"
            "uosc_conf_preexisting=$(yesno "$uconf_before")" "thumbfast_conf_preexisting=$(yesno "$tconf_before")"
            "mpv_conf_preexisting=$(yesno "$mpv_before")" "input_conf_preexisting=$(yesno "$input_before")"
            "mpv_conf_final_eol=$mpv_eol" "input_conf_final_eol=$input_eol" "shaders_preexisting=$(yesno "$shaders_before")")
        # The backup of this first run is the one from before hikari, also for a retry.
        [ -z "$BACKUP" ] || early[${#early[@]}]="first_backup=$BACKUP"
        add_record_entries "$CFG" "${early[@]}" || return 1
    fi

    # a2. uosc or suji: hikari's copy of the one not chosen is set aside
    # (never deleted), and the chosen one comes back if hikari set it aside
    # before. With both, two rows of controls would be drawn.
    ASIDE=(${OLD_ASIDE[@]+"${OLD_ASIDE[@]}"})
    DISABLED=(${OLD_DISABLED[@]+"${OLD_DISABLED[@]}"})
    # A suji that is not hikari's, with suji chosen: set aside (never
    # deleted), given back on uninstall; hikari installs its own (or puts back
    # the one it set aside, below).
    if [ "$IFACE" = suji ] && [ "$OLD_IFACE" != suji ] && suji_present "$CFG"; then
        move_to_disabled "$CFG/scripts/suji" || return 1
        DISABLED[${#DISABLED[@]}]=$MOVED_PAIR
        # Recorded at once: a failure later in the run never loses it.
        add_record_entries "$CFG" "disabled=$MOVED_PAIR" || return 1
        suji_before=0
    fi
    if [ -n "$OLD_IFACE" ] && [ "$OLD_IFACE" != "$IFACE" ]; then
        if [ "$OLD_IFACE" = uosc ]; then set_aside "${UOSC_ITEMS[@]}" || return 1; else set_aside "${SUJI_ITEMS[@]}" || return 1; fi
    fi
    local aside_before=${#ASIDE[@]}
    if [ "$IFACE" = suji ]; then bring_back "${SUJI_ITEMS[@]}" || return 1; else bring_back "${UOSC_ITEMS[@]}" || return 1; fi
    if [ "${#ASIDE[@]}" != "$aside_before" ]; then
        # Something came back: is it exactly as pinned?
        UOSC_UPTODATE=0
        SUJI_UPTODATE=0
        if [ "$IFACE" = uosc ] && uosc_uptodate "$CFG"; then
            UOSC_UPTODATE=1
            pick_sums scripts/uosc/ fonts/uosc_
            UOSC_REC_SUMS=(${PICKED_SUMS[@]+"${PICKED_SUMS[@]}"})
        fi
        if [ "$IFACE" = suji ] && suji_uptodate "$CFG"; then SUJI_UPTODATE=1; fi
    fi

    # b. Interfaces that clash with uosc (or with suji, when it is chosen).
    local user_iface=0 user_moved=0
    find_conflicts "$CFG"
    if [ "$IFACE" = suji ]; then
        # uosc when it is not hikari's (hikari's was set aside above), and uosc 4.
        for c in "${UOSC_ITEMS[@]}" "${UOSC_LEGACY[@]/#/scripts/}"; do
            [ -e "$CFG/$c" ] || [ -L "$CFG/$c" ] || continue
            CONFLICTS[${#CONFLICTS[@]}]="$CFG/$c"
            [ "$c" != scripts/uosc ] || user_iface=1
        done
    elif suji_present "$CFG"; then
        # A suji that is not hikari's (hikari's was set aside above).
        CONFLICTS[${#CONFLICTS[@]}]="$CFG/scripts/suji"
        user_iface=1
    fi
    if [ "${#CONFLICTS[@]}" -gt 0 ]; then
        if [ "$IFACE" = suji ]; then warn "$(T conflicts_found_suji)"; else warn "$(T conflicts_found)"; fi
        for c in "${CONFLICTS[@]}"; do warn "  - $(clean_text "$(rel_path "$c" "$CFG")")"; done
        if confirm "$(T conflicts_confirm "$DISABLED_DIR")" yes; then
            for c in "${CONFLICTS[@]}"; do
                move_to_disabled "$c" || return 1
                DISABLED[${#DISABLED[@]}]=$MOVED_PAIR
            done
            user_moved=$user_iface
        elif [ "$IFACE" = suji ]; then
            warn "$(T conflicts_kept_suji)"
        else
            warn "$(T conflicts_kept)"
        fi
    fi
    # The user's uosc (or suji) moved aside above was there before hikari, but
    # what goes to its place from now on is hikari's: on uninstall hikari's is
    # removed by default and the user's comes back.
    if [ "$user_moved" = 1 ]; then
        if [ "$IFACE" = suji ]; then
            uosc_present "$CFG" || uosc_before=0
        else
            suji_present "$CFG" || suji_before=0
        fi
    fi

    # b2. Scripts that are the error page of a failed download: set aside
    # (never deleted), and moved back on uninstall.
    local broken_now
    broken_now=(${OLD_BROKEN[@]+"${OLD_BROKEN[@]}"})
    find_broken_scripts "$CFG"
    if [ "${#BROKEN[@]}" -gt 0 ]; then
        warn "$(T broken_found)"
        for c in "${BROKEN[@]}"; do warn "  - $(clean_text "$(rel_path "$c" "$CFG")")"; done
        if confirm "$(T broken_confirm "$DISABLED_DIR")" yes; then
            for c in "${BROKEN[@]}"; do
                move_to_disabled "$c" || return 1
                broken_now[${#broken_now[@]}]=$MOVED_PAIR
            done
        else
            warn "$(T broken_kept)"
        fi
    fi

    # c. uosc or suji. d. thumbfast. Not copied again when they are exactly as pinned.
    thumbfast_uptodate "$CFG" && THUMB_UPTODATE=1
    if [ "$IFACE" = suji ]; then
        if [ "$SUJI_UPTODATE" = 1 ]; then
            detail "$(T suji_uptodate "$SUJI_VERSION")"
        else
            [ -f "$TEMP_DIR/suji/suji/main.lua" ] || { HIKARI_ERR=$(T source_missing "$SUJI_URL"); return 1; }
            install_suji || return 1
            SUJI_REC_SUMS=(${SUJI_SUMS[@]+"${SUJI_SUMS[@]}"})
            detail_ok "$(T suji_done "$SUJI_VERSION")"
        fi
        suji_rec_version=$SUJI_VERSION
        suji_rec_sha=$(lower "$SUJI_SHA256")
    elif [ "$UOSC_UPTODATE" = 1 ]; then
        detail "$(T uosc_uptodate "$UOSC_VERSION")"
    else
        [ -f "$TEMP_DIR/uosc/scripts/uosc/main.lua" ] || { HIKARI_ERR=$(T source_missing "$UOSC_URL"); return 1; }
        install_uosc || return 1
        detail_ok "$(T uosc_done "$UOSC_VERSION")"
    fi
    if [ "$THUMB_UPTODATE" = 1 ]; then
        detail "$(T thumbfast_uptodate)"
    else
        [ -f "$TEMP_DIR/thumbfast.lua" ] || { HIKARI_ERR=$(T source_missing "$THUMBFAST_URL"); return 1; }
        mkdir -p "$CFG/scripts" || return 1
        rm -f "$CFG/scripts/thumbfast.lua"
        cp "$TEMP_DIR/thumbfast.lua" "$CFG/scripts/thumbfast.lua" || return 1
        detail_ok "$(T thumbfast_done)"
    fi

    # e. hikari files.
    local installed shared kept s
    installed=()
    for f in "$SRC_CONFIG"/scripts/hikari-*.lua; do
        [ -f "$f" ] || continue
        name=${f##*/}
        rm -f "$CFG/scripts/$name"
        cp "$f" "$CFG/scripts/$name" || return 1
        installed[${#installed[@]}]="scripts/$name"
    done
    # The texts module the scripts share (not a script: mpv would run any .lua in scripts/).
    mkdir -p "$CFG/script-modules" || return 1
    for f in "$SRC_CONFIG"/script-modules/hikari-*.lua; do
        [ -f "$f" ] || continue
        name=${f##*/}
        rm -f "$CFG/script-modules/$name"
        cp "$f" "$CFG/script-modules/$name" || return 1
        installed[${#installed[@]}]="script-modules/$name"
    done
    mkdir -p "$CFG/script-opts" || return 1
    local replaced=''
    for f in "$SRC_CONFIG"/script-opts/*.conf; do
        [ -f "$f" ] || continue
        name=${f##*/}
        shared=0
        for s in "${SHARED_CONFS[@]}"; do [ "$s" = "$name" ] && shared=1; done
        kept=0
        for s in "${KEPT_CONFS[@]}"; do [ "$s" = "$name" ] && kept=1; done
        if [ "$kept" = 1 ] && [ -n "$CONFS_REPLACED_FROM" ] && { [ -e "$CFG/script-opts/$name" ] || [ -L "$CFG/script-opts/$name" ]; }; then
            for s in "${REPLACED_BEFORE_KEPT[@]}"; do [ "$s" = "$name" ] && kept=0; done
            if [ "$kept" = 0 ]; then
                detail "$(T replaced_old_conf "script-opts/$name" "$CONFS_REPLACED_FROM")"
                replaced="${replaced:+$replaced, }$name"
            fi
        fi
        if [ "$kept" = 1 ] && { [ -e "$CFG/script-opts/$name" ] || [ -L "$CFG/script-opts/$name" ]; }; then
            detail "$(T kept_user_file "script-opts/$name")"
            installed[${#installed[@]}]="script-opts/$name"
            continue
        fi
        # suji.conf only goes with suji, and is kept aside like uosc.conf the
        # first time hikari installs it here (also on an update).
        if [ "$name" = "$SUJI_CONF" ]; then
            [ "$IFACE" = suji ] || continue
            if [ "$sconf_known" = 0 ]; then shared=1; else shared=0; fi
        elif [ "$FIRST" = 0 ] && { rec_get hikari_version || [ -e "$CFG/$ORIGINALS_DIR/script-opts/$name" ]; }; then
            # Kept aside only once: on the first run, or on the retry of one
            # that failed before it got here.
            shared=0
        fi
        if [ "$shared" = 1 ] && [ -f "$CFG/script-opts/$name" ]; then
            mkdir -p "$CFG/$ORIGINALS_DIR/script-opts" || return 1
            cp -p "$CFG/script-opts/$name" "$CFG/$ORIGINALS_DIR/script-opts/$name" || return 1
        fi
        rm -f "$CFG/script-opts/$name"
        cp "$f" "$CFG/script-opts/$name" || return 1
        installed[${#installed[@]}]="script-opts/$name"
    done
    # Shown in every mode: these may hold changes of the user's (GitHub issue #5).
    [ -z "$replaced" ] || notice "$(T replaced_old_confs "$CONFS_REPLACED_FROM" "$replaced" "$(clean_text "$BACKUP")")"
    for name in "${USER_CHOICE_FILES[@]}"; do
        [ "$name" = "$UPSCALE_CONF" ] && continue
        [ "$name" = "$LANGUAGE_CONF" ] && continue
        if [ -f "$CFG/$name" ]; then detail "$(T kept_user_file "$name")"
        else cp "$SRC_CONFIG/$name" "$CFG/$name" || return 1; fi
    done
    init_language_conf || return 1
    update_video_conf || return 1
    local old keep
    for old in ${OLD_FILES[@]+"${OLD_FILES[@]}"}; do
        keep=0
        for f in "${installed[@]}"; do [ "$f" = "$old" ] && keep=1; done
        [ "$keep" = 0 ] || continue
        [[ $old =~ ^scripts/hikari-[^/]+\.lua$ || $old =~ ^script-opts/hikari-[^/]+\.conf$ || $old =~ ^script-modules/hikari-[^/]+\.lua$ ]] || continue
        record_path_ok "$old" || continue
        if [ -f "$CFG/$old" ]; then
            remove_item "$CFG/$old" "$CFG" || return 1
            detail "$(T removed_stale "$old")"
        fi
    done
    detail_ok "$(T hikari_files_done "${#installed[@]}")"

    # e2. Anime4K, and the upscale choice file: "Automático" when hikari has just
    # installed Anime4K here; on updates the user's mode is kept.
    anime4k_step || return 1
    local up_mode=off announce=0
    [ "$A4K_STATE" = hikari ] && up_mode=auto
    case $A4K_STATE in hikari | manual) announce=1 ;; esac
    init_upscale_conf "$up_mode" "$A4K_FRESH" "$announce" || return 1
    local extra
    extra=()
    [ "$A4K_STATE" = hikari ] && extra=("${ANIME4K_BINDINGS[@]}")

    # g. thumbfast starts a second mpv for the thumbnails. Started from Finder
    # (or another app), mpv does not have /opt/homebrew/bin in its PATH and
    # the thumbnails come out black: give thumbfast the full path. Not for
    # Flatpak or Snap, where "mpv" inside the sandbox is the right one.
    if [ "$kind" = mpv ] && [ -n "$exe" ]; then
        set_conf_option "$CFG/script-opts/thumbfast.conf" mpv_path "$exe" \
            'Added by the hikari installer: mpv started from Finder or another app may not find mpv in its PATH.' || return 1
        detail "$(T mpvpath_set "$(clean_text "$exe")")"
    fi

    # f. Managed blocks.
    update_mpv_conf "$CFG/mpv.conf" || return 1
    update_input_conf "$CFG/input.conf" ${extra[@]+"${extra[@]}"} || return 1

    # h. Record.
    local first_backup=$BACKUP
    if [ "$FIRST" = 0 ] && rec_get first_backup; then first_backup=$REC_VALUE; fi
    {
        printf '%s\n' "$RECORD_HEADER"
        printf 'hikari_version=%s\n' "$SRC_VERSION"
        printf 'hikari_commit=%s\n' "$SRC_COMMIT"
        [ -z "$INSTALL_KIND" ] || printf 'hikari_install=%s\n' "$INSTALL_KIND"
        printf 'interface=%s\n' "$IFACE"
        printf 'uosc_version=%s\n' "$UOSC_REC_VERSION"
        printf 'uosc_sha256=%s\n' "$UOSC_REC_SHA"
        if [ -n "$suji_rec_version" ]; then
            printf 'suji_version=%s\n' "$suji_rec_version"
            printf 'suji_sha256=%s\n' "$suji_rec_sha"
        fi
        printf 'thumbfast_commit=%s\n' "$THUMBFAST_COMMIT"
        printf 'installed_at=%s\n' "$(date +%Y-%m-%dT%H:%M:%S)"
        printf 'player=%s\n' "$kind"
        printf 'player_exe=%s\n' "$exe"
        printf 'uosc_preexisting=%s\n' "$(yesno "$uosc_before")"
        printf 'thumbfast_preexisting=%s\n' "$(yesno "$thumb_before")"
        printf 'uosc_conf_preexisting=%s\n' "$(yesno "$uconf_before")"
        printf 'thumbfast_conf_preexisting=%s\n' "$(yesno "$tconf_before")"
        if [ "$IFACE" = suji ] || [ "$suji_known" = 1 ]; then printf 'suji_preexisting=%s\n' "$(yesno "$suji_before")"; fi
        if [ "$IFACE" = suji ] || [ "$sconf_known" = 1 ]; then printf 'suji_conf_preexisting=%s\n' "$(yesno "$sconf_before")"; fi
        printf 'mpv_conf_preexisting=%s\n' "$(yesno "$mpv_before")"
        printf 'input_conf_preexisting=%s\n' "$(yesno "$input_before")"
        printf 'mpv_conf_final_eol=%s\n' "$mpv_eol"
        printf 'input_conf_final_eol=%s\n' "$input_eol"
        printf 'shaders_preexisting=%s\n' "$(yesno "$shaders_before")"
        printf 'anime4k=%s\n' "$A4K_STATE"
        printf 'anime4k_version=%s\n' "$A4K_VERSION"
        printf 'anime4k_sha256=%s\n' "$A4K_ZIP_SHA"
        printf 'first_backup=%s\n' "$first_backup"
        printf 'last_backup=%s\n' "$BACKUP"
        for f in ${DISABLED[@]+"${DISABLED[@]}"}; do printf 'disabled=%s\n' "$f"; done
        for f in ${ASIDE[@]+"${ASIDE[@]}"}; do printf 'aside=%s\n' "$f"; done
        for f in ${broken_now[@]+"${broken_now[@]}"}; do printf 'broken=%s\n' "$f"; done
        for f in ${A4K_MOVED[@]+"${A4K_MOVED[@]}"}; do printf 'a4k_moved=%s\n' "$f"; done
        for f in ${A4K_COMMENTED[@]+"${A4K_COMMENTED[@]}"}; do printf 'a4k_commented=%s\n' "$f"; done
        for f in ${A4K_COMMENTED_MPV[@]+"${A4K_COMMENTED_MPV[@]}"}; do printf 'a4k_commented_mpv=%s\n' "$f"; done
        for f in "${installed[@]}" ${A4K_FILES[@]+"${A4K_FILES[@]}"}; do printf 'file=%s\n' "$f"; done
        for f in ${UOSC_REC_SUMS[@]+"${UOSC_REC_SUMS[@]}"} ${SUJI_REC_SUMS[@]+"${SUJI_REC_SUMS[@]}"} ${A4K_SUMS[@]+"${A4K_SUMS[@]}"}; do printf 'sha256=%s\n' "$f"; done
    } | write_file "$CFG/$RECORD_NAME" || return 1
}

# ---------------------------------------------------------------------------
# Uninstall
# ---------------------------------------------------------------------------

# Moves set-aside items back ("moved|original" entries, relative to the
# folder), checked again (the record is not trusted): clean paths inside the
# folder, nothing overwritten. With RESTORE_QUIET=1 it prints no line per item
# and only counts them in RESTORED.
restore_pairs() {
    local entry from to
    RESTORED=0
    for entry in ${1+"$@"}; do
        if ! pair_ok "$entry"; then warn "$(T record_bad "$(clean_text "$entry")")"; continue; fi
        from="$CFG/${entry%%|*}"
        to="$CFG/${entry#*|}"
        if ! is_inside "$from" "$CFG" || ! is_inside "$to" "$CFG"; then warn "$(T outside_target "$(clean_text "$from")" "$(clean_text "$CFG")")"; continue; fi
        [ -e "$from" ] || [ -L "$from" ] || continue
        if [ -e "$to" ] || [ -L "$to" ]; then warn "$(T restore_skipped "${entry%%|*}" "${entry#*|}")"; continue; fi
        mkdir -p "${to%/*}" || return 1
        mv "$from" "$to" || return 1
        RESTORED=$((RESTORED + 1))
        [ "${RESTORE_QUIET:-0}" = 1 ] || detail "$(T moved "${entry%%|*}" "${entry#*|}")"
    done
}

pair_names() { # the originals of "moved|original" entries, comma-separated
    local e out=''
    for e in ${1+"$@"}; do out="$out${out:+, }${e#*|}"; done
    printf '%s' "$out"
}

# was_there <key>: yes, no, or '' when the record does not say.
was_there() {
    if [ "$HAS_RECORD" = 1 ] && rec_get "$1"; then
        if [ "$REC_VALUE" = yes ]; then printf yes; else printf no; fi
    fi
}

uninstall_target() {
    CFG=${C_DIR[$1]}
    detail ''
    detail "$(T uninstalling_from "$(clean_text "$CFG")")"
    BACKUP=''
    backup_step || return 1
    step_begin "$(T ui_removing)"
    if ! migrate_sosc || ! uninstall_steps; then
        step_end fail
        restore_note
        return 1
    fi
    step_end ok
    detail_ok "$(T uninstall_ok "$(clean_text "$CFG")")"
    ui_line ''
    ui_line "  $(paint 32 "$G_OK") $(T ui_removed "$(folder_label "$1")")"
}

uninstall_steps() {
    local f c before rel
    HAS_RECORD=0
    REC_KEYS=(); REC_VALS=(); REC_FILES=(); REC_DISABLED=(); REC_BROKEN=(); REC_MOVED=(); REC_COMMENTED=(); REC_COMMENTED_MPV=(); REC_SUMS=()
    REC_ASIDE=()
    read_record "$CFG" && HAS_RECORD=1
    local files disabled broken moved commented commented_mpv aside
    files=(${REC_FILES[@]+"${REC_FILES[@]}"})
    aside=(${REC_ASIDE[@]+"${REC_ASIDE[@]}"})
    disabled=(${REC_DISABLED[@]+"${REC_DISABLED[@]}"})
    broken=(${REC_BROKEN[@]+"${REC_BROKEN[@]}"})
    moved=(${REC_MOVED[@]+"${REC_MOVED[@]}"})
    commented=(${REC_COMMENTED[@]+"${REC_COMMENTED[@]}"})
    commented_mpv=(${REC_COMMENTED_MPV[@]+"${REC_COMMENTED_MPV[@]}"})
    if [ -n "$BACKUP" ]; then
        local protect=''
        rec_get first_backup && protect=$REC_VALUE
        prune_backups "$CFG" "$protect"
    fi

    for f in "$CFG"/scripts/hikari-*.lua "$CFG"/script-opts/hikari-*.conf "$CFG"/script-modules/hikari-*.lua; do
        if [ -f "$f" ] || [ -L "$f" ]; then remove_item "$f" "$CFG" || return 1; fi
    done
    # Anime4K shaders: only the ones the record says hikari installed.
    for rel in ${files[@]+"${files[@]}"}; do
        is_own_shader "$rel" || continue
        if [ -f "$CFG/$rel" ]; then remove_item "$CFG/$rel" "$CFG" || return 1; fi
    done

    for c in "${SHARED_CONFS[@]}" "$SUJI_CONF"; do
        before=$(was_there "${c%.conf}_conf_preexisting")
        # suji.conf only when hikari installed it (with suji) at some point.
        [ "$c" != "$SUJI_CONF" ] || [ -n "$before" ] || continue
        if [ "$before" = yes ] && [ -f "$CFG/$ORIGINALS_DIR/script-opts/$c" ]; then
            rm -f "$CFG/script-opts/$c"
            cp -p "$CFG/$ORIGINALS_DIR/script-opts/$c" "$CFG/script-opts/$c" || return 1
            detail "$(T conf_restored "script-opts/$c")"
        elif [ "$before" = no ]; then
            remove_item "$CFG/script-opts/$c" "$CFG" || return 1
        elif [ "$before" = yes ]; then
            rec_get first_backup
            notice "$(T conf_left "script-opts/$c" "$(clean_text "$REC_VALUE")")"
        elif [ -f "$CFG/script-opts/$c" ]; then
            notice "$(T conf_unknown "script-opts/$c")"
        fi
    done

    local created noeol
    created=0; [ "$(was_there mpv_conf_preexisting)" = no ] && created=1
    noeol=0; [ "$HAS_RECORD" = 1 ] && rec_get mpv_conf_final_eol && [ "$REC_VALUE" = no ] && noeol=1
    remove_managed "$CFG/mpv.conf" "$CFG" "$created" "$noeol" || return 1
    created=0; [ "$(was_there input_conf_preexisting)" = no ] && created=1
    noeol=0; [ "$HAS_RECORD" = 1 ] && rec_get input_conf_final_eol && [ "$REC_VALUE" = no ] && noeol=1
    remove_managed "$CFG/input.conf" "$CFG" "$created" "$noeol" || return 1

    # hikari's uosc or suji, set aside when the other one was chosen: back in
    # its place first, so the questions below take care of it.
    if [ "${#aside[@]}" -gt 0 ]; then restore_pairs "${aside[@]}" || return 1; fi
    # hikari's suji that could not be put back (something else is in its
    # place): what is there is not hikari's.
    local e suji_stuck=0
    for e in ${aside[@]+"${aside[@]}"}; do
        [ "${e#*|}" = scripts/suji ] || continue
        if [ -e "$CFG/${e%%|*}" ] || [ -L "$CFG/${e%%|*}" ]; then suji_stuck=1; fi
    done

    local remove_uosc=0 remove_suji=0 def font
    if uosc_present "$CFG"; then
        def=no; [ "$(was_there uosc_preexisting)" = no ] && def=yes
        if confirm "$(T ask_remove_uosc)" "$def"; then
            remove_uosc=1
            remove_item "$CFG/scripts/uosc" "$CFG" || return 1
            for font in "${UOSC_FONTS[@]}"; do remove_item "$CFG/fonts/$font" "$CFG" || return 1; done
        fi
    fi
    # suji, only when hikari installed it here at some point (a suji of the
    # user's own is left alone). Yes by default only for hikari's own copy,
    # exactly as it copied it (by the hashes of the record): a suji of someone
    # else in its place, or one with changed files, is kept unless the user
    # says otherwise.
    if suji_present "$CFG" && [ "$HAS_RECORD" = 1 ] && rec_get suji_version && [ -n "$REC_VALUE" ]; then
        def=no
        if [ "$(was_there suji_preexisting)" = no ] && [ "$suji_stuck" = 0 ] && copy_intact "$CFG" scripts/suji; then def=yes; fi
        if confirm "$(T ask_remove_suji)" "$def"; then
            remove_suji=1
            remove_item "$CFG/scripts/suji" "$CFG" || return 1
        fi
    fi
    if [ -f "$CFG/scripts/thumbfast.lua" ]; then
        def=no; [ "$(was_there thumbfast_preexisting)" = no ] && def=yes
        if confirm "$(T ask_remove_thumbfast)" "$def"; then remove_item "$CFG/scripts/thumbfast.lua" "$CFG" || return 1; fi
    fi

    local pending e
    pending=()
    for e in ${disabled[@]+"${disabled[@]}"}; do case $e in *'|'*) pending[${#pending[@]}]=$e ;; esac; done
    if [ "${#pending[@]}" -gt 0 ]; then
        def=no
        if [ "$remove_uosc" = 1 ] || { [ "$remove_suji" = 1 ] && ! uosc_present "$CFG"; }; then def=yes; fi
        if confirm "$(T ask_restore "$(pair_names "${pending[@]}")")" "$def"; then restore_pairs "${pending[@]}" || return 1; fi
    fi
    if [ "${#broken[@]}" -gt 0 ]; then
        if confirm "$(T ask_restore_broken "$(pair_names "${broken[@]}")")" yes; then restore_pairs "${broken[@]}" || return 1; fi
    fi

    # Without uosc (or suji), an osc=no of the user's own leaves the player
    # without controls: offer to put back an interface, or to turn that line
    # off. Without questions it only warns.
    if { { [ "$remove_uosc" = 1 ] && ! suji_present "$CFG"; } || { [ "$remove_suji" = 1 ] && ! uosc_present "$CFG"; }; } &&
        [ -f "$CFG/mpv.conf" ]; then
        load_file "$CFG/mpv.conf"
        find_lines mpv.conf osc_off_line || return 1
        local osc_found
        osc_found=(${FOUND[@]+"${FOUND[@]}"})
        find_conflicts "$CFG"
        if [ "${#osc_found[@]}" -gt 0 ] && [ "${#CONFLICTS[@]}" -eq 0 ]; then
            trim "${F_LINE[${osc_found[0]}]}"
            local osc_text=$TRIMMED
            warn "$(T osc_orphan "$osc_text")"
            local still
            still=()
            for e in ${pending[@]+"${pending[@]}"}; do
                if [ -e "$CFG/${e%%|*}" ]; then still[${#still[@]}]=$e; fi
            done
            def=yes; [ "$NONINTERACTIVE" = 1 ] && def=no
            if [ "${#still[@]}" -gt 0 ] && confirm "$(T ask_restore_osc "$(pair_names "${still[@]}")")" "$def"; then
                restore_pairs "${still[@]}" || return 1
            fi
            find_conflicts "$CFG"
            if [ "${#CONFLICTS[@]}" -eq 0 ]; then
                if confirm "$(T ask_comment_osc)" "$def"; then
                    load_file "$CFG/mpv.conf"
                    for e in "${osc_found[@]}"; do F_LINE[e]="$COMMENT_PREFIX${F_LINE[e]}"; done
                    save_file "$CFG/mpv.conf" || return 1
                    detail "$(T osc_commented "$osc_text")"
                else
                    warn "$(T osc_left)"
                fi
            fi
        fi
    fi

    # Anime4K installed by hand that hikari set aside, and the lines it turned off.
    if [ "${#moved[@]}" -gt 0 ]; then
        if confirm "$(T ask_restore_anime4k "$SHADERS_DISABLED_DIR")" yes; then
            RESTORE_QUIET=1 restore_pairs "${moved[@]}" || return 1
            detail "$(T shaders_restored "$RESTORED" "$SHADERS_DISABLED_DIR")"
        fi
    fi
    if [ "${#commented[@]}" -gt 0 ] && [ -f "$CFG/input.conf" ]; then
        load_file "$CFG/input.conf"
        find_commented input.conf anime4k_key_line "${commented[@]}" || return 1
        if [ "${#FOUND[@]}" -gt 0 ] && confirm "$(T ask_uncomment)" yes; then
            local n=${#FOUND[@]}
            uncomment_found
            save_file "$CFG/input.conf" || return 1
            detail "$(T uncommented "$n")"
        fi
    fi
    if [ "${#commented_mpv[@]}" -gt 0 ] && [ -f "$CFG/mpv.conf" ]; then
        load_file "$CFG/mpv.conf"
        find_commented mpv.conf anime4k_conf_line "${commented_mpv[@]}" || return 1
        if [ "${#FOUND[@]}" -gt 0 ] && confirm "$(T ask_uncomment_conf)" yes; then
            local n=${#FOUND[@]}
            uncomment_found
            save_file "$CFG/mpv.conf" || return 1
            detail "$(T uncommented_conf "$n")"
        fi
    fi

    local delete=0 name any=0
    for name in "${USER_CHOICE_FILES[@]}"; do [ -f "$CFG/$name" ] && any=1; done
    if [ "$any" = 1 ] && confirm "$(T ask_delete_choices)" no; then
        delete=1
        for name in "${USER_CHOICE_FILES[@]}"; do remove_item "$CFG/$name" "$CFG" || return 1; done
    fi
    if [ "$delete" = 1 ] && [ -f "$CFG/mpv.conf" ]; then
        for name in "${USER_CHOICE_FILES[@]}"; do
            if grep -qiE "^[[:space:]]*include[[:space:]]*=.*$name" "$CFG/mpv.conf"; then warn "$(T includes_outside "$name")"; fi
        done
    fi

    # Folders left empty (hikari may have created them) go too; shaders only when
    # the record says hikari created it.
    local d dirs
    dirs=(fonts script-opts scripts script-modules)
    [ "$(was_there shaders_preexisting)" = no ] && dirs[${#dirs[@]}]=$SHADERS_DIR
    for d in "${dirs[@]}"; do
        if [ -d "$CFG/$d" ] && [ ! -L "$CFG/$d" ] && [ -z "$(ls -A "$CFG/$d" 2>/dev/null)" ]; then rmdir "$CFG/$d" || return 1; fi
    done
    remove_item "$CFG/$ORIGINALS_DIR" "$CFG" || return 1
    remove_item "$CFG/$RECORD_NAME" "$CFG" || return 1
    for f in "$UPDATE_STATE" "$UPDATE_STATE.tmp" "$ANISKIP_CACHE" "$ANISKIP_CACHE.tmp" "$SKIP_STATE" "$SKIP_STATE.tmp" "$RESUME_LIST" "$TRACKS_LIST"; do
        if [ -f "$CFG/$f" ] || [ -L "$CFG/$f" ]; then remove_item "$CFG/$f" "$CFG" || return 1; fi
    done
    for f in "$CFG/$RESUME_LIST".*.tmp "$CFG/$TRACKS_LIST".*.tmp; do
        [[ ${f##*/} =~ $RESUME_TMP_RE || ${f##*/} =~ $TRACKS_TMP_RE ]] || continue
        if [ -f "$f" ] || [ -L "$f" ]; then remove_item "$f" "$CFG" || return 1; fi
    done
    for d in "$DISABLED_DIR" "$SHADERS_DISABLED_DIR"; do
        if [ -d "$CFG/$d" ] && [ ! -L "$CFG/$d" ] && [ -z "$(find "$CFG/$d" ! -type d -print 2>/dev/null | head -n 1)" ]; then
            remove_item "$CFG/$d" "$CFG" || return 1
        fi
    done
    return 0
}

# ---------------------------------------------------------------------------
# Interactive flow
# ---------------------------------------------------------------------------

show_candidates() { # numbered list of the candidates in LIST
    local i=0 idx tags
    while [ "$i" -lt "${#LIST[@]}" ]; do
        idx=${LIST[i]}
        tags=$(candidate_tags "$idx")
        info " $((i + 1))) $(kind_label "${C_KIND[idx]}")  $tags"
        [ -z "${C_EXE[idx]}" ] || info "$(T cand_exe "$(clean_text "${C_EXE[idx]}")")"
        info "$(T cand_config "$(clean_text "${C_DIR[idx]}")")"
        i=$((i + 1))
    done
}

# Main menu: SEL = 1 install, 2 uninstall, 3 show the installed versions, 0
# exit; fails at the end of the input.
main_choice() {
    if [ "$MENU" = 1 ]; then
        local labels l
        labels=()
        # "1) Install or update" -> "Install or update".
        while IFS= read -r l; do labels[${#labels[@]}]=${l:3}; done <<EOF
$(T menu)
EOF
        menu_reset
        menu_item "${labels[0]}" '' 0 0 '' 0 1
        menu_item "${labels[1]}" '' 0 0 '' 0 2
        menu_item "${labels[2]}" '' 0 0 '' 0 3
        menu_item "${labels[3]}" '' 0 0 '' 1 0
        if list_menu 0; then
            if [ "$M_CANCELLED" = 1 ]; then SEL=0; return 0; fi
            case $M_INDEX in 0) SEL=1 ;; 1) SEL=2 ;; 2) SEL=3 ;; *) SEL=0 ;; esac
            return 0
        fi
        MENU=0
    fi
    printf '%b\n' "$(T menu)"
    read_line "$(T menu_prompt)" || return 1
    trim "$REPLY_LINE"
    SEL=$TRIMMED
}

# Typed folder into PICKED_DIR; fails when the user gives up.
read_folder() {
    local p parent
    while :; do
        read_line "$(T ask_folder)" || return 1
        trim "$REPLY_LINE"
        p=$TRIMMED
        p=${p#\"}; p=${p%\"}; p=${p#\'}; p=${p%\'}
        # A folder dragged into the macOS Terminal comes with its spaces and
        # brackets escaped (My\ Folder): unescaped when the path as typed is not there.
        if [ ! -e "$p" ] && [[ $p == *\\* ]]; then p=$(printf '%s' "$p" | sed 's/\\\(.\)/\1/g'); fi
        case $p in '' | 0) return 1 ;; esac
        if ! p=$(abs_path "$p"); then warn "$(T path_bad "$(clean_text "$REPLY_LINE")")"; continue; fi
        parent=${p%/*}
        [ -n "$parent" ] || parent=/
        if [ -d "$p" ] || [ -d "$parent" ]; then PICKED_DIR=$p; return 0; fi
        warn "$(T folder_missing "$(clean_text "$p")")"
    done
}

# Index of the candidate for a folder (added as "folder" when it is not one).
candidate_for() {
    local dir i=0
    dir=$(abs_path "$1")
    while [ "$i" -lt "${#C_DIR[@]}" ]; do
        [ "${C_DIR[i]}" = "$dir" ] && { printf '%s' "$i"; return; }
        i=$((i + 1))
    done
    printf '%s' "$i"
}
add_folder_candidate() {
    local i
    i=$(candidate_for "$1")
    [ "$i" -lt "${#C_DIR[@]}" ] || add_candidate folder "$1" ''
    CHOSEN[${#CHOSEN[@]}]=$i
}

# Which folders: CHOSEN (candidate indexes). Fails for "exit".
choose_targets() {
    local mode=$1 i
    CHOSEN=()
    if [ "${#OPT_TARGETS[@]}" -gt 0 ]; then
        for i in "${OPT_TARGETS[@]}"; do
            if ! abs_path "$i" >/dev/null; then error "$(T path_bad "$(clean_text "$i")")"; REFUSED=1; continue; fi
            add_folder_candidate "$(abs_path "$i")"
        done
        return 0
    fi
    LIST=()
    i=0
    while [ "$i" -lt "${#C_DIR[@]}" ]; do
        if [ "$mode" = install ] || candidate_installed "$i"; then LIST[${#LIST[@]}]=$i; fi
        i=$((i + 1))
    done
    if [ "$NONINTERACTIVE" = 1 ]; then
        if [ "${#LIST[@]}" -eq 1 ]; then CHOSEN=("${LIST[0]}"); return 0; fi
        if [ "${#LIST[@]}" -eq 0 ]; then
            if [ "$mode" = uninstall ]; then error "$(T nothing_to_uninstall)"; else error "$(T usage_none)"; fi
            USAGE_ERROR=1
            return 1
        fi
        error "$(T usage_many)"
        show_candidates
        USAGE_ERROR=1
        return 1
    fi
    [ "${#LIST[@]}" -gt 0 ] || [ "$mode" != uninstall ] || warn "$(T nothing_to_uninstall)"
    if [ "$MENU" = 1 ]; then
        local header='' other idx tags label dir
        if [ "${#LIST[@]}" -gt 0 ]; then
            if [ "$mode" = uninstall ]; then header=$(T found_header_uninst); else header=$(T found_header); fi
        fi
        menu_reset
        for idx in ${LIST[@]+"${LIST[@]}"}; do
            label=$(kind_label "${C_KIND[idx]}")
            tags=$(candidate_tags "$idx")
            # Only shown: without control characters (see clean_text).
            dir=$(clean_text "${C_DIR[idx]}")
            menu_item "$label${tags:+  $tags}" "$dir" 0 0 "$label ($(fit_middle "$dir" 40))"
        done
        other=${#M_LABEL[@]}
        local ol ql
        ol=$(T opt_other); ql=$(T opt_quit)
        menu_item "${ol:3}$GLYPH_ELLIPSIS" '' 1
        menu_item "${ql:3}" '' 1 0 '' 1
        if list_menu 1 ${header:+"$header"}; then
            [ "$M_CANCELLED" = 0 ] || return 1
            if [ "$M_INDEX" -ge 0 ] && [ "${M_QUIT[M_INDEX]}" = 1 ]; then return 1; fi
            for i in ${M_PICKED[@]+"${M_PICKED[@]}"}; do CHOSEN[${#CHOSEN[@]}]=${LIST[i]}; done
            if [ "$M_INDEX" = "$other" ] && read_folder; then add_folder_candidate "$PICKED_DIR"; fi
            return 0
        fi
        MENU=0
    fi
    local text part n bad quit other_pick picks
    while :; do
        if [ "${#LIST[@]}" -gt 0 ]; then
            if [ "$mode" = uninstall ]; then info "$(T found_header_uninst)"; else info "$(T found_header)"; fi
            show_candidates
        fi
        info " $(T opt_other)"
        info " $(T opt_quit)"
        read_line "$(T select_prompt)" || return 1
        text=$REPLY_LINE
        bad=0; quit=0; other_pick=0
        picks=()
        local IFS=$', ;\t'
        for part in $text; do
            case $(lower "$part") in
                0 | q | x) quit=1 ;;
                o) other_pick=1 ;;
                *[!0-9]* | '') bad=1 ;;
                *)
                    n=$((10#$part))
                    if [ "$n" -ge 1 ] && [ "$n" -le "${#LIST[@]}" ]; then picks[${#picks[@]}]=${LIST[n - 1]}; else bad=1; fi
                    ;;
            esac
        done
        IFS=$' \t\n'
        [ -n "$text" ] || bad=1
        if [ "$bad" = 1 ]; then warn "$(T invalid)"; continue; fi
        [ "$quit" = 0 ] || return 1
        CHOSEN=(${picks[@]+"${picks[@]}"})
        if [ "$other_pick" = 1 ] && read_folder; then add_folder_candidate "$PICKED_DIR"; fi
        return 0
    done
}

# Drops forbidden folders and, after asking, folders that do not look like
# mpv's; for install also folders that cannot be written. Sets TARGETS.
check_targets() {
    local mode=$1 i t dup
    TARGETS=()
    for i in ${CHOSEN[@]+"${CHOSEN[@]}"}; do
        dup=0
        for t in ${TARGETS[@]+"${TARGETS[@]}"}; do [ "$t" = "$i" ] && dup=1; done
        [ "$dup" = 0 ] || continue
        if forbidden_target "${C_DIR[i]}"; then error "$(T target_root "$(clean_text "${C_DIR[i]}")")"; REFUSED=1; continue; fi
        if ! looks_like_mpv_config "${C_DIR[i]}"; then
            warn "$(T not_mpv_folder "$(clean_text "${C_DIR[i]}")")"
            if [ "$NONINTERACTIVE" = 1 ]; then error "$(T not_mpv_yes)"; REFUSED=1; continue; fi
            if ! confirm "$(T not_mpv_confirm)" no; then warn "$(T readonly_skip "$(clean_text "${C_DIR[i]}")")"; continue; fi
        fi
        if [ "$mode" = install ] && ! dir_writable "${C_DIR[i]}"; then
            warn "$(T readonly_warn "$(clean_text "${C_DIR[i]}")")"
            warn "$(T readonly_skip "$(clean_text "${C_DIR[i]}")")"
            continue
        fi
        TARGETS[${#TARGETS[@]}]=$i
    done
}

# The interface for this run, into CHOSEN_IFACE: --interface, or the answer
# to the Interface question (uosc or suji). Without questions and without
# --interface it stays empty: each folder then keeps the one hikari installed
# there, uosc on a first install (target_interface). The question starts on
# suji only when hikari installed suji in every folder chosen. Fails when the
# user leaves it (Esc).
choose_interface() {
    local t def=suji
    CHOSEN_IFACE=$OPT_INTERFACE
    [ -z "$CHOSEN_IFACE" ] && [ "$NONINTERACTIVE" != 1 ] || return 0
    for t in "${TARGETS[@]}"; do
        if ! read_record "${C_DIR[t]}" 1 || [ "$(recorded_interface)" != suji ]; then def=uosc; break; fi
    done
    if [ "$MENU" = 1 ]; then
        menu_reset
        menu_item "$(T interface_uosc)" '' 0 0 uosc 0 1
        menu_item "$(T interface_suji)" "$(T interface_suji_note)" 0 0 suji 0 2
        [ "$def" = uosc ] || M_START=1
        if list_menu 0 "$(T interface_title)"; then
            [ "$M_CANCELLED" = 0 ] || return 1
            if [ "$M_INDEX" = 1 ]; then CHOSEN_IFACE=suji; else CHOSEN_IFACE=uosc; fi
            return 0
        fi
        MENU=0
    fi
    while :; do
        info "$(T interface_title)"
        info " 1) $(T interface_uosc)"
        info " 2) $(T interface_suji): $(T interface_suji_note)"
        if ! read_line "$(T interface_prompt "$def")"; then CHOSEN_IFACE=$def; return 0; fi
        trim "$REPLY_LINE"
        case $TRIMMED in
            '') CHOSEN_IFACE=$def; return 0 ;;
            1) CHOSEN_IFACE=uosc; return 0 ;;
            2) CHOSEN_IFACE=suji; return 0 ;;
        esac
        warn "$(T invalid)"
    done
}

# mpv missing: on macOS offer Homebrew, otherwise explain how to get it.
# Succeeds when mpv is there afterwards.
ensure_mpv() {
    MPV_EXE=$(hikari_find_mpv)
    if [ -n "$MPV_EXE" ]; then detail "$(T mpv_found "$(clean_text "$MPV_EXE")")"; return 0; fi
    if [ "$OS" != Darwin ] && { hikari_flatpak_mpv || hikari_snap_mpv; }; then return 0; fi
    warn "$(T none_found)"
    if [ "$OS" = Darwin ]; then
        local brew code
        brew=$(hikari_brew)
        if [ -n "$brew" ] && [ "$NONINTERACTIVE" != 1 ] && confirm "$(T brew_offer)" yes; then
            "$brew" install mpv
            code=$?
            [ "$code" = 0 ] || warn "$(T brew_failed "$code")"
            MPV_EXE=$(hikari_find_mpv)
            if [ -n "$MPV_EXE" ]; then detail "$(T mpv_found "$(clean_text "$MPV_EXE")")"; return 0; fi
        fi
        printf '%b\n' "$(T none_mac_help)"
    else
        printf '%b\n' "$(T none_linux_help)"
    fi
    return 1
}

# A hikari version as a record or this installer may say it: X.Y.Z, dev (a
# copy of the repository), X.Y.Z+dev.<commit> (a preview build made on X.Y.Z)
# or preview-<commit> (a preview build from before). Anything else is never
# shown: the record can be edited by anyone.
version_ok() {
    # Digits spelled out: [0-9] and [a-f] follow the locale, and in a UTF-8 one
    # may take in other digits (Arabic-Indic, fullwidth...).
    [[ $1 =~ ^[0123456789]{1,9}\.[0123456789]{1,9}\.[0123456789]{1,9}(\+dev\.[0123456789abcdef]{7,40})?$ ]] \
        || [ "$1" = dev ] || [[ $1 =~ ^preview-[0123456789abcdef]{7,40}$ ]]
}

# version_cmp <a> <b>: -1, 0 or 1 for two X.Y.Z versions, compared as numbers.
version_cmp() {
    local a=$1 b=$2 x y
    while [ -n "$a" ]; do
        x=$((10#${a%%.*})); y=$((10#${b%%.*}))
        if [ "$x" -lt "$y" ]; then printf -- -1; return; fi
        if [ "$x" -gt "$y" ]; then printf 1; return; fi
        case $a in *.*) a=${a#*.}; b=${b#*.} ;; *) a='' ;; esac
    done
    printf 0
}

# version_before <recorded> <X.Y.Z>: success when a record's hikari version is
# known to be older than X.Y.Z: X.Y.Z (a leading v allowed), a preview build
# X.Y.Z+dev.<commit> counted as the release it is made on, or preview-<commit>
# (the builds from before 0.11.0). dev (a copy of the repository, any version)
# and anything else are not.
version_before() {
    local v=${1#v}
    [[ $1 =~ ^preview-[0123456789abcdef]{7,40}$ ]] && return 0
    [[ $v =~ ^[0123456789]{1,9}\.[0123456789]{1,9}\.[0123456789]{1,9}(\+dev\.[0123456789abcdef]{7,40})?$ ]] || return 1
    [ "$(version_cmp "${v%%+*}" "$2")" = -1 ]
}

# What folder $1 has: the hikari version of its record (compared with this
# installer's when this one is a release and the record a release or a
# preview build made on one, by that release), sosc, hikari files without a
# record, or nothing. Only reads.
version_state() {
    local dir=$1 f base
    if read_record "$dir" 1; then
        rec_get hikari_version
        if ! version_ok "$REC_VALUE"; then T version_unknown; return; fi
        if [[ $REC_VALUE =~ ^[0123456789.]+$ ]] && [[ $HIKARI_VERSION =~ ^[0123456789]+\.[0123456789]+\.[0123456789]+$ ]]; then
            case $(version_cmp "$REC_VALUE" "$HIKARI_VERSION") in
                -1) T version_older "$REC_VALUE" ;;
                0) T version_same "$REC_VALUE" ;;
                *) T version_newer "$REC_VALUE" ;;
            esac
            return
        fi
        # A preview build counts as the release it is made on.
        base=${REC_VALUE%%+dev.*}
        if [ "$base" != "$REC_VALUE" ] && [[ $HIKARI_VERSION =~ ^[0123456789]+\.[0123456789]+\.[0123456789]+$ ]]; then
            case $(version_cmp "$base" "$HIKARI_VERSION") in
                -1) T version_dev_older "$REC_VALUE" "$base" ;;
                0) T version_dev_same "$REC_VALUE" "$base" ;;
                *) T version_dev_newer "$REC_VALUE" "$base" ;;
            esac
            return
        fi
        T version_installed "$REC_VALUE"
        return
    fi
    if sosc_present "$dir"; then T version_sosc; return; fi
    for f in "$dir"/scripts/hikari-*.lua; do
        if [ -f "$f" ]; then T version_manual; return; fi
    done
    T version_none
}

# --version and the menu's "Show installed version": this installer's version
# and the one in each config folder found (and each --target). Changes nothing.
show_versions() {
    local i=0 t
    info "$(T version_installer "$HIKARI_VERSION")"
    MPV_EXE=$(hikari_find_mpv)
    find_candidates
    for t in ${OPT_TARGETS[@]+"${OPT_TARGETS[@]}"}; do
        if abs_path "$t" >/dev/null; then add_candidate folder "$t" ''; else warn "$(T path_bad "$(clean_text "$t")")"; fi
    done
    [ "${#C_DIR[@]}" -gt 0 ] || info "$(T version_nothing)"
    while [ "$i" -lt "${#C_DIR[@]}" ]; do
        info "$(T version_folder "$(kind_label "${C_KIND[i]}")" "$(clean_text "${C_DIR[i]}")" "$(version_state "${C_DIR[i]}")")"
        i=$((i + 1))
    done
}

hikari_cleanup() {
    spin_stop
    # A bar cut short (Ctrl+C) is taken off its line.
    if [ "${BAR_ACTIVE:-0}" = 1 ]; then printf '\r\033[K'; BAR_ACTIVE=0; fi
    STEP_LABEL=''
    [ -z "$STTY_SAVED" ] || menu_exit
    if [ -n "${TEMP_DIR:-}" ] && [ -d "$TEMP_DIR" ]; then rm -rf "$TEMP_DIR"; fi
    TEMP_DIR=''
}

usage() { T usage; printf '\n'; }

parse_args() {
    OPT_ACTION=''
    OPT_YES=0
    OPT_NO_MENU=0
    OPT_ANIME4K=''
    OPT_INTERFACE=''
    OPT_VERSION=0
    OPT_VERBOSE=0
    OPT_TARGETS=()
    while [ $# -gt 0 ]; do
        case $1 in
            --install) OPT_ACTION=install ;;
            --uninstall) OPT_ACTION=uninstall ;;
            --yes | -y) OPT_YES=1 ;;
            --no-menu) OPT_NO_MENU=1 ;;
            --version | -V) OPT_VERSION=1 ;;
            --verbose | -v) OPT_VERBOSE=1 ;;
            --anime4k)
                [ $# -ge 2 ] || { error "$(T bad_option "$1")"; return 2; }
                case $2 in yes | no) OPT_ANIME4K=$2 ;; *) error "$(T bad_option "$1 $2")"; return 2 ;; esac
                shift
                ;;
            --anime4k=*)
                case ${1#*=} in yes | no) OPT_ANIME4K=${1#*=} ;; *) error "$(T bad_option "$1")"; return 2 ;; esac
                ;;
            --interface)
                [ $# -ge 2 ] || { error "$(T bad_option "$1")"; return 2; }
                case $2 in uosc | suji) OPT_INTERFACE=$2 ;; *) error "$(T bad_option "$1 $2")"; return 2 ;; esac
                shift
                ;;
            --interface=*)
                case ${1#*=} in uosc | suji) OPT_INTERFACE=${1#*=} ;; *) error "$(T bad_option "$1")"; return 2 ;; esac
                ;;
            --target)
                if [ $# -lt 2 ] || [ -z "$2" ]; then error "$(T bad_option "$1")"; return 2; fi
                OPT_TARGETS[${#OPT_TARGETS[@]}]=$2
                shift
                ;;
            --target=*) OPT_TARGETS[${#OPT_TARGETS[@]}]=${1#*=} ;;
            -h | --help) usage; return 1 ;;
            *) error "$(T bad_option "$1")"; return 2 ;;
        esac
        shift
    done
    return 0
}

main() {
    # Unset variables are errors; every other failure is checked where it
    # happens (no set -e: its rules in functions and conditions are a trap).
    set -u
    hikari_defaults
    STTY_SAVED=''
    HIKARI_LANG_CODE=$(hikari_language)
    VERBOSE=0
    HAVE_INPUT=0
    SPIN_PID=''
    SPIN_HOLD=0
    BAR_ACTIVE=0
    STEP_LABEL=''
    UI_BLANK=0
    M_HEADER=()
    M_START=0
    CHOSEN_IFACE=''
    ui_setup
    SCRIPT_FILE=${BASH_SOURCE[0]:-}
    HIKARI_ERR=''
    TEMP_DIR=''
    REFUSED=0
    USAGE_ERROR=0
    MPV_EXE=''
    local rc
    parse_args "$@"
    rc=$?
    case $rc in 0) ;; 1) return 0 ;; *) usage >&2; return 2 ;; esac
    VERBOSE=$OPT_VERBOSE
    package_setup || return 2

    trap 'hikari_cleanup' EXIT
    trap 'hikari_cleanup; trap - EXIT; exit 130' INT
    trap 'hikari_cleanup; trap - EXIT; exit 143' TERM

    OS=$(hikari_uname)
    case $OS in Darwin | Linux) ;; *) error "$(T unsupported_os "$OS")"; return 2 ;; esac
    # Only reading: no curl, unzip or terminal needed.
    if [ "$OPT_VERSION" = 1 ]; then show_versions; return 0; fi
    local tool
    for tool in curl unzip; do
        command -v "$tool" >/dev/null 2>&1 || { error "$(T missing_tool "$tool")"; return 2; }
    done

    io_setup
    ui_setup
    NONINTERACTIVE=0
    if [ "$OPT_YES" = 1 ] || [ "$HAVE_INPUT" != 1 ]; then NONINTERACTIVE=1; fi

    if [ "$VERBOSE" = 1 ]; then
        info "$(T title)"
    else
        ui_line ''
        ui_line "  $(paint '1;36' hikari) $HIKARI_VERSION"
        ui_line ''
    fi
    case $HIKARI_VERSION in preview-* | *+dev.*) warn "$(T preview_note "$HIKARI_VERSION" "$HIKARI_STABLE_INSTALL")" ;; esac
    [ "$HAVE_INPUT" = 1 ] || [ "$OPT_YES" = 1 ] || warn "$(T no_input)"
    local action=$OPT_ACTION
    if [ -z "$action" ]; then
        if [ "$NONINTERACTIVE" = 1 ]; then
            action=install
        else
            while [ -z "$action" ]; do
                main_choice || return 0
                case $SEL in
                    1) action=install ;;
                    2) action=uninstall ;;
                    3) show_versions; info '' ;;
                    0) say "$(T cancelled)"; return 0 ;;
                    *) warn "$(T invalid)" ;;
                esac
            done
        fi
    fi

    if [ "$(id -u)" = 0 ]; then
        warn "$(T root_warn)"
        if [ "$NONINTERACTIVE" = 1 ]; then error "$(T root_refused)"; return 2; fi
        confirm "$(T root_confirm)" no || { say "$(T cancelled)"; return 0; }
    fi

    detail "$(T detecting)"
    if [ "$action" = install ]; then
        ensure_mpv || return 2
        if [ "$OS" = Darwin ] && hikari_iina; then notice "$(T iina_note)"; fi
    else
        MPV_EXE=$(hikari_find_mpv)
    fi
    [ -z "${MPV_HOME:-}" ] || detail "$(T mpv_home_note "$(clean_text "$MPV_HOME")")"
    find_candidates
    choose_targets "$action"
    rc=$?
    if [ "$rc" != 0 ]; then
        [ "$USAGE_ERROR" = 1 ] && return 2
        say "$(T cancelled)"
        return 0
    fi
    check_targets "$action"
    if [ "$REFUSED" = 1 ] && [ "$NONINTERACTIVE" = 1 ]; then return 2; fi
    if [ "${#TARGETS[@]}" -eq 0 ]; then
        if [ "$NONINTERACTIVE" = 1 ]; then error "$(T usage_none)"; return 2; fi
        say "$(T cancelled)"
        return 0
    fi
    if [ "$action" = install ] && ! choose_interface; then
        say "$(T cancelled)"
        return 0
    fi

    STAMP=$(date +%Y%m%d-%H%M%S)
    local done_count=0 t many=0 first=1
    [ "${#TARGETS[@]}" -le 1 ] || many=1
    # Warnings or questions after the title: a blank line before the folders.
    [ "$FANCY" != 1 ] || [ "$UI_BLANK" = 1 ] || ui_line ''
    # One folder: its name above the downloads. Several: above each block.
    if [ "$many" = 0 ]; then ui_folder "${TARGETS[0]}"; ui_line ''; fi
    if [ "$action" = install ]; then
        TEMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/hikari-install.XXXXXX") || { error "$(T error_generic mktemp)"; return 1; }
        if ! get_source; then error "$(T error_generic "$(clean_text "$HIKARI_ERR")")"; return 1; fi
        # Only what some folder lacks is downloaded, all of it checked before
        # any folder is touched.
        plan_downloads
        if ! get_artifacts; then error "$(T error_generic "$(clean_text "$HIKARI_ERR")")"; return 1; fi
        A4K_SRC=''
        A4K_ERROR=''
        A4K_SRC_SUMS=()
        if [ "$NEED_A4K" = 1 ]; then
            get_anime4k || :
        elif [ "$A4K_ALL_UPTODATE" = 1 ]; then
            row_done Anime4K ok "$(T ui_uptodate)"
        fi
        ui_line ''
    fi
    for t in "${TARGETS[@]}"; do
        HIKARI_ERR=''
        if [ "$many" = 1 ]; then
            [ "$first" = 1 ] || ui_line ''
            ui_folder "$t"
        fi
        first=0
        if [ "$action" = install ]; then
            if install_target "$t"; then done_count=$((done_count + 1)); else error "$(T target_failed "$(clean_text "${C_DIR[t]}")" "$(clean_text "$HIKARI_ERR")")"; fi
        else
            if uninstall_target "$t"; then done_count=$((done_count + 1)); else error "$(T target_failed "$(clean_text "${C_DIR[t]}")" "$(clean_text "$HIKARI_ERR")")"; fi
        fi
    done
    hikari_cleanup
    if [ "$VERBOSE" = 1 ]; then
        info ''
        info "$(T summary "$done_count" "${#TARGETS[@]}")"
        [ "$done_count" -eq 0 ] || info "$(T restart)"
    elif [ "$many" = 1 ]; then
        ui_line ''
        ui_line "  $(T summary "$done_count" "${#TARGETS[@]}")"
        [ "$done_count" -eq 0 ] || ui_line "  $(T restart)"
    elif [ "$done_count" = 1 ]; then
        ui_line "    $(T restart)"
    fi
    ui_line ''
    [ "$done_count" -eq "${#TARGETS[@]}" ] || return 1
    return 0
}

# Braces: a download cut anywhere in this line is a syntax error, never a call.
{ main "$@"; }
