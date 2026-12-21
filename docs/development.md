---
title: "hikari development: tests and releases"
description: "How to run hikari's tests and how a release of the mpv theme is made."
---

# Development

How to run the tests and how a hikari release is made. For what hikari is and how to install it, see the [home page](index.md).

## Tests

From the repository root:

```
for f in tests/test_*.lua; do lua "$f"; done
pwsh -NoProfile -File tests/install.Tests.ps1
bash tests/install.test.sh
bash tests/make-release.test.sh
```

The Lua tests (`test_confs`, `test_i18n`, `test_language`, `test_media_language`, `test_palettes`, `test_release`, `test_resume`, `test_screenshots`, `test_skip`, `test_speed`, `test_sublines`, `test_subs`, `test_title`, `test_update`, `test_upscale`) load each script with a small stand-in for mpv's API (`tests/mock_mp.lua`); they need Lua 5.1 or LuaJIT, as mpv uses. When `lua` is there, both installer test files also check that the installers write `hikari-language.conf` byte for byte as `hikari-language.lua` does, and read locale names with the same rules as `hikari-i18n.lua`.

The installer tests need PowerShell 7 (on any system, no Pester) and simulate Windows folders, so they run on Linux too; they do not download anything. Some of them start a new `pwsh` and run the installer through `iex`, as a user would, to check that it neither exits nor leaves anything behind in the session. `tests/install.test.sh` tests `install/hikari.sh` with fake home folders and fake downloads (no network, no real config), including a copy of a real Mac config, the keyboard menus and the progress bars and spinners of the summary (through a pseudo-terminal, checking what the screen shows at the end), and runs without a terminal (no escape sequence in the output); it needs `python3`. It runs the installer with the same `bash` that runs it, so run it also with a `bash` 3.2 (the one of macOS) to check the installer there: `/path/to/bash-3.2/bash tests/install.test.sh`. `tests/make-release.test.sh` builds a release in a throw-away copy of the repository and installs hikari from it, through `iex` and through `bash -s` as `curl ... | bash` does. To test the move from sosc, both installer test files also run the real installer of sosc 0.3.0, taken from the `v0.3.0` tag with `git` (skipped in a copy without that tag), and then install and uninstall hikari over it.

Optional settings for the test scripts: `HIKARI_TEST_LUA` names the Lua 5.1 or LuaJIT the installer tests compare with (default `lua`; e.g. `HIKARI_TEST_LUA=luajit`), `HIKARI_TEST_BASH` the bash that runs `hikari.sh` in `tests/install.test.sh` and `tests/make-release.test.sh` (default: the one running the test), and `PWSH` the PowerShell 7 of `tests/make-release.test.sh` and `tools/make-release.sh` (default: `pwsh` in `PATH`, then `~/.local/opt/powershell/pwsh`). A part that cannot run says `skip` and why: the language comparison without Lua, the sosc migration without git or the `v0.3.0` tag.

## Continuous integration

GitHub runs the tests on every push to any branch (except `gh-pages`) and on every pull request (`.github/workflows/ci.yml`), with read-only access and no secrets:

| Job | Where | What |
| --- | --- | --- |
| Lua | Ubuntu, Lua 5.1 and LuaJIT | `tests/test_*.lua` |
| hikari.sh | Ubuntu (bash 5) and macOS (its own `/bin/bash` 3.2) | `tests/install.test.sh`, with Lua 5.1 on Ubuntu and LuaJIT on macOS |
| ShellCheck | Ubuntu | `shellcheck install/hikari.sh tools/make-release.sh`, and the scripts of the AUR package |
| hikari.ps1 | Windows (PowerShell 7 and Windows PowerShell 5.1), Ubuntu (PowerShell 7) | `tests/install.Tests.ps1` |
| make-release.sh | Ubuntu, PowerShell 7 | `tests/make-release.test.sh` |
| Website | Ubuntu | `mkdocs build --strict` with the versions of `docs/requirements.txt` |
| AUR package | Arch Linux (`archlinux:latest` container) | `tests/aur.test.sh` (see [AUR package](#aur-package)) |

The Windows runners of GitHub run as administrator. As administrator the installer, on purpose, takes with `-Yes` only folders under Program Files or ProgramData, and asks before going on without `-Yes`; the tests do not weaken that. When they run elevated they put their folders under `%ProgramData%` instead of `%TEMP%` and answer that question, so on Windows the CI tests the elevated code of the installer, and one more case checks that a folder in the user's `%TEMP%` is refused (skipped when not elevated). The code for a normal user is the one tested on Ubuntu and on a development machine.

On Windows the language comparison is skipped (no Lua there). Windows PowerShell 5.1, the version built into Windows, is tested as well and counts like the others (`experimental: false` in `ci.yml`): a failure there makes the run fail.

The workflows only use actions pinned to a full commit SHA, with the version in a comment. To move one to a newer version, look up the commit of the new tag (for an annotated tag, the commit it points to, not the tag object) and change both the SHA and the comment. Check the workflows with [actionlint](https://github.com/rhysd/actionlint) before committing: `actionlint .github/workflows/*.yml`.

`.gitattributes` checks out every text file with LF, also on Windows: the tests compare files byte for byte and look for whole marker lines.

## Website

The website is built from `docs/`, `overrides/` and `mkdocs.yml` with MkDocs Material, at the versions of `docs/requirements.txt`. To see it locally, install those in a virtual environment outside the repository (inside it, the new folder would make the work tree unclean for `tools/make-release.sh`) and run `mkdocs serve`:

```
python3 -m venv ~/.venvs/hikari-docs
~/.venvs/hikari-docs/bin/pip install -r docs/requirements.txt
~/.venvs/hikari-docs/bin/mkdocs serve
```

It publishes itself: every push to `main` that changes `docs/`, `overrides/` or `mkdocs.yml` runs `.github/workflows/docs.yml`, which builds it with `mkdocs build --strict` and deploys it to GitHub Pages (Settings, Pages, Source: **GitHub Actions**). It can also be started by hand from the Actions tab (*Website*, *Run workflow*). Only one deployment runs at a time.

As a fallback, if the workflow cannot run, `mkdocs gh-deploy` still builds and pushes the site to the `gh-pages` branch, but GitHub only serves that branch after switching Pages back to *Deploy from a branch*; switch it back to GitHub Actions afterwards.

## Forgejo

The repository lives on Forgejo and is mirrored to GitHub, where the workflows run. Forgejo Actions can also read `.github/workflows/`, but these workflows are meant for GitHub (GitHub Pages, macOS and Windows runners) and are not used on Forgejo. If Actions is enabled for the repository there, turn it off in the repository settings so that no jobs wait in its queue.

## Script options

The `script-opts/hikari-*.conf` files are kept on update, so whatever they say stays in every install that has them. Ship only `enabled=yes` as an active line and every other option commented out with the script's own default (`#font_size=18`, no space after the `#`; explanations start with `# `), so a later change of a default reaches updated installs. `tests/test_confs.lua` checks that every `#key=value` line names an option of the script's `opts` table with its default, and that every option of the table is in the file.

Never remove a key from a script's `opts` table: a kept conf that still has the line makes `mp.options` log an "unknown key" warning at every start. To rename an option, keep the old key in the table, read as an alias of the new one or ignored.

## Translations

Every text hikari shows in mpv lives in `portable_config/script-modules/hikari-i18n.lua`, one entry per text with all 13 languages side by side (`en` is required, the others fall back to it). Scripts get them with `i18n.t('key', {name = value})`; placeholders are `{name}`. `tests/test_i18n.lua` checks that every text has every language (except the few title labels that use the English form on purpose), keeps the placeholders of the English text, and that button tooltips have no `,` or `?`. The module is loaded with the same few lines at the top of every script (single-file mpv scripts get no mpv folder in Lua's `package.path`); the tests check that all of them are identical.

## Making a release

The one-line installs download `https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.ps1` and `.../hikari.sh`, which only works when every step below is done. For a release `v0.1.0`:

1. Commit everything and tag that commit. The tag must exist before building and point to the current commit, or the script refuses:

   ```
   git tag v0.1.0
   tools/make-release.sh v0.1.0
   ```

   It needs a clean work tree and builds, from that commit, `dist/hikari.zip` (`portable_config/`, `LICENSE`, `README.md`), `dist/hikari.ps1` (the installer with the version, the URL `https://github.com/SCEPTICG/hikari-mpv/releases/download/v0.1.0/hikari.zip` and that zip's SHA256 filled in), `dist/hikari.sh` (the macOS and Linux installer, with the same three values) and `dist/SHA256SUMS`. It uploads nothing; `dist/` is not tracked.

2. Push the tag (`git push origin v0.1.0`) and wait until `v0.1.0` shows up in GitHub's tag list before the next step.

3. On GitHub, create the release **from that existing tag** (choose `v0.1.0` in the tag list; do not let GitHub create a new tag, which would point to the tip of the default branch instead of the commit the files were built from).

4. Attach `dist/hikari.ps1`, `dist/hikari.sh`, `dist/hikari.zip` and `dist/SHA256SUMS` with exactly those names: `hikari.ps1` and `hikari.sh` look for `hikari.zip` under that tag, and the install lines look for `hikari.ps1` and `hikari.sh`.

5. Publish it as the **Latest** release: not a draft and not a pre-release. `releases/latest/download/...` only sees the release marked Latest.

6. Right after, update the AUR package: `tools/update-aur.sh v0.1.0`, commit, and push it to the AUR as `packaging/aur/README.md` says (see [AUR package](#aur-package)). hikari tells AUR users about the new version as soon as it is the Latest release.

To try it before it becomes the Latest release, publish it first as a pre-release (a draft cannot be downloaded) and use the fixed address of its files, which works for any published release; then mark it Latest:

```
irm https://github.com/SCEPTICG/hikari-mpv/releases/download/v0.1.0/hikari.ps1 | iex
```


## AUR package

`packaging/aur` holds the files of the Arch Linux package `hikari-mpv` (`PKGBUILD`, `.SRCINFO`, the `hikari` command and `hikari-mpv.install`); its `README.md` says how they work and how to publish them on the AUR. A package cannot write in a home folder, so it installs hikari in `/usr/share/hikari-mpv`, and the `hikari` command runs `install/hikari.sh` from there with `HIKARI_PACKAGE=aur` and `HIKARI_PACKAGE_VERSION=X.Y.Z`: the installer takes that version as its own and writes `hikari_install=aur` in the record, and `hikari-update.lua` then says to update with the package manager. Only a copy of the repository takes those two variables (a release or preview build ignores them), and anything but `aur` with a plain `X.Y.Z` stops the installer (exit 2). uosc and thumbfast are downloaded by the installer, as in every other install.

After a release, once its tag is on GitHub, `tools/update-aur.sh vX.Y.Z` downloads the tarball of the tag and writes its version and SHA256 in `PKGBUILD` and `.SRCINFO`; commit that before publishing the package. `tests/aur.test.sh` checks the package on a throw-away Arch Linux, as root (it installs packages and adds a user): `.SRCINFO` against `makepkg --printsrcinfo`, the SHA256 against the published tarball, a build of the current commit with `makepkg` and `namcap`, then installs it and runs `hikari --yes`, `--version` and `--uninstall --yes` as a normal user. The CI runs it in an `archlinux:latest` container; by hand, from the root of a normal clone (not a git worktree, whose `.git` points outside the mounted folder): `docker run --rm -v "$PWD":/src:ro archlinux:latest bash /src/tests/aur.test.sh`.

## Preview builds

To try the `dev` branch on real machines before a release, there is a test channel: a GitHub **pre-release** under the moving tag `preview`, with the same four files as a release and the same SHA256 check. It is for testing only; it is not on the public install pages.

```
irm https://github.com/SCEPTICG/hikari-mpv/releases/download/preview/hikari.ps1 | iex
curl -fsSL https://github.com/SCEPTICG/hikari-mpv/releases/download/preview/hikari.sh | bash
```

The version written in the installers is the release the build is made on, `+dev.` and the short hash of the commit (e.g. `0.10.0+dev.d5af920`), so `hikari-installed.txt` tells which build is installed. That release is the highest `vX.Y.Z` tag among the ancestors of the commit; without one, `tools/make-release.sh preview` refuses. The installers say it when they start: `Preview build (0.10.0+dev.d5af920). To go back to the stable version:` and the usual install line, and `--version` / `-Version` shows it as `a test build of 0.10.0`, compared with the installer by that release. As in semver build metadata, `hikari-update.lua` takes the build as `0.10.0`: it tells about any newer release, not about 0.10.0 itself. Builds made before this said `preview-` and the hash (e.g. `preview-ffebb37`); the installers still show those, and `hikari-update.lua` does not look for updates on them (as with a copy of the repository, `dev`). To go back, run the normal install line: the stable version installs over a preview (there is no version check), removes the hikari files the preview had and it does not, and keeps the palette, subtitle, upscaling and language choices.

To publish a new preview build:

1. Merge the work into `dev` and check it out, with a clean work tree.

2. Move the tag to that commit and build. The tag must point to the current commit, or the script refuses; the release tags must be there too (`git fetch --tags`), as the build is named after the newest one it is made on:

   ```
   git tag -f preview
   tools/make-release.sh preview
   ```

   It checks and builds the same files as for a release, with `https://github.com/SCEPTICG/hikari-mpv/releases/download/preview/hikari.zip` as the address of the zip.

3. Push the moved tag (`git push -f origin preview`) and wait until GitHub (through the mirror) has `preview` on the new commit.

4. On GitHub, delete the previous `preview` release (its files would otherwise stay attached), then create it again **from the existing tag** `preview`, attach `dist/hikari.ps1`, `dist/hikari.sh`, `dist/hikari.zip` and `dist/SHA256SUMS` with those names, and publish it as a **pre-release**. Never mark it Latest: `releases/latest` must keep pointing at the stable version.
