#!/usr/bin/env bash
# Signs the Windows installer in dist/ with minisign, on the machine that holds
# the secret key. It uploads nothing.
#
#   tools/sign-installer.sh vX.Y.Z      dist/hikari-setup-X.Y.Z.exe
#   tools/sign-installer.sh preview     dist/hikari-setup-preview.exe
#
# Writes <installer>.minisig next to it. The trusted comment (which the
# signature covers) is the installer's file name: hikari-update.lua accepts a
# signature only when it names the version it downloaded, so an older
# installer, validly signed, cannot pass for a newer one. The result is
# checked against installer/minisign.pub, the public key hikari-update.lua and
# the website have.
#
# HIKARI_MINISIGN_KEY: the secret key (default ~/.config/minisign/hikari.key),
# made without a password (minisign -G -W) so that signing needs no one at the
# keyboard. Keep it readable only by you, and never in the repository.
# Needs: minisign.
set -euo pipefail

die() { printf 'sign-installer: %s\n' "$*" >&2; exit 1; }

tag="${1:-}"
[[ $# -eq 1 ]] || die "usage: tools/sign-installer.sh vX.Y.Z | preview"
if [[ "$tag" == preview ]]; then exe_name='hikari-setup-preview.exe'
elif [[ "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then exe_name="hikari-setup-${tag#v}.exe"
else die "the tag must look like vX.Y.Z (e.g. v0.1.0) or be preview, not '$tag'"
fi
command -v minisign >/dev/null 2>&1 || die "minisign not found"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"
exe="dist/$exe_name"
pub="installer/minisign.pub"
key="${HIKARI_MINISIGN_KEY:-$HOME/.config/minisign/hikari.key}"
[[ -s "$exe" ]] || die "$exe not found (tools/fetch-installer.sh $tag downloads it)"
[[ -f "$key" ]] || die "secret key $key not found (set HIKARI_MINISIGN_KEY)"
[[ -f "$pub" ]] || die "$pub not found"

rm -f "$exe.minisig"
minisign -S -s "$key" -m "$exe" -x "$exe.minisig" -t "$exe_name" </dev/null >/dev/null || die "could not sign $exe"
comment="$(minisign -V -Q -p "$pub" -m "$exe" -x "$exe.minisig")" ||
    { rm -f "$exe.minisig"; die "the signature does not check out with $pub: is $key the key of $pub?"; }
[[ "$comment" == "$exe_name" ]] || { rm -f "$exe.minisig"; die "unexpected trusted comment '$comment'"; }
printf 'Signed: %s\n  %s.minisig (trusted comment: %s)\n' "$exe" "$exe" "$exe_name"
