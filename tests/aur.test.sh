#!/usr/bin/env bash
# Tests the AUR package (packaging/aur) on Arch Linux:
#   - packaging/aur/.SRCINFO is what makepkg --printsrcinfo writes for the
#     PKGBUILD, and the SHA256 of the PKGBUILD match the published tarball of
#     its version and packaging/aur/hikari (makepkg --verifysource);
#   - the package builds with makepkg from the committed code of this
#     repository (git archive HEAD, not the published tag), and namcap finds
#     no error in the PKGBUILD or the package;
#   - pacman installs it, and the hikari command, run as a normal user with a
#     temporary home, installs hikari in ~/.config/mpv (version of the
#     package, hikari_install=aur), shows it with --version, refuses root, and
#     takes it out again with --uninstall --yes.
#
# Only for a throw-away Arch Linux system, as root: it updates the system,
# installs packages, adds a user and installs hikari-mpv. The CI runs it in an
# archlinux container; by hand, from the root of a normal clone (not a git
# worktree: its .git is a file that points outside the mounted folder):
#   docker run --rm -v "$PWD":/src:ro archlinux:latest bash /src/tests/aur.test.sh
# Needs network: pacman, the published tarball, and the hikari command
# downloads uosc and thumbfast (and Anime4K) as a normal install does.
# shellcheck shell=bash
set -u

die() { printf 'aur.test: %s\n' "$*" >&2; exit 1; }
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

[ "$(id -u)" = 0 ] || die 'run it as root, on a throw-away Arch Linux system'
[ -f /etc/arch-release ] || die 'this is not Arch Linux'
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
aur="$repo/packaging/aur"

pacman -Syu --noconfirm --needed base-devel git namcap pacman-contrib >/dev/null || die 'pacman could not install the tools'
id builder >/dev/null 2>&1 || useradd -m builder || die 'could not add the user builder'
as_builder() { runuser -u builder -- "$@"; }
in_dir() ( cd "$1" && shift && "$@" ) # in_dir <folder> <command...>
work="$(mktemp -d /tmp/hikari-aur.XXXXXX)"
chown builder: "$work"
out="$work/out.txt"
pkgver="$(sed -n 's/^pkgver=//p' "$aur/PKGBUILD")"
[ -n "$pkgver" ] || die 'no pkgver in the PKGBUILD'

# --- the PKGBUILD as published --------------------------------------------------

as_builder mkdir "$work/published"
cp "$aur/PKGBUILD" "$aur/hikari" "$aur/hikari-mpv.install" "$work/published/"
chown -R builder: "$work/published"
in_dir "$work/published" as_builder makepkg --printsrcinfo >"$work/srcinfo" 2>"$out"
if cmp -s "$work/srcinfo" "$aur/.SRCINFO"; then ok '.SRCINFO is what makepkg --printsrcinfo writes'
else fail '.SRCINFO is what makepkg --printsrcinfo writes'; diff "$aur/.SRCINFO" "$work/srcinfo" | show /dev/stdin; fi
step "the SHA256 of the PKGBUILD match v$pkgver.tar.gz and the hikari command" \
    in_dir "$work/published" as_builder makepkg --verifysource
# A clean PKGBUILD gives no output at all, so only its exit code and errors count.
namcap "$work/published/PKGBUILD" >"$out" 2>&1
check 'namcap: no error in the PKGBUILD' test $? = 0 -a -z "$(grep ' E: ' "$out")"
show "$out"

# --- built from this commit -------------------------------------------------------

as_builder mkdir "$work/build"
cp "$aur/PKGBUILD" "$aur/hikari" "$aur/hikari-mpv.install" "$work/build/"
# The tarball under the name the PKGBUILD gives its source: makepkg takes a
# file already there instead of downloading it. Its SHA256 replace the
# published one (updpkgsums).
git -c safe.directory="$repo" -C "$repo" archive --format=tar.gz --prefix="hikari-mpv-$pkgver/" \
    -o "$work/build/hikari-mpv-$pkgver.tar.gz" HEAD || die 'git archive failed'
chown -R builder: "$work/build"
build() { in_dir "$work/build" as_builder updpkgsums && in_dir "$work/build" as_builder makepkg --nodeps --noconfirm; }
step 'makepkg builds the package from this commit' build
pkg="$(find "$work/build" -maxdepth 1 -name "hikari-mpv-$pkgver-*-any.pkg.tar.*" | head -n 1)"
[ -n "$pkg" ] || die 'no package built'
# With -i namcap always says something about a package (its dependencies, at
# least): no output means it did not look at it.
namcap -i "$pkg" >"$out" 2>&1
check 'namcap: no error in the package' test $? = 0 -a -s "$out" -a -z "$(grep ' E: ' "$out")"
show "$out"
bsdtar -tf "$pkg" >"$work/contents"
for f in usr/bin/hikari usr/share/hikari-mpv/install/hikari.sh usr/share/hikari-mpv/portable_config/scripts/hikari-update.lua \
    usr/share/hikari-mpv/portable_config/script-modules/hikari-i18n.lua usr/share/hikari-mpv/portable_config/input.conf \
    usr/share/licenses/hikari-mpv/LICENSE; do
    check "in the package: $f" grep -qxF "$f" "$work/contents"
done
check 'in the package: nothing outside /usr but its metadata' test -z "$(grep -vE '^(usr/|\.)' "$work/contents")"

step 'pacman installs it (with mpv, curl and unzip)' pacman -U --noconfirm "$pkg"
check 'the hikari command: executable, with the package version' \
    test -x /usr/bin/hikari -a "$(grep -c "^HIKARI_PACKAGE_VERSION='$pkgver'\$" /usr/bin/hikari)" = 1

# --- the hikari command as a normal user ------------------------------------------

home="$work/home"
as_builder mkdir "$home"
cfg="$home/.config/mpv"
hikari_as_builder() {
    (cd "$home" && runuser -u builder -- env -u MPV_HOME -u XDG_CONFIG_HOME HOME="$home" LANG=C.UTF-8 hikari "$@")
}
rec() { grep "^$1=" "$cfg/hikari-installed.txt" | tail -n 1 | cut -d= -f2-; }
step 'hikari --yes: exit 0' hikari_as_builder --yes
check 'hikari --yes: the hikari files of the package' \
    cmp -s /usr/share/hikari-mpv/portable_config/scripts/hikari-update.lua "$cfg/scripts/hikari-update.lua"
check 'hikari --yes: uosc and thumbfast downloaded' test -f "$cfg/scripts/uosc/main.lua" -a -f "$cfg/scripts/thumbfast.lua"
check 'hikari --yes: the record says the package version and hikari_install=aur' \
    test "$(rec hikari_version)|$(rec hikari_install)" = "$pkgver|aur"
# /usr/sbin is a link to /usr/bin on Arch: whichever PATH finds first is the same mpv.
check 'hikari --yes: thumbfast gets the mpv of the system' \
    test "$(readlink -f "$(sed -n 's/^mpv_path=//p' "$cfg/script-opts/thumbfast.conf" | tail -n 1)")" = /usr/bin/mpv
check 'hikari --yes: everything belongs to the user' test -z "$(find "$home" ! -user builder)"
step 'hikari --version: exit 0' hikari_as_builder --version
check 'hikari --version: the package version, the same as the folder' \
    test "$(sed -n 1p "$out")|$(grep -F "($cfg)" "$out")" = "This installer: hikari $pkgver|mpv ($cfg): hikari $pkgver (the same as this installer)"
(cd / && env HOME="$work/root-home" hikari --yes) >"$out" 2>&1
check 'hikari --yes as root: refused (exit 2) by the command, nothing written' \
    test $? = 2 -a ! -e "$work/root-home" -a -n "$(grep -F 'not as root or with sudo' "$out")"
(cd / && env HOME="$work/root-home" hikari --uninstall --yes --target "$cfg") >"$out" 2>&1
check 'hikari --uninstall as root: refused too, the folder untouched' test $? = 2 -a -f "$cfg/hikari-installed.txt"
(cd / && env HOME="$work/root-home" hikari --target --version --yes) >"$out" 2>&1
check 'hikari --target --version --yes as root: refused (only --version or --help alone)' \
    test $? = 2 -a ! -e "$work/root-home" -a -n "$(grep -F 'not as root or with sudo' "$out")"
(cd / && env HOME="$work/root-home" hikari --version) >"$out" 2>&1
check 'hikari --version as root: allowed (it only reads), with the package version' \
    test $? = 0 -a "$(sed -n 1p "$out")" = "This installer: hikari $pkgver" -a ! -e "$work/root-home/.config"
step 'hikari --uninstall --yes: exit 0' hikari_as_builder --uninstall --yes
check 'hikari --uninstall --yes: no record and no hikari script left' \
    test ! -e "$cfg/hikari-installed.txt" -a -z "$(find "$cfg" -name 'hikari-*.lua')"
pacman -R --noconfirm hikari-mpv >"$out" 2>&1
check 'pacman removes it' test $? = 0 -a ! -e /usr/bin/hikari -a ! -e /usr/share/hikari-mpv

printf '\n%d passed, %d failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
