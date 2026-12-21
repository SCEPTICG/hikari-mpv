#!/bin/bash
# shellcheck shell=bash
#
# The work of "Install hikari.app", the macOS installer of hikari. The app
# (installer/macos/installer.applescript) only shows the dialogs and runs this
# file, from Contents/Resources/hikari-installer/, where
# tools/build-macos-installer.sh puts it next to:
#
#   languages.txt   the texts of the dialogs (installer/macos/languages.txt)
#   default-app.js  makes an mpv.app the default app of video files
#   bundle.txt      arch=arm|intel and mpv_version=X.Y.Z of this disk image
#   mpv.tar.gz      mpv.app, the official build of mpv for that arch, unchanged
#   hikari/         hikari.sh with its version filled in (hikari/install) and
#                   the files of the release zip (hikari/portable_config...)
#
#   install.sh lang                    the language of the dialogs
#   install.sh text <key> [value]      a text of languages.txt in that language
#                                      (value fills in its %s)
#   install.sh check                   fails (exit 3, the reason on stderr) when
#                                      this Mac cannot take this disk image
#   install.sh interface               the interface hikari has now: uosc or suji
#                                      (uosc when hikari is not installed)
#   install.sh install uosc|suji yes|no
#                                      installs: mpv.app when this Mac has no mpv,
#                                      then hikari with that interface, then (yes)
#                                      mpv.app as the app of video files. Prints
#                                      the last message; on failure exit 1 (3 when
#                                      mpv is open) with the message on stderr.
#
# It asks nothing and needs no administrator password: it only writes in the
# user's home folder (~/Applications/mpv.app, the mpv config folder through
# hikari.sh, ~/Library/Logs/hikari-installer.log and
# ~/Library/Application Support/hikari/mpv-app.txt).
#
# mpv: an mpv of Homebrew or MacPorts, /Applications/mpv.app or a
# ~/Applications/mpv.app this installer did not put there is used as it is, and
# no other mpv is installed. Otherwise mpv.app goes to ~/Applications/mpv.app
# (replacing the one this installer put there before, which mpv-app.txt
# recognises by the SHA256 of its code signature), and only that copy loses
# the quarantine attribute.
#
# hikari: hikari.sh --install --yes --interface <choice>, as from the Terminal,
# so the config folder, backups, record, Anime4K choice and language are
# exactly those of hikari.sh (on a first install it writes the first language
# of macOS into hikari-language.conf). It downloads uosc or suji, thumbfast and
# Anime4K at its pinned versions, checked by SHA256.
#
# Written for the bash 3.2 of macOS. tests/macos-installer.test.sh runs it on
# Linux and macOS with stand-ins for the macOS commands. For the tests only:
# HIKARI_MAC_ROOT goes before the system folders it looks at (/Applications,
# /opt/homebrew...) and HIKARI_INSTALLER_LANG chooses the language.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
ROOT=${HIKARI_MAC_ROOT:-}
LANGS='en es pt-BR pt-PT de fr it pl ro ru tr uk zh-Hans zh-Hant'
# The extensions the Windows installer offers "Open with" for (installer/hikari.nsi).
VIDEO_EXTS=(mkv mp4 m4v webm avi mov wmv flv ts m2ts mts ogv mpg mpeg 3gp)
NL='
'

# The language of the dialogs: the first language of macOS when it is one of
# LANGS (es-MX is es, pt is pt-BR, zh-TW is zh-Hant...), else English. The
# first one only, as hikari.sh does for hikari's own language.
installer_language() {
    local first tag
    if [ -n "${HIKARI_INSTALLER_LANG:-}" ]; then
        case " $LANGS " in *" $HIKARI_INSTALLER_LANG "*) printf '%s' "$HIKARI_INSTALLER_LANG"; return 0 ;; esac
    fi
    # The line after "(", without blanks, quotes or commas.
    first=$(defaults read -g AppleLanguages 2>/dev/null | tr -d ' \t",' | grep -v '^($' | head -n 1)
    tag=$(printf '%s' "$first" | LC_ALL=C tr '[:upper:]_' '[:lower:]-')
    case $tag in
        es | es-*) printf es ;;
        pt | pt-br | pt-br-*) printf pt-BR ;;
        pt-*) printf pt-PT ;;
        zh | zh-*)
            case "$tag-" in
                *-hans-*) printf zh-Hans ;;
                *-hant-* | *-tw-* | *-hk-* | *-mo-*) printf zh-Hant ;;
                *) printf zh-Hans ;;
            esac
            ;;
        en | en-* | de | de-* | fr | fr-* | it | it-* | pl | pl-* | ro | ro-* | ru | ru-* | tr | tr-* | uk | uk-*)
            printf '%s' "${tag%%-*}" ;;
        *) printf en ;;
    esac
}

# lookup <language> <key>: the raw text, or nothing.
lookup() {
    awk -v sec="[$1]" -v key="$2=" '
        /^\[/ { insec = ($0 == sec); next }
        insec && index($0, key) == 1 { print substr($0, length(key) + 1); exit }' "$HERE/languages.txt"
}

# text <key> [value]: the text in the language of the dialogs (English when
# that language lacks it), \n as line breaks, value in place of %s.
text() {
    local s pat='%s'
    s=$(lookup "$LANG_CODE" "$1")
    [ -n "$s" ] || s=$(lookup en "$1")
    [ -n "$s" ] || return 1
    s=${s//\\n/$NL}
    [ $# -lt 2 ] || s=${s//"$pat"/"$2"}
    printf '%s' "$s"
}

# stop <exit code> <key> [value]: the text on stderr (the app shows it), and out.
stop() {
    local code=$1
    shift
    text "$@" >&2
    [ -z "${LOG:-}" ] || printf 'stopped: %s\n' "$1" >>"$LOG"
    exit "$code"
}

sha256() {
    if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
    else sha256sum "$1" | cut -d' ' -f1
    fi
}

# bundle <key>: a value of bundle.txt.
bundle() { sed -n "s/^$1=//p" "$HERE/bundle.txt" 2>/dev/null | head -n 1; }

# The checks before any question: macOS 15 or later (what the official mpv
# builds need) and the processor this disk image is for.
check() {
    local version major apple arch
    version=$(sw_vers -productVersion 2>/dev/null)
    major=${version%%.*}
    case $major in '' | *[!0123456789]*) stop 3 need_macos ;; esac
    [ "$major" -ge 15 ] || stop 3 need_macos
    arch=$(bundle arch)
    # 1 on Apple silicon, also for a process under Rosetta.
    apple=$(sysctl -n hw.optional.arm64 2>/dev/null)
    case $arch in
        arm) [ "$apple" = 1 ] || stop 3 wrong_arch_arm ;;
        intel) [ "$apple" != 1 ] || stop 3 wrong_arch_intel ;;
        *) printf 'install.sh: bundle.txt has no arch\n' >&2; exit 1 ;;
    esac
    case ${HOME:-} in /?*) [ -d "$HOME" ] || { printf 'install.sh: no home folder\n' >&2; exit 1; } ;;
        *) printf 'install.sh: no home folder\n' >&2; exit 1 ;;
    esac
}

# The interface of the hikari install mpv reads (the record of hikari.sh in
# ~/.config/mpv, or ~/.mpv while that folder does not exist), uosc otherwise.
current_interface() {
    local dir=$HOME/.config/mpv found
    if [ ! -d "$dir" ] && [ -d "$HOME/.mpv" ]; then dir=$HOME/.mpv; fi
    found=$(LC_ALL=C grep -E '^interface=(uosc|suji)'$'\r''?$' "$dir/hikari-installed.txt" 2>/dev/null |
        head -n 1 | LC_ALL=C tr -d '\r')
    case $found in interface=suji) printf suji ;; *) printf uosc ;; esac
}

# The ~/Applications/mpv.app this installer put there: the SHA256 of its code
# signature (CodeResources) is the one mpv-app.txt recorded.
ours() {
    local rec sum
    [ -f "$MARKER" ] && [ -f "$USER_APP/Contents/_CodeSignature/CodeResources" ] || return 1
    rec=$(sed -n 's/^code_resources_sha256=//p' "$MARKER" | head -n 1)
    sum=$(sha256 "$USER_APP/Contents/_CodeSignature/CodeResources")
    [ -n "$rec" ] && [ "$rec" = "$sum" ]
}

# Sets FOREIGN=1 when this Mac already has an mpv to use, and APP to the
# mpv.app for video files (/Applications first, then ~/Applications), if any.
find_mpv() {
    local p
    FOREIGN=0
    APP=''
    for p in "$ROOT/opt/homebrew/bin/mpv" "$ROOT/usr/local/bin/mpv" "$ROOT/opt/local/bin/mpv"; do
        if [ -x "$p" ]; then FOREIGN=1; printf 'mpv found: %s\n' "$p" >>"$LOG"; fi
    done
    if [ -x "$ROOT/Applications/mpv.app/Contents/MacOS/mpv" ]; then
        FOREIGN=1
        APP=$ROOT/Applications/mpv.app
        printf 'mpv found: %s\n' "$APP" >>"$LOG"
    fi
    if [ -e "$USER_APP" ]; then
        if ours; then
            printf 'mpv found: %s (installed by this installer before)\n' "$USER_APP" >>"$LOG"
        else
            FOREIGN=1
            printf 'mpv found: %s\n' "$USER_APP" >>"$LOG"
        fi
        [ -n "$APP" ] || APP=$USER_APP
    fi
}

# mpv.app of this disk image into ~/Applications/mpv.app (in place of ours).
install_mpv() {
    local version sum
    version=$(bundle mpv_version)
    mkdir -p "$HOME/Applications" 2>>"$LOG" || return 1
    # Unpacked next to its place, then moved in: no half mpv.app if it fails.
    TMP_APP=$(mktemp -d "$HOME/Applications/.hikari-mpv.XXXXXX" 2>>"$LOG") || return 1
    # -p: the code signature of mpv.app is in extended attributes of the
    # tarball, which bsdtar only restores with -p when not run as root.
    tar -xpzf "$HERE/mpv.tar.gz" -C "$TMP_APP" >>"$LOG" 2>&1 || return 1
    [ -x "$TMP_APP/mpv.app/Contents/MacOS/mpv" ] || { printf 'mpv.tar.gz has no mpv.app\n' >>"$LOG"; return 1; }
    # Only this copy: what came from the disk image may carry the quarantine
    # attribute of the download, and Gatekeeper would stop mpv at every start.
    xattr -dr com.apple.quarantine "$TMP_APP/mpv.app" >>"$LOG" 2>&1 || true
    sum=$(sha256 "$TMP_APP/mpv.app/Contents/_CodeSignature/CodeResources") || return 1
    if [ -e "$USER_APP" ]; then
        # find_mpv only lets this happen for ours.
        rm -rf "$USER_APP" || return 1
    fi
    mv "$TMP_APP/mpv.app" "$USER_APP" || return 1
    rmdir "$TMP_APP" 2>/dev/null
    TMP_APP=''
    mkdir -p "$(dirname "$MARKER")" 2>>"$LOG" || return 1
    printf 'path=%s\nmpv_version=%s\ncode_resources_sha256=%s\n' "$USER_APP" "$version" "$sum" >"$MARKER" || return 1
    printf 'mpv %s installed in %s\n' "$version" "$USER_APP" >>"$LOG"
    APP=$USER_APP
}

cleanup() {
    if [ -n "${TMP_APP:-}" ] && [ -d "$TMP_APP" ]; then rm -rf "$TMP_APP"; fi
}

install_all() {
    local iface=${1:-} videos=${2:-} note='' code shown
    case $iface in uosc | suji) ;; *) usage ;; esac
    case $videos in yes | no) ;; *) usage ;; esac
    [ $# -eq 2 ] || usage
    check
    USER_APP=$HOME/Applications/mpv.app
    MARKER="$HOME/Library/Application Support/hikari/mpv-app.txt"
    LOG=$HOME/Library/Logs/hikari-installer.log
    if ! mkdir -p "$HOME/Library/Logs" || ! : >"$LOG"; then
        LOG=''
        printf 'install.sh: cannot write ~/Library/Logs\n' >&2
        exit 1
    fi
    shown="~${LOG#"$HOME"}"
    TMP_APP=''
    trap cleanup EXIT
    printf 'hikari installer for macOS (mpv %s, %s), %s\ninterface=%s videos=%s language=%s\n' \
        "$(bundle mpv_version)" "$(bundle arch)" "$(date 2>/dev/null)" "$iface" "$videos" "$LANG_CODE" >>"$LOG"

    if pgrep -x mpv >/dev/null 2>&1; then stop 3 mpv_running; fi

    find_mpv
    if [ "$FOREIGN" = 0 ]; then
        install_mpv || stop 1 failed "$shown"
    fi

    printf '\n--- hikari.sh --install --yes --interface %s\n' "$iface" >>"$LOG"
    # hikari.sh speaks Spanish or English: the log in the closer of the two.
    case $LANG_CODE in es) HIKARI_LANG=es ;; *) HIKARI_LANG=en ;; esac
    NO_COLOR=1 HIKARI_LANG=$HIKARI_LANG /bin/bash "$HERE/hikari/install/hikari.sh" --install --yes --interface "$iface" \
        </dev/null >>"$LOG" 2>&1
    code=$?
    printf -- '--- hikari.sh exit code %s\n' "$code" >>"$LOG"
    [ "$code" = 0 ] || stop 1 failed "$shown"

    if [ "$videos" = yes ]; then
        if [ -z "$APP" ]; then
            note=done_videos_no_app
        else
            printf '\n--- default app of video files: %s\n' "$APP" >>"$LOG"
            osascript -l JavaScript "$HERE/default-app.js" "$APP" "${VIDEO_EXTS[@]}" >>"$LOG" 2>&1 || note=done_videos_failed
        fi
    fi
    text 'done'
    [ -z "$note" ] || printf '\n\n%s' "$(text "$note")"
    printf '\ndone\n' >>"$LOG"
}

usage() {
    printf 'usage: install.sh lang | text <key> [value] | check | interface | install uosc|suji yes|no\n' >&2
    exit 2
}

LANG_CODE=$(installer_language)
case ${1:-} in
    lang) [ $# -eq 1 ] || usage; printf '%s' "$LANG_CODE" ;;
    text)
        case $# in 2) text "$2" || usage ;; 3) text "$2" "$3" || usage ;; *) usage ;; esac
        ;;
    check) [ $# -eq 1 ] || usage; check ;;
    interface) [ $# -eq 1 ] || usage; current_interface ;;
    install) shift; install_all "$@" ;;
    *) usage ;;
esac
