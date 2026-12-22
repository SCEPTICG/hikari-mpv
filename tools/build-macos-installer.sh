#!/usr/bin/env bash
# Builds the macOS installer of hikari in dist/, on a Mac: one Installer
# package (.pkg) for Apple silicon and Intel alike. It holds no mpv: when the
# user's Mac has none, the installer downloads the official build of mpv
# during the install (installer/macos/install.sh). It uploads nothing.
#
#   tools/build-macos-installer.sh vX.Y.Z    dist/hikari-setup-X.Y.Z-macos.pkg
#   tools/build-macos-installer.sh preview   dist/hikari-setup-preview-macos.pkg
#
# With a note next to it, <package>.built: its SHA256, the tag and the commit.
# tools/sign-installer.sh <tag> macos signs the package only when that note
# matches it and the local tag.
#
# It runs tools/make-release.sh with the same tag first (so the same checks
# apply: clean work tree, the tag on the current commit), and the installer
# holds exactly that release's hikari.zip. Then:
#
#   1. hikari-installer/: installer/macos/install.sh (the work, with the pinned
#      mpv download and the questions in dialogs), its texts, default-app.js,
#      hikari's icon for the dialogs (hikari.icns, made from
#      docs/images/icon-512.png with sips and iconutil), and hikari: a copy of
#      install/hikari.sh with only its version filled in, next to the files of
#      the release zip, as in a copy of the repository. So the user's Mac gets
#      what hikari.sh installs, with its own logic; it downloads uosc or suji,
#      thumbfast and Anime4K there, as from the Terminal.
#   2. A package without payload (pkgbuild --nopayload) with
#      installer/macos/postinstall and hikari-installer/ as its scripts.
#   3. The product (productbuild): installer/macos/distribution.xml (pages,
#      home folder only, macOS 15 or later) with that package and
#      the .lproj folders of installer/macos/pkg-resources.sh (14 languages;
#      the license page is hikari's license and installer/macos/
#      THIRD-PARTY-NOTICES.txt). Not signed with an Apple certificate (that
#      needs a paid Apple developer account), so not notarized: Gatekeeper asks
#      to allow it once (Privacy & Security, "Open Anyway";
#      docs/install/macos-linux.md).
#
# Needs macOS with its own tools (pkgbuild, productbuild, pkgutil, sips,
# iconutil, xattr, shasum), git, unzip, and PowerShell 7 for make-release.sh (pwsh in PATH,
# $PWSH, or ~/.local/opt/powershell/pwsh; "brew install powershell").
set -euo pipefail

die() { printf 'build-macos-installer: %s\n' "$*" >&2; exit 1; }

tag="${1:-}"
[[ $# -eq 1 ]] || die "usage: tools/build-macos-installer.sh vX.Y.Z | preview"
if [[ "$tag" == preview ]]; then
    name_part='preview'
elif [[ "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    name_part="${tag#v}"
else
    die "the tag must look like vX.Y.Z (e.g. v0.1.0) or be preview, not '$tag'"
fi
[[ "$(uname -s)" == Darwin ]] || die "it only runs on macOS (it needs pkgbuild and productbuild)"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"

for tool in git unzip pkgbuild productbuild pkgutil sips iconutil xattr shasum; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool not found"
done
sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }

# The release files, with every check of make-release.sh (clean work tree, tag
# on HEAD). Its hikari.zip is what the installer holds.
tools/make-release.sh "$tag" >/dev/null
version="$(sed -n "s/^    HIKARI_VERSION='\\([^']*\\)'\$/\\1/p" dist/hikari.sh)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(\+dev\.[0-9a-f]{7,40})?$ ]] || die "unexpected version '$version' in dist/hikari.sh"
commit="$(git rev-parse --verify HEAD)"
release="${version%%+*}"

# The notices name the mpv that install.sh downloads: a pin changed there
# without them is a build error.
notices="installer/macos/THIRD-PARTY-NOTICES.txt"
mpv_version="$(sed -n "s/^MPV_VERSION='\([^']*\)'\$/\1/p" installer/macos/install.sh)"
mpv_zips="$(sed -n "s/^MPV_[A-Z]*_URL='.*\/\([^/']*\)'\$/\1/p" installer/macos/install.sh)"
[[ -n "$mpv_version" && "$(wc -l <<<"$mpv_zips" | tr -d ' ')" == 2 ]] || die "no mpv pins found in installer/macos/install.sh"
while IFS= read -r pin; do
    grep -qF -- "$pin" "$notices" || die "$notices does not mention $pin: update it with the pins of installer/macos/install.sh"
done <<<"mpv $mpv_version
v$mpv_version
$mpv_zips"

work="$root/dist/macos-installer"
rm -rf "$work"
pkg_name="hikari-setup-$name_part-macos.pkg"
rm -f "dist/$pkg_name" "dist/$pkg_name.built" "dist/$pkg_name.minisig"

# 1. hikari-installer/: the release zip and hikari.sh with its version.
inst="$work/hikari-installer"
src="$inst/hikari"
mkdir -p "$src/install"
unzip -q "dist/hikari.zip" -d "$src"
[[ -f "$src/portable_config/scripts/hikari-palettes.lua" ]] || die "dist/hikari.zip has no portable_config"
git show "HEAD:install/hikari.sh" | awk -v m="    HIKARI_VERSION='dev'" -v r="    HIKARI_VERSION='$version'" '
    $0 == m { print r; c++; next } { print } END { if (c != 1) exit 1 }' >"$src/install/hikari.sh" ||
    die "could not fill in the version of install/hikari.sh"
bash -n "$src/install/hikari.sh" || die "the copy of install/hikari.sh does not parse"
cp installer/macos/install.sh installer/macos/languages.txt installer/macos/default-app.js "$inst/"
chmod 755 "$inst/install.sh"

# hikari's icon for the dialogs, every size an .icns holds, from the 512 px
# one of the docs.
icon_png="docs/images/icon-512.png"
[[ -f "$icon_png" && ! -L "$icon_png" ]] || die "$icon_png is not a plain file"
iconset="$work/hikari.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$icon_png" --out "$iconset/icon_${size}x${size}.png" >/dev/null || die "sips could not resize $icon_png"
    if [[ "$size" != 512 ]]; then
        sips -z "$((size * 2))" "$((size * 2))" "$icon_png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null ||
            die "sips could not resize $icon_png"
    fi
done
iconutil -c icns "$iconset" -o "$inst/hikari.icns" || die "iconutil could not make the icon"

# 2. The package's scripts.
scripts="$work/scripts"
mkdir -p "$scripts"
cp -R "$inst" "$scripts/hikari-installer"
cp installer/macos/postinstall "$scripts/postinstall"
chmod 755 "$scripts/postinstall"

# 3. The pages and the distribution.
resources="$work/resources"
installer/macos/pkg-resources.sh "$resources" || die "pkg-resources.sh failed"
grep -q '@VERSION@' installer/macos/distribution.xml || die "installer/macos/distribution.xml has no @VERSION@"
sed "s/@VERSION@/$release/g" installer/macos/distribution.xml >"$work/distribution.xml"

# Nothing may name the folder it was built in, the repository or the home folder.
for leak in "$work" "$root" "$HOME"; do
    if grep -rlF -- "$leak" "$work" >/dev/null 2>&1; then
        die "files of the package name $leak: $(grep -rlF -- "$leak" "$work" | head -n 3 | tr '\n' ' ')"
    fi
done
# Plain files, no extended attributes of this Mac, nothing writable by others.
xattr -cr "$work"
chmod -R go-w "$work"

mkdir -p "$work/packages"
pkgbuild --quiet --nopayload --scripts "$scripts" --identifier io.github.scepticg.hikari --version "$release" \
    "$work/packages/hikari.pkg" || die "pkgbuild failed"
productbuild --quiet --distribution "$work/distribution.xml" --package-path "$work/packages" \
    --resources "$resources" "dist/$pkg_name" || die "productbuild could not make dist/$pkg_name"
# What went in: the distribution, the package and its scripts.
pkgutil --expand "dist/$pkg_name" "$work/expanded" || die "dist/$pkg_name does not expand"
[[ -f "$work/expanded/Distribution" ]] || die "dist/$pkg_name has no Distribution"
[[ -d "$work/expanded/hikari.pkg" ]] || die "dist/$pkg_name has no hikari.pkg"
pkg_sha="$(sha256 "dist/$pkg_name")"
printf 'sha256=%s\ntag=%s\ncommit=%s\n' "$pkg_sha" "$tag" "$commit" >"dist/$pkg_name.built"

cat <<EOF
hikari $version ($tag) macOS installer built from commit $commit:
  dist/$pkg_name  $pkg_sha
For Apple silicon and Intel; it downloads mpv $mpv_version during the install when
the Mac has no mpv. Nothing was uploaded. Copy it, with its .built note, to the
dist/ of the machine that holds the minisign key and sign it there
(tools/sign-installer.sh $tag macos), see docs/development.md.
EOF
