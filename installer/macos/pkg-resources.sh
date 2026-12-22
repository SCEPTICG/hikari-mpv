#!/bin/bash
# The localized pages and choice names of hikari's .pkg, from
# installer/macos/languages.txt, in one .lproj folder per language (the 14 of
# install.sh). tools/build-macos-installer.sh passes them to productbuild
# --resources; installer/macos/distribution.xml names the files and keys:
#
#   <out>/<language>.lproj/welcome.html        the welcome text
#   <out>/<language>.lproj/license.txt         hikari's license (MIT, LICENSE) and
#                                              installer/macos/THIRD-PARTY-NOTICES.txt
#   <out>/<language>.lproj/conclusion.html     done, and where the log is
#   <out>/<language>.lproj/Localizable.strings CHOICE_* (the choices)
#
#   installer/macos/pkg-resources.sh <out folder>
#
# Needs only bash, sed and awk: tests/macos-installer.test.sh runs it anywhere.
set -euo pipefail

[ $# -eq 1 ] || { printf 'usage: pkg-resources.sh <out folder>\n' >&2; exit 2; }
out=$1
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
langs=$(sed -n "s/^LANGS='\(.*\)'\$/\1/p" "$here/install.sh")
[ -n "$langs" ] || { printf 'pkg-resources.sh: no LANGS in install.sh\n' >&2; exit 1; }

# t <language> <key> [value]: a text of languages.txt, line breaks as they are.
t() {
    local lang=$1
    shift
    HIKARI_INSTALLER_LANG=$lang /bin/bash "$here/install.sh" text "$@"
}
html_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'; }
# html <title>: stdin, paragraphs split at empty lines, as a page.
html() {
    printf '<!DOCTYPE html>\n<html><head><meta charset="utf-8"><title>%s</title></head>\n' "$1"
    printf '<body style="font-family: -apple-system, sans-serif; font-size: 13px">\n'
    html_escape | awk 'BEGIN { RS = "" } { gsub(/\n/, "<br>"); print "<p>" $0 "</p>" }'
    printf '</body></html>\n'
}
# strings_value: stdin as the inside of a "..." of a .strings file.
strings_value() { sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | awk 'NR > 1 { printf "\\n" } { printf "%s", $0 }'; }

for lang in $langs; do
    dir="$out/$lang.lproj"
    mkdir -p "$dir"
    t "$lang" welcome | html hikari >"$dir/welcome.html"
    # shellcheck disable=SC2088 # shown to the user with ~, as install.sh does.
    { t "$lang" 'done'; printf '\n\n'; t "$lang" see_log '~/Library/Logs/hikari-installer.log'; } | html hikari >"$dir/conclusion.html"
    { cat "$here/../../LICENSE"; printf '\n\n'; cat "$here/THIRD-PARTY-NOTICES.txt"; } >"$dir/license.txt"
    {
        for key in CHOICE_UOSC_DESC CHOICE_SUJI_DESC CHOICE_VIDEOS CHOICE_VIDEOS_DESC; do
            lower=$(printf '%s' "$key" | tr '[:upper:]' '[:lower:]')
            printf '"%s" = "%s";\n' "$key" "$(t "$lang" "$lower" | strings_value)"
        done
    } >"$dir/Localizable.strings"
done
