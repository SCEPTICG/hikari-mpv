#!/usr/bin/env bash
# Signs the Windows installer or the macOS installers in dist/ with minisign,
# on the machine that holds the secret key. It uploads nothing.
#
#   tools/sign-installer.sh vX.Y.Z          dist/hikari-setup-X.Y.Z.exe
#   tools/sign-installer.sh preview         dist/hikari-setup-preview.exe
#   tools/sign-installer.sh vX.Y.Z macos    dist/hikari-setup-X.Y.Z-macos-arm.dmg
#                                           and dist/hikari-setup-X.Y.Z-macos-intel.dmg
#   tools/sign-installer.sh preview macos   dist/hikari-setup-preview-macos-arm.dmg
#                                           and dist/hikari-setup-preview-macos-intel.dmg
#
# Writes <installer>.minisig next to each. The trusted comment (which the
# signature covers) is the installer's file name: hikari-update.lua accepts a
# signature only when it names the version it downloaded, so an older
# installer, validly signed, cannot pass for a newer one. The result is
# checked against installer/minisign.pub, the public key hikari-update.lua and
# the website have.
#
# Only the Windows installer tools/fetch-installer.sh brought from GitHub
# Actions is signed: dist/<installer>.fetched, which it writes, must name this
# tag, the commit the local tag points to and the installer's SHA256. A local
# build (tools/build-installer.sh) has no such note and is refused.
#
# The macOS installers are built on a Mac (tools/build-macos-installer.sh) and
# copied here with the note it writes next to each, dist/<installer>.built:
# both disk images must be there, each with a note that names this tag, the
# commit the local tag points to, its processor and its SHA256. Nothing is
# signed unless both pass.
#
# HIKARI_MINISIGN_KEY: the secret key (default ~/.config/minisign/hikari.key),
# made without a password (minisign -G -W) so that signing needs no one at the
# keyboard. Keep it readable only by you, and never in the repository.
# Needs: git, minisign, a SHA256 tool.
set -euo pipefail

die() { printf 'sign-installer: %s\n' "$*" >&2; exit 1; }

tag="${1:-}"
[[ $# -eq 1 || ( $# -eq 2 && "$2" == macos ) ]] || die "usage: tools/sign-installer.sh vX.Y.Z | preview [macos]"
macos=0
[[ $# -eq 1 ]] || macos=1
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

if [[ $macos == 1 ]]; then
    # The note of tools/build-macos-installer.sh next to each disk image.
    built_note() { sed -n "s/^$1=//p" "$built" | head -n 1; }
    dmgs=()
    for arch in arm intel; do
        dmg="dist/hikari-setup-$name_part-macos-$arch.dmg"
        built="$dmg.built"
        [[ -s "$dmg" ]] || die "$dmg not found (tools/build-macos-installer.sh $tag builds it on a Mac)"
        [[ -f "$built" ]] || die "$built not found: copy it from the Mac with the disk image"
        [[ ! -L "$dmg" && ! -L "$built" ]] || die "$dmg or $built is a link: copy the files themselves"
        [[ "$(built_note tag)" == "$tag" ]] || die "$built is for another tag ($(built_note tag))"
        [[ "$(built_note commit)" == "$commit" ]] || die "$built is for commit $(built_note commit), but $tag is $commit: build it again"
        [[ "$(built_note arch)" == "$arch" ]] || die "$built is for another processor ($(built_note arch))"
        [[ "$(built_note sha256)" =~ ^[0-9a-f]{64}$ && "$(sha256 "$dmg")" == "$(built_note sha256)" ]] ||
            die "$dmg is not the file tools/build-macos-installer.sh built"
        dmgs+=("$dmg")
    done
    for dmg in "${dmgs[@]}"; do
        sign "$dmg" "${dmg#dist/}"
        printf 'Signed: %s\n  %s.minisig (trusted comment: %s)\n' "$dmg" "$dmg" "${dmg#dist/}"
    done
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
