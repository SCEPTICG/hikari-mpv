#!/usr/bin/env bash
# Downloads the Windows installer that GitHub Actions built for a tag into
# dist/, to be signed with tools/sign-installer.sh. It uploads nothing.
#
#   tools/fetch-installer.sh vX.Y.Z
#   tools/fetch-installer.sh preview
#
# It takes the artifact hikari-setup of the newest successful run of
# .github/workflows/installer.yml for that tag, on the commit the local tag
# points to (push the tag and wait for the run first), checks the artifact's
# SHA256 against the one GitHub gives for it (and stops when GitHub gives
# none), and leaves dist/hikari-setup-X.Y.Z.exe (dist/hikari-setup-preview.exe
# for preview), with dist/<installer>.fetched next to it: its SHA256, the run,
# the commit and the tag. tools/sign-installer.sh only signs an installer that
# matches that note, so a local build is never signed by mistake.
#
# The token: one that can read the repository's Actions (fine-grained:
# Actions, read). Read from the file GITHUB_TOKEN_FILE names (readable only by
# you), or asked for without echo; never from the command line or the
# environment. It is only sent to api.github.com, in a header, never on the
# command line of curl. Needs: git, curl, python3, unzip, a SHA256 tool.
set -euo pipefail

die() { printf 'fetch-installer: %s\n' "$*" >&2; exit 1; }

readonly API='https://api.github.com/repos/SCEPTICG/hikari-mpv'
readonly WORKFLOW='installer.yml'

tag="${1:-}"
[[ $# -eq 1 ]] || die "usage: tools/fetch-installer.sh vX.Y.Z | preview"
if [[ "$tag" == preview ]]; then exe_name='hikari-setup-preview.exe'
elif [[ "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then exe_name="hikari-setup-${tag#v}.exe"
else die "the tag must look like vX.Y.Z (e.g. v0.1.0) or be preview, not '$tag'"
fi
if [[ -n "${GITHUB_TOKEN_FILE:-}" ]]; then
    [[ -f "$GITHUB_TOKEN_FILE" && -r "$GITHUB_TOKEN_FILE" ]] || die "GITHUB_TOKEN_FILE: cannot read that file"
    # Only a warning: the token still works, but others on this machine may read it.
    mode="$(stat -c '%a' -- "$GITHUB_TOKEN_FILE" 2>/dev/null || stat -f '%Lp' -- "$GITHUB_TOKEN_FILE" 2>/dev/null || true)"
    if [[ "$mode" =~ ^[0-7]+$ ]] && (( 8#$mode & 8#077 )); then
        printf 'fetch-installer: warning: GITHUB_TOKEN_FILE can be read by others (mode %s); chmod 600 it\n' "$mode" >&2
    fi
    IFS= read -r token <"$GITHUB_TOKEN_FILE" || [[ -n "${token:-}" ]] || die "GITHUB_TOKEN_FILE: the file is empty"
else
    [[ -t 0 ]] || die "set GITHUB_TOKEN_FILE to a file with a token that can read the repository's Actions"
    printf 'Token that can read the Actions of SCEPTICG/hikari-mpv (not shown): ' >&2
    IFS= read -rs token || true
    printf '\n' >&2
fi
token="${token//[[:space:]]/}"
[[ -n "$token" ]] || die "no token"
for tool in git curl python3 unzip; do command -v "$tool" >/dev/null 2>&1 || die "$tool not found"; done
if command -v sha256sum >/dev/null 2>&1; then sha256() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
else die "no sha256sum or shasum found"
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"
commit="$(git rev-parse -q --verify "refs/tags/$tag^{commit}")" || die "no local tag $tag"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# api <path> <output>: a GET on the API with the token in a header read from a
# file descriptor (printf is a builtin: the token is in no process's arguments).
api() {
    curl -q -fsS --proto '=https' --max-time 60 -H @<(printf 'Authorization: Bearer %s\n' "$token") \
        -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' -o "$2" "$API/$1"
}

api "actions/workflows/$WORKFLOW/runs?event=push&status=success&head_sha=$commit&per_page=20" "$tmp/runs.json" ||
    die "could not list the runs of $WORKFLOW"
run_id="$(python3 -I - "$tmp/runs.json" "$commit" "$tag" <<'EOF'
import json, sys
runs = json.load(open(sys.argv[1]))['workflow_runs']
# The run of the tag itself (a branch run of the same commit builds a preview).
ok = [r for r in runs if r['head_sha'] == sys.argv[2] and r['head_branch'] == sys.argv[3] and r['conclusion'] == 'success']
ok.sort(key=lambda r: r['created_at'], reverse=True)
print(ok[0]['id'] if ok else '')
EOF
)"
[[ "$run_id" =~ ^[0-9]+$ ]] || die "no successful run of $WORKFLOW for $tag on $commit yet (push the tag and wait for it)"

api "actions/runs/$run_id/artifacts?name=hikari-setup" "$tmp/artifacts.json" || die "could not list the artifacts of run $run_id"
read -r artifact_id artifact_digest < <(python3 -I - "$tmp/artifacts.json" <<'EOF'
import json, sys
arts = [a for a in json.load(open(sys.argv[1]))['artifacts'] if a['name'] == 'hikari-setup' and not a['expired']]
if len(arts) != 1:
    print('- -')
else:
    print(arts[0]['id'], (arts[0].get('digest') or '-'))
EOF
)
[[ "$artifact_id" =~ ^[0-9]+$ ]] || die "run $run_id has no (unexpired) hikari-setup artifact"

# The download answers with a redirect to another host: curl follows it
# without the Authorization header (it only sends it to the host it was given).
curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 600 \
        -H @<(printf 'Authorization: Bearer %s\n' "$token") -H 'Accept: application/vnd.github+json' \
        -o "$tmp/hikari-setup.zip" "$API/actions/artifacts/$artifact_id/zip" ||
    die "could not download artifact $artifact_id (does the token have Actions: read?)"
[[ "$artifact_digest" =~ ^sha256:[0-9a-f]{64}$ ]] || die "GitHub gives no SHA256 for artifact $artifact_id: not taken"
[[ "$(sha256 "$tmp/hikari-setup.zip")" == "${artifact_digest#sha256:}" ]] || die "artifact $artifact_id does not match its SHA256"

mkdir -p "$tmp/x"
unzip -q "$tmp/hikari-setup.zip" -d "$tmp/x"
found="$(cd "$tmp/x" && find . -type f | sed 's|^\./||')"
[[ "$found" == "$exe_name" ]] || die "the artifact holds '$found', not $exe_name"
mkdir -p dist
rm -f "dist/$exe_name" "dist/$exe_name.minisig" "dist/$exe_name.fetched"
mv "$tmp/x/$exe_name" "dist/$exe_name"
exe_sha="$(sha256 "dist/$exe_name")"
printf 'sha256=%s\nrun=%s\ncommit=%s\ntag=%s\n' "$exe_sha" "$run_id" "$commit" "$tag" >"dist/$exe_name.fetched"
printf 'dist/%s  %s\n(run %s of %s, commit %s). Next: tools/sign-installer.sh %s\n' \
    "$exe_name" "$exe_sha" "$run_id" "$WORKFLOW" "$commit" "$tag"
