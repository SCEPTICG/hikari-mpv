#!/bin/bash
# shellcheck shell=bash
#
# The work of the macOS installer of hikari, hikari-setup-<version>-macos.pkg.
# The package (tools/build-macos-installer.sh, installer/macos/distribution.xml)
# only shows the pages of the Installer. Its postinstall
# (installer/macos/postinstall) runs "install.sh pkg" as the user who
# installs, from hikari-installer/ in the package's scripts, where it sits
# next to:
#
#   languages.txt   the texts (installer/macos/languages.txt)
#   default-app.js  makes an mpv.app the default app of video files
#   hikari.icns     hikari's icon, for the dialogs
#   hikari/         hikari.sh with its version filled in (hikari/install) and
#                   the files of the release zip (hikari/portable_config...)
#
# The package holds no mpv: when it is needed, mpv.app is downloaded during
# the install from mpv's own release (pinned below, checked by SHA256).
#
#   install.sh lang                    the language of the messages
#   install.sh text <key> [value]      a text of languages.txt in that language
#                                      (value fills in its %s)
#   install.sh check                   fails (exit 3, the reason on stderr) when
#                                      this Mac is older than macOS 15
#   install.sh interface               the interface hikari has now: uosc or suji
#                                      (uosc when hikari is not installed)
#   install.sh script alert|ask        the AppleScript of a dialog (for the CI)
#   install.sh pkg                     what the package runs: asks the questions
#                                      of the Windows installer in dialogs of the
#                                      user's session (the interface, with the
#                                      one hikari has as default; open videos
#                                      with hikari, Yes by default), then install
#                                      with the answers. mpv open: exit 3 before
#                                      asking. Cancel: exit 4, nothing
#                                      changed. Without a window session (the
#                                      installer command, SSH): as hikari.sh,
#                                      the interface hikari has and no change to
#                                      video files.
#   install.sh install uosc|suji yes|no
#                                      installs: mpv.app when this Mac has no mpv,
#                                      then hikari with that interface, then (yes)
#                                      mpv.app as the app of video files. Prints
#                                      the last message; on failure exit 1 (3 when
#                                      mpv is open) with the message on stderr.
#
# The Installer has no place for a message of a script: what stops the install
# (mpv open, the download of mpv, hikari.sh failing) and what it could not do
# (open videos with mpv) are also shown in a dialog of the user's session
# (osascript, display dialog with hikari's icon), which waits for OK at most 5
# minutes; not without a window session. The Installer then says the install
# failed, or finishes; everything is in the log.
#
# It needs no administrator password: it only writes in the
# user's home folder (~/Applications/mpv.app, the mpv config folder through
# hikari.sh, ~/Library/Logs/hikari-installer.log and
# ~/Library/Application Support/hikari/mpv-app.txt).
#
# mpv: an mpv of Homebrew or MacPorts, /Applications/mpv.app or a
# ~/Applications/mpv.app this installer did not put there is used as it is, and
# no other mpv is installed. Otherwise the official build of mpv for this
# processor is downloaded (/usr/bin/curl, HTTPS only), checked against its
# SHA256, its mpv.tar.gz checked entry by entry (only plain files and folders
# inside mpv.app, no links, no .., no special or group/other-writable modes, no
# ACL or file flag records, pax extended attributes only for the code signature),
# and mpv.app unpacked into ~/Applications/mpv.app (replacing the one this
# installer put there before, which mpv-app.txt recognises by the SHA256 of
# its code signature); only that copy loses the quarantine attribute. If the
# download or a check fails, nothing is changed. With an mpv but no mpv.app,
# an app of the user's own called /Applications/mpv.app (a launcher) is the
# one for video files.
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
# /opt/homebrew...), HIKARI_INSTALLER_LANG chooses the language and, only with
# HIKARI_MAC_ROOT set, HIKARI_TEST_CURL replaces /usr/bin/curl and
# HIKARI_TEST_MPV_SHA256 the SHA256 of the mpv download.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
ROOT=${HIKARI_MAC_ROOT:-}
LANGS='en es pt-BR pt-PT de fr it pl ro ru tr uk zh-Hans zh-Hant'
# The extensions the Windows installer offers "Open with" for (installer/hikari.nsi).
VIDEO_EXTS=(mkv mp4 m4v webm avi mov wmv flv ts m2ts mts ogv mpg mpeg 3gp)
NL='
'

# mpv for macOS: the official builds of mpv's release, one per processor
# (macOS 15 or later). Renovate tells when a new one is out; the SHA256 are
# updated by hand.
MPV_VERSION='0.42.0'
MPV_ARM_URL='https://github.com/mpv-player/mpv/releases/download/v0.42.0/mpv-v0.42.0-macos-15-arm.zip'
MPV_ARM_SHA256='be1b8d2445e6880860869c080b8710dee189721f1fa4689840db6a2c10d7be69'
MPV_INTEL_URL='https://github.com/mpv-player/mpv/releases/download/v0.42.0/mpv-v0.42.0-macos-15-intel.zip'
MPV_INTEL_SHA256='2d2f34350ff844b6014c35f21ca142937275e19c0c673150a8564fcd2f3bfa14'
CURL=/usr/bin/curl
if [ -n "$ROOT" ]; then
    CURL=${HIKARI_TEST_CURL:-$CURL}
    if [ -n "${HIKARI_TEST_MPV_SHA256:-}" ]; then
        MPV_ARM_SHA256=$HIKARI_TEST_MPV_SHA256
        MPV_INTEL_SHA256=$HIKARI_TEST_MPV_SHA256
    fi
fi

# The language of the messages: the first language of macOS when it is one of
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

# text <key> [value]: the text in the language of the messages (English when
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

# The AppleScript of the dialogs (install.sh script alert|ask prints it, for
# tools/test-macos.sh to compile). The texts come as arguments (argv), never into the
# script. Both show hikari's icon (item 1, hikari.icns), or a standard one
# when it cannot be read.
#   alert: item 2 the text, item 3 the OK button, item 4 stop or note.
#   ask:   item 2 the question, item 3 Cancel, items 4 and 5 the answers,
#          item 6 the default one. Prints the button chosen ("" when no one
#          answered in 10 minutes).
ALERT_SCRIPT='on run argv
activate
set ic to note
if item 4 of argv is "stop" then set ic to stop
try
set ic to (POSIX file (item 1 of argv)) as alias
end try
display dialog (item 2 of argv) with title "hikari" buttons {item 3 of argv} default button 1 with icon ic giving up after 300
end run'
ASK_SCRIPT='on run argv
-- question
activate
set ic to note
try
set ic to (POSIX file (item 1 of argv)) as alias
end try
set r to display dialog (item 2 of argv) with title "hikari" buttons {item 3 of argv, item 4 of argv, item 5 of argv} default button (item 6 of argv) cancel button (item 3 of argv) with icon ic giving up after 600
return button returned of r
end run'

# alert critical|informational <text>: the text in a dialog of the user's
# session with hikari's icon (stop or note when it is missing), only while
# installing with a window session (ALERTS=1). Waits for OK, at most 5
# minutes.
alert() {
    local icon=note
    [ "${ALERTS:-0}" = 1 ] || return 0
    [ "$1" != critical ] || icon=stop
    osascript -e "$ALERT_SCRIPT" "$HERE/hikari.icns" "$2" "$(text button_ok)" "$icon" \
        </dev/null >>"${LOG:-/dev/null}" 2>&1 || true
}

# ask <text> <button> <button> <default button>: a question in a dialog of the
# user's session, with hikari's icon and Cancel first. Sets ANSWER to the
# button chosen and returns 0; returns 2 when the user cancelled (-128), 1 when
# there is no answer (no window session, an error, or no one answered in 10
# minutes), with the reason in ASK_ERROR. Only the button is read from stdout:
# what osascript says on stderr is kept apart.
ask() {
    local errfile code
    ANSWER='' ASK_ERROR=''
    # /tmp as well, in case the Installer gives a TMPDIR the user cannot write to.
    errfile=$(mktemp "${TMPDIR:-/tmp}/hikari-ask.XXXXXX" 2>/dev/null || mktemp /tmp/hikari-ask.XXXXXX) ||
        { ASK_ERROR='mktemp failed'; return 1; }
    ANSWER=$(osascript -e "$ASK_SCRIPT" "$HERE/hikari.icns" "$1" "$(text button_cancel)" "$2" "$3" "$4" \
        </dev/null 2>"$errfile")
    code=$?
    ASK_ERROR=$(tr '\n' ' ' <"$errfile")
    rm -f "$errfile"
    if [ "$code" != 0 ]; then
        case $ASK_ERROR in *'(-128)'*) return 2 ;; esac
        ASK_ERROR="osascript exit $code: $ASK_ERROR"
        return 1
    fi
    if [ "$ANSWER" = "$2" ] || [ "$ANSWER" = "$3" ]; then return 0; fi
    ASK_ERROR="no answer in 10 minutes (osascript printed \"$ANSWER\") $ASK_ERROR"
    return 1
}

# A window session to ask in: not the installer command (COMMAND_LINE_INSTALL,
# when it sets it), and the user at the Mac's screen is this user.
gui_session() {
    [ -z "${COMMAND_LINE_INSTALL:-}" ] || return 1
    [ "$(stat -f %Su /dev/console 2>/dev/null)" = "$(id -un 2>/dev/null)" ]
}

# install.sh pkg: the checks, the questions, then install_all. MODE says in
# the log how the answers were taken.
install_pkg() {
    local iface videos=no yes code gui=0
    [ $# -eq 0 ] || usage
    check
    ! gui_session || gui=1
    # mpv open: say it before asking anything (install_all checks it again).
    if pgrep -U "$(id -u)" -x mpv >/dev/null 2>&1; then
        ALERTS=$gui
        stop 3 mpv_running
    fi
    iface=$(current_interface)
    ALERTS=0
    MODE="no window session: as hikari.sh"
    if [ "$gui" = 1 ]; then
        yes=$(text button_yes)
        ask "$(text interface)" suji uosc "$iface"
        code=$?
        if [ "$code" = 0 ]; then
            iface=$ANSWER
            ALERTS=1
            MODE='asked in dialogs'
            ask "$(text videos)" "$(text button_no)" "$yes" "$yes"
            code=$?
            if [ "$code" = 0 ]; then
                [ "$ANSWER" != "$yes" ] || videos=yes
            elif [ "$code" = 1 ]; then
                MODE="asked in dialogs; no answer to open videos, so no: $ASK_ERROR"
            fi
        elif [ "$code" = 1 ]; then
            MODE="no answer to the dialog, as hikari.sh: $ASK_ERROR"
        fi
        # Cancel: before anything is changed.
        if [ "$code" = 2 ]; then
            text cancelled >&2
            exit 4
        fi
        # The reason a dialog failed also goes to the Installer's log.
        [ "$code" = 0 ] || printf 'install.sh: %s\n' "$MODE" >&2
    fi
    install_all "$iface" "$videos"
}

# stop <exit code> <key> [value]: the text on stderr (in the Installer's log)
# and in a dialog while installing, and out.
stop() {
    local code=$1
    shift
    text "$@" >&2
    alert critical "$(text "$@")"
    [ -z "${LOG:-}" ] || printf 'stopped: %s\n' "$1" >>"$LOG"
    exit "$code"
}

sha256() {
    if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
    else sha256sum "$1" | cut -d' ' -f1
    fi
}

# The checks before anything else (before the questions of install.sh pkg):
# macOS 15 or later (what the official mpv builds need), and a home folder.
check() {
    local version major
    version=$(sw_vers -productVersion 2>/dev/null)
    major=${version%%.*}
    case $major in '' | *[!0123456789]*) stop 3 need_macos ;; esac
    [ "$major" -ge 15 ] || stop 3 need_macos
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

# launcher_app <folder.app>: an app bundle (Info.plist and an executable file in
# Contents/MacOS), whatever its executable is called.
launcher_app() {
    local f
    [ -d "$1" ] && [ ! -L "$1" ] && [ -f "$1/Contents/Info.plist" ] || return 1
    for f in "$1"/Contents/MacOS/*; do
        if [ -f "$f" ] && [ -x "$f" ]; then return 0; fi
    done
    return 1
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
    # No mpv.app, but an app of the user's own called mpv.app (an AppleScript
    # or Automator launcher of Homebrew's mpv, say): the app that opens videos.
    if [ -z "$APP" ] && [ "$FOREIGN" = 1 ] && launcher_app "$ROOT/Applications/mpv.app"; then
        APP=$ROOT/Applications/mpv.app
        printf 'mpv.app launcher found: %s\n' "$APP" >>"$LOG"
    fi
}

# log <text>: a line of the log.
log() { printf '%s\n' "$*" >>"$LOG"; }

# check_tarball <mpv.tar.gz>: only mpv.app, entry by entry. Plain files and
# folders only (no symbolic or hard link), every name inside mpv.app with no
# absolute path and no .., modes with no setuid, setgid or sticky bit and no
# write for group or others, and no pax record but the extended attributes of
# the code signature (com.apple.cs.*): no ACL or file flags for tar -p to set.
check_tarball() {
    local names long records outside modes
    names=$(tar -tzf "$1" 2>>"$LOG") || { log 'mpv.tar.gz: cannot list it'; return 1; }
    long=$(tar -tvzf "$1" 2>>"$LOG") || { log 'mpv.tar.gz: cannot list it'; return 1; }
    [ "$(printf '%s\n' "$names" | wc -l)" = "$(printf '%s\n' "$long" | wc -l)" ] ||
        { log 'mpv.tar.gz: the two listings differ'; return 1; }
    # Here-strings, not pipes: grep -q leaving early must not fail the writer.
    outside=$(grep -v -e '^mpv\.app/' -e '^mpv\.app$' <<<"$names")
    if [ -n "$outside" ] || grep -q -e '^/' -e '\.\./' -e '/\.\.$' -e '^\.\.$' <<<"$names"; then
        log 'mpv.tar.gz: a name outside mpv.app'
        return 1
    fi
    grep -qx 'mpv\.app/Contents/MacOS/mpv' <<<"$names" || { log 'mpv.tar.gz: no mpv.app/Contents/MacOS/mpv'; return 1; }
    modes=$(awk '{ print $1 }' <<<"$long")
    if grep -qvE '^[-d][-r][-w][-x][-r]-[-x][-r]-[-x]$' <<<"$modes" || grep -q -e ' -> ' -e ' link to ' <<<"$long"; then
        log 'mpv.tar.gz: a link, or a mode that is not plain'
        return 1
    fi
    # The pax records ("<length> <keyword>=") in the uncompressed tarball.
    records=$(gzip -dc "$1" 2>>"$LOG" | LC_ALL=C grep -a -oE '(^|[^0-9])[0-9]{1,6} (SCHILY|LIBARCHIVE)\.[A-Za-z0-9._-]+' |
        sed -E 's/^[^ ]* //' | LC_ALL=C sort -u)
    records=$(grep -v '^$' <<<"$records")
    if [ -n "$records" ] && grep -qvE '^(SCHILY|LIBARCHIVE)\.xattr\.com\.apple\.cs\.' <<<"$records"; then
        log "mpv.tar.gz: unexpected records: $(printf '%s' "$records" | tr '\n' ' ')"
        return 1
    fi
}

# fetch_mpv: the official mpv.app for this processor into $TMP_APP/x/mpv.app,
# downloaded, checked against its SHA256 and its tarball checked. Fails
# without changing anything outside $TMP_APP.
fetch_mpv() {
    local url sum got
    # 1 on Apple silicon, also for a process under Rosetta.
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then url=$MPV_ARM_URL sum=$MPV_ARM_SHA256
    else url=$MPV_INTEL_URL sum=$MPV_INTEL_SHA256
    fi
    log "downloading $url"
    "$CURL" -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 30 --max-time 900 --retry 2 \
        -o "$TMP_APP/mpv.zip" "$url" 2>>"$LOG" || { log 'the download failed'; return 1; }
    got=$(sha256 "$TMP_APP/mpv.zip")
    [ "$got" = "$sum" ] || { log "mpv.zip: SHA256 $got, not $sum"; return 1; }
    /usr/bin/unzip -q -o "$TMP_APP/mpv.zip" mpv.tar.gz -d "$TMP_APP" >>"$LOG" 2>&1 || { log 'mpv.zip has no mpv.tar.gz'; return 1; }
    check_tarball "$TMP_APP/mpv.tar.gz" || return 1
    mkdir "$TMP_APP/x" 2>>"$LOG" || return 1
    # -p: the code signature of mpv.app is in extended attributes of the
    # tarball, which bsdtar only restores with -p when not run as root.
    tar -xpzf "$TMP_APP/mpv.tar.gz" -C "$TMP_APP/x" >>"$LOG" 2>&1 || { log 'mpv.tar.gz: cannot unpack it'; return 1; }
    if [ ! -x "$TMP_APP/x/mpv.app/Contents/MacOS/mpv" ] || [ -L "$TMP_APP/x/mpv.app" ]; then
        log 'no mpv.app unpacked'
        return 1
    fi
}

# unquarantine <folder>: takes the quarantine attribute off the files in it
# that have it (find -xattrname, macOS's find), so that Gatekeeper does not
# stop mpv at every start. curl and unzip set none, so usually there is
# nothing to do. xattr needs write access: a read-only file (the libraries of
# mpv.app) gets it for the owner for that moment only.
unquarantine() {
    local f
    find "$1" -xattrname com.apple.quarantine -print0 2>>"$LOG" | while IFS= read -r -d '' f; do
        if [ -w "$f" ]; then
            xattr -d com.apple.quarantine "$f" >>"$LOG" 2>&1 || log "quarantine stays on $f"
        elif chmod u+w "$f" 2>>"$LOG"; then
            xattr -d com.apple.quarantine "$f" >>"$LOG" 2>&1 || log "quarantine stays on $f"
            chmod u-w "$f" 2>>"$LOG"
        else
            log "quarantine stays on $f"
        fi
    done
    return 0
}

# The mpv.app of fetch_mpv into ~/Applications/mpv.app (in place of ours).
install_mpv() {
    local sum
    # Only this copy.
    unquarantine "$TMP_APP/x/mpv.app"
    sum=$(sha256 "$TMP_APP/x/mpv.app/Contents/_CodeSignature/CodeResources") || return 1
    if [ -e "$USER_APP" ]; then
        # find_mpv only lets this happen for ours.
        rm -rf "$USER_APP" 2>>"$LOG" || return 1
    fi
    mv "$TMP_APP/x/mpv.app" "$USER_APP" 2>>"$LOG" || return 1
    rm -rf "$TMP_APP" 2>>"$LOG"
    TMP_APP=''
    mkdir -p "$(dirname "$MARKER")" 2>>"$LOG" || return 1
    printf 'path=%s\nmpv_version=%s\ncode_resources_sha256=%s\n' "$USER_APP" "$MPV_VERSION" "$sum" >"$MARKER" || return 1
    log "mpv $MPV_VERSION installed in $USER_APP"
    APP=$USER_APP
}

# The temporary folder, and ~/Applications when this run made it and it
# stayed empty (a failed download leaves nothing behind).
cleanup() {
    if [ -n "${TMP_APP:-}" ] && [ -d "$TMP_APP" ]; then rm -rf "$TMP_APP" 2>>"$LOG"; fi
    if [ "${MADE_APPS:-0}" = 1 ]; then rmdir "$HOME/Applications" 2>/dev/null; fi
    return 0
}

install_all() {
    local iface=${1:-} videos=${2:-} note='' code shown
    case $iface in uosc | suji) ;; *) usage ;; esac
    case $videos in yes | no) ;; *) usage ;; esac
    [ $# -eq 2 ] || usage
    ALERTS=${ALERTS:-1}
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
    MADE_APPS=0
    trap cleanup EXIT
    printf 'hikari installer for macOS, %s\ninterface=%s videos=%s language=%s\n' \
        "$(date 2>/dev/null)" "$iface" "$videos" "$LANG_CODE" >>"$LOG"
    [ -z "${MODE:-}" ] || printf '%s\n' "$MODE" >>"$LOG"

    if pgrep -U "$(id -u)" -x mpv >/dev/null 2>&1; then stop 3 mpv_running; fi

    find_mpv
    if [ "$FOREIGN" = 0 ]; then
        # Downloaded and checked next to its place, then moved in: nothing
        # changes if the download or a check fails.
        if [ ! -d "$HOME/Applications" ]; then
            mkdir "$HOME/Applications" 2>>"$LOG" || stop 1 failed "$shown"
            MADE_APPS=1
        fi
        TMP_APP=$(mktemp -d "$HOME/Applications/.hikari-mpv.XXXXXX" 2>>"$LOG") || stop 1 failed "$shown"
        fetch_mpv || stop 1 download_failed "$shown"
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
    if [ -n "$note" ]; then
        printf '\n\n%s' "$(text "$note")"
        alert informational "$(text "$note")"
    fi
    printf '\ndone\n' >>"$LOG"
}

usage() {
    printf 'usage: install.sh lang | text <key> [value] | check | interface | script alert|ask | pkg | install uosc|suji yes|no\n' >&2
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
    script)
        [ $# -eq 2 ] || usage
        case $2 in alert) printf '%s\n' "$ALERT_SCRIPT" ;; ask) printf '%s\n' "$ASK_SCRIPT" ;; *) usage ;; esac ;;
    pkg) shift; install_pkg "$@" ;;
    install) shift; install_all "$@" ;;
    *) usage ;;
esac
