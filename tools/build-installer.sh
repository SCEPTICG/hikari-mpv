#!/usr/bin/env bash
# Builds the Windows installer of hikari in dist/: mpv and hikari in one
# package, for whoever does not have mpv yet. It uploads nothing.
#
#   tools/build-installer.sh vX.Y.Z
#   tools/build-installer.sh preview
#
#   dist/hikari-setup-X.Y.Z.exe      (preview: dist/hikari-setup-preview.exe)
#
# It runs tools/make-release.sh with the same tag first (so the same checks
# apply: clean work tree, the tag on the current commit), and the installer
# holds exactly that release's hikari.zip. Then:
#
#   1. mpv: the x86_64 build of shinchiro/mpv-winbuild-cmake pinned below (the
#      Windows builds mpv.io links to), checked against its SHA256.
#   2. minisign.exe (jedisct1/minisign, pinned below, checked against its
#      SHA256): hikari-update.lua checks the signature of a new installer with
#      it before running it.
#   3. hikari itself, twice: install/hikari.ps1 of the current commit, with
#      only its version filled in, run with -Action install -Yes on the
#      portable_config next to that mpv.exe, from the files of the release zip,
#      once with -Interface uosc and once with -Interface suji, each in a
#      folder of its own. So each folder holds what hikari.ps1 would install
#      there (uosc or suji, thumbfast and Anime4K at their pinned versions, the
#      scripts, their settings, the blocks in mpv.conf and input.conf, the
#      record of that interface), and no logic is copied here. Afterwards
#      hikari-language.conf goes back to the copy of the zip (no language
#      chosen: the installer has hikari.ps1 write the language of the machine
#      it runs on, not the one of the build), and the record says
#      hikari_install=bundle.
#   4. installer/hikari.nsi, compiled with makensis. The lists of files to
#      install and to remove are written here from those folders: what both
#      have alike is installed with either interface, the rest only with its
#      own (it may only be the record, uosc's files or suji's: anything else
#      stops the build). The files a user may have changed (the script-opts
#      and choice files hikari.ps1 keeps on update, mpv.conf and input.conf)
#      are only installed when missing.
#
# Needs: git, curl, unzip, 7z (or 7zz), makensis (NSIS 3), a SHA256 tool, and
# PowerShell 7 (pwsh in PATH, $PWSH, or ~/.local/opt/powershell/pwsh). Network
# access to github.com and raw.githubusercontent.com.
#
# HIKARI_DOWNLOADS: a folder where a download with the expected file name is
# taken from instead of the network (for local tries; still checked against
# its SHA256). Not used in CI.
#
# shellcheck disable=SC2016 # NSIS and PowerShell code: their $ are written as they are.
set -euo pipefail

die() { printf 'build-installer: %s\n' "$*" >&2; exit 1; }

# mpv for Windows: shinchiro's build of the date below (x86_64, not -v3, so it
# runs on any 64-bit CPU). MPV_COMMIT is the mpv commit it is built from
# (the -git- part of the file name) and MPV_RECIPE the commit of
# mpv-winbuild-cmake its tag points to: both go into THIRD-PARTY-NOTICES.txt.
readonly MPV_BUILD='20261210'
readonly MPV_URL='https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/20261210/mpv-x86_64-20261210-git-afd386480c.7z'
readonly MPV_SHA256='f91b579ecbbf620c7dcd4de100e5a79589fb5ea224e9d2e95c78c792d5eea63a'
readonly MPV_COMMIT='afd386480c27e8556e9fdef503a9ca82ab754d4f'
readonly MPV_RECIPE='75033c1e5b207aee88d0c44a5839331ba64dfb5d'
# minisign for Windows (its x86_64 build).
readonly MINISIGN_VERSION='2.0.1'
readonly MINISIGN_URL='https://github.com/jedisct1/minisign/releases/download/2.0.1/minisign-0.12-win64.zip'
readonly MINISIGN_SHA256='37b600344e20c19314b2e82813db2bfdcc408b77b876f7727889dbd46d539479'
# What the mpv archive brings that goes into the installer. Not its
# installer\ (it registers mpv for all users, as administrator), mpv-register.bat
# or updater.bat (it would replace mpv.exe with another build).
readonly MPV_FILES=(mpv.exe mpv.com d3dcompiler_43.dll mpv/fonts.conf doc/manual.pdf doc/mpbindings.png)

tag="${1:-}"
[[ $# -eq 1 ]] || die "usage: tools/build-installer.sh vX.Y.Z | preview"
if [[ "$tag" == preview ]]; then
    exe_name='hikari-setup-preview.exe'
elif [[ "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    exe_name="hikari-setup-${tag#v}.exe"
else
    die "the tag must look like vX.Y.Z (e.g. v0.1.0) or be preview, not '$tag'"
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"

for tool in git curl unzip makensis; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool not found"
done
if command -v 7z >/dev/null 2>&1; then sevenzip=7z
elif command -v 7zz >/dev/null 2>&1; then sevenzip=7zz
else die "7z (or 7zz) not found"
fi
if command -v sha256sum >/dev/null 2>&1; then
    sha256() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then
    sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
else
    die "no sha256sum or shasum found"
fi
pwsh_bin="${PWSH:-}"
if [[ -z "$pwsh_bin" ]]; then
    if command -v pwsh >/dev/null 2>&1; then pwsh_bin="$(command -v pwsh)"
    elif [[ -x "$HOME/.local/opt/powershell/pwsh" ]]; then pwsh_bin="$HOME/.local/opt/powershell/pwsh"
    else die "PowerShell 7 (pwsh) not found: set PWSH to its path"
    fi
fi
export PWSH="$pwsh_bin"

# The release files, with every check of make-release.sh (clean work tree, tag
# on HEAD). Its hikari.zip is what the installer holds.
tools/make-release.sh "$tag" >/dev/null
version="$(sed -n "s/^\\\$script:HikariVersion = '\\([^']*\\)'\$/\\1/p" dist/hikari.ps1)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(\+dev\.[0-9a-f]{7,40})?$ ]] || die "unexpected version '$version' in dist/hikari.ps1"
commit="$(git rev-parse --verify HEAD)"
release="${version%%+*}"

# The notices name every version in the installer: a pin changed here without
# them is a build error.
notices="installer/THIRD-PARTY-NOTICES.txt"
for pin in "$MPV_BUILD" "$MPV_COMMIT" "$MPV_RECIPE" "$MINISIGN_VERSION"; do
    grep -qF -- "$pin" "$notices" || die "$notices does not mention $pin: update it with the pins of tools/build-installer.sh"
done
for var in UoscVersion SujiVersion ThumbfastCommit Anime4KVersion; do
    pin="$(sed -n "s/^\\\$script:$var = '\\([^']*\\)'\$/\\1/p" install/hikari.ps1)"
    [[ -n "$pin" ]] || die "could not read \$script:$var from install/hikari.ps1"
    grep -qF -- "$pin" "$notices" || die "$notices does not mention $var $pin: update it with the pins of install/hikari.ps1"
done

work="$root/dist/installer"
# What both interfaces have: mpv, minisign and the licenses. Copied into one
# folder per interface (stage-uosc, stage-suji) before hikari goes in.
stage="$work/stage"
rm -rf "$work"
rm -f "dist/$exe_name"
mkdir -p "$work/downloads" "$stage"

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

# 1. mpv.
download "$MPV_URL" "$MPV_SHA256" mpv.7z
mkdir -p "$work/mpv"
"$sevenzip" x -y -bd -o"$work/mpv" "$work/downloads/mpv.7z" >/dev/null || die "could not extract the mpv archive"
for f in "${MPV_FILES[@]}"; do
    [[ -f "$work/mpv/$f" ]] || die "the mpv archive has no $f"
    mkdir -p "$stage/$(dirname "$f")"
    cp "$work/mpv/$f" "$stage/$f"
done
# Its icon is the installer's.
[[ -f "$work/mpv/installer/mpv-icon.ico" ]] || die "the mpv archive has no installer/mpv-icon.ico"
cp "$work/mpv/installer/mpv-icon.ico" "$work/icon.ico"

# 2. minisign.
download "$MINISIGN_URL" "$MINISIGN_SHA256" minisign.zip
unzip -q -o "$work/downloads/minisign.zip" 'minisign-win64/x86_64/minisign.exe' -d "$work/minisign" || die "the minisign zip has no x86_64 minisign.exe"
mkdir -p "$stage/minisign"
cp "$work/minisign/minisign-win64/x86_64/minisign.exe" "$stage/minisign/minisign.exe"

# Licenses.
mkdir -p "$stage/licenses"
cp LICENSE "$stage/licenses/hikari-LICENSE.txt"
cp "$notices" "$stage/THIRD-PARTY-NOTICES.txt"
cp installer/licenses/*.txt "$stage/licenses/"

# 3. hikari, installed by hikari.ps1 into the portable_config next to mpv.exe,
# with each interface. The source: the release zip next to a copy of
# install/hikari.ps1 with only its version filled in (no release URL: it takes
# the portable_config next to its install\ folder, as in a copy of the
# repository).
mkdir -p "$work/src/install"
unzip -q "dist/hikari.zip" -d "$work/src"
git show "HEAD:install/hikari.ps1" | awk -v m="\$script:HikariVersion = 'dev'" -v r="\$script:HikariVersion = '$version'" '
    $0 == m { print r; c++; next } { print } END { if (c != 1) exit 1 }' >"$work/src/install/hikari.ps1" ||
    die "could not fill in the version of install/hikari.ps1"

interfaces=(uosc suji)
for iface in "${interfaces[@]}"; do
    dest="$work/stage-$iface"
    cp -a "$stage" "$dest"
    # No language from the build machine, no network beyond the pinned downloads.
    HIKARI_MPV_LANG=en NO_COLOR=1 "$pwsh_bin" -NoProfile -NonInteractive -File "$work/src/install/hikari.ps1" \
        -Action install -Target "$dest/portable_config" -Yes -Interface "$iface" -Anime4K yes ||
        die "install/hikari.ps1 failed on $dest/portable_config"

    config="$dest/portable_config"
    record="$config/hikari-installed.txt"
    [[ -f "$record" ]] || die "hikari.ps1 wrote no hikari-installed.txt ($iface)"
    grep -qxF "hikari_version=$version"$'\r' "$record" || die "the record does not say hikari_version=$version ($iface)"
    grep -qxF "interface=$iface"$'\r' "$record" || die "the record does not say interface=$iface"
    if [[ "$iface" == suji ]]; then
        own=(scripts/suji/main.lua script-opts/suji.conf)
        other=(scripts/uosc fonts/uosc_icons.otf fonts/uosc_textures.ttf)
    else
        own=(scripts/uosc/main.lua fonts/uosc_icons.otf)
        other=(scripts/suji script-opts/suji.conf)
    fi
    for f in "${own[@]}" scripts/thumbfast.lua scripts/hikari-update.lua script-modules/hikari-i18n.lua \
        mpv.conf input.conf shaders/Anime4K_Clamp_Highlights.glsl hikari-upscale.conf; do
        [[ -f "$config/$f" ]] || die "hikari.ps1 did not install portable_config/$f ($iface)"
    done
    for f in "${other[@]}"; do
        [[ ! -e "$config/$f" ]] || die "hikari.ps1 installed portable_config/$f with $iface"
    done
    # hikari follows the language of the machine it runs on.
    cp "$work/src/portable_config/hikari-language.conf" "$config/hikari-language.conf"
    # The record: no path of the build machine (player_exe, backups: there were
    # none), and how hikari was installed, for hikari-update.lua. hikari.ps1 keeps
    # unknown keys only until it writes the record again, so running it on this
    # folder later turns it into a script install, as it then is.
    awk -v d="$commit" 'BEGIN { done = 0 }
        /^player_exe=/ { print "player_exe=\r"; next }
        /^first_backup=/ { print "first_backup=\r"; next }
        /^last_backup=/ { print "last_backup=\r"; next }
        /^hikari_commit=/ { print "hikari_commit=" d "\r"; next }
        { print }
        NR == 1 { print "hikari_install=bundle\r"; done = 1 }
        END { if (!done) exit 1 }' "$record" >"$record.tmp" || die "could not rewrite the record ($iface)"
    mv "$record.tmp" "$record"
    # Nothing may name the folder it was built in.
    if grep -rlF -- "$work" "$dest" >/dev/null 2>&1; then
        die "files in the installer name the build folder: $(grep -rlF -- "$work" "$dest" | head -n 3 | tr '\n' ' ')"
    fi
    # No backup or temporary folder of hikari.ps1 next to the config.
    [[ -z "$(find "$dest" -maxdepth 1 -name 'portable_config-*' -print -quit)" ]] || die "hikari.ps1 left a backup next to portable_config ($iface)"
done

# 4. The lists of files for hikari.nsi, from the folders as they are now.
# The files hikari.ps1 keeps on update, read from hikari.ps1 itself: its
# script block taken from the file and dot-sourced, as tests/install.Tests.ps1
# does (with HIKARI_INSTALL_TEST set it stops before running anything).
kept="$(HIKARI_BODY="$work/src/install/hikari.ps1" "$pwsh_bin" -NoProfile -NonInteractive -Command '
    $env:HIKARI_INSTALL_TEST = "1"
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($env:HIKARI_BODY, [ref]$null, [ref]$null)
    $found = $ast.Find({
            param($n)
            $n -is [System.Management.Automation.Language.ScriptBlockExpressionAst] -and
            $n.Parent -is [System.Management.Automation.Language.CommandAst] -and
            $n.Parent.CommandElements.Count -ge 2 -and
            $n.Parent.CommandElements[0] -is [System.Management.Automation.Language.ParenExpressionAst] -and
            [object]::ReferenceEquals($n.Parent.CommandElements[1], $n)
        }, $true)
    if ($null -eq $found) { exit 1 }
    . ($found.ScriptBlock.GetScriptBlock())
    foreach ($c in $script:KeptConfs) { "portable_config/script-opts/$c" }
    foreach ($c in $script:UserChoiceFiles) { "portable_config/$c" }')" || die "could not read the kept files from hikari.ps1"
kept+=$'\n'"portable_config/mpv.conf"$'\n'"portable_config/input.conf"
grep -qxF 'portable_config/script-opts/hikari-update.conf' <<<"$kept" || die "unexpected list of kept files: $kept"

nsh="$work/files.nsh"
un="$work/unfiles.nsh"
opts="$work/shipped-opts.nsh"
{
    echo '; Written by tools/build-installer.sh: the files of this build.'
    echo 'SetOverwrite on'
} >"$nsh"
echo '; Written by tools/build-installer.sh: the program files of this build.' >"$un"
{
    echo '; Written by tools/build-installer.sh: the script-opts/hikari-*.conf of this build.'
    echo '!macro HikariShippedConf NAME RESULT'
    echo '  StrCpy ${RESULT} 0'
} >"$opts"
# The files of both folders: the same file in both (same content) goes to the
# common list, the others to the list of their interface. Only these may
# differ: the record, uosc's files (scripts/uosc, fonts/uosc_*) and suji's
# (scripts/suji, script-opts/suji.conf), which hikari.nsi removes when the
# other interface is chosen.
common=()
only_uosc=()
only_suji=()
while IFS= read -r rel; do
    # Only plain names: nothing NSIS would read as a variable or a quote.
    [[ "$rel" =~ ^[A-Za-z0-9._/+-]+$ ]] || die "unexpected file name in the installer: $rel"
    u="$work/stage-uosc/$rel"
    s="$work/stage-suji/$rel"
    if [[ -f "$u" && -f "$s" ]] && cmp -s "$u" "$s"; then
        common+=("$rel")
        continue
    fi
    if [[ -f "$u" ]]; then
        [[ "$rel" == portable_config/hikari-installed.txt || "$rel" == portable_config/scripts/uosc/* ||
            "$rel" == portable_config/fonts/uosc_* ]] || die "uosc and suji differ in $rel: only the record and their own files may"
        only_uosc+=("$rel")
    fi
    if [[ -f "$s" ]]; then
        [[ "$rel" == portable_config/hikari-installed.txt || "$rel" == portable_config/scripts/suji/* ||
            "$rel" == portable_config/script-opts/suji.conf ]] || die "uosc and suji differ in $rel: only the record and their own files may"
        only_suji+=("$rel")
    fi
done < <(for iface in "${interfaces[@]}"; do (cd "$work/stage-$iface" && find . -type f); done | sed 's|^\./||' | LC_ALL=C sort -u)
[[ ${#only_uosc[@]} -gt 0 && ${#only_suji[@]} -gt 0 ]] || die "no files of uosc or of suji in the installer"

# write_files <folder> <relative path>...: the File lines (and SetOutPath) for
# files.nsh, the Delete lines of those that are not kept for unfiles.nsh.
write_files() {
    local from="$1" rel dir win last_dir=''
    shift
    for rel in "$@"; do
        dir="$(dirname "$rel")"
        win="${rel//\//\\}"
        if [[ "$dir" != "$last_dir" ]]; then
            if [[ "$dir" == . ]]; then echo 'SetOutPath "$INSTDIR"' >>"$nsh"
            else echo "SetOutPath \"\$INSTDIR\\${dir//\//\\}\"" >>"$nsh"
            fi
            last_dir="$dir"
        fi
        if grep -qxF -- "$rel" <<<"$kept"; then
            printf 'SetOverwrite off\nFile "%s"\nSetOverwrite on\n' "$from/$rel" >>"$nsh"
        else
            printf 'File "%s"\n' "$from/$rel" >>"$nsh"
            printf 'Delete "$INSTDIR\\%s"\n' "$win" >>"$un"
        fi
        if [[ "$rel" =~ ^portable_config/script-opts/(hikari-[A-Za-z0-9._-]+\.conf)$ ]]; then
            printf '  StrCmp ${NAME} "%s" 0 +2\n  StrCpy ${RESULT} 1\n' "${BASH_REMATCH[1]}" >>"$opts"
        fi
    done
}
write_files "$work/stage-uosc" "${common[@]}"
echo '${If} $HikariInterface == "suji"' >>"$nsh"
write_files "$work/stage-suji" "${only_suji[@]}"
echo '${Else}' >>"$nsh"
write_files "$work/stage-uosc" "${only_uosc[@]}"
echo '${EndIf}' >>"$nsh"
echo '!macroend' >>"$opts"
# Folders of both, deepest first: removed only when empty. The record is in
# both lists of files: its Delete line twice does no harm.
(for iface in "${interfaces[@]}"; do (cd "$work/stage-$iface" && find . -mindepth 1 -type d); done | sed 's|^\./||' | LC_ALL=C sort -u |
    awk -F/ '{ print NF "\t" $0 }' | LC_ALL=C sort -t$'\t' -k1,1nr -k2,2r | cut -f2) |
    while IFS= read -r d; do printf 'RMDir "$INSTDIR\\%s"\n' "${d//\//\\}" >>"$un"; done

# VIProductVersion takes four numbers: X.Y.Z.0, the release a preview is made on.
vi_version="$release.0"
(cd installer && makensis -V2 -INPUTCHARSET UTF8 \
    -DHIKARI_VERSION="$version" -DHIKARI_VI_VERSION="$vi_version" -DHIKARI_WORK="$work" \
    -DHIKARI_OUTFILE="$root/dist/$exe_name" hikari.nsi) || die "makensis failed"
[[ -s "dist/$exe_name" ]] || die "makensis wrote no dist/$exe_name"

exe_sha="$(sha256 "dist/$exe_name")"
cat <<EOF
hikari $version ($tag) Windows installer built from commit $commit:
  dist/$exe_name  $exe_sha
mpv $MPV_BUILD (mpv commit ${MPV_COMMIT:0:10}), minisign $MINISIGN_VERSION.
Nothing was uploaded. It is signed with minisign on the machine that holds the
key (tools/sign-installer.sh), see docs/development.md.
EOF
