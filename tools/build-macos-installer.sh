#!/usr/bin/env bash
# Builds the macOS installers of hikari in dist/, on a Mac: mpv and hikari in
# one disk image per processor, for whoever does not have mpv yet. It uploads
# nothing.
#
#   tools/build-macos-installer.sh vX.Y.Z
#   tools/build-macos-installer.sh preview
#
#   dist/hikari-setup-X.Y.Z-macos-arm.dmg    (Apple silicon)
#   dist/hikari-setup-X.Y.Z-macos-intel.dmg  (Intel)
#   (preview: dist/hikari-setup-preview-macos-arm.dmg and -intel.dmg)
#
# Each with a note next to it, <disk image>.built: its SHA256, the tag and the
# commit. tools/sign-installer.sh <tag> macos signs a disk image only when that
# note matches it and the local tag.
#
# It runs tools/make-release.sh with the same tag first (so the same checks
# apply: clean work tree, the tag on the current commit), and the installer
# holds exactly that release's hikari.zip. Then, for each processor:
#
#   1. mpv: the official macOS build of mpv pinned below (mpv-player/mpv's own
#      release, macOS 15 or later), checked against its SHA256. Its zip holds
#      mpv.tar.gz (mpv.app with its code signature in extended attributes),
#      which goes into the app unchanged, not unpacked: the installer unpacks it
#      on the user's Mac only when there is no mpv there.
#   2. "Install hikari.app": installer/macos/installer.applescript compiled
#      with osacompile (the dialogs), with installer/macos/install.sh (the
#      work), its texts and default-app.js, bundle.txt (arch and mpv version),
#      and hikari: a copy of install/hikari.sh with only its version filled in,
#      next to the files of the release zip, as in a copy of the repository.
#      So the user's Mac gets what hikari.sh installs, with its own logic; it
#      downloads uosc or suji, thumbfast and Anime4K there, as from the
#      Terminal. mpv's icon is the app's. Signed ad hoc (codesign -s -): no
#      Apple developer account, so not notarized, and Gatekeeper asks to allow
#      it once (Privacy & Security, "Open Anyway"; docs/install/macos-linux.md).
#   3. The disk image (hdiutil, compressed): the app, installer/macos/
#      THIRD-PARTY-NOTICES.txt and the licenses of what it holds.
#
# Needs macOS with its own tools (osacompile, codesign, hdiutil, plutil, ditto, xattr,
# shasum), git, curl, unzip, and PowerShell 7 for make-release.sh (pwsh in
# PATH, $PWSH, or ~/.local/opt/powershell/pwsh; "brew install powershell").
# Network access to github.com.
#
# HIKARI_DOWNLOADS: a folder where a download with the expected file name is
# taken from instead of the network (for local tries; still checked against
# its SHA256).
set -euo pipefail

die() { printf 'build-macos-installer: %s\n' "$*" >&2; exit 1; }

# mpv for macOS: the official builds of mpv's release, one per processor. They
# need macOS 15 or later (install.sh checks it on the user's Mac).
readonly MPV_VERSION='0.42.0'
readonly MPV_ARM_URL='https://github.com/mpv-player/mpv/releases/download/v0.42.0/mpv-v0.42.0-macos-15-arm.zip'
readonly MPV_ARM_SHA256='be1b8d2445e6880860869c080b8710dee189721f1fa4689840db6a2c10d7be69'
readonly MPV_INTEL_URL='https://github.com/mpv-player/mpv/releases/download/v0.42.0/mpv-v0.42.0-macos-15-intel.zip'
readonly MPV_INTEL_SHA256='2d2f34350ff844b6014c35f21ca142937275e19c0c673150a8564fcd2f3bfa14'
# The licenses of what the disk image holds: hikari's and mpv's.
LICENSES=(GPL-3.0.txt LGPL-2.1.txt)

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

for tool in git curl unzip tar osacompile codesign hdiutil plutil ditto xattr shasum; do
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

# The notices name the mpv in the disk image: a pin changed here without them
# is a build error.
notices="installer/macos/THIRD-PARTY-NOTICES.txt"
for pin in "mpv $MPV_VERSION" "v$MPV_VERSION" "${MPV_ARM_URL##*/}" "${MPV_INTEL_URL##*/}"; do
    grep -qF -- "$pin" "$notices" || die "$notices does not mention $pin: update it with the pins of tools/build-macos-installer.sh"
done

work="$root/dist/macos-installer"
rm -rf "$work"
mkdir -p "$work/downloads"

# download <url> <sha256> <file>
download() {
    local url="$1" sum="$2" out="$work/downloads/$3"
    if [[ -n "${HIKARI_DOWNLOADS:-}" && -f "$HIKARI_DOWNLOADS/$3" ]]; then
        cp "$HIKARI_DOWNLOADS/$3" "$out"
    else
        curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 3 -o "$out" "$url" || die "could not download $url"
    fi
    [[ "$(sha256 "$out")" == "$sum" ]] || die "$3 does not match its SHA256 ($url)"
}

# hikari as the app holds it: the release zip and hikari.sh with its version.
src="$work/hikari"
mkdir -p "$src/install"
unzip -q "dist/hikari.zip" -d "$src"
[[ -f "$src/portable_config/scripts/hikari-palettes.lua" ]] || die "dist/hikari.zip has no portable_config"
git show "HEAD:install/hikari.sh" | awk -v m="    HIKARI_VERSION='dev'" -v r="    HIKARI_VERSION='$version'" '
    $0 == m { print r; c++; next } { print } END { if (c != 1) exit 1 }' >"$src/install/hikari.sh" ||
    die "could not fill in the version of install/hikari.sh"
bash -n "$src/install/hikari.sh" || die "the copy of install/hikari.sh does not parse"

for arch in arm intel; do
    if [[ "$arch" == arm ]]; then url="$MPV_ARM_URL" sum="$MPV_ARM_SHA256"
    else url="$MPV_INTEL_URL" sum="$MPV_INTEL_SHA256"
    fi
    dmg_name="hikari-setup-$name_part-macos-$arch.dmg"
    dir="$work/$arch"
    mkdir -p "$dir"
    rm -f "dist/$dmg_name" "dist/$dmg_name.built" "dist/$dmg_name.minisig"

    # 1. mpv.
    download "$url" "$sum" "${url##*/}"
    unzip -q -o "$work/downloads/${url##*/}" mpv.tar.gz -d "$dir" || die "${url##*/} has no mpv.tar.gz"
    # Only mpv.app, nothing outside it (no absolute path, no .., no link
    # pointing out), and the program itself.
    listing="$(tar -tzf "$dir/mpv.tar.gz")" || die "could not read mpv.tar.gz of ${url##*/}"
    outside="$(grep -v -e '^mpv\.app/' -e '^mpv\.app$' <<<"$listing" || true)"
    [[ -z "$outside" ]] || die "mpv.tar.gz of ${url##*/} has files outside mpv.app"
    ! grep -q -e '^/' -e '\.\./' -e '/\.\.$' -e '^\.\.$' <<<"$listing" ||
        die "mpv.tar.gz of ${url##*/} has files outside mpv.app"
    links="$(tar -tvzf "$dir/mpv.tar.gz" | grep '^l' || true)"
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        target="${line##* -> }"
        [[ "$line" == *' -> '* && "$target" != /* && "$target" != ..* && "$target" != */..* ]] ||
            die "mpv.tar.gz of ${url##*/} has a link that points outside its folder: $line"
    done <<<"$links"
    grep -qxF 'mpv.app/Contents/MacOS/mpv' <<<"$listing" || die "mpv.tar.gz of ${url##*/} has no mpv.app/Contents/MacOS/mpv"
    tar -xzf "$dir/mpv.tar.gz" -C "$dir" mpv.app/Contents/Resources/icon.icns mpv.app/Contents/Info.plist ||
        die "could not take the icon and Info.plist of mpv.app"
    for f in "$dir/mpv.app/Contents/Resources/icon.icns" "$dir/mpv.app/Contents/Info.plist"; do
        [[ -f "$f" && ! -L "$f" ]] || die "${f#"$dir/"} of ${url##*/} is not a plain file"
    done
    [[ "$(plutil -extract CFBundleShortVersionString raw "$dir/mpv.app/Contents/Info.plist")" == "$MPV_VERSION" ]] ||
        die "mpv.app of ${url##*/} is not mpv $MPV_VERSION"

    # 2. The app.
    app="$dir/stage/Install hikari.app"
    mkdir -p "$dir/stage"
    osacompile -o "$app" installer/macos/installer.applescript || die "osacompile failed"
    res="$app/Contents/Resources/hikari-installer"
    mkdir -p "$res"
    cp installer/macos/install.sh installer/macos/languages.txt installer/macos/default-app.js "$res/"
    chmod 755 "$res/install.sh"
    cp "$dir/mpv.tar.gz" "$res/mpv.tar.gz"
    printf 'arch=%s\nmpv_version=%s\nhikari_version=%s\n' "$arch" "$MPV_VERSION" "$version" >"$res/bundle.txt"
    ditto "$src" "$res/hikari"
    cp "$dir/mpv.app/Contents/Resources/icon.icns" "$app/Contents/Resources/applet.icns"
    plist="$app/Contents/Info.plist"
    # The icon of osacompile's asset catalog would win over applet.icns.
    plutil -remove CFBundleIconName "$plist" >/dev/null 2>&1 || true
    rm -f "$app/Contents/Resources/Assets.car"
    plutil -replace CFBundleIdentifier -string "io.github.scepticg.hikari-installer" "$plist"
    plutil -replace CFBundleName -string "Install hikari" "$plist"
    plutil -replace CFBundleShortVersionString -string "$release" "$plist"
    plutil -replace CFBundleVersion -string "$release" "$plist"
    plutil -replace NSHumanReadableCopyright -string "hikari: MIT. mpv: GPL-3.0, see THIRD-PARTY-NOTICES.txt" "$plist"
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

    # 3. The disk image.
    cp "$notices" "$dir/stage/THIRD-PARTY-NOTICES.txt"
    mkdir -p "$dir/stage/licenses"
    cp LICENSE "$dir/stage/licenses/hikari-LICENSE.txt"
    for l in "${LICENSES[@]}"; do cp "installer/licenses/$l" "$dir/stage/licenses/$l"; done
    hdiutil create -quiet -volname "hikari $version" -srcfolder "$dir/stage" -fs HFS+ -format UDZO -ov "dist/$dmg_name" ||
        die "hdiutil could not make dist/$dmg_name"
    hdiutil verify -quiet "dist/$dmg_name" || die "dist/$dmg_name does not check out"
    dmg_sha="$(sha256 "dist/$dmg_name")"
    printf 'sha256=%s\ntag=%s\ncommit=%s\narch=%s\n' "$dmg_sha" "$tag" "$commit" "$arch" >"dist/$dmg_name.built"
done

cat <<EOF
hikari $version ($tag) macOS installers built from commit $commit:
  dist/hikari-setup-$name_part-macos-arm.dmg    $(sha256 "dist/hikari-setup-$name_part-macos-arm.dmg")
  dist/hikari-setup-$name_part-macos-intel.dmg  $(sha256 "dist/hikari-setup-$name_part-macos-intel.dmg")
mpv $MPV_VERSION (official builds). Nothing was uploaded. Copy both, with their
.built notes, to the dist/ of the machine that holds the minisign key and sign
them there (tools/sign-installer.sh $tag macos), see docs/development.md.
EOF
