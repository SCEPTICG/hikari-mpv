#!/usr/bin/env bash
# Signs the Windows installer, the macOS installer or the Debian package in
# dist/ with minisign, on the machine that holds the secret key. It uploads
# nothing.
#
#   tools/sign-installer.sh vX.Y.Z          dist/hikari-setup-X.Y.Z.exe
#   tools/sign-installer.sh preview         dist/hikari-setup-preview.exe
#   tools/sign-installer.sh vX.Y.Z macos    dist/hikari-setup-X.Y.Z-macos.pkg
#   tools/sign-installer.sh preview macos   dist/hikari-setup-preview-macos.pkg
#   tools/sign-installer.sh vX.Y.Z deb      dist/hikari-mpv.deb
#   tools/sign-installer.sh preview deb     dist/hikari-mpv.deb
#
# Writes <installer>.minisig next to it. The trusted comment (which the
# signature covers) is the installer's file name: hikari-update.lua accepts a
# signature only when it names the version it downloaded, so an older
# installer, validly signed, cannot pass for a newer one. The Debian package has
# the same file name in every version, so its trusted comment is
# "hikari-mpv.deb <version of the package>", X.Y.Z or, for a preview,
# X.Y.Z+dev.<commit date>.<commit>. The result is
# checked against installer/minisign.pub, the public key hikari-update.lua and
# the website have.
#
# Only the Windows installer tools/fetch-installer.sh brought from GitHub
# Actions is signed: dist/<installer>.fetched, which it writes, must name this
# tag, the commit the local tag points to and the installer's SHA256. A local
# build (tools/build-installer.sh) has no such note and is refused.
#
# The macOS installer is built on a Mac (tools/build-macos-installer.sh) and
# copied here with the note it writes next to it, dist/<installer>.built,
# which must name this tag, the commit the local tag points to and its SHA256.
# The Debian package needs the same note from tools/build-deb.sh, which also has
# the version of the package.
#
# HIKARI_MINISIGN_KEY: the secret key (default ~/.config/minisign/hikari.key),
# made without a password (minisign -G -W) so that signing needs no one at the
# keyboard. Keep it readable only by you, and never in the repository.
# Needs: git, minisign, a SHA256 tool.
set -euo pipefail

die() { printf 'sign-installer: %s\n' "$*" >&2; exit 1; }

tag="${1:-}"
kind="${2:-}"
[[ $# -eq 1 || ( $# -eq 2 && ( "$kind" == macos || "$kind" == deb ) ) ]] ||
    die "usage: tools/sign-installer.sh vX.Y.Z | preview [macos | deb]"
if [[ "$tag" == preview ]]; then name_part='preview'
elif [[ "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then name_part="${tag#v}"
else die "the tag must look like vX.Y.Z (e.g. v0.1.0) or be preview, not '$tag'"
fi
exe_name="hikari-setup-$name_part.exe"
for tool in git minisign; do command -v "$tool" >/dev/null 2>&1 || die "$tool not found"; done
if command -v sha256sum >/dev/null 2>&1; then sha256() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
else die "no sha256sum or shasum found"
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"
pub="installer/minisign.pub"
key="${HIKARI_MINISIGN_KEY:-$HOME/.config/minisign/hikari.key}"
[[ -f "$key" ]] || die "secret key $key not found (set HIKARI_MINISIGN_KEY)"
[[ -f "$pub" ]] || die "$pub not found"
commit="$(git rev-parse -q --verify "refs/tags/$tag^{commit}")" || die "no local tag $tag"

# sign <file> <name>: <file>.minisig with <name> as the trusted comment, checked
# against the public key.
sign() {
    local file="$1" name="$2" comment
    rm -f "$file.minisig"
    minisign -S -s "$key" -m "$file" -x "$file.minisig" -t "$name" </dev/null >/dev/null || die "could not sign $file"
    comment="$(minisign -V -Q -p "$pub" -m "$file" -x "$file.minisig")" ||
        { rm -f "$file.minisig"; die "the signature does not check out with $pub: is $key the key of $pub?"; }
    [[ "$comment" == "$name" ]] || { rm -f "$file.minisig"; die "unexpected trusted comment '$comment'"; }
}

if [[ -n "$kind" ]]; then
    if [[ "$kind" == macos ]]; then
        pkg_name="hikari-setup-$name_part-macos.pkg"
        comment="$pkg_name" builder='tools/build-macos-installer.sh' where=' on a Mac' copy=': copy it from the Mac with the package'
    else
        pkg_name='hikari-mpv.deb'
        comment='' builder='tools/build-deb.sh' where='' copy=" ($builder $tag writes it)"
    fi
    pkg="dist/$pkg_name"
    built="$pkg.built"
    [[ -s "$pkg" ]] || die "$pkg not found ($builder $tag builds it$where)"
    [[ -f "$built" ]] || die "$built not found$copy"
    [[ ! -L "$pkg" && ! -L "$built" ]] || die "$pkg or $built is a link: copy the files themselves"
    # The note of the script that built it: this tag, its commit, this file.
    built_note() { sed -n "s/^$1=//p" "$built" | head -n 1; }
    [[ "$(built_note tag)" == "$tag" ]] || die "$built is for another tag ($(built_note tag))"
    [[ "$(built_note commit)" == "$commit" ]] || die "$built is for commit $(built_note commit), but $tag is $commit: build it again"
    [[ "$(built_note sha256)" =~ ^[0-9a-f]{64}$ && "$(sha256 "$pkg")" == "$(built_note sha256)" ]] ||
        die "$pkg is not the file $builder built"
    if [[ "$kind" == deb ]]; then
        deb_version="$(built_note version)"
        [[ ( "$tag" != preview && "$deb_version" == "$name_part" ) ||
            ( "$tag" == preview && "$deb_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+\+dev\.[0-9]{14}\.[0-9a-f]{7,40}$ &&
                "$commit" == "${deb_version##*.}"* ) ]] ||
            die "$built has an unexpected version '$deb_version'"
        comment="$pkg_name $deb_version"
    fi
    sign "$pkg" "$comment"
    printf 'Signed: %s\n  %s.minisig (trusted comment: %s)\n' "$pkg" "$pkg" "$comment"
    exit 0
fi

exe="dist/$exe_name"
[[ -s "$exe" ]] || die "$exe not found (tools/fetch-installer.sh $tag downloads it)"

# The note of tools/fetch-installer.sh: this tag, its commit, this file.
fetched="$exe.fetched"
[[ -f "$fetched" ]] || die "$fetched not found: only an installer that tools/fetch-installer.sh $tag downloaded is signed"
note() { sed -n "s/^$1=//p" "$fetched" | head -n 1; }
[[ "$(note tag)" == "$tag" ]] || die "$fetched is for another tag ($(note tag))"
[[ "$(note commit)" == "$commit" ]] || die "$fetched is for commit $(note commit), but $tag is $commit: fetch it again"
[[ "$(note sha256)" =~ ^[0-9a-f]{64}$ && "$(sha256 "$exe")" == "$(note sha256)" ]] ||
    die "$exe is not the file tools/fetch-installer.sh downloaded"
run="$(note run)"

sign "$exe" "$exe_name"
printf 'Signed: %s (run %s of the Windows installer workflow)\n  %s.minisig (trusted comment: %s)\n' "$exe" "$run" "$exe" "$exe_name"
