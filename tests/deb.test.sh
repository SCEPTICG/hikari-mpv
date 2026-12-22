#!/usr/bin/env bash
# Tests for the Debian package: tools/build-deb.sh, packaging/deb and the Debian
# part of tools/sign-installer.sh. Run from anywhere, as a normal user:
#   bash tests/deb.test.sh
# Builds a throw-away git repository from the current work tree, and there three
# packages: 1.2.3, a preview made on it and 1.3.0. It looks inside them
# (contents, modes, owner, control, reproducible), runs the hikari command
# with a stand-in for id, and signs with a throw-away minisign key. Nothing is
# installed and nothing is downloaded: tests/deb-install.test.sh installs them,
# in a container.
# HIKARI_TEST_DEBS=<folder>: leaves old.deb, preview.deb and new.deb there.
# Exit code 0 when everything passes. Needs git, dpkg-deb, dpkg, python3 and
# PowerShell 7 (for tools/make-release.sh); minisign for the signature.
set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
passed=0
failed=0
ok() { passed=$((passed + 1)); printf 'ok   %s\n' "$1"; }
fail() { failed=$((failed + 1)); printf 'FAIL %s\n' "$1"; }
check() { # check <name> <command...>
    local name="$1"; shift
    if "$@"; then ok "$name"; else fail "$name"; fi
}
fails() { # fails <name> <message part> <command...>: must exit non-zero saying that
    local name="$1" want="$2" out; shift 2
    if out="$("$@" 2>&1)"; then fail "$name (it did not fail)"; return; fi
    if [[ "$out" == *"$want"* ]]; then ok "$name"; else fail "$name (said: $out)"; fi
}
same() { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1 (got '$2', not '$3')"; fi; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Throw-away repository with the current files (tracked and new, not ignored).
work="$tmp/repo"
mkdir -p "$work"
(cd "$repo" && git ls-files -z -co --exclude-standard | tar --null -T - -cf -) | tar -xf - -C "$work"
cd "$work" || exit 1
git init -q
commit_as() { # commit_as <message> <date>
    git add -A
    GIT_COMMITTER_DATE="$2" git -c user.name=test -c user.email=test@example.invalid commit -q -m "$1" --date "$2"
}
build() { # build <tag> <name>: the package as $tmp/<name>.deb, unpacked in $tmp/<name>
    if ! tools/build-deb.sh "$1" >"$tmp/$2.txt" 2>&1; then fail "builds $1"; cat "$tmp/$2.txt"; exit 1; fi
    ok "builds $1"
    cp dist/hikari-mpv.deb "$tmp/$2.deb"
    dpkg-deb -R "$tmp/$2.deb" "$tmp/$2"
}

commit_as 'release test' '2026-01-02T03:04:05Z'
for bad in '' v1.2 1.2.3 v1.2.3-rc1 Preview 'v1.2.3 '; do
    fails "refuses tag '$bad'" 'must look like vX.Y.Z (e.g. v0.1.0) or be preview' tools/build-deb.sh "$bad"
done
fails 'refuses two arguments' 'usage:' tools/build-deb.sh v1.2.3 v1.2.4
fails 'refuses a tag that does not exist' 'does not exist' tools/build-deb.sh v1.2.3
git tag v1.2.3
touch stray.txt
fails 'refuses an unclean work tree' 'not clean' tools/build-deb.sh v1.2.3
rm -f stray.txt
check 'nothing built after the refusals' test ! -e dist/hikari-mpv.deb

# --- a release -------------------------------------------------------------------

build v1.2.3 old
same 'the work tree is still clean' "$(git status --porcelain)" ''
check 'SHA256SUMS matches the four files' bash -c 'cd dist && sha256sum --quiet -c SHA256SUMS'
same 'SHA256SUMS lists the four files' "$(cut -d' ' -f3 dist/SHA256SUMS | tr '\n' ' ')" 'hikari.ps1 hikari.sh hikari.zip hikari-mpv.deb '
same 'the .built note: SHA256, tag, commit and version' "$(cat dist/hikari-mpv.deb.built)" \
    "$(printf 'sha256=%s\ntag=v1.2.3\ncommit=%s\nversion=1.2.3' "$(sha256sum dist/hikari-mpv.deb | cut -d' ' -f1)" "$(git rev-parse HEAD)")"

field() { dpkg-deb -f "$tmp/$1.deb" "$2"; }
same 'control: name, version, architecture' "$(field old Package) $(field old Version) $(field old Architecture)" 'hikari-mpv 1.2.3 all'
same 'control: Depends' "$(field old Depends)" 'ca-certificates, curl, mpv (>= 0.33), unzip'
same 'control: Recommends' "$(field old Recommends)" pciutils
check 'control: Installed-Size is a number' bash -c "[[ '$(field old Installed-Size)' =~ ^[1-9][0-9]+\$ ]]"
check 'control: nothing left to fill in' bash -c "! grep -q @ <(sed /^Maintainer:/d '$tmp/old/DEBIAN/control')"
same 'only a postinst and a prerm' "$(cd "$tmp/old/DEBIAN" && echo *)" 'control md5sums postinst prerm'

share="$tmp/old/usr/share/hikari-mpv"
{
    git ls-files portable_config install/hikari.sh | sed 's|^|usr/share/hikari-mpv/|'
    printf '%s\n' usr/bin/hikari usr/share/doc/hikari-mpv/copyright usr/share/doc/hikari-mpv/changelog.gz
} | LC_ALL=C sort >"$tmp/want.txt"
(cd "$tmp/old" && find usr ! -type d | LC_ALL=C sort) >"$tmp/got.txt"
check 'exactly the expected files' diff "$tmp/want.txt" "$tmp/got.txt"
check 'portable_config is the committed one' diff -r portable_config "$share/portable_config"
check 'hikari.sh is the committed one' cmp install/hikari.sh "$share/install/hikari.sh"
check 'md5sums is right' bash -c "cd '$tmp/old' && md5sum --quiet -c DEBIAN/md5sums"
same 'md5sums has every file' "$(wc -l <"$tmp/old/DEBIAN/md5sums")" "$(wc -l <"$tmp/want.txt")"

dpkg-deb -c "$tmp/old.deb" >"$tmp/list.txt"
same 'everything belongs to root' "$(awk '{print $2}' "$tmp/list.txt" | sort -u)" root/root
same 'modes: folders 755, files 644, the command 755' \
    "$(awk '{print $1, $6 == "./usr/bin/hikari" ? "command" : ""}' "$tmp/list.txt" | LC_ALL=C sort -u | tr '\n' ',')" \
    '-rw-r--r-- ,-rwxr-xr-x command,drwxr-xr-x ,'
same 'every date is the one of the commit' "$(TZ=UTC dpkg-deb -c "$tmp/old.deb" | awk '{print $4, $5}' | sort -u)" '2026-01-02 03:04'
dpkg-deb --ctrl-tarfile "$tmp/old.deb" | tar -tvf - >"$tmp/ctrl.txt"
same 'control files: root, 755 for the scripts' "$(awk '$6 ~ /p(ostinst|rerm)$/ {print $1, $2}' "$tmp/ctrl.txt" | sort | uniq -c | tr -s ' ')" ' 2 -rwxr-xr-x root/root'

check 'copyright: the text of LICENSE' diff <(sed 1,4d LICENSE) \
    <(sed -n '/^License: Expat$/,$p' "$tmp/old/usr/share/doc/hikari-mpv/copyright" | sed -e 1d -e 's/^ //' -e 's/^\.$//')
gzip -dc "$tmp/old/usr/share/doc/hikari-mpv/changelog.gz" >"$tmp/changelog"
same 'changelog: version' "$(sed -n 1p "$tmp/changelog")" 'hikari-mpv (1.2.3) unstable; urgency=medium'
same 'changelog: date' "$(sed -n '$s/.*>  //p' "$tmp/changelog")" 'Fri, 02 Jan 2026 03:04:05 +0000'

# --- the hikari command -----------------------------------------------------------

cmd="$tmp/old/usr/bin/hikari"
diff packaging/aur/hikari "$cmd" >"$tmp/cmd.diff"
same 'the command is the one of the AUR package but six lines' "$(grep -c '^>' "$tmp/cmd.diff")" 6
check 'the command: package and version' bash -c "grep -qx \"HIKARI_PACKAGE_VERSION='1.2.3'\" '$cmd' && grep -qx 'export HIKARI_PACKAGE=deb HIKARI_PACKAGE_VERSION' '$cmd'"
check 'the command does not mention the AUR nor the PKGBUILD' bash -c "! grep -qiE 'aur|pkgbuild|package manager' '$cmd'"
# As root (a stand-in for id says so) and as a user, on the unpacked package.
mkdir -p "$tmp/rootbin" "$tmp/home"
printf '#!/bin/sh\necho 0\n' >"$tmp/rootbin/id"
chmod 755 "$tmp/rootbin/id"
sed "s|/usr/share/hikari-mpv/|$share/|" "$cmd" >"$tmp/hikari-here"
as_user() { env -u MPV_HOME -u XDG_CONFIG_HOME HOME="$tmp/home" HIKARI_LANG=en bash "$tmp/hikari-here" "$@"; }
as_root() { PATH="$tmp/rootbin:$PATH" as_user "$@"; }
for args in '' --yes --uninstall '--version --yes' '--target /x --version'; do
    # shellcheck disable=SC2086 # several arguments.
    out="$(as_root $args 2>&1)"
    same "as root: 'hikari $args' refused (exit 2)" "$?|$(grep -c 'not as root or with sudo' <<<"$out")" '2|1'
done
out="$(as_root --version 2>&1)"
same 'as root: hikari --version works' "$?|$(sed -n 1p <<<"$out")" '0|This installer: hikari 1.2.3'
as_root --help >/dev/null 2>&1
same 'as root: hikari --help works' "$?" 0
out="$(as_user --version 2>&1)"
same 'as a user: hikari --version' "$?|$(sed -n 1p <<<"$out")" '0|This installer: hikari 1.2.3'
same 'none of that wrote anything' "$(ls -A "$tmp/home")" ''

# --- the maintainer scripts --------------------------------------------------------

script() { sh "$tmp/old/DEBIAN/$1" "${@:2}" 2>&1; }
for args in 'postinst configure' 'postinst configure 1.2.2' 'prerm remove'; do
    # shellcheck disable=SC2086 # several arguments.
    out="$(script $args)"
    same "$args: exit 0, says something" "$?|$([[ -n "$out" ]] && echo text)" '0|text'
done
for args in 'postinst abort-upgrade 1.2.2' 'postinst abort-remove' postinst 'prerm upgrade 1.3.0' 'prerm failed-upgrade 1.2.2' prerm; do
    # shellcheck disable=SC2086 # several arguments.
    out="$(script $args)"
    same "$args: exit 0, says nothing" "$?|$out" '0|'
done
check 'the message on removal says how to take hikari out' bash -c "sh '$tmp/old/DEBIAN/prerm' remove | grep -qF 'hikari --uninstall'"

# --- reproducible --------------------------------------------------------------------

(umask 077 && TMPDIR="$tmp" TZ=Asia/Tokyo tools/build-deb.sh v1.2.3) >/dev/null 2>&1
check 'same commit, same package, with another umask and time zone' cmp dist/hikari-mpv.deb "$tmp/old.deb"

# --- signature ------------------------------------------------------------------------

if command -v minisign >/dev/null 2>&1; then
    # A key of its own, and its public key in this throw-away repository only.
    minisign -G -W -f -p "$tmp/test.pub" -s "$tmp/test.key" >/dev/null 2>&1
    cp installer/minisign.pub "$tmp/real.pub"
    cp "$tmp/test.pub" installer/minisign.pub
    sign() { HIKARI_MINISIGN_KEY="$tmp/test.key" tools/sign-installer.sh "$@"; }
    if sign v1.2.3 deb >"$tmp/sign.txt" 2>&1; then ok 'sign deb: signs it'; else fail 'sign deb: signs it'; cat "$tmp/sign.txt"; fi
    same 'sign deb: the trusted comment names the version' \
        "$(minisign -V -Q -p "$tmp/test.pub" -m dist/hikari-mpv.deb)" 'hikari-mpv.deb 1.2.3'
    rm -f dist/hikari-mpv.deb.minisig
    sed -i 's/^tag=.*/tag=v1.2.4/' dist/hikari-mpv.deb.built
    fails 'sign deb: refuses a note of another tag' 'is for another tag' sign v1.2.3 deb
    sed -i -e 's/^tag=.*/tag=v1.2.3/' dist/hikari-mpv.deb.built
    sed -i -e 's/^version=.*/version=1.2.4/' dist/hikari-mpv.deb.built
    fails 'sign deb: refuses a note of another version' "unexpected version '1.2.4'" sign v1.2.3 deb
    sed -i -e 's/^version=.*/version=1.2.3/' dist/hikari-mpv.deb.built
    echo x >>dist/hikari-mpv.deb
    fails 'sign deb: refuses a package changed after the build' 'is not the file tools/build-deb.sh built' sign v1.2.3 deb
    rm -f dist/hikari-mpv.deb.built
    fails 'sign deb: refuses a package without its note' 'hikari-mpv.deb.built not found' sign v1.2.3 deb
    check 'sign deb: nothing signed when refused' test ! -e dist/hikari-mpv.deb.minisig
    cp "$tmp/real.pub" installer/minisign.pub
else
    printf 'skip sign-installer.sh deb (no minisign)\n'
fi
touch dist/hikari-mpv.deb dist/hikari-mpv.deb.built dist/hikari-mpv.deb.minisig
tools/make-release.sh v1.2.3 >/dev/null 2>&1
check 'make-release.sh alone leaves no package, note or signature from before' \
    test ! -e dist/hikari-mpv.deb -a ! -e dist/hikari-mpv.deb.built -a ! -e dist/hikari-mpv.deb.minisig -a -f dist/hikari.zip

# --- a preview, and the next release ---------------------------------------------------

echo '-- preview' >>portable_config/scripts/hikari-update.lua
commit_as 'preview' '2026-02-03T04:05:06Z'
git tag preview
build preview preview
short="$(git rev-parse --short=7 HEAD)"
pv="1.2.3+dev.20260203040506.$short"
same 'preview: version of the package' "$(field preview Version)" "$pv"
check 'preview: the command says X.Y.Z+dev.<commit>' grep -qx "HIKARI_PACKAGE_VERSION='1.2.3+dev.$short'" "$tmp/preview/usr/bin/hikari"
share="$tmp/preview/usr/share/hikari-mpv"
sed "s|/usr/share/hikari-mpv/|$share/|" "$tmp/preview/usr/bin/hikari" >"$tmp/hikari-here"
same 'preview: hikari --version' "$(as_user --version 2>&1 | sed -n 1p)" "This installer: hikari 1.2.3+dev.$short"

if command -v minisign >/dev/null 2>&1; then
    cp "$tmp/test.pub" installer/minisign.pub
    sign preview deb >"$tmp/sign.txt" 2>&1 || cat "$tmp/sign.txt"
    same 'sign deb: the trusted comment of a preview has its whole version' \
        "$(minisign -V -Q -p "$tmp/test.pub" -m dist/hikari-mpv.deb)" "hikari-mpv.deb $pv"
    rm -f dist/hikari-mpv.deb.minisig
    sed -i -e 's/^version=.*/version=preview/' dist/hikari-mpv.deb.built
    fails 'sign deb: refuses a preview whose note has no version' "unexpected version 'preview'" sign preview deb
    other="${pv%.*}.0000000"
    sed -i -e "s/^version=.*/version=$other/" dist/hikari-mpv.deb.built
    fails 'sign deb: refuses a preview whose version names another commit' "unexpected version '$other'" sign preview deb
    cp "$tmp/real.pub" installer/minisign.pub
fi

echo '-- next' >>portable_config/scripts/hikari-update.lua
commit_as 'next' '2026-03-04T05:06:07Z'
git tag v1.3.0
build v1.3.0 new

lt() { dpkg --compare-versions "$1" lt "$2"; }
check 'order: the release, then its preview' lt 1.2.3 "$pv"
check 'order: the preview, then the next patch' lt "$pv" 1.2.4
check 'order: the preview, then the next release' lt "$pv" "$(field new Version)"
check 'order: previews by date, whatever their hash' lt '1.2.3+dev.20260203040506.fffffff' '1.2.3+dev.20260203040507.0000000'
check 'order: 0.15.0 < its preview < 0.16.0' bash -c "dpkg --compare-versions 0.15.0 lt 0.15.0+dev.20261222140000.d5af920 && dpkg --compare-versions 0.15.0+dev.20261222140000.d5af920 lt 0.16.0"

# The AUR command changed without build-deb.sh knowing: no package.
sed -i 's/^export HIKARI_PACKAGE=aur/export  HIKARI_PACKAGE=aur/' packaging/aur/hikari
commit_as 'another command' '2026-03-05T05:06:07Z'
git tag v1.3.1
fails 'refuses a hikari command it does not know' 'packaging/aur/hikari is not as expected' tools/build-deb.sh v1.3.1
check 'and builds nothing' test ! -e dist/hikari-mpv.deb

if [[ -n "${HIKARI_TEST_DEBS:-}" ]]; then
    mkdir -p "$HIKARI_TEST_DEBS" && cp "$tmp/old.deb" "$tmp/preview.deb" "$tmp/new.deb" "$HIKARI_TEST_DEBS/"
fi

printf '\n%d passed, %d failed\n' "$passed" "$failed"
[[ $failed -eq 0 ]]
