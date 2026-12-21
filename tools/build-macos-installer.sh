#!/usr/bin/env bash
# Builds the macOS installer of hikari in dist/, on a Mac: one disk image for
# Apple silicon and Intel alike. It holds no mpv: when the user's Mac has none,
# the installer downloads the official build of mpv during the install
# (installer/macos/install.sh). It uploads nothing.
#
#   tools/build-macos-installer.sh vX.Y.Z    dist/hikari-setup-X.Y.Z-macos.dmg
#   tools/build-macos-installer.sh preview   dist/hikari-setup-preview-macos.dmg
#
# With a note next to it, <disk image>.built: its SHA256, the tag and the
# commit. tools/sign-installer.sh <tag> macos signs the disk image only when
# that note matches it and the local tag.
#
# It runs tools/make-release.sh with the same tag first (so the same checks
# apply: clean work tree, the tag on the current commit), and the installer
# holds exactly that release's hikari.zip. Then:
#
#   1. "Install hikari.app": installer/macos/installer.applescript compiled
#      with osacompile (the dialogs), with installer/macos/install.sh (the
#      work, with the pinned mpv download), its texts and default-app.js, and
#      hikari: a copy of install/hikari.sh with only its version filled in,
#      next to the files of the release zip, as in a copy of the repository.
#      So the user's Mac gets what hikari.sh installs, with its own logic; it
#      downloads uosc or suji, thumbfast and Anime4K there, as from the
#      Terminal. Its icon is hikari's (docs/images/icon-512.png, made into an
#      .icns with sips and iconutil). Signed ad hoc (codesign -s -): no Apple
#      developer account, so not notarized, and Gatekeeper asks to allow it
#      once (Privacy & Security, "Open Anyway"; docs/install/macos-linux.md).
#   2. The disk image (hdiutil, compressed): the app, installer/macos/
#      THIRD-PARTY-NOTICES.txt and hikari's license.
#
# Needs macOS with its own tools (osacompile, codesign, hdiutil, plutil, ditto,
# xattr, sips, iconutil, shasum), git, unzip, and PowerShell 7 for
# make-release.sh (pwsh in PATH, $PWSH, or ~/.local/opt/powershell/pwsh;
# "brew install powershell").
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
[[ "$(uname -s)" == Darwin ]] || die "it only runs on macOS (it needs osacompile, codesign and hdiutil)"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"

for tool in git unzip osacompile codesign hdiutil plutil ditto xattr sips iconutil shasum; do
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
dmg_name="hikari-setup-$name_part-macos.dmg"
rm -f "dist/$dmg_name" "dist/$dmg_name.built" "dist/$dmg_name.minisig"

# hikari as the app holds it: the release zip and hikari.sh with its version.
src="$work/hikari"
mkdir -p "$src/install"
unzip -q "dist/hikari.zip" -d "$src"
[[ -f "$src/portable_config/scripts/hikari-palettes.lua" ]] || die "dist/hikari.zip has no portable_config"
git show "HEAD:install/hikari.sh" | awk -v m="    HIKARI_VERSION='dev'" -v r="    HIKARI_VERSION='$version'" '
    $0 == m { print r; c++; next } { print } END { if (c != 1) exit 1 }' >"$src/install/hikari.sh" ||
    die "could not fill in the version of install/hikari.sh"
bash -n "$src/install/hikari.sh" || die "the copy of install/hikari.sh does not parse"

# 1. The app.
app="$work/stage/Install hikari.app"
mkdir -p "$work/stage"
osacompile -o "$app" installer/macos/installer.applescript || die "osacompile failed"
res="$app/Contents/Resources/hikari-installer"
mkdir -p "$res"
cp installer/macos/install.sh installer/macos/languages.txt installer/macos/default-app.js "$res/"
chmod 755 "$res/install.sh"
ditto "$src" "$res/hikari"
# hikari's icon, every size an .icns holds, from the 512 px one of the docs.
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
iconutil -c icns "$iconset" -o "$app/Contents/Resources/applet.icns" || die "iconutil could not make the icon"
plist="$app/Contents/Info.plist"
# The icon of osacompile's asset catalog would win over applet.icns.
plutil -remove CFBundleIconName "$plist" >/dev/null 2>&1 || true
rm -f "$app/Contents/Resources/Assets.car"
plutil -replace CFBundleIdentifier -string "io.github.scepticg.hikari-installer" "$plist"
plutil -replace CFBundleName -string "Install hikari" "$plist"
plutil -replace CFBundleShortVersionString -string "$release" "$plist"
plutil -replace CFBundleVersion -string "$release" "$plist"
plutil -replace NSHumanReadableCopyright -string "hikari: MIT. mpv is downloaded from its own release, see THIRD-PARTY-NOTICES.txt" "$plist"
# Nothing may name the folder it was built in, the repository or the home folder.
for leak in "$work" "$root" "$HOME"; do
    if grep -rlF -- "$leak" "$app" >/dev/null 2>&1; then
        die "files in the app name $leak: $(grep -rlF -- "$leak" "$app" | head -n 3 | tr '\n' ' ')"
    fi
done
# Ad hoc: the app is whole (any change breaks it), but no one vouches for it.
xattr -cr "$app"
codesign --force --sign - --timestamp=none "$app" || die "codesign failed"
codesign --verify --strict "$app" || die "the signature of the app does not check out"

# 2. The disk image.
cp "$notices" "$work/stage/THIRD-PARTY-NOTICES.txt"
mkdir -p "$work/stage/licenses"
cp LICENSE "$work/stage/licenses/hikari-LICENSE.txt"
hdiutil create -quiet -volname "hikari $version" -srcfolder "$work/stage" -fs HFS+ -format UDZO -ov "dist/$dmg_name" ||
    die "hdiutil could not make dist/$dmg_name"
hdiutil verify -quiet "dist/$dmg_name" || die "dist/$dmg_name does not check out"
dmg_sha="$(sha256 "dist/$dmg_name")"
printf 'sha256=%s\ntag=%s\ncommit=%s\n' "$dmg_sha" "$tag" "$commit" >"dist/$dmg_name.built"

cat <<EOF
hikari $version ($tag) macOS installer built from commit $commit:
  dist/$dmg_name  $dmg_sha
For Apple silicon and Intel; it downloads mpv $mpv_version during the install when
the Mac has no mpv. Nothing was uploaded. Copy it, with its .built note, to the
dist/ of the machine that holds the minisign key and sign it there
(tools/sign-installer.sh $tag macos), see docs/development.md.
EOF
