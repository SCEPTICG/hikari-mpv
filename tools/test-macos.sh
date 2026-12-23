#!/usr/bin/env bash
# The tests of hikari that need a Mac, on a Mac. GitHub's macOS machines are
# scarce and their jobs got cancelled, so the CI does not run these: run this
# before building the macOS installer (tools/build-macos-installer.sh).
#
#   git switch --detach <tag>
#   tools/test-macos.sh
#
# Everything shows on the screen as it goes, and a summary at the end: the
# result of each part and, for one that failed, its failures. The whole output
# of each part stays in the folder it names. Exit code 0 when everything passes.
#
#   1. tests/install.test.sh: install/hikari.sh with the /bin/bash of macOS
#      (3.2), and LuaJIT to compare the language rules with the mpv scripts
#      (Homebrew has no Lua 5.1).
#   2. tests/macos-installer.test.sh: the work of the macOS installer.
#   3. default-app.js and the dialogs of install.sh compiled, and default-app.js
#      run with --check on QuickTime Player.
#   4. A package built from distribution.xml and the pages, with a script that
#      only prints, and hikari's icon. It is not installed.
#
# It works in temporary folders: it touches no mpv, no settings and no default
# app (default-app.js never runs without --check here).
#
# Needs python3 and LuaJIT ("brew install luajit", or another Lua 5.1 named in
# HIKARI_TEST_LUA); the rest comes with macOS.
# The functions that part runs by name look unreachable to ShellCheck:
# shellcheck disable=SC2317,SC2329
set -uo pipefail

die() {
    printf 'test-macos: %s\n' "$*" >&2
    exit 2
}

[ $# -eq 0 ] || die 'it takes no arguments'
[ "$(uname -s)" = Darwin ] || die 'only on macOS'
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

lua=${HIKARI_TEST_LUA:-luajit}
command -v "$lua" >/dev/null 2>&1 || die "$lua not found (brew install luajit)"
command -v python3 >/dev/null 2>&1 || die 'python3 not found (xcode-select --install)'

logs=$(mktemp -d "${TMPDIR:-/tmp}/hikari-test-macos.XXXXXX") || exit 2
trap 'printf "\nStopped. The output so far is in %s\n" "$logs"; exit 130' INT

names=()
results=()
failed=0

# part <name> <command...>: runs it on the screen and into its log.
part() {
    local name=$1 rc
    shift
    printf '\n== %s\n' "$name"
    "$@" 2>&1 | tee "$logs/${#names[@]}.log"
    rc=${PIPESTATUS[0]}
    names[${#names[@]}]=$name
    results[${#results[@]}]=$rc
    [ "$rc" -eq 0 ] || failed=1
}

compile_scripts() (
    set -e
    w="$logs/scripts"
    mkdir -p "$w"
    osacompile -l JavaScript -o "$w/default-app.scpt" installer/macos/default-app.js
    # The AppleScript of the dialogs of install.sh, as it runs them.
    for d in alert ask; do
        /bin/bash installer/macos/install.sh script "$d" >"$w/$d.applescript"
        osacompile -o "$w/$d.scpt" "$w/$d.applescript"
    done
    osascript -l JavaScript installer/macos/default-app.js --check '/System/Applications/QuickTime Player.app' mp4 mov ts
    /bin/bash installer/macos/install.sh lang
    echo
    /bin/bash installer/macos/install.sh text welcome
    echo
)

build_package() (
    set -e
    w="$logs/pkg"
    installer/macos/pkg-resources.sh "$w/resources"
    sed 's/@VERSION@/0.0.0/g' installer/macos/distribution.xml >"$w/distribution.xml"
    mkdir -p "$w/packages" "$w/scripts" "$w/hikari.iconset"
    printf '#!/bin/sh\necho hikari\n' >"$w/scripts/postinstall"
    chmod 755 "$w/scripts/postinstall"
    pkgbuild --quiet --nopayload --scripts "$w/scripts" --identifier io.github.scepticg.hikari \
        --version 0.0.0 "$w/packages/hikari.pkg"
    productbuild --distribution "$w/distribution.xml" --package-path "$w/packages" \
        --resources "$w/resources" "$w/hikari-setup-test-macos.pkg"
    pkgutil --expand "$w/hikari-setup-test-macos.pkg" "$w/expanded"
    ls "$w/expanded" "$w/expanded/Resources"
    test -f "$w/expanded/Distribution"
    # Every package the distribution names is in the product.
    pkgs=$(sed -n 's|.*>\([^<>]*\.pkg\)</pkg-ref>.*|\1|p' "$w/distribution.xml")
    test -n "$pkgs"
    for p in $pkgs; do test -d "$w/expanded/$p"; done
    # hikari's icon for the dialogs, as tools/build-macos-installer.sh makes it.
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" docs/images/icon-512.png --out "$w/hikari.iconset/icon_${size}x${size}.png" >/dev/null
    done
    iconutil -c icns "$w/hikari.iconset" -o "$w/hikari.icns"
    test -s "$w/hikari.icns"
    echo 'package and icon built'
)

commit=$(git describe --always --tags --dirty 2>/dev/null || echo 'no git')
system="macOS $(sw_vers -productVersion), bash $(/bin/bash -c 'printf %s "$BASH_VERSION"'), $("$lua" -v 2>&1 | head -n 1)"
printf 'hikari %s (%s)\n%s\n' "$commit" "$(git rev-parse --short HEAD 2>/dev/null)" "$system"

part 'hikari.sh' env HIKARI_TEST_LUA="$lua" HIKARI_TEST_BASH=/bin/bash /bin/bash tests/install.test.sh
part 'macOS installer' env HIKARI_TEST_BASH=/bin/bash /bin/bash tests/macos-installer.test.sh
part 'default-app.js and dialogs' compile_scripts
part 'test package' build_package

printf '\n== Summary: hikari %s\n%s\n' "$commit" "$system"
i=0
while [ "$i" -lt "${#names[@]}" ]; do
    log="$logs/$i.log"
    total=$(grep -E '^[0-9]+ passed, [0-9]+ failed$' "$log" | tail -n 1)
    if [ "${results[$i]}" -eq 0 ]; then
        printf 'ok   %s%s\n' "${names[$i]}" "${total:+: $total}"
    else
        printf 'FAIL %s%s (exit code %s)\n' "${names[$i]}" "${total:+: $total}" "${results[$i]}"
        # The failed checks with what they say; without any, how it ended.
        { grep -A 8 '^FAIL' "$log" || tail -n 15 "$log"; } | sed 's/^/     | /'
    fi
    i=$((i + 1))
done
printf 'Whole output: %s\n' "$logs"
exit "$failed"
