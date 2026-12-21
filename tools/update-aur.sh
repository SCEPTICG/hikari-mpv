#!/usr/bin/env bash
# Moves the AUR package files (packaging/aur/PKGBUILD and packaging/aur/.SRCINFO)
# to a published release. It uploads nothing.
#
#   tools/update-aur.sh vX.Y.Z
#
# Run it once the tag vX.Y.Z is on GitHub (after "Making a release" in
# docs/development.md): it downloads the tarball GitHub serves for that tag
# (https://github.com/SCEPTICG/hikari-mpv/archive/refs/tags/vX.Y.Z.tar.gz),
# checks that it holds exactly the files of the local tag vX.Y.Z (git archive)
# and what the PKGBUILD installs, with packaged installs supported (after
# 0.15.0), and writes in both files
# the version, the SHA256 of that tarball and the SHA256 of packaging/aur/hikari.
# pkgrel goes back to 1 for a new version and stays as it is for the same one
# (raise it by hand when only the package changes). Then commit, and publish
# as packaging/aur/README.md says. The CI checks that .SRCINFO is what
# makepkg --printsrcinfo writes for the PKGBUILD.
#
# Needs: git (with the tag), bash, curl, tar, diff, awk, and sha256sum or shasum.
set -euo pipefail

die() { printf 'update-aur: %s\n' "$*" >&2; exit 1; }

readonly ARCHIVE_BASE='https://github.com/SCEPTICG/hikari-mpv/archive/refs/tags'

tag="${1:-}"
[[ $# -eq 1 ]] || die "usage: tools/update-aur.sh vX.Y.Z"
[[ "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] ||
    die "the tag must look like vX.Y.Z (e.g. v0.15.0), not '$tag'"
version="${tag#v}"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
aur="$root/packaging/aur"
for f in PKGBUILD .SRCINFO hikari; do [[ -f "$aur/$f" ]] || die "$aur/$f is missing"; done

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

git -C "$root" rev-parse -q --verify "refs/tags/$tag^{commit}" >/dev/null ||
    die "tag $tag is not in this repository (git fetch --tags): the tarball is checked against it"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/hikari-aur.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

tarball="$tmp/hikari-mpv-$version.tar.gz"
curl -fsSL --proto '=https' --proto-redir '=https' --tlsv1.2 --max-filesize 104857600 --connect-timeout 20 \
    -o "$tarball" "$ARCHIVE_BASE/$tag.tar.gz" ||
    die "could not download $ARCHIVE_BASE/$tag.tar.gz (is $tag on GitHub yet?)"
# What package() takes from it, under the folder makepkg unpacks it to.
listing="$(tar -tzf "$tarball")" || die "$tag.tar.gz is not a tar.gz"
for f in install/hikari.sh portable_config/scripts/hikari-palettes.lua LICENSE; do
    grep -qxF "hikari-mpv-$version/$f" <<<"$listing" || die "$tag.tar.gz has no hikari-mpv-$version/$f"
done
# The same files as the tag here: what GitHub serves is what was released.
mkdir "$tmp/github" "$tmp/local"
tar -xzf "$tarball" -C "$tmp/github" || die "could not unpack $tag.tar.gz"
git -C "$root" archive --format=tar --prefix="hikari-mpv-$version/" "refs/tags/$tag" | tar -xf - -C "$tmp/local" ||
    die "git archive of $tag failed"
diff -r "$tmp/local" "$tmp/github" >"$tmp/diff" 2>&1 ||
    die "$tag.tar.gz from GitHub is not the same as the local tag $tag:$(printf '\n'; head -n 20 "$tmp/diff")"
# The PKGBUILD refuses an installer without packaged installs; so does this.
grep -q 'HIKARI_PACKAGE_VERSION' "$tmp/local/hikari-mpv-$version/install/hikari.sh" ||
    die "hikari $version does not support packaged installs (HIKARI_PACKAGE_VERSION): the first release with them can go to the AUR"
tar_sum="$(sha256 "$tarball")"
cmd_sum="$(sha256 "$aur/hikari")"
[[ "$tar_sum" =~ ^[0-9a-f]{64}$ && "$cmd_sum" =~ ^[0-9a-f]{64}$ ]] || die "no SHA256 tool gave a hash"

old="$(sed -n 's/^pkgver=//p' "$aur/PKGBUILD")"
pkgrel=1
if [[ "$old" == "$version" ]]; then pkgrel="$(sed -n 's/^pkgrel=//p' "$aur/PKGBUILD")"; fi
[[ "$pkgrel" =~ ^[1-9][0-9]*$ ]] || die "the PKGBUILD has no usable pkgrel ('$pkgrel')"

# PKGBUILD: pkgver, pkgrel and the two lines of sha256sums (tarball, command).
awk -v ver="$version" -v rel="$pkgrel" -v s1="$tar_sum" -v s2="$cmd_sum" '
    /^pkgver=/ { print "pkgver=" ver; next }
    /^pkgrel=/ { print "pkgrel=" rel; next }
    /^sha256sums=\(/ { print "sha256sums=(\047" s1 "\047"; sums = 1; next }
    sums == 1 { print "            \047" s2 "\047)"; sums = 2; next }
    { print }
' "$aur/PKGBUILD" >"$tmp/PKGBUILD"

# .SRCINFO: the same values, as makepkg --printsrcinfo writes them.
awk -v ver="$version" -v rel="$pkgrel" -v s1="$tar_sum" -v s2="$cmd_sum" '
    /^\tpkgver = / { print "\tpkgver = " ver; next }
    /^\tpkgrel = / { print "\tpkgrel = " rel; next }
    /^\tsource = hikari-mpv-.*\.tar\.gz::/ {
        print "\tsource = hikari-mpv-" ver ".tar.gz::https://github.com/SCEPTICG/hikari-mpv/archive/refs/tags/v" ver ".tar.gz"
        next
    }
    /^\tsha256sums = / { n++; print "\tsha256sums = " (n == 1 ? s1 : s2); next }
    { print }
' "$aur/.SRCINFO" >"$tmp/.SRCINFO"

# Every value exactly once, or the files were not in the expected shape.
expect() { # expect <file> <line>
    [[ "$(grep -cxF -- "$2" "$1")" == 1 ]] || die "$(basename "$1") did not come out as expected (no single line '$2'); fix it by hand"
}
expect "$tmp/PKGBUILD" "pkgver=$version"
expect "$tmp/PKGBUILD" "pkgrel=$pkgrel"
expect "$tmp/PKGBUILD" "sha256sums=('$tar_sum'"
expect "$tmp/PKGBUILD" "            '$cmd_sum')"
expect "$tmp/.SRCINFO" "$(printf '\tpkgver = %s' "$version")"
expect "$tmp/.SRCINFO" "$(printf '\tpkgrel = %s' "$pkgrel")"
expect "$tmp/.SRCINFO" "$(printf '\tsource = hikari-mpv-%s.tar.gz::%s/v%s.tar.gz' "$version" "$ARCHIVE_BASE" "$version")"
expect "$tmp/.SRCINFO" "$(printf '\tsha256sums = %s' "$tar_sum")"
expect "$tmp/.SRCINFO" "$(printf '\tsha256sums = %s' "$cmd_sum")"
[[ "$(grep -c $'^\tsha256sums = ' "$tmp/.SRCINFO")" == 2 ]] || die ".SRCINFO should have two sha256sums lines"

cat "$tmp/PKGBUILD" >"$aur/PKGBUILD"
cat "$tmp/.SRCINFO" >"$aur/.SRCINFO"
printf 'packaging/aur: hikari-mpv %s-%s\n  %s  hikari-mpv-%s.tar.gz\n  %s  hikari\n' \
    "$version" "$pkgrel" "$tar_sum" "$version" "$cmd_sum"
