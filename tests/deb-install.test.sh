#!/usr/bin/env bash
# Installs, updates and removes the Debian package for real, on a throw-away
# Debian or Ubuntu, as root: it installs packages and adds a user. The packages
# are the ones tests/deb.test.sh leaves with HIKARI_TEST_DEBS (old.deb 1.2.3,
# preview.deb made on it and new.deb 1.3.0). In a container:
#   HIKARI_TEST_DEBS=/tmp/debs bash tests/deb.test.sh
#   docker run --rm -v /tmp/debs:/debs:ro -v "$PWD/tests/deb-install.test.sh":/test.sh:ro debian:13 bash /test.sh /debs
#   (and the same with ubuntu:24.04)
# apt installs the package with its dependencies; the hikari command, run as a
# normal user with a home of its own, installs hikari in ~/.config/mpv, with
# uosc and with suji, and the mpv of the system loads it without errors; then
# the package is updated and removed with apt, and purged with dpkg.
# Needs network: apt, and the hikari command downloads uosc, suji, thumbfast and
# Anime4K as a normal install does.
set -u

die() { printf 'deb-install.test: %s\n' "$*" >&2; exit 1; }
passed=0
failed=0
ok() { passed=$((passed + 1)); printf 'ok   %s\n' "$1"; }
fail() { failed=$((failed + 1)); printf 'FAIL %s\n' "$1"; }
check() { # check <name> <command...>
    local name="$1"
    shift
    if "$@"; then ok "$name"; else fail "$name"; fi
}
show() { sed 's/^/     | /' "$1"; }
# step <name> <command...>: runs it with its output in $out, shown when it fails.
step() {
    local name="$1"
    shift
    if "$@" >"$out" 2>&1; then ok "$name"; else fail "$name"; show "$out"; fi
}

[ "$(id -u)" = 0 ] || die 'run it as root, on a throw-away Debian or Ubuntu'
[ -e /.dockerenv ] || die 'only in a container (it installs packages and adds a user)'
debs=${1:-}
for f in old preview new; do [ -f "$debs/$f.deb" ] || die "usage: deb-install.test.sh <folder with old.deb, preview.deb and new.deb>"; done
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8
work="$(mktemp -d /tmp/hikari-deb.XXXXXX)"
chmod 755 "$work"
out="$work/out.txt"
cp "$debs"/*.deb "$work/"
cd "$work" || exit 1
version_of() { dpkg-deb -f "$work/$1.deb" Version; }
installed() { dpkg-query -W -f '${Status}|${Version}' hikari-mpv 2>/dev/null; }

apt-get update -q -o APT::Update::Error-Mode=any >"$out" 2>&1 || { show "$out"; die 'apt-get update failed'; }
# --no-install-recommends only to keep the container small.
apt_install() { apt-get install -y -q --no-install-recommends "$@"; }

# --- install -----------------------------------------------------------------------

step 'apt installs the package with its dependencies' apt_install ./old.deb
[ "$failed" -eq 0 ] || die 'nothing else can be tested without it'
check 'it says to run hikari as your own user' grep -qF 'Run "hikari" as your own user' "$out"
check 'installed, version 1.2.3' test "$(installed)" = "install ok installed|$(version_of old)"
check 'dpkg --verify: every file as in the package' test -z "$(dpkg --verify hikari-mpv)"
check 'the files belong to root' test -z "$(dpkg -L hikari-mpv | grep hikari | xargs stat -c %U:%G | grep -vx root:root)"
printf 'mpv of this system: %s\n' "$(dpkg-query -W -f '${Version}' mpv)"

useradd -m tester || die 'could not add the user tester'
home=/home/tester
cfg="$home/.config/mpv"
# A new session of the user: nothing of root's environment.
as_tester() { (cd "$home" && setpriv --reuid tester --regid tester --init-groups env -i HOME="$home" PATH="$PATH" LANG=C.UTF-8 "$@"); }
rec() { grep "^$1=" "$cfg/hikari-installed.txt" | tail -n 1 | cut -d= -f2-; }
check "the package wrote nothing in anyone's home folder" test ! -e "$home/.config" -a ! -e /root/.config/mpv

for args in '--yes' '--uninstall --yes'; do
    # shellcheck disable=SC2086 # several arguments.
    hikari $args >"$out" 2>&1
    check "hikari $args as root: refused (exit 2), nothing written" \
        test $? = 2 -a ! -e /root/.config/mpv -a -n "$(grep -F 'not as root or with sudo' "$out")"
done
step 'hikari --yes: exit 0' as_tester hikari --yes
check 'the record says the version and hikari_install=deb' test "$(rec hikari_version)|$(rec hikari_install)" = '1.2.3|deb'
check 'the hikari files of the package' \
    cmp -s /usr/share/hikari-mpv/portable_config/scripts/hikari-update.lua "$cfg/scripts/hikari-update.lua"
check 'uosc and thumbfast downloaded' test -f "$cfg/scripts/uosc/main.lua" -a -f "$cfg/scripts/thumbfast.lua"
check 'everything belongs to the user' test -z "$(find "$home" ! -user tester)"

# The mpv of the system, without a window, on a clip it makes itself: every
# hikari script loads and nothing logs an error. On an mpv before 0.40 (Ubuntu
# 24.04 has 0.37) one is known, and shown without failing:
# subs-with-matching-audio does not take "forced".
known='Could not set subs-with-matching-audio: '
play() { # play <name>
    as_tester mpv --vo=null --ao=null --msg-level=all=debug --msg-color=no 'av://lavfi:testsrc=duration=2:rate=25' >"$work/mpv.txt" 2>&1
    check "$1: mpv plays with hikari (exit 0)" test $? = 0
    local s missing=''
    for s in "$cfg"/scripts/hikari-*.lua "$cfg/scripts/$1/main.lua" "$cfg/scripts/thumbfast.lua"; do
        grep -qF "Loading lua script $s" "$work/mpv.txt" || missing="$missing $s"
    done
    check "$1: every script loaded$missing" test -z "$missing"
    grep -E 'Lua error|[Ee]rror parsing|[Uu]nknown (option|key)|option not found|^\[(hikari_[a-z_]*|uosc|suji|thumbfast)\] *(Error|Could not|Cannot)' \
        "$work/mpv.txt" >"$work/errors.txt"
    if dpkg --compare-versions "$(dpkg-query -W -f '${Version}' mpv)" lt 0.40; then
        grep -E "$known" "$work/errors.txt" | sed 's/^/known: /'
        grep -vE "$known" "$work/errors.txt" >"$work/errors2.txt"
        mv "$work/errors2.txt" "$work/errors.txt"
    fi
    check "$1: no error in mpv's log" test ! -s "$work/errors.txt"
    show "$work/errors.txt"
}
play uosc

# --- update -----------------------------------------------------------------------

step 'apt updates it to the preview' apt_install ./preview.deb
check 'the preview is installed' test "$(installed)" = "install ok installed|$(version_of preview)"
step 'hikari --yes --interface suji: exit 0' as_tester hikari --yes --interface suji
check 'the record says the preview' test "$(rec hikari_version)|$(rec hikari_install)|$(rec interface)" = \
    "$(sed -n "s/^HIKARI_PACKAGE_VERSION='\(.*\)'\$/\1/p" /usr/bin/hikari)|deb|suji"
play suji
# The line a preview shows to go back to the stable version, run as the user:
# with a real sudo, and old.deb instead of the download (1.2.3 is on no server).
step 'sudo installed' apt_install sudo
echo 'tester ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/tester
cat >/usr/local/bin/curl <<STUB
#!/bin/bash
if [ "\${*: -1}" = https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari-mpv.deb ]; then
    [ "\$1 \$2" = '-fL -o' ] && cp "$work/old.deb" "\$3"
else
    exec /usr/bin/curl "\$@"
fi
STUB
chmod 755 /usr/local/bin/curl
as_tester env HIKARI_LANG=en hikari --yes >"$out" 2>&1
back="$(sed -n 's/.*To go back to the stable version: //p' "$out")"
printf 'back to stable: %s\n' "$back"
echo y | as_tester env HIKARI_LANG=en bash -c "$back" >"$out" 2>&1
rc=$?
check 'that line goes back to the stable package and installs it' \
    test "$rc|$(installed)|$(rec hikari_version)" = "0|install ok installed|$(version_of old)|1.2.3"
[ "$rc" = 0 ] || show "$out"
check 'that line leaves nothing in the current folder' test ! -e "$home/hikari-mpv.deb"
rm -f /usr/local/bin/curl
step 'the preview again' apt_install ./preview.deb

step 'apt updates the preview to the next release' apt_install ./new.deb
check 'the next release is installed' test "$(installed)" = "install ok installed|$(version_of new)"
as_tester hikari --version >"$out" 2>&1
check 'until hikari runs again, the mpv folder keeps the older version' \
    test "$(grep -c 'This installer: hikari 1.3.0' "$out")|$(grep -c 'older than this installer' "$out")" = '1|1'
step 'hikari --yes: exit 0 again' as_tester hikari --yes
check 'the record says 1.3.0' test "$(rec hikari_version)|$(rec hikari_install)" = '1.3.0|deb'

# --- remove -----------------------------------------------------------------------

step 'apt removes it' apt-get remove -y -q hikari-mpv
check 'it says that hikari is still in the mpv folders and how to take it out' grep -qF 'hikari --uninstall' "$out"
check 'the command and its files are gone' test ! -e /usr/bin/hikari -a ! -e /usr/share/hikari-mpv -a ! -e /usr/share/doc/hikari-mpv
check "the user's mpv folder is as it was" test "$(rec hikari_version)" = 1.3.0 -a -f "$cfg/scripts/hikari-update.lua"
step 'installed again' apt_install ./new.deb
step 'hikari --uninstall --yes: exit 0' as_tester hikari --uninstall --yes
check 'no record and no hikari script left' test ! -e "$cfg/hikari-installed.txt" -a -z "$(find "$cfg" -name 'hikari-*.lua')"
step 'dpkg purges it' dpkg --purge hikari-mpv
check 'nothing of it left in dpkg' test -z "$(installed)" -a ! -e /usr/bin/hikari

printf '\n%d passed, %d failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
