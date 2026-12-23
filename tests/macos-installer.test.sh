#!/usr/bin/env bash
# Tests for the macOS installer (hikari-setup-<version>-macos.pkg):
# installer/macos/install.sh (its work), its texts (installer/macos/
# languages.txt), its postinstall, the pages and choices of the package
# (installer/macos/pkg-resources.sh, installer/macos/distribution.xml), the
# macOS part of tools/sign-installer.sh and the checks of
# tools/build-macos-installer.sh that run anywhere. Run from anywhere:
#   bash tests/macos-installer.test.sh
# On Linux and macOS alike: the macOS commands install.sh uses (sw_vers,
# sysctl, defaults, pgrep, xattr, osascript, and find for its macOS-only
# -xattrname) are stand-ins put first in PATH (and tar one that records its
# arguments), the system folders it looks at are
# under a fake root (HIKARI_MAC_ROOT), the home folder is a temporary one,
# hikari.sh is a stand-in that records how it was run, and the download of mpv
# is a curl stand-in (HIKARI_TEST_CURL) that hands over zips made here with
# python3, good and bad ones, with their SHA256 (HIKARI_TEST_MPV_SHA256).
# Nothing is downloaded and nothing outside a temporary folder is touched.
# HIKARI_TEST_BASH: the bash that runs install.sh (default: the one
# running this file; on macOS run it with /bin/bash, the 3.2 the package uses).
# default-app.js and the Installer itself only run on a real Mac: the CI
# compiles default-app.js and builds a package from the distribution there
# (.github/workflows/ci.yml).
# Exit code 0 when everything passes.
#
# shellcheck disable=SC2016 # the stand-ins and sed scripts: their $ are written as they are.
set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_bash="${HIKARI_TEST_BASH:-$BASH}"

passed=0
failed=0
ok() { passed=$((passed + 1)); printf 'ok   %s\n' "$1"; }
fail() { failed=$((failed + 1)); printf 'FAIL %s\n' "$1"; }
check() { # check <name> <command...>
    local name="$1"; shift
    if "$@"; then ok "$name"; else fail "$name"; fi
}

# Physical path: on macOS mktemp gives /var/..., a link to /private/var/...,
# and install.sh finds its own folder with pwd -P.
tmp="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi; }

# --- texts --------------------------------------------------------------------
texts="$repo/installer/macos/languages.txt"
sections="$(sed -n 's/^\[\(.*\)\]$/\1/p' "$texts" | tr '\n' ' ')"
check 'languages.txt has the 14 languages, English first' \
    test "$sections" == 'en es pt-BR pt-PT de fr it pl ro ru tr uk zh-Hans zh-Hant '
# keys <language>: the keys of a section, sorted.
keys() {
    awk -v sec="[$1]" '/^\[/ { insec = ($0 == sec); next } insec && /^[a-z_]+=/ { sub(/=.*/, ""); print }' "$texts" | LC_ALL=C sort
}
en_keys="$(keys en)"
for lang in $sections; do
    check "languages.txt: [$lang] has the keys of [en], no more" test "$(keys "$lang")" == "$en_keys"
    # Every line of a section is a key, a comment or empty; no key twice.
    check "languages.txt: [$lang] has no stray line or repeated key" test "$(awk -v sec="[$lang]" '
        /^\[/ { insec = ($0 == sec); next }
        insec && !/^[a-z_]+=./ && !/^#/ && !/^$/ { bad++ }
        insec && /^[a-z_]+=/ { k = $0; sub(/=.*/, "", k); if (seen[k]++) bad++ }
        END { print bad + 0 }' "$texts")" == 0
    check "languages.txt: [$lang] has %s in download_failed, failed and see_log only" test "$(awk -v sec="[$lang]" '
        /^\[/ { insec = ($0 == sec); next }
        insec && index($0, "%s") { k = $0; sub(/=.*/, "", k); print k }' "$texts" | LC_ALL=C sort | tr '\n' ' ')" == 'download_failed failed see_log '
done
check 'the extensions of install.sh are those of hikari.nsi' test \
    "$(sed -n 's/^  !insertmacro \${MACRO} "\([a-z0-9]*\)"$/\1/p' "$repo/installer/hikari.nsi" | tr '\n' ' ')" == \
    "$(sed -n 's/^VIDEO_EXTS=(\(.*\))$/\1/p' "$repo/installer/macos/install.sh") "

# --- a fake app, home and system ------------------------------------------------
res="$tmp/app/Contents/Resources/hikari-installer"
mkdir -p "$res/hikari/install"
cp "$repo/installer/macos/install.sh" "$repo/installer/macos/languages.txt" "$repo/installer/macos/default-app.js" "$res/"
# Zips as mpv's release has them: mpv.tar.gz inside, mpv.app inside that
# (pax format, with a code signature xattr record as the real one), and bad
# ones. mkzip <zip> <case>.
cat >"$tmp/mkzip.py" <<'EOF'
import io, sys, tarfile, zipfile
out, case = sys.argv[1], sys.argv[2]
buf = io.BytesIO()
def add(t, name, kind='f', mode=None, data=b'', pax=None, link=''):
    i = tarfile.TarInfo(name)
    i.uid = i.gid = 501
    i.uname, i.gname = 'runner', 'staff'
    i.mtime = 1793750000
    if kind == 'd':
        i.type, i.mode = tarfile.DIRTYPE, 0o755 if mode is None else mode
        t.addfile(i)
    elif kind in ('l', 'h'):
        i.type, i.linkname, i.mode = (tarfile.SYMTYPE if kind == 'l' else tarfile.LNKTYPE), link, 0o755
        t.addfile(i)
    else:
        i.size, i.mode = len(data), 0o644 if mode is None else mode
        if pax:
            i.pax_headers = pax
        t.addfile(i, io.BytesIO(data))
with tarfile.open(fileobj=buf, mode='w:gz', format=tarfile.PAX_FORMAT) as t:
    if case != 'nompv':
        for d in ('mpv.app', 'mpv.app/Contents', 'mpv.app/Contents/MacOS', 'mpv.app/Contents/_CodeSignature'):
            add(t, d, 'd')
        add(t, 'mpv.app/Contents/MacOS/mpv', mode=0o4755 if case == 'setuid' else 0o755, data=b'#!/bin/sh\nexit 0\n')
        add(t, 'mpv.app/Contents/MacOS/.gitkeep', pax={'LIBARCHIVE.xattr.com.apple.cs.CodeSignature': 'c2lnbmF0dXJl'})
        add(t, 'mpv.app/Contents/_CodeSignature/CodeResources', mode=0o664 if case == 'groupwrite' else 0o644,
            data=b'official signature\n')
        # Read-only, as the libraries of the real mpv.app.
        add(t, 'mpv.app/Contents/Frameworks', 'd')
        add(t, 'mpv.app/Contents/Frameworks/libMoltenVK.dylib', mode=0o444, data=b'library\n')
    else:
        add(t, 'nothing', 'd')
    if case == 'symlink':
        add(t, 'mpv.app/Contents/lib', 'l', link='/usr/lib')
    if case == 'hardlink':
        add(t, 'mpv.app/Contents/MacOS/mpv2', 'h', link='mpv.app/Contents/MacOS/mpv')
    if case == 'outside':
        add(t, 'other/file', data=b'x')
    if case == 'dotdot':
        add(t, 'mpv.app/../escape', data=b'x')
    if case == 'acl':
        add(t, 'mpv.app/Contents/acl', pax={'SCHILY.acl.access': 'user::rwx,group::r-x,other::r-x'})
    if case == 'otherxattr':
        add(t, 'mpv.app/Contents/x', pax={'LIBARCHIVE.xattr.com.example.thing': 'eA=='})
with zipfile.ZipFile(out, 'w') as z:
    z.writestr('mpv.tar.gz', buf.getvalue())
EOF
mkzip() { python3 -I "$tmp/mkzip.py" "$1" "$2"; }
for c in good nompv setuid groupwrite symlink hardlink outside dotdot acl otherxattr; do mkzip "$tmp/mpv-$c.zip" "$c"; done
# hikari.sh stand-in: records its arguments and environment, exits FAKE_HIKARI_EXIT.
cat >"$res/hikari/install/hikari.sh" <<'EOF'
#!/bin/bash
{ printf 'args=%s\n' "$*"; printf 'NO_COLOR=%s HIKARI_LANG=%s\n' "${NO_COLOR:-}" "${HIKARI_LANG:-}"; } >>"$FAKE_LOG/hikari.sh"
[ -x "$HOME/Applications/mpv.app/Contents/MacOS/mpv" ] && echo 'saw ~/Applications/mpv.app' >>"$FAKE_LOG/hikari.sh"
echo 'hikari.sh output'
exit "${FAKE_HIKARI_EXIT:-0}"
EOF

stubs="$tmp/stubs"
mkdir -p "$stubs"
stub() { # stub <name> <body>
    printf '#!/bin/sh\n%s\n' "$2" >"$stubs/$1"
    chmod 755 "$stubs/$1"
}
stub sw_vers '[ "$1" = -productVersion ] && printf "%s\n" "$FAKE_MACOS"'
stub sysctl '[ "$*" = "-n hw.optional.arm64" ] && [ -n "$FAKE_ARM64" ] && printf "%s\n" "$FAKE_ARM64"'
stub defaults '[ "$*" = "read -g AppleLanguages" ] || exit 1; [ -n "$FAKE_LANGS" ] || exit 1; printf "(\n"; for l in $FAKE_LANGS; do printf "    \"%s\",\n" "$l"; done; printf ")\n"'
stub pgrep 'echo "pgrep $*" >>"$FAKE_LOG/calls"; exit "${FAKE_PGREP:-1}"'
# xattr: as the real one, -d needs write access to the file.
stub xattr 'echo "xattr $*" >>"$FAKE_LOG/calls"; [ "$1" != -d ] || [ -w "$3" ]'
# find: -xattrname (macOS only) finds the files named in FAKE_QUARANTINED.
REAL_FIND="$(command -v find)"
export REAL_FIND
stub find 'if [ "$2" = -xattrname ]; then echo "find $*" >>"$FAKE_LOG/calls"; for n in $FAKE_QUARANTINED; do "$REAL_FIND" "$1" -name "$n" -print0; done; exit 0; fi
exec "$REAL_FIND" "$@"'
# osascript: JavaScript (default-app.js) logs its arguments and exits
# FAKE_OSA_EXIT. A dialog of install.sh (-e <script>) logs "osascript alert" or
# "osascript question" and its arguments, not the script. A question
# ("-- question") gets the next line of $FAKE_LOG/answers: a button, CANCEL
# (the user cancelled), NOGUI (no window session, also when there are no
# answers left), ERROR (an AppleScript error) or WARN:<button> (that button,
# with a warning on stderr); its last argument (the default button) goes to
# $FAKE_LOG/defaults.
stub osascript 'if [ "$1" != -e ]; then echo "osascript $*" >>"$FAKE_LOG/calls"; exit "${FAKE_OSA_EXIT:-0}"; fi
script=$2
shift 2
case $script in
    *"-- question"*)
        echo "osascript question $*" >>"$FAKE_LOG/calls"
        for d; do :; done
        echo "$d" >>"$FAKE_LOG/defaults"
        a=$(head -n 1 "$FAKE_LOG/answers" 2>/dev/null)
        [ ! -f "$FAKE_LOG/answers" ] || sed -i.bak 1d "$FAKE_LOG/answers"
        case $a in
            CANCEL) echo "execution error: User canceled. (-128)" >&2; exit 1 ;;
            "" | NOGUI) echo "execution error: no window session (-1)" >&2; exit 1 ;;
            ERROR) echo "syntax error: A identifier cannot go after this identifier. (-2741)" >&2; exit 1 ;;
            WARN:*) echo "osascript: a warning on stderr" >&2; a=${a#WARN:} ;;
        esac
        printf "%s\n" "$a" ;;
    *) echo "osascript alert $*" >>"$FAKE_LOG/calls"; exit "${FAKE_OSA_EXIT:-0}" ;;
esac'
# stat -f %Su /dev/console: the user at the Mac's screen, FAKE_CONSOLE (this
# user, unless a test says otherwise).
me="$(id -un)"
REAL_STAT="$(command -v stat)"
export REAL_STAT
stub stat 'if [ "$*" = "-f %Su /dev/console" ]; then printf "%s\n" "$FAKE_CONSOLE"; exit 0; fi
exec "$REAL_STAT" "$@"'
REAL_TAR="$(command -v tar)"
export REAL_TAR
stub tar 'echo "tar $*" >>"$FAKE_LOG/calls"; exec "$REAL_TAR" "$@"'
# curl: records its arguments, then FAKE_CURL_EXIT or FAKE_ZIP as the download.
stub curl 'echo "curl $*" >>"$FAKE_LOG/calls"; out=""; prev=""; for a; do [ "$prev" = -o ] && out=$a; prev=$a; done
[ "${FAKE_CURL_EXIT:-0}" = 0 ] || exit "$FAKE_CURL_EXIT"; cp "$FAKE_ZIP" "$out"'

# fresh: a new home, fake root and log folder (and default answers).
fresh() {
    rm -rf "${tmp:?}/home" "${tmp:?}/root" "${tmp:?}/log"
    mkdir -p "$tmp/home" "$tmp/root" "$tmp/log"
    : >"$tmp/log/calls"
    export FAKE_MACOS=15.2 FAKE_ARM64=1 FAKE_LANGS='en-US' FAKE_LOG="$tmp/log" FAKE_ZIP="$tmp/mpv-good.zip"
    unset FAKE_PGREP FAKE_OSA_EXIT FAKE_HIKARI_EXIT FAKE_CURL_EXIT FAKE_SHA FAKE_QUARANTINED HIKARI_INSTALLER_LANG
    export FAKE_CONSOLE="$me"
}
# inst <args...>: install.sh as the postinstall runs it; OUT, ERR and CODE. The SHA256
# it expects is that of FAKE_ZIP, or FAKE_SHA.
inst() {
    OUT="$(env HOME="$tmp/home" HIKARI_MAC_ROOT="$tmp/root" PATH="$stubs:$PATH" HIKARI_TEST_CURL="$stubs/curl" \
        HIKARI_TEST_MPV_SHA256="${FAKE_SHA:-$(sha "$FAKE_ZIP")}" \
        "$test_bash" "$res/install.sh" "$@" 2>"$tmp/err")"
    CODE=$?
    ERR="$(cat "$tmp/err")"
}
calls() { cat "$tmp/log/calls"; }
hikari_calls() { cat "$tmp/log/hikari.sh" 2>/dev/null; }
user_app="$tmp/home/Applications/mpv.app"
marker="$tmp/home/Library/Application Support/hikari/mpv-app.txt"
logfile="$tmp/home/Library/Logs/hikari-installer.log"
official_sum="$(printf 'official signature\n' >"$tmp/sig" && sha "$tmp/sig")"
# fake_app <folder of mpv.app> [signature text]: an mpv.app that is not ours.
fake_app() {
    mkdir -p "$1/Contents/MacOS" "$1/Contents/_CodeSignature"
    printf '#!/bin/sh\n' >"$1/Contents/MacOS/mpv"
    chmod 755 "$1/Contents/MacOS/mpv"
    printf '%s\n' "${2:-someone else}" >"$1/Contents/_CodeSignature/CodeResources"
}

# --- language -------------------------------------------------------------------
fresh
lang_of() { FAKE_LANGS="$1"; inst lang; printf '%s' "$OUT"; }
for pair in 'en-US:en' 'es-ES:es' 'es-419:es' 'es-MX:es' 'pt-BR:pt-BR' 'pt:pt-BR' 'pt-PT:pt-PT' 'pt-AO:pt-PT' \
    'de-DE:de' 'de:de' 'fr-CA:fr' 'it-IT:it' 'pl-PL:pl' 'ro-RO:ro' 'ru-RU:ru' 'tr-TR:tr' 'uk-UA:uk' \
    'zh-Hans-CN:zh-Hans' 'zh-CN:zh-Hans' 'zh-Hant-TW:zh-Hant' 'zh-TW:zh-Hant' 'zh-HK:zh-Hant' 'zh-Hant-HK:zh-Hant' \
    'ja-JP:en' 'nl-NL:en' 'ES_es:es'; do
    check "language: ${pair%%:*} -> ${pair#*:}" test "$(lang_of "${pair%%:*}")" == "${pair#*:}"
done
check 'language: only the first one counts (ja-JP before es-ES -> en)' test "$(lang_of 'ja-JP es-ES')" == en
check 'language: no list -> en' test "$(lang_of '')" == en
FAKE_LANGS=en-US HIKARI_INSTALLER_LANG=uk inst lang
check 'language: HIKARI_INSTALLER_LANG wins' test "$OUT" == uk
FAKE_LANGS=de-DE HIKARI_INSTALLER_LANG=xx inst lang
check 'language: an unknown HIKARI_INSTALLER_LANG is ignored' test "$OUT" == de

# --- texts through install.sh -------------------------------------------------------
fresh
FAKE_LANGS=es-ES inst text mpv_running
check 'text: Spanish' test "$OUT" == 'mpv está abierto. Ciérralo y vuelve a intentarlo.'
# shellcheck disable=SC2088 # the text install.sh is given, not a path.
FAKE_LANGS=es-ES inst text failed '~/Library/Logs/x & y.log'
check 'text: %s filled in, & kept as it is' test "$OUT" == 'La instalación no ha terminado. Los detalles están en ~/Library/Logs/x & y.log.'
inst text welcome
check 'text: \n becomes a line break' test "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" -ge 5
inst text no_such_key
check 'text: an unknown key is a usage error' test "$CODE" == 2
inst text
check 'text: no key is a usage error' test "$CODE" == 2
inst frobnicate
check 'an unknown command is a usage error' test "$CODE" == 2

# --- check ------------------------------------------------------------------------
fresh
inst check
check 'check: macOS 15 passes' test "$CODE:$ERR" == '0:'
FAKE_MACOS=26.1 inst check
check 'check: macOS 26 passes' test "$CODE" == 0
FAKE_MACOS=14.7.1 inst check
check 'check: macOS 14 is refused' test "$CODE" == 3
check 'check: ... with the need_macos text' test "$ERR" == "$(sed -n 's/^need_macos=//p' "$texts" | head -n 1)"
FAKE_MACOS='' inst check
check 'check: no macOS version is refused' test "$CODE" == 3
FAKE_ARM64=0 inst check
check 'check: an Intel Mac passes (the package is for both)' test "$CODE" == 0

# --- interface --------------------------------------------------------------------
fresh
inst interface
check 'interface: uosc without hikari' test "$OUT" == uosc
mkdir -p "$tmp/home/.config/mpv"
printf 'hikari_version=1.0.0\r\ninterface=suji\r\n' >"$tmp/home/.config/mpv/hikari-installed.txt"
inst interface
check 'interface: suji from the record (CRLF too)' test "$OUT" == suji
printf 'interface=other\n' >"$tmp/home/.config/mpv/hikari-installed.txt"
inst interface
check 'interface: anything else in the record -> uosc' test "$OUT" == uosc
rm -rf "$tmp/home/.config/mpv"
mkdir -p "$tmp/home/.mpv"
printf 'interface=suji\n' >"$tmp/home/.mpv/hikari-installed.txt"
inst interface
check 'interface: ~/.mpv while ~/.config/mpv does not exist' test "$OUT" == suji

# --- install: a Mac without mpv -------------------------------------------------------
fresh
inst install uosc yes
check 'no mpv: exit 0' test "$CODE" == 0
check 'no mpv: prints the done text' test "$OUT" == "$(sed -n 's/^done=//p' "$texts" | head -n 1)"
check 'no mpv: mpv.app copied to ~/Applications' test -x "$user_app/Contents/MacOS/mpv"
check 'no mpv: no temporary folder left in ~/Applications' test "$(ls -A "$tmp/home/Applications")" == mpv.app
check 'no mpv: quarantine looked for in that copy only' grep -qE \
    "^find $tmp/home/Applications/\.hikari-mpv\.[^/]*/x/mpv\.app -xattrname com\.apple\.quarantine -print0\$" <(calls)
check 'no mpv: none found, so xattr not run' test "$(calls | grep -c '^xattr ')" == 0
check 'no mpv: the Apple silicon build downloaded' grep -qE '^curl .* https://github.com/mpv-player/mpv/releases/download/v0\.42\.0/mpv-v0\.42\.0-macos-15-arm\.zip$' <(calls)
check 'no mpv: HTTPS only, failing on HTTP errors' grep -qE "^curl -q -fsSL --proto =https --proto-redir =https " <(calls)
tar_x_call() { # tar -xpzf on the downloaded tarball, into the temporary folder
    case "$(calls | grep '^tar -x')" in
        "tar -xpzf $tmp/home/Applications/.hikari-mpv."*"/mpv.tar.gz -C $tmp/home/Applications/.hikari-mpv."*/x) return 0 ;;
    esac
    return 1
}
check 'no mpv: unpacked with tar -xpzf (bsdtar restores the code signature in xattrs only then)' tar_x_call
check 'no mpv: the tarball listed twice, then unpacked once' test "$(calls | awk '/^tar -t/ { printf "t" } /^tar -x/ { printf "x" }')" == ttx
check 'no mpv: no dialog' test "$(calls | grep -cE '^osascript (alert|question)')" == 0
check 'no mpv: the record of the copy' test "$(cat "$marker")" == \
    "$(printf 'path=%s\nmpv_version=0.42.0\ncode_resources_sha256=%s' "$user_app" "$official_sum")"
check 'no mpv: hikari.sh run with --install --yes --interface uosc' grep -qxF 'args=--install --yes --interface uosc' "$tmp/log/hikari.sh"
check 'no mpv: hikari.sh without colours, in English' grep -qxF 'NO_COLOR=1 HIKARI_LANG=en' "$tmp/log/hikari.sh"
check 'no mpv: hikari.sh ran after mpv.app was in place' grep -qxF 'saw ~/Applications/mpv.app' "$tmp/log/hikari.sh"
check 'no mpv: video files set to that mpv.app' grep -qxF \
    "osascript -l JavaScript $res/default-app.js $user_app mkv mp4 m4v webm avi mov wmv flv ts m2ts mts ogv mpg mpeg 3gp" <(calls)
check 'no mpv: mpv running was checked' grep -qxE 'pgrep -U [0-9]+ -x mpv' <(calls)
check 'no mpv: the log has the output of hikari.sh' grep -qxF 'hikari.sh output' "$logfile"
check 'no mpv: nothing on stderr' test -z "$ERR"

# Again: the copy is ours, so it is replaced by the new one.
printf 'old build\n' >"$user_app/Contents/old-file"
old_sum="$(sha "$user_app/Contents/_CodeSignature/CodeResources")"
printf 'path=%s\nmpv_version=0.41.0\ncode_resources_sha256=%s\n' "$user_app" "$old_sum" >"$marker"
: >"$tmp/log/calls"
inst install suji no
check 'ours: exit 0' test "$CODE" == 0
check 'ours: replaced by the new copy' test ! -e "$user_app/Contents/old-file"
check 'ours: record updated' grep -qxF 'mpv_version=0.42.0' "$marker"
check 'ours: hikari.sh with suji' grep -qxF 'args=--install --yes --interface suji' "$tmp/log/hikari.sh"
check 'ours: videos not asked for, osascript not run' test "$(calls | grep -c '^osascript -l JavaScript')" == 0

# --- install: the mpv of someone else -----------------------------------------------
fresh
fake_app "$user_app"
inst install uosc yes
check 'their ~/Applications/mpv.app: exit 0' test "$CODE" == 0
check 'their ~/Applications/mpv.app: kept as it was' grep -qxF 'someone else' "$user_app/Contents/_CodeSignature/CodeResources"
check 'their ~/Applications/mpv.app: no record written' test ! -e "$marker"
check 'their ~/Applications/mpv.app: no xattr' test "$(calls | grep -c '^xattr')" == 0
check 'their ~/Applications/mpv.app: video files set to it' grep -qF "default-app.js $user_app mkv" <(calls)

fresh
fake_app "$user_app" 'official signature'
mkdir -p "$(dirname "$marker")"
printf 'path=%s\ncode_resources_sha256=%s\n' "$user_app" "0000000000000000000000000000000000000000000000000000000000000000" >"$marker"
inst install uosc no
check 'a record for another signature: their mpv.app kept' test "$(calls | grep -c '^xattr')" == 0

fresh
fake_app "$tmp/root/Applications/mpv.app"
inst install uosc yes
check '/Applications/mpv.app: exit 0' test "$CODE" == 0
check '/Applications/mpv.app: nothing copied' test ! -e "$tmp/home/Applications"
check '/Applications/mpv.app: video files set to it' grep -qF "default-app.js $tmp/root/Applications/mpv.app mkv" <(calls)

fresh
fake_app "$tmp/root/Applications/mpv.app"
fake_app "$user_app"
inst install uosc yes
check 'both mpv.app: /Applications first for video files' grep -qF "default-app.js $tmp/root/Applications/mpv.app mkv" <(calls)

for bin in opt/homebrew/bin/mpv usr/local/bin/mpv opt/local/bin/mpv; do
    fresh
    mkdir -p "$tmp/root/$(dirname "$bin")"
    printf '#!/bin/sh\n' >"$tmp/root/$bin"
    chmod 755 "$tmp/root/$bin"
    inst install uosc yes
    check "/$bin: exit 0" test "$CODE" == 0
    check "/$bin: nothing copied" test ! -e "$tmp/home/Applications"
    check "/$bin: no app for video files, said so" test "$OUT" == \
        "$(sed -n 's/^done=//p' "$texts" | head -n 1)"$'\n\n'"$(sed -n 's/^done_videos_no_app=//p' "$texts" | head -n 1)"
    check "/$bin: osascript not run" test "$(calls | grep -c '^osascript -l JavaScript')" == 0
done

# Homebrew's mpv with a launcher of the user's own in /Applications/mpv.app
# (an AppleScript droplet): that app is the one for video files.
launcher() { # <folder.app>: Info.plist and an executable that is not called mpv
    mkdir -p "$1/Contents/MacOS"
    printf '<plist/>\n' >"$1/Contents/Info.plist"
    printf '#!/bin/sh\n' >"$1/Contents/MacOS/droplet"
    chmod 755 "$1/Contents/MacOS/droplet"
}
fresh
mkdir -p "$tmp/root/opt/homebrew/bin"
printf '#!/bin/sh\n' >"$tmp/root/opt/homebrew/bin/mpv"
chmod 755 "$tmp/root/opt/homebrew/bin/mpv"
launcher "$tmp/root/Applications/mpv.app"
inst install uosc yes
check 'Homebrew and a launcher: exit 0' test "$CODE" == 0
check 'Homebrew and a launcher: nothing copied' test ! -e "$tmp/home/Applications"
check 'Homebrew and a launcher: video files set to the launcher' grep -qF "default-app.js $tmp/root/Applications/mpv.app mkv" <(calls)
check 'Homebrew and a launcher: no "no app" note' test "$OUT" == "$(sed -n 's/^done=//p' "$texts" | head -n 1)"

# A launcher but no mpv at all: mpv.app is downloaded, and that one opens videos.
fresh
launcher "$tmp/root/Applications/mpv.app"
inst install uosc yes
check 'only a launcher: exit 0' test "$CODE" == 0
check 'only a launcher: mpv.app copied to ~/Applications' test -x "$user_app/Contents/MacOS/mpv"
check 'only a launcher: video files set to the copy' grep -qF "default-app.js $user_app mkv" <(calls)

# A launcher with no executable file is not an app: the "no app" note.
fresh
mkdir -p "$tmp/root/opt/homebrew/bin"
printf '#!/bin/sh\n' >"$tmp/root/opt/homebrew/bin/mpv"
chmod 755 "$tmp/root/opt/homebrew/bin/mpv"
launcher "$tmp/root/Applications/mpv.app"
chmod 644 "$tmp/root/Applications/mpv.app/Contents/MacOS/droplet"
inst install uosc yes
check 'Homebrew and a broken launcher: exit 0' test "$CODE" == 0
check 'Homebrew and a broken launcher: osascript not run' test "$(calls | grep -c '^osascript -l JavaScript')" == 0
check 'Homebrew and a broken launcher: the "no app" note' test "$OUT" == \
    "$(sed -n 's/^done=//p' "$texts" | head -n 1)"$'\n\n'"$(sed -n 's/^done_videos_no_app=//p' "$texts" | head -n 1)"

# Homebrew's mpv with our old copy: the copy is left as it is (and used for videos).
fresh
mkdir -p "$tmp/root/opt/homebrew/bin" "$(dirname "$marker")"
printf '#!/bin/sh\n' >"$tmp/root/opt/homebrew/bin/mpv"
chmod 755 "$tmp/root/opt/homebrew/bin/mpv"
fake_app "$user_app" 'our old one'
printf 'code_resources_sha256=%s\n' "$(sha "$user_app/Contents/_CodeSignature/CodeResources")" >"$marker"
inst install uosc yes
check 'Homebrew and our copy: the copy is not replaced' grep -qxF 'our old one' "$user_app/Contents/_CodeSignature/CodeResources"
check 'Homebrew and our copy: video files set to the copy' grep -qF "default-app.js $user_app mkv" <(calls)

# --- install: what stops it ----------------------------------------------------------
fresh
FAKE_PGREP=0 inst install uosc yes
check 'mpv open: exit 3' test "$CODE" == 3
check 'mpv open: the mpv_running text' test "$ERR" == "$(sed -n 's/^mpv_running=//p' "$texts" | head -n 1)"
check 'mpv open: nothing installed' test ! -e "$tmp/home/Applications"
check 'mpv open: hikari.sh not run' test -z "$(hikari_calls)"
check 'mpv open: the text in a critical dialog' grep -qxF \
    "osascript alert $res/hikari.icns $(sed -n 's/^mpv_running=//p' "$texts" | head -n 1) OK stop" <(calls)

fresh
FAKE_MACOS=14.0 inst install uosc yes
check 'macOS 14: exit 3, nothing done' test "$CODE:$(hikari_calls)" == '3:'
check 'macOS 14: no log written' test ! -e "$logfile"

fresh
FAKE_HIKARI_EXIT=1 inst install uosc yes
check 'hikari.sh failed: exit 1' test "$CODE" == 1
check 'hikari.sh failed: the failed text with the log' test "$ERR" == \
    'The install did not finish. The details are in ~/Library/Logs/hikari-installer.log.'
check 'hikari.sh failed: no done text' test -z "$OUT"
check 'hikari.sh failed: the log says it' grep -qxF -- '--- hikari.sh exit code 1' "$logfile"
check 'hikari.sh failed: videos not touched' test "$(calls | grep -c '^osascript -l JavaScript')" == 0
check 'hikari.sh failed: a critical dialog' grep -qxE "osascript alert $res/hikari\.icns The install did not finish\..* OK stop" <(calls)

fresh
FAKE_OSA_EXIT=1 inst install uosc yes
check 'video files not set: still exit 0' test "$CODE" == 0
check 'video files not set: said so' test "$OUT" == \
    "$(sed -n 's/^done=//p' "$texts" | head -n 1)"$'\n\n'"$(sed -n 's/^done_videos_failed=//p' "$texts" | head -n 1)"
check 'video files not set: in a dialog, not a critical one' grep -qxF \
    "osascript alert $res/hikari.icns $(sed -n 's/^done_videos_failed=//p' "$texts" | head -n 1) OK note" <(calls)
inst script alert
check 'script alert: the standard icon when hikari.icns cannot be read, stop for critical' test \
    "$(grep -cxF -e 'set ic to note' -e 'if item 4 of argv is "stop" then set ic to stop' -e 'set ic to (POSIX file (item 1 of argv)) as alias' <<<"$OUT")" == 3
inst script ask
check 'script ask: a question with Cancel, the text as an argument' test \
    "$(grep -cxF -e '-- question' -e 'return button returned of r' <<<"$OUT"):$(grep -c 'cancel button (item 3 of argv)' <<<"$OUT")" == '2:1'
inst script other
check 'script other: a usage error' test "$CODE" == 2

# Quarantine on some files (not set by curl or unzip, but if it were): taken
# off those, a read-only one too, which stays read-only.
fresh
FAKE_QUARANTINED='mpv libMoltenVK.dylib' inst install uosc no
check 'quarantine: exit 0' test "$CODE" == 0
check 'quarantine: taken off both files' test "$(calls | grep -cE '^xattr -d com\.apple\.quarantine .*/x/mpv\.app/Contents/(MacOS/mpv|Frameworks/libMoltenVK\.dylib)$')" == 2
check 'quarantine: nothing left behind in the log' test -z "$(grep 'quarantine stays' "$logfile")"
check 'quarantine: the read-only library is read-only again' test ! -w "$user_app/Contents/Frameworks/libMoltenVK.dylib"

fresh
FAKE_LANGS=es-ES inst install uosc no
check 'Spanish: done text in Spanish' test "$OUT" == 'hikari está instalado. Abre un vídeo con mpv para verlo.'
check 'Spanish: hikari.sh in Spanish' grep -qxF 'NO_COLOR=1 HIKARI_LANG=es' "$tmp/log/hikari.sh"

fresh
FAKE_ARM64=0 inst install uosc no
check 'Intel Mac: the Intel build downloaded' grep -qE '^curl .*/mpv-v0\.42\.0-macos-15-intel\.zip$' <(calls)
check 'Intel Mac: installed' test "$CODE" == 0 -a -x "$user_app/Contents/MacOS/mpv"

dl_failed="$(sed -n 's/^download_failed=//p' "$texts" | head -n 1)"
# shellcheck disable=SC2088 # the text shows the path with ~, as install.sh does.
shown_log='~/Library/Logs/hikari-installer.log'
dl_failed=${dl_failed//%s/$shown_log}
# refused <name>: install.sh stopped on the mpv download, with nothing changed.
refused() {
    check "$1: exit 1" test "$CODE" == 1
    check "$1: the download_failed text" test "$ERR" == "$dl_failed"
    check "$1: no ~/Applications left behind" test ! -e "$tmp/home/Applications"
    check "$1: hikari.sh not run" test -z "$(hikari_calls)"
    check "$1: nothing unpacked" test "$(calls | grep -c '^tar -x')" == 0
}
fresh
FAKE_CURL_EXIT=22 inst install uosc yes
refused 'download failed'
fresh
FAKE_SHA=0000000000000000000000000000000000000000000000000000000000000000 inst install uosc yes
refused 'wrong SHA256'
check 'wrong SHA256: the log says so' grep -qF 'mpv.zip: SHA256' "$logfile"
for c in nompv setuid groupwrite symlink hardlink outside dotdot acl otherxattr; do
    fresh
    FAKE_ZIP="$tmp/mpv-$c.zip" inst install uosc yes
    refused "tarball ($c)"
done

# Our old copy and a failed download: the old copy stays.
fresh
fake_app "$user_app" 'our old one'
mkdir -p "$(dirname "$marker")"
printf 'code_resources_sha256=%s\n' "$(sha "$user_app/Contents/_CodeSignature/CodeResources")" >"$marker"
FAKE_CURL_EXIT=6 inst install uosc yes
check 'our copy, download failed: exit 1' test "$CODE" == 1
check 'our copy, download failed: the old copy stays' grep -qxF 'our old one' "$user_app/Contents/_CodeSignature/CodeResources"
check 'our copy, download failed: no temporary folder' test "$(ls -A "$tmp/home/Applications")" == mpv.app

fresh
for bad in 'install' 'install uosc' 'install other yes' 'install uosc maybe' 'install uosc yes extra' 'check extra' 'lang x'; do
    # shellcheck disable=SC2086 # the words of each case.
    inst $bad
    check "usage error: $bad" test "$CODE" == 2
done
check 'usage errors: nothing installed' test ! -e "$tmp/home/Applications"

# --- install.sh pkg: the questions --------------------------------------------------
# answers <line>...: what the user clicks in the next dialogs.
answers() { printf '%s\n' "$@" >"$tmp/log/answers"; }
question_calls() { calls | grep -c '^osascript question'; }
fresh
answers suji No
inst pkg
check 'pkg: exit 0' test "$CODE" == 0
check 'pkg: two questions' test "$(question_calls)" == 2
check 'pkg: the interface question, uosc by default, hikari icon' grep -qF \
    "$res/hikari.icns $(HIKARI_INSTALLER_LANG=en bash "$res/install.sh" text interface | head -n 1)" <(calls)
check 'pkg: suji installed' grep -qxF 'args=--install --yes --interface suji' "$tmp/log/hikari.sh"
check 'pkg: No: video files not touched' test "$(calls | grep -c '^osascript -l JavaScript')" == 0
check 'pkg: the log says it asked' grep -qxF 'asked in dialogs' "$logfile"
check 'pkg: uosc the default without hikari' test "$(sed -n 1p "$tmp/log/defaults")" == uosc
fresh
mkdir -p "$tmp/home/.config/mpv"
printf 'interface=suji\n' >"$tmp/home/.config/mpv/hikari-installed.txt"
answers uosc Yes
inst pkg
check 'pkg: suji the default when hikari has suji' test "$(sed -n 1p "$tmp/log/defaults")" == suji
check 'pkg: uosc chosen, installed' grep -qxF 'args=--install --yes --interface uosc' "$tmp/log/hikari.sh"
check 'pkg: Yes: video files set' test "$(calls | grep -c '^osascript -l JavaScript')" == 1
check 'pkg: the videos question, Yes by default' test "$(sed -n 2p "$tmp/log/defaults")" == Yes
fresh
answers CANCEL
inst pkg
check 'pkg: cancel on the first question: exit 4' test "$CODE" == 4
check 'pkg: ... the cancelled text' test "$ERR" == "$(sed -n 's/^cancelled=//p' "$texts" | head -n 1)"
check 'pkg: ... nothing installed, no log' test "$(hikari_calls)" == '' -a ! -e "$tmp/home/Applications" -a ! -e "$logfile"
check 'pkg: ... no message dialog' test "$(calls | grep -c '^osascript' )" == 1
fresh
answers suji CANCEL
inst pkg
check 'pkg: cancel on the second question: exit 4, nothing installed' test "$CODE:$(hikari_calls)" == '4:'
# No window session: as hikari.sh.
fresh
mkdir -p "$tmp/home/.config/mpv"
printf 'interface=suji\n' >"$tmp/home/.config/mpv/hikari-installed.txt"
answers NOGUI
inst pkg
check 'pkg: no window session: exit 0' test "$CODE" == 0
check 'pkg: no window session: the interface hikari had' grep -qxF 'args=--install --yes --interface suji' "$tmp/log/hikari.sh"
check 'pkg: no window session: video files not touched' test "$(calls | grep -c '^osascript -l JavaScript')" == 0
check 'pkg: a failed dialog: the log says why' grep -qF 'no answer to the dialog, as hikari.sh: osascript exit 1: execution error: no window session (-1)' "$logfile"
check 'pkg: ... and the Installer log too' grep -qF 'install.sh: no answer to the dialog' <<<"$ERR"
fresh
answers ERROR
inst pkg
check 'pkg: an AppleScript error: installs as hikari.sh' test "$CODE:$(grep -c 'interface uosc' "$tmp/log/hikari.sh")" == '0:1'
check 'pkg: ... the error in the log' grep -qF '(-2741)' "$logfile"
check 'pkg: ... no message dialogs' test "$(calls | grep -c '^osascript alert')" == 0
fresh
answers WARN:suji WARN:Yes
inst pkg
check 'pkg: a warning on stderr does not change the answers' test \
    "$(grep -c 'interface suji' "$tmp/log/hikari.sh"):$(calls | grep -c '^osascript -l JavaScript')" == '1:1'
check 'pkg: ... the log says it asked' grep -qxF 'asked in dialogs' "$logfile"
fresh
answers suji NOGUI
inst pkg
check 'pkg: no answer to the second question: suji, videos no' test \
    "$(grep -c 'interface suji' "$tmp/log/hikari.sh"):$(calls | grep -c '^osascript -l JavaScript')" == '1:0'
check 'pkg: ... the log says why videos is no' grep -qF 'asked in dialogs; no answer to open videos, so no: osascript exit 1' "$logfile"
fresh
answers suji Yes
FAKE_PGREP=0 inst pkg
check 'pkg: mpv open: exit 3 before any question' test "$CODE:$(question_calls):$(hikari_calls)" == '3:0:'
check 'pkg: ... said in a critical dialog' grep -qxF \
    "osascript alert $res/hikari.icns $(sed -n 's/^mpv_running=//p' "$texts" | head -n 1) OK stop" <(calls)
fresh
FAKE_CONSOLE=someone-else FAKE_PGREP=0 inst pkg
check 'pkg: no window session, mpv open: exit 3 without a dialog' test "$CODE:$(calls | grep -c '^osascript alert')" == '3:0'
fresh
FAKE_MACOS=14.0 inst pkg
check 'pkg: macOS 14: exit 3 before any question' test "$CODE:$(question_calls)" == '3:0'
fresh
answers suji Yes
FAKE_CONSOLE=someone-else inst pkg
check 'pkg: another user at the screen: no questions' test "$(question_calls)" == 0
check 'pkg: ... the log says no window session' grep -qxF 'no window session: as hikari.sh' "$logfile"
check 'pkg: ... uosc, no videos' test "$(grep -c 'interface uosc' "$tmp/log/hikari.sh"):$(calls | grep -c '^osascript -l JavaScript')" == '1:0'
fresh
answers suji Yes
COMMAND_LINE_INSTALL=1 inst pkg
check 'pkg: the installer command: no questions' test "$(question_calls)" == 0
inst pkg extra
check 'pkg: an argument is a usage error' test "$CODE" == 2

# --- installer/macos/postinstall ------------------------------------------------------
# scripts/: what tools/build-macos-installer.sh puts in the package.
scripts="$tmp/scripts"
mkdir -p "$scripts"
cp "$repo/installer/macos/postinstall" "$scripts/postinstall"
cp -R "$res" "$scripts/hikari-installer"
# post: runs the postinstall as the Installer would.
post() {
    OUT="$(env HOME="$tmp/home" HIKARI_MAC_ROOT="$tmp/root" PATH="$stubs:$PATH" HIKARI_TEST_CURL="$stubs/curl" \
        HIKARI_TEST_MPV_SHA256="$(sha "$FAKE_ZIP")" \
        "$test_bash" "$scripts/postinstall" "$tmp/pkg" "$tmp/home" / / 2>"$tmp/err")"
    CODE=$?
    ERR="$(cat "$tmp/err")"
}
fresh
answers suji No
post
check 'postinstall: exit 0' test "$CODE" == 0
check 'postinstall: install.sh pkg, with the answers' grep -qxF 'args=--install --yes --interface suji' "$tmp/log/hikari.sh"
fresh
answers CANCEL
post
check 'postinstall: cancel fails the install' test "$CODE:$(hikari_calls)" == '4:'
mkdir -p "$tmp/rootid"
printf '#!/bin/sh\n[ "$1" = -u ] && echo 0 && exit 0\nexit 1\n' >"$tmp/rootid/id"
chmod 755 "$tmp/rootid/id"
fresh
OUT="$(env HOME="$tmp/home" HIKARI_MAC_ROOT="$tmp/root" PATH="$tmp/rootid:$stubs:$PATH" "$test_bash" "$scripts/postinstall" 2>&1)"
check 'postinstall: refuses to run as root' test "$?:$(hikari_calls)" == '1:'
check 'postinstall: ... and says why' grep -qF 'running as root' <<<"$OUT"

# --- the pages of the package ---------------------------------------------
pres="$tmp/pkgres"
check 'pkg-resources.sh: runs' "$repo/installer/macos/pkg-resources.sh" "$pres"
# shellcheck disable=SC2012 # plain names, made by pkg-resources.sh.
check 'pkg-resources.sh: one .lproj per language' test "$(cd "$pres" && ls | tr '\n' ' ')" == \
    "$(for l in $sections; do printf '%s.lproj\n' "$l"; done | LC_ALL=C sort | tr '\n' ' ')"
dist="$repo/installer/macos/distribution.xml"
for lang in $sections; do
    d="$pres/$lang.lproj"
    check "pkg-resources.sh: [$lang] has its three files, nothing else" test \
        "$(cd "$d" && echo *)" == 'conclusion.html license.txt welcome.html'
    check "pkg-resources.sh: [$lang] the welcome text" grep -qF \
        "$(HIKARI_INSTALLER_LANG=$lang bash "$repo/installer/macos/install.sh" text welcome | head -n 1 | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g')" "$d/welcome.html"
    check "pkg-resources.sh: [$lang] the conclusion names the log" grep -qF "$shown_log" "$d/conclusion.html"
    check "pkg-resources.sh: [$lang] the license page: MIT and the notices" test \
        "$(grep -c -e '^MIT License$' -e '^hikari for macOS: third-party notices$' "$d/license.txt")" == 2
done
check 'pkg-resources.sh: & < > escaped in the pages' test -z "$(cat "$pres"/*.lproj/*.html | sed -e 's/<[a-zA-Z\/!][^>]*>//g' | grep -e '<' -e '>' -e '&[^a-z]')"
check 'distribution.xml: well-formed XML' python3 -I -c 'import sys, xml.dom.minidom; xml.dom.minidom.parse(sys.argv[1])' "$dist"
check 'distribution.xml: home folder only' grep -qF '<domains enable_anywhere="false" enable_currentUserHome="true" enable_localSystem="false"/>' "$dist"
check 'distribution.xml: macOS 15 or later' grep -qF '<os-version min="15.0"/>' "$dist"
check 'distribution.xml: @VERSION@ for the build' grep -qF '@VERSION@' "$dist"
check 'distribution.xml: no Customize' grep -qF '<options customize="never" hostArchitectures="arm64,x86_64"/>' "$dist"
check 'distribution.xml: the package hikari.pkg, as the build names it' \
    grep -qF '<pkg-ref id="io.github.scepticg.hikari" version="@VERSION@">hikari.pkg</pkg-ref>' "$dist"
check 'build-macos-installer: builds hikari.pkg with that identifier' grep -qF \
    'pkgbuild --quiet --nopayload --scripts "$scripts" --identifier io.github.scepticg.hikari --version "$release"' \
    "$repo/tools/build-macos-installer.sh"

# --- tools/build-macos-installer.sh --------------------------------------------------
for bad in v1.2 1.2.3 v1.2.3-rc1 '' Preview; do
    out="$(bash "$repo/tools/build-macos-installer.sh" "$bad" 2>&1)"
    check "build-macos-installer: refuses tag '$bad'" grep -qF 'must look like vX.Y.Z' <<<"$out"
done
if [[ "$(uname -s)" != Darwin ]]; then
    out="$(bash "$repo/tools/build-macos-installer.sh" v1.2.3 2>&1)"
    check 'build-macos-installer: refuses to run outside macOS' grep -qF 'only runs on macOS' <<<"$out"
    out="$(bash "$repo/tools/test-macos.sh" 2>&1)"
    check 'test-macos: refuses to run outside macOS' test "$?" = 2 -a "$out" = 'test-macos: only on macOS'
else
    printf 'skip build-macos-installer outside macOS (this is macOS)\n'
fi
inst_sh="$repo/installer/macos/install.sh"
for pin in "$(sed -n "s/^MPV_VERSION='\(.*\)'$/mpv \1/p" "$inst_sh")" \
    "$(sed -n "s|^MPV_ARM_URL='.*/\(.*\)'$|\1|p" "$inst_sh")" \
    "$(sed -n "s|^MPV_INTEL_URL='.*/\(.*\)'$|\1|p" "$inst_sh")"; do
    check "build-macos-installer: the notices name '$pin'" grep -qF -- "$pin" "$repo/installer/macos/THIRD-PARTY-NOTICES.txt"
done
check 'install.sh: the mpv URLs are of the pinned version' test \
    "$(grep -c "^MPV_[A-Z]*_URL='https://github.com/mpv-player/mpv/releases/download/v$(sed -n "s/^MPV_VERSION='\(.*\)'$/\1/p" "$inst_sh")/mpv-v$(sed -n "s/^MPV_VERSION='\(.*\)'$/\1/p" "$inst_sh")-macos-15-[a-z]*\.zip'$" "$inst_sh")" == 2
check 'install.sh: two pinned SHA256' test "$(grep -cE "^MPV_[A-Z]+_SHA256='[0-9a-f]{64}'$" "$inst_sh")" == 2

# --- tools/sign-installer.sh <tag> macos ---------------------------------------------
if command -v git >/dev/null 2>&1; then
    sr="$tmp/signrepo"
    mkdir -p "$sr/tools" "$sr/installer" "$sr/dist" "$tmp/signbin"
    cp "$repo/tools/sign-installer.sh" "$sr/tools/"
    cp "$repo/installer/minisign.pub" "$sr/installer/"
    # minisign stand-in: the "signature" is the trusted comment and the SHA256.
    cat >"$tmp/signbin/minisign" <<'EOF'
#!/bin/bash
sum() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi; }
mode='' m='' x='' t=''
while [ $# -gt 0 ]; do
    case $1 in -S) mode=S ;; -V) mode=V ;; -m) m=$2; shift ;; -x) x=$2; shift ;; -t) t=$2; shift ;; -s|-p) shift ;; esac
    shift
done
if [ "$mode" = S ]; then printf '%s\n%s\n' "$t" "$(sum "$m")" >"$x"; exit 0; fi
[ "$(sed -n 2p "$x")" = "$(sum "$m")" ] || exit 1
sed -n 1p "$x"
EOF
    chmod 755 "$tmp/signbin/minisign"
    touch "$tmp/sign.key"
    (cd "$sr" && git init -q && git -c user.name=t -c user.email=t@example.invalid add -A &&
        git -c user.name=t -c user.email=t@example.invalid commit -q -m t && git tag v1.2.3)
    sc="$(cd "$sr" && git rev-parse HEAD)"
    sign() { (cd "$sr" && PATH="$tmp/signbin:$PATH" HIKARI_MINISIGN_KEY="$tmp/sign.key" bash tools/sign-installer.sh "$@" 2>&1); }
    pkg="$sr/dist/hikari-setup-1.2.3-macos.pkg"
    make_pkg() { # make_pkg [tag] [commit]
        printf 'package\n' >"$pkg"
        printf 'sha256=%s\ntag=%s\ncommit=%s\n' "$(sha "$pkg")" "${1:-v1.2.3}" "${2:-$sc}" >"$pkg.built"
    }
    out="$(sign v1.2.3 macos)"
    check 'sign macos: refuses without the package' grep -qF 'hikari-setup-1.2.3-macos.pkg not found' <<<"$out"
    make_pkg v1.2.4
    out="$(sign v1.2.3 macos)"
    check 'sign macos: refuses a note of another tag' grep -qF 'is for another tag' <<<"$out"
    check 'sign macos: ... and signs nothing' test ! -e "$pkg.minisig"
    make_pkg v1.2.3 0123456789012345678901234567890123456789
    out="$(sign v1.2.3 macos)"
    check 'sign macos: refuses a note of another commit' grep -qF 'build it again' <<<"$out"
    make_pkg
    printf 'changed\n' >>"$pkg"
    out="$(sign v1.2.3 macos)"
    check 'sign macos: refuses a package changed after the build' grep -qF 'is not the file' <<<"$out"
    rm -f "$pkg.built"
    out="$(sign v1.2.3 macos)"
    check 'sign macos: refuses a package without its note' grep -qF '.built not found' <<<"$out"
    make_pkg
    mv "$pkg" "$tmp/real.pkg"
    ln -s "$tmp/real.pkg" "$pkg"
    out="$(sign v1.2.3 macos)"
    check 'sign macos: refuses a package that is a link' grep -qF 'is a link' <<<"$out"
    rm -f "$pkg"
    mv "$tmp/real.pkg" "$pkg"
    out="$(sign v1.2.3 macos)"
    check 'sign macos: signs it' test -s "$pkg.minisig"
    check 'sign macos: the trusted comment is the file name' test "$(sed -n 1p "$pkg.minisig")" == hikari-setup-1.2.3-macos.pkg
    out="$(sign v1.2.3 windows)"
    check 'sign: refuses another second argument' grep -qF 'usage:' <<<"$out"
    out="$(sign v1.2.3)"
    check 'sign: without macos it still wants the Windows installer' grep -qF 'hikari-setup-1.2.3.exe not found' <<<"$out"
else
    printf 'skip sign-installer.sh macos (no git)\n'
fi

printf '\n%d passed, %d failed\n' "$passed" "$failed"
[[ $failed -eq 0 ]]
