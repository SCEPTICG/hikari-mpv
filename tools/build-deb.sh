#!/usr/bin/env bash
# Builds the Debian package of hikari (Debian, Ubuntu and the distributions
# based on them) in dist/. It uploads nothing.
#
#   tools/build-deb.sh vX.Y.Z
#   tools/build-deb.sh preview
#
#   dist/hikari-mpv.deb   the same name for every version, so that
#                         releases/latest/download/hikari-mpv.deb always works;
#                         the version is in the package
#   dist/SHA256SUMS       a line for it, after those of make-release.sh
#
# With a note next to it, dist/hikari-mpv.deb.built: its SHA256, the tag, the
# commit and the version of the package. tools/sign-installer.sh <tag> deb signs the package only when that
# note matches it and the local tag.
#
# It runs tools/make-release.sh with the same tag first (so the same checks
# apply: clean work tree, the tag on the current commit). Everything in the
# package comes from that commit (git archive):
#
#   /usr/share/hikari-mpv       install/hikari.sh and portable_config/, as in
#                               the AUR package
#   /usr/bin/hikari             packaging/aur/hikari, the command of the AUR
#                               package, with the lines that name its package
#                               changed: one command for both
#   /usr/share/doc/hikari-mpv   copyright (from LICENSE) and changelog.gz
#   control, postinst, prerm    packaging/deb
#
# The version of the package is X.Y.Z. A preview is
# X.Y.Z+dev.<commit date, UTC>.<commit> (e.g.
# 0.15.0+dev.20261222140000.d5af920): newer than the release it is made on,
# older than the next one, and newer than the previews before it, which the
# commit hash alone would not say. The hikari command says X.Y.Z+dev.<commit>,
# as every other preview installer.
#
# The same commit gives the same file (with the same dpkg-deb and gzip): dates
# are the commit's, owners root, modes 644 and 755 whatever the umask.
#
# Needs: git, dpkg-deb, tar, gzip, md5sum, GNU date, stat and touch (any Debian
# or Ubuntu has them all), and what make-release.sh needs (PowerShell 7 too).
set -euo pipefail

die() { printf 'build-deb: %s\n' "$*" >&2; exit 1; }

tag="${1:-}"
[[ $# -eq 1 ]] || die "usage: tools/build-deb.sh vX.Y.Z | preview"
[[ "$tag" == preview || "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] ||
    die "the tag must look like vX.Y.Z (e.g. v0.1.0) or be preview, not '$tag'"
for tool in git dpkg-deb tar gzip md5sum sha256sum; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool not found"
done

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"

# The release files, with every check of make-release.sh (clean work tree, tag
# on HEAD), and the version it gives this build.
tools/make-release.sh "$tag" >/dev/null
version="$(sed -n "s/^    HIKARI_VERSION='\\([^']*\\)'\$/\\1/p" dist/hikari.sh)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(\+dev\.[0-9a-f]{7,40})?$ ]] || die "unexpected version '$version' in dist/hikari.sh"
commit="$(git rev-parse --verify HEAD)"
SOURCE_DATE_EPOCH="$(git log -1 --format=%ct "$commit")"
[[ "$SOURCE_DATE_EPOCH" =~ ^[0-9]+$ ]] || die "no date for commit $commit"
export SOURCE_DATE_EPOCH
deb_version="$version"
[[ "$tag" != preview ]] ||
    deb_version="${version%%+*}+dev.$(date -u -d "@$SOURCE_DATE_EPOCH" +%Y%m%d%H%M%S).${version##*.}"

work="$(mktemp -d "${TMPDIR:-/tmp}/hikari-deb.XXXXXX")"
trap 'rm -rf "$work"' EXIT
src="$work/src"
pkg="$work/pkg"
share="$pkg/usr/share/hikari-mpv"
doc="$pkg/usr/share/doc/hikari-mpv"
mkdir -p "$src" "$pkg/DEBIAN" "$pkg/usr/bin" "$share/install" "$doc"
git archive --format=tar "$commit" -- portable_config install/hikari.sh LICENSE packaging/aur/hikari packaging/deb |
    tar -xf - -C "$src" || die "could not read the files of commit $commit"
cp -R "$src/portable_config" "$share/portable_config"
cp "$src/install/hikari.sh" "$share/install/hikari.sh"

# The command: whole lines of the AUR one, each exactly once.
awk -v version="$version" '
    BEGIN {
        # Where Debian Policy has it (lintian: wrong-path-for-interpreter).
        to["#!/usr/bin/bash"] = "#!/bin/bash"
        to["# (~/.config/mpv, or $MPV_HOME, or --target <folder>). The command of the AUR"] = \
            "# (~/.config/mpv, or $MPV_HOME, or --target <folder>). The command of the Debian"
        to["# HIKARI_PACKAGE_VERSION is the package\047s version (the PKGBUILD writes it in):"] = \
            "# HIKARI_PACKAGE_VERSION is the package\047s version (tools/build-deb.sh writes it in):"
        to["# installed and says to update with the package manager."] = \
            "# installed and says how to update the package."
        to["HIKARI_PACKAGE_VERSION=\047@PKGVER@\047"] = "HIKARI_PACKAGE_VERSION=\047" version "\047"
        to["export HIKARI_PACKAGE=aur HIKARI_PACKAGE_VERSION"] = "export HIKARI_PACKAGE=deb HIKARI_PACKAGE_VERSION"
    }
    $0 in to { seen[$0]++; print to[$0]; next }
    { print }
    END { for (line in to) if (seen[line] != 1) { print "build-deb: not there exactly once: " line > "/dev/stderr"; exit 1 } }
' "$src/packaging/aur/hikari" >"$pkg/usr/bin/hikari" || die "packaging/aur/hikari is not as expected"
bash -n "$pkg/usr/bin/hikari" || die "the hikari command does not parse"

# copyright, from LICENSE (its title, the copyright line and the MIT text).
[[ "$(sed -n 1p "$src/LICENSE")" == 'MIT License' && "$(sed -n 3p "$src/LICENSE")" == 'Copyright (c) '* ]] ||
    die "LICENSE is not as expected"
{
    printf 'Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/\n'
    printf 'Upstream-Name: hikari\nSource: https://github.com/SCEPTICG/hikari-mpv\n\n'
    printf 'Files: *\nCopyright: %s\nLicense: Expat\n' "$(sed -n '3s/^Copyright (c) //p' "$src/LICENSE")"
    sed -e 1,4d -e 's/^$/./' -e 's/^/ /' "$src/LICENSE"
} >"$doc/copyright"

if [[ "$tag" == preview ]]; then change="Preview build of commit $commit."
else change="See https://github.com/SCEPTICG/hikari-mpv/releases/tag/$tag"
fi
printf 'hikari-mpv (%s) unstable; urgency=medium\n\n  * %s\n\n -- %s  %s\n' "$deb_version" "$change" \
    "$(sed -n 's/^Maintainer: //p' "$src/packaging/deb/control")" \
    "$(LC_ALL=C date -u -d "@$SOURCE_DATE_EPOCH" '+%a, %d %b %Y %H:%M:%S +0000')" |
    gzip -9n >"$doc/changelog.gz"

# Modes first (00755: without a setgid bit the folder may have inherited).
find "$pkg" -type d -exec chmod 00755 {} +
find "$pkg" -type f -exec chmod 644 {} +
chmod 755 "$pkg/usr/bin/hikari"
cp "$src/packaging/deb/postinst" "$src/packaging/deb/prerm" "$pkg/DEBIAN/"
chmod 755 "$pkg/DEBIAN/postinst" "$pkg/DEBIAN/prerm"
[[ -z "$(find "$pkg" ! -type d ! -type f)" ]] || die "something that is not a file or a folder in the package"

# Installed-Size as Debian Policy counts it: KiB of each file, rounded up, and 1
# for each folder.
size="$(find "$pkg/usr" -printf '%y %s\n' | awk '{ n += $1 == "f" ? int(($2 + 1023) / 1024) : 1 } END { print n }')"
sed -e "s/@VERSION@/$deb_version/" -e "s/@SIZE@/$size/" "$src/packaging/deb/control" >"$pkg/DEBIAN/control"
(cd "$pkg" && find usr -type f -print0 | LC_ALL=C sort -z | xargs -0 md5sum) >"$pkg/DEBIAN/md5sums"
chmod 644 "$pkg/DEBIAN/control" "$pkg/DEBIAN/md5sums"
find "$pkg" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +

# xz: every dpkg reads it (Ubuntu's default, zstd, not). One thread, or the
# file could depend on the machine.
deb='dist/hikari-mpv.deb'
rm -f "$deb" "$deb.built" "$deb.minisig"
DPKG_DEB_THREADS_MAX=1 dpkg-deb --root-owner-group -Zxz --build "$pkg" "$deb" >/dev/null || die "dpkg-deb failed"
[[ "$(dpkg-deb -f "$deb" Version)" == "$deb_version" ]] || die "$deb does not say version $deb_version"
deb_sha="$(sha256sum "$deb" | cut -d' ' -f1)"
printf '%s  hikari-mpv.deb\n' "$deb_sha" >>dist/SHA256SUMS
printf 'sha256=%s\ntag=%s\ncommit=%s\nversion=%s\n' "$deb_sha" "$tag" "$commit" "$deb_version" >"$deb.built"

cat <<END
hikari-mpv $deb_version ($tag) built from commit $commit:
  $deb  $deb_sha
  dist/SHA256SUMS has it too, with the release files.
Nothing was uploaded. Sign it (tools/sign-installer.sh $tag deb) and attach it to
the release with its .minisig, see docs/development.md.
END
