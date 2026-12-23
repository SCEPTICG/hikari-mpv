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
bash tests/macos-installer.test.sh
bash tests/deb.test.sh
```

The Lua tests (`test_confs`, `test_i18n`, `test_language`, `test_media_language`, `test_notice`, `test_options`, `test_palettes`, `test_release`, `test_resume`, `test_screenshots`, `test_skip`, `test_speed`, `test_sublines`, `test_subs`, `test_title`, `test_update`, `test_upscale`) load each script with a small stand-in for mpv's API (`tests/mock_mp.lua`); they need Lua 5.1 or LuaJIT, as mpv uses. When `lua` is there, both installer test files also check that the installers write `hikari-language.conf` byte for byte as `hikari-language.lua` does, and read locale names with the same rules as `hikari-i18n.lua`.

The installer tests need PowerShell 7 (on any system, no Pester) and simulate Windows folders, so they run on Linux too; they do not download anything. Some of them start a new `pwsh` and run the installer through `iex`, as a user would, to check that it neither exits nor leaves anything behind in the session. `tests/install.test.sh` tests `install/hikari.sh` with fake home folders and fake downloads (no network, no real config), including a copy of a real Mac config, the keyboard menus and the progress bars and spinners of the summary (through a pseudo-terminal, checking what the screen shows at the end), and runs without a terminal (no escape sequence in the output); it needs `python3`. It runs the installer with the same `bash` that runs it, so run it also with a `bash` 3.2 (the one of macOS) to check the installer there: `/path/to/bash-3.2/bash tests/install.test.sh`. `tests/make-release.test.sh` builds a release in a throw-away copy of the repository and installs hikari from it, through `iex` and through `bash -s` as `curl ... | bash` does. To test the move from sosc, both installer test files also run the real installer of sosc 0.3.0, taken from the `v0.3.0` tag with `git` (skipped in a copy without that tag), and then install and uninstall hikari over it. `tests/deb.test.sh` builds the Debian package in a throw-away repository and needs `dpkg-deb` (see [Debian package](#debian-package)).

Optional settings for the test scripts: `HIKARI_TEST_LUA` names the Lua 5.1 or LuaJIT the installer tests compare with (default `lua`; e.g. `HIKARI_TEST_LUA=luajit`), `HIKARI_TEST_BASH` the bash that runs `hikari.sh` in `tests/install.test.sh` and `tests/make-release.test.sh` (default: the one running the test), and `PWSH` the PowerShell 7 of `tests/make-release.test.sh` and `tools/make-release.sh` (default: `pwsh` in `PATH`, then `~/.local/opt/powershell/pwsh`). A part that cannot run says `skip` and why: the language comparison without Lua, the sosc migration without git or the `v0.3.0` tag.

## Continuous integration

GitHub runs the tests on every push to any branch (except `gh-pages`) and on every pull request (`.github/workflows/ci.yml`), with read-only access and no secrets:

| Job | Where | What |
| --- | --- | --- |
| Lua | Ubuntu, Lua 5.1 and LuaJIT | `tests/test_*.lua` |
| hikari.sh | Ubuntu (bash 5) | `tests/install.test.sh`, with Lua 5.1; on a Mac, see [Tests on a Mac](#tests-on-a-mac) |
| ShellCheck | Ubuntu | `shellcheck install/hikari.sh tools/*.sh installer/macos/install.sh installer/macos/pkg-resources.sh installer/macos/postinstall tests/macos-installer.test.sh`, and the scripts of the AUR and Debian packages |
| selene (Lua) | Ubuntu | `tests/test_lint.py` and `tools/lint.py lua` (see [Static analysis](#static-analysis)) |
| PSScriptAnalyzer (PowerShell) | Ubuntu, PowerShell 7 | `tools/lint.py powershell` |
| hikari.ps1 | Windows (PowerShell 7 and Windows PowerShell 5.1), Ubuntu (PowerShell 7) | `tests/install.Tests.ps1` |
| make-release.sh | Ubuntu, PowerShell 7 | `tests/make-release.test.sh` |
| macOS installer | Ubuntu (bash 5) | `tests/macos-installer.test.sh`; on a Mac, see [Tests on a Mac](#tests-on-a-mac) |
| Website | Ubuntu | `mkdocs build --strict` with the versions of `docs/requirements.txt` |
| AUR package | Arch Linux (`archlinux:latest` container) | `tests/aur.test.sh` (see [AUR package](#aur-package)) |
| Debian package | Ubuntu, and `debian:13` and `ubuntu:24.04` containers | `tests/deb.test.sh`, `lintian`, and `tests/deb-install.test.sh` in both containers (see [Debian package](#debian-package)) |

The Windows runners of GitHub run as administrator. As administrator the installer, on purpose, takes with `-Yes` only folders under Program Files or ProgramData, and asks before going on without `-Yes`; the tests do not weaken that. When they run elevated they put their folders under `%ProgramData%` instead of `%TEMP%` and answer that question, so on Windows the CI tests the elevated code of the installer, and one more case checks that a folder in the user's `%TEMP%` is refused (skipped when not elevated). The code for a normal user is the one tested on Ubuntu and on a development machine.

On Windows the language comparison is skipped (no Lua there). Windows PowerShell 5.1, the version built into Windows, is tested as well and counts like the others (`experimental: false` in `ci.yml`): a failure there makes the run fail.

The Windows installer has a workflow of its own, `.github/workflows/installer.yml` (see [Windows installer](#windows-installer)): it builds the installer on Ubuntu and tests it on Windows (`tests/installer.windows.ps1`) for every release tag, for the `preview` tag, and on any branch where the installer, `hikari.ps1`, `make-release.sh` or `portable_config/` change. Read-only too, with no cache.

The workflows only use actions pinned to a full commit SHA, with the version in a comment. To move one to a newer version, look up the commit of the new tag (for an annotated tag, the commit it points to, not the tag object) and change both the SHA and the comment. Check the workflows with [actionlint](https://github.com/rhysd/actionlint) before committing: `actionlint .github/workflows/*.yml`.

`.gitattributes` checks out every text file with LF, also on Windows: the tests compare files byte for byte and look for whole marker lines.

## Tests on a Mac

Nothing runs on macOS on GitHub: its macOS machines are scarce, and the jobs got cancelled after waiting for one. The tests that need a Mac are run by hand, before building the macOS installer of a release or a preview (or after changing `install/hikari.sh` or `installer/macos/`):

```
brew install luajit        # only the first time
tools/test-macos.sh
```

It runs `tests/install.test.sh` and `tests/macos-installer.test.sh` with the `/bin/bash` of macOS (3.2), the one users have; compiles `default-app.js` and the dialogs with `osacompile` and runs `default-app.js` with `--check` on QuickTime Player; and builds a package from `installer/macos/distribution.xml` and the pages, with a script that only prints. Everything shows on the screen, with a summary at the end that repeats what failed, and the whole output stays in the folder it names. It installs nothing and changes no setting and no default app. The exit code is 0 only when everything passes.

## Static analysis

Two analyzers read the code without running it: [selene](https://kampfkarren.github.io/selene/) every `.lua` file, tests included, and [PSScriptAnalyzer](https://learn.microsoft.com/powershell/utility-modules/psscriptanalyzer/overview) every `.ps1`, `.psm1` and `.psd1`. (ShellCheck does the same for the shell scripts, in its own job.) On a pull request each finding shows on its line in **Files changed**. GitHub only shows the first ten errors and ten warnings of each step there; the log of the job has them all. No finding is pending in the code, so whatever shows up comes from the change.

To run them, from the repository root:

```
python3 tools/lint.py lua
python3 tools/lint.py powershell
python3 tests/test_lint.py
```

The first needs `selene` in `PATH` (or its path in `SELENE`): the `selene-light` file for your system from [its releases](https://github.com/Kampfkarren/selene/releases), or `cargo install selene --locked --no-default-features`. The second needs PowerShell 7 (`pwsh` in `PATH`, or its path in `PWSH`) and the module: `Install-Module PSScriptAnalyzer -Scope CurrentUser`. Use the versions of `.github/workflows/ci.yml`; other versions may find other things. The last one tests `tools/lint.py` itself and needs neither.

Do not run the tests or the analyzers on a stranger's branch without reading it first: they run code of that branch (the tests, `tools/lint.py`, the settings files) as you, on your computer. On GitHub it runs on a throw-away machine, with no secrets.

An **error** makes the run fail (exit code 1); a **warning** is only shown. Exit code 2 means that the analyzer could not do its work. What is an error is decided in one place for each language:

| | Errors or warnings | Rules not checked, and options |
| --- | --- | --- |
| Lua | `[lints]` in `selene.toml` (`deny`, `warn`, `allow`) | the same file |
| PowerShell | `$StopRules` in `tools/lint-powershell.ps1` | `PSScriptAnalyzerSettings.psd1` |

`selene-mpv.yml` tells selene what mpv adds to Lua. If a script uses a function of `mp` that is not there, add it, instead of silencing the finding. What comes from `require` (`mp.utils`, `mp.msg`, `mp.options`, `mp.input`) selene does not check: a misspelled `utils.join_pth` gives no finding, only the tests or mpv find it.

When a finding is wrong or the code is like that on purpose, silence it where it is, with the reason. In Lua, a comment on the line before; it covers the whole statement (or function) that follows:

```lua
-- Lua 5.2 and later moved unpack into table.
-- selene: allow(incorrect_standard_library_use)
local unpack = table.unpack or unpack
```

In PowerShell, an attribute before the `param` of the function (or of the file, to cover all of it), with the rule and, if it is about one parameter or variable, its name:

```powershell
function Show-Example {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Path',
        Justification = 'The caller always passes a path; this one does not need it.')]
    param([string]$Path)
}
```

Turn a rule off for everything only when it does not fit the project at all, and write why next to it.

## Website

The website is built from `docs/`, `overrides/` and `mkdocs.yml` with MkDocs Material, at the versions of `docs/requirements.txt`. To see it locally, install those in a virtual environment outside the repository (inside it, the new folder would make the work tree unclean for `tools/make-release.sh`) and run `mkdocs serve`:

```
python3 -m venv ~/.venvs/hikari-docs
~/.venvs/hikari-docs/bin/pip install -r docs/requirements.txt
~/.venvs/hikari-docs/bin/mkdocs serve
```

It publishes itself: every push to `main` that changes `docs/`, `overrides/` or `mkdocs.yml` runs `.github/workflows/docs.yml`, which builds it with `mkdocs build --strict` and deploys it to GitHub Pages (Settings, Pages, Source: **GitHub Actions**). It can also be started by hand from the Actions tab (*Website*, *Run workflow*). Only one deployment runs at a time.

As a fallback, if the workflow cannot run, `mkdocs gh-deploy` still builds and pushes the site to the `gh-pages` branch, but GitHub only serves that branch after switching Pages back to *Deploy from a branch*; switch it back to GitHub Actions afterwards.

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

3. Wait for the *Windows installer* run of the tag to pass, then download and sign its installer (see [Windows installer](#windows-installer)):

   ```
   tools/fetch-installer.sh v0.1.0
   tools/sign-installer.sh v0.1.0
   ```

   This leaves `dist/hikari-setup-0.1.0.exe` and `dist/hikari-setup-0.1.0.exe.minisig`.

   Then, on the Mac, at the same commit with the same tag, run the tests (see [Tests on a Mac](#tests-on-a-mac)) and, if they pass, build the macOS installer (see [macOS installer](#macos-installer)); copy the package with its `.built` note into `dist/` of the machine that signs, and sign it there:

   ```
   tools/test-macos.sh                          # on the Mac
   tools/build-macos-installer.sh v0.1.0        # on the Mac
   tools/sign-installer.sh v0.1.0 macos         # where the key is
   ```

   This leaves `dist/hikari-setup-0.1.0-macos.pkg` and its `.minisig`.

   Last, on a Debian or Ubuntu with the key, build and sign the Debian package (see [Debian package](#debian-package)):

   ```
   tools/build-deb.sh v0.1.0
   tools/sign-installer.sh v0.1.0 deb
   ```

   This leaves `dist/hikari-mpv.deb` and its `.minisig`, and adds the package to `dist/SHA256SUMS`. It builds the files of step 1 again, the same ones. Running `tools/make-release.sh` after it deletes the package: build it again then.

4. On GitHub, create the release **from that existing tag** (choose `v0.1.0` in the tag list; do not let GitHub create a new tag, which would point to the tip of the default branch instead of the commit the files were built from).

5. Attach `dist/hikari.ps1`, `dist/hikari.sh`, `dist/hikari.zip` and `dist/SHA256SUMS` with exactly those names, `dist/hikari-setup-0.1.0.exe` and `dist/hikari-setup-0.1.0.exe.minisig`, `dist/hikari-setup-0.1.0-macos.pkg` with its `.minisig`, and `dist/hikari-mpv.deb` with its `.minisig`: `hikari.ps1` and `hikari.sh` look for `hikari.zip` under that tag, the install lines look for `hikari.ps1` and `hikari.sh`, and *Update now* looks for `hikari-setup-<version>.exe` and its `.minisig` under `v<version>`. `hikari-mpv.deb` has the same name in every release, so `releases/latest/download/hikari-mpv.deb` is always the newest.

6. Publish it as the **Latest** release: not a draft and not a pre-release. `releases/latest/download/...` only sees the release marked Latest. The installer must be attached before: as soon as the release is Latest, hikari installed with the Windows installer offers *Update now*, which downloads it.

6. Right after, update the AUR package: `tools/update-aur.sh v0.1.0`, commit, and push it to the AUR as `packaging/aur/README.md` says (see [AUR package](#aur-package)). hikari tells AUR users about the new version as soon as it is the Latest release.

To try it before it becomes the Latest release, publish it first as a pre-release (a draft cannot be downloaded) and use the fixed address of its files, which works for any published release; then mark it Latest:

```
irm https://github.com/SCEPTICG/hikari-mpv/releases/download/v0.1.0/hikari.ps1 | iex
```


## AUR package

`packaging/aur` holds the files of the Arch Linux package `hikari-mpv` (`PKGBUILD`, `.SRCINFO`, the `hikari` command and `hikari-mpv.install`); its `README.md` says how they work and how to publish them on the AUR. A package cannot write in a home folder, so it installs hikari in `/usr/share/hikari-mpv`, and the `hikari` command runs `install/hikari.sh` from there with `HIKARI_PACKAGE=aur` and `HIKARI_PACKAGE_VERSION=X.Y.Z`: the installer takes that version as its own and writes `hikari_install=aur` in the record, and `hikari-update.lua` then says to update with the package manager. Only a copy of the repository takes those two variables (a release or preview build ignores them), and anything but `aur` with a plain `X.Y.Z`, or `deb` (see [Debian package](#debian-package)), stops the installer (exit 2). uosc and thumbfast are downloaded by the installer, as in every other install.

After a release, once its tag is on GitHub, `tools/update-aur.sh vX.Y.Z` downloads the tarball of the tag and writes its version and SHA256 in `PKGBUILD` and `.SRCINFO`; commit that before publishing the package. `tests/aur.test.sh` checks the package on a throw-away Arch Linux, as root (it installs packages and adds a user): `.SRCINFO` against `makepkg --printsrcinfo`, the SHA256 against the published tarball, a build of the current commit with `makepkg` and `namcap`, then installs it and runs `hikari --yes`, `--version` and `--uninstall --yes` as a normal user. The CI runs it in an `archlinux:latest` container; by hand, from the root of a normal clone (not a git worktree, whose `.git` points outside the mounted folder): `docker run --rm -v "$PWD":/src:ro archlinux:latest bash /src/tests/aur.test.sh`.

## Debian package

`tools/build-deb.sh vX.Y.Z` (or `preview`) builds `dist/hikari-mpv.deb`, the package `hikari-mpv` for Debian, Ubuntu and the distributions based on them. As the AUR package, it installs hikari in `/usr/share/hikari-mpv` and adds the `hikari` command, which runs `install/hikari.sh` from there as the user, with `HIKARI_PACKAGE=deb` and `HIKARI_PACKAGE_VERSION`; uosc or suji, thumbfast and Anime4K are downloaded by the installer. It is the command of the AUR package, `packaging/aur/hikari`, with the lines that name its package changed while building: if one of those lines changes, the build stops until `tools/build-deb.sh` knows the new one. `packaging/deb` has the control file and two scripts that only print a message: `postinst` (run `hikari`) and `prerm` (hikari stays in the mpv folders, and how to take it out). They never touch a home folder.

It runs `tools/make-release.sh` with the same tag first, so the same checks apply, and takes every file from that commit. The same commit gives the same file: its dates are the commit's, everything belongs to root, and the modes are 644 and 755. It needs `dpkg-deb`, so it runs on Debian or Ubuntu, and PowerShell 7 for `make-release.sh`. It adds the package to `dist/SHA256SUMS` and leaves a note, `dist/hikari-mpv.deb.built` (its SHA256, the tag, the commit and the version of the package); `tools/sign-installer.sh <tag> deb` signs the package only when that note matches. The file has the same name in every version, so the trusted comment of its signature names the version of the package: `hikari-mpv.deb X.Y.Z`, or for a preview the whole `hikari-mpv.deb X.Y.Z+dev.<commit date>.<commit>`.

The version of the package is `X.Y.Z`. A preview is `X.Y.Z+dev.<commit date>.<commit>` (e.g. `0.15.0+dev.20261222140000.d5af920`), which `apt` and `dpkg` take as newer than X.Y.Z and than earlier previews, and older than the next release; the `hikari` command says `0.15.0+dev.d5af920`, as every other preview installer.

There is no apt repository, so `apt upgrade` does not update it. The record says `hikari_install=deb`, and the menu of `hikari-update.lua` then says to download the new `.deb`, install it and run `hikari`, instead of copying the `curl` line.

It depends on mpv 0.33 or newer, what uosc 5.13 needs. Ubuntu 24.04 has mpv 0.37: hikari works there, with uosc and with suji, except that mpv does not know `subs-with-matching-audio=forced`, so subtitles also show when the audio is already in your language.

`tests/deb.test.sh` builds a version, a preview and the next version in a throw-away repository, and checks their contents, modes, owner, versions and order, that a second build is the same file, that the `hikari` command refuses root, and the signature, with a key of its own (skipped without `minisign`). `tests/deb-install.test.sh` installs, updates and removes them with `apt` in a throw-away container and runs `hikari` there as a normal user, and the mpv of the system with it:

```
HIKARI_TEST_DEBS=/tmp/debs bash tests/deb.test.sh
docker run --rm -v /tmp/debs:/debs:ro -v "$PWD/tests/deb-install.test.sh":/test.sh:ro debian:13 bash /test.sh /debs
```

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

3. Push the moved tag (`git push -f origin preview`) and wait until GitHub has `preview` on the new commit and its *Windows installer* run has passed. Then `tools/fetch-installer.sh preview` and `tools/sign-installer.sh preview` (`dist/hikari-setup-preview.exe` and its `.minisig`), and `tools/build-deb.sh preview` and `tools/sign-installer.sh preview deb` (`dist/hikari-mpv.deb` and its `.minisig`).

4. On GitHub, delete the previous `preview` release (its files would otherwise stay attached), then create it again **from the existing tag** `preview`, attach `dist/hikari.ps1`, `dist/hikari.sh`, `dist/hikari.zip`, `dist/SHA256SUMS`, `dist/hikari-setup-preview.exe`, `dist/hikari-setup-preview-macos.pkg` and `dist/hikari-mpv.deb`, each with its `.minisig`, with those names (the package built on the Mac with `tools/build-macos-installer.sh preview`, after `tools/test-macos.sh`, and signed with `tools/sign-installer.sh preview macos`, as for a release), and publish it as a **pre-release**. Never mark it Latest: `releases/latest` must keep pointing at the stable version. *Update now* never installs a preview: it only offers releases.

## Windows installer

`hikari-setup-X.Y.Z.exe` is mpv and hikari in one per-user installer (NSIS, no administrator rights), for people without mpv. `install/hikari.ps1` stays the way to add hikari to an mpv that is already there.

**How it is built.** `tools/build-installer.sh vX.Y.Z` (or `preview`) runs `tools/make-release.sh` with the same tag first, so the same checks apply and the installer holds exactly that release's `hikari.zip`. Then it downloads the pinned mpv build (shinchiro's `mpv-winbuild-cmake`, the one [mpv.io](https://mpv.io/installation/) links to, x86_64) and minisign for Windows, both checked against their SHA256, and runs `install/hikari.ps1 -Action install -Yes -Interface uosc -Anime4K yes` on the `portable_config` next to that `mpv.exe`, from the release zip, and again with `-Interface suji` on a second copy of the folder. So the installer holds what `hikari.ps1` would install there with either interface, without a second copy of its logic. Afterwards `hikari-language.conf` goes back to the copy of the zip (the installer writes the language of the computer it runs on, not the build's, see below), and each record gets `hikari_install=bundle` (and no path of the build machine). Last, it writes the lists of files for `installer/hikari.nsi` and runs `makensis`: what both folders have alike is installed with either interface, the rest only with its own. Only the record, uosc's files (`scripts/uosc`, `fonts/uosc_*`) and suji's (`scripts/suji`, `script-opts/suji.conf`) may differ between the two: anything else stops the build (`mpv.conf` and `input.conf` get the same blocks with either). NSIS compresses everything in one solid block, so the second copy costs little. Needs `makensis` (NSIS 3; releases are built with 3.11, Debian trixie's package, which the workflow installs pinned by SHA256 on Ubuntu 24.04), `7z`, `curl`, `unzip` and PowerShell 7, and network access to GitHub. It is only run by `.github/workflows/installer.yml` for releases, but it works on any Linux or macOS with those tools (with `HIKARI_DOWNLOADS=<folder>` it takes `mpv.7z` and `minisign.zip` from that folder instead of downloading them, still checking their SHA256).

**Updating over an older version.** The files a user may have changed are only installed when missing: the `script-opts` and choice files that `hikari.ps1` keeps on update (read from `hikari.ps1` itself while building), and `mpv.conf` and `input.conf`. Before copying, in its own folder only (the record says `hikari_install=bundle`, or it is the `InstallDir` of the last install in `HKCU\Software\hikari`), the installer removes hikari's scripts and modules, both uosc and suji and the Anime4K shaders (the chosen interface and the rest are installed again) and the `script-opts/hikari-*.conf` that this version does not have, as `hikari.ps1` removes the leftovers of an older version; it refuses a folder with an `mpv.exe` that is not its own. So switching the interface leaves only the files of the chosen one (`hikari.ps1` sets the other aside instead, as it cannot download it again offline; the installer always has both). After copying, every install runs the `hikari.ps1` of the new version (from its temporary folder, not installed) with `-Action blocks -Target <folder>\portable_config`, through `powershell.exe` 5.1. When `portable_config` already had an `mpv.conf` or `input.conf` (an update, a reinstall after an uninstall that kept the user's files, or a `portable_config` of the user's), that writes hikari's blocks into them exactly as an install with `hikari.ps1` does, so new key bindings arrive and the user's own lines stay; and when `hikari-language.conf` holds no choice (always on a new install), it writes the Windows display language into it with `Initialize-HikariLanguageConf`, byte for byte as `hikari.ps1` does (hikari's Lua scripts only read `LC_ALL`, `LC_MESSAGES` and `LANG`, which Windows does not set). A language the user chose is kept. It also turns off in `hikari-video.conf` (copied when missing, like the choice files) each setting that the user's own `mpv.conf` sets at the top level, with `Update-HikariVideoConf`, as an install does: the hikari block, and so its include, comes last in `mpv.conf`, where the last line wins. It needs no network, asks nothing and makes no backup; if it fails, `mpv.conf` and `input.conf` are put back as they were, the installer's details say so and the install goes on. The components chosen (interface, videos, desktop shortcut) are kept in `HKCU\Software\hikari` (`Interface`, `Videos`, `DesktopShortcut`) for the next update, so `/S` and *Update now* (`/S /RELAUNCH /D=...`) keep them; `/INTERFACE=uosc` or `/INTERFACE=suji` chooses another interface from the command line.

**Pins.** The mpv build, its mpv commit and the commit of its build recipe, and minisign, are at the top of `tools/build-installer.sh`. `installer/THIRD-PARTY-NOTICES.txt` names every version in the installer (mpv's, minisign's, and uosc's, suji's, thumbfast's and Anime4K's from `hikari.ps1`) and where its source is: the build stops if one is missing there, so a new pin means updating the notices too. The licenses go in `installer/licenses/`. Renovate opens a pull request when a new mpv build or minisign is out; like the others, it changes the version, not the SHA256.

**Signing.** Each installer is signed with [minisign](https://jedisct1.github.io/minisign/) by `tools/sign-installer.sh`, with a key made without a password (`minisign -G -W`) so that signing needs no one at the keyboard. The secret key stays on the machine that signs releases, readable only by its user, and never in the repository or on GitHub; the public key is in `installer/minisign.pub`, in `hikari-update.lua` and on the Windows install page, and `tests/test_update.lua` checks the last two are the same. The trusted comment of each signature is the installer's file name, and *Update now* only accepts a signature whose trusted comment is the name of the file it asked for. If the key ever has to change, the new public key must reach users in an update signed with the old one.

**From the workflow to the release.** The workflow only has read access: it leaves the installer as the artifact `hikari-setup` of its run (30 days). `tools/fetch-installer.sh <tag>` finds the newest successful run of that tag on the commit the local tag points to, downloads that artifact, checks it against the SHA256 GitHub gives for it (without one it stops) and leaves the installer in `dist/`, with a note next to it (`<installer>.fetched`: its SHA256, the run, the commit and the tag). It needs a token with read access to the repository's Actions (a fine-grained token with *Actions: read*): it reads it from the file `GITHUB_TOKEN_FILE` names, kept readable only by you, or asks for it without showing it; never from the command line. It only sends it to the GitHub API, in a header. Then `tools/sign-installer.sh <tag>` signs it, only if it is the file that note describes, for the commit the local tag points to (a local build is refused), and both files are attached to the release by hand, as the others (see [Making a release](#making-a-release)). Nothing is signed on GitHub.

**Testing.** `tests/installer.windows.ps1` (Windows only, run by the workflow on `windows-latest`) installs it silently into an empty folder, checks the files, the record, the HKCU keys, the shortcuts and the language written, plays a one-second `lavfi` test clip with `mpv.com --vo=null --ao=null` (again with suji below) and checks in the log that the `portable_config` next to `mpv.exe` was read, that every hikari script loaded and that hikari, the interface and thumbfast logged no error; then it installs over it (the user's files and language choice stay, the leftovers of an older version go, an unticked component stays off, a `hikari-language.conf` without a choice gets one), switches to suji and back with `/INTERFACE=` (only the files of the chosen interface are left, and a silent update keeps it), uninstalls silently and checks that only the user's files are left, and last installs with suji into a new folder. It changes the user's HKCU keys and Start menu: run it on a throw-away machine or account. On Linux, `makensis` compiles the script; installing and playing are only tested on Windows.

**Code signing.** The installer is not code-signed yet, so Windows SmartScreen warns about it (the install page says what to do). Everything is in place to ask for a free certificate from SignPath Foundation: only hikari's own installer would be signed (mpv, minisign and the rest go inside unchanged), it is built on GitHub's runners from this repository only, with no cache, it has an uninstaller and says what it changes in the system, and nothing it does sends data without the user knowing (see [Privacy](privacy.md)). Once it is code-signed, the minisign signature must be made on the code-signed file, the one users download.

## macOS installer

`hikari-setup-X.Y.Z-macos.pkg` (one package for Apple silicon and Intel) is a package for the macOS *Installer*: its pages, the questions of the Windows installer in windows during the install (interface, *Open videos with hikari*), for people who would rather not use the Terminal, and mpv for those without one, downloaded during the install. `install/hikari.sh` stays the way to install from the Terminal, and the package uses it underneath. Users read about it in [Install on macOS and Linux](install/macos-linux.md#macos-installer).

**How it works.** The Installer only shows the pages: `installer/macos/distribution.xml` (built with `productbuild`; no Xcode, no Swift). It allows only an install in the current user's home folder (`<domains enable_currentUserHome="true">`, the others off), which the Installer does as that user, not as root, with no administrator password; it needs macOS 15 or later (`<allowed-os-versions>`), runs natively on both processors (`hostArchitectures`, so no Rosetta question) and asks to quit `mpv.app` (`must-close`, `io.mpv`). It has one package (`pkgbuild --nopayload`) with only scripts, `installer/macos/postinstall` and `hikari-installer/`, and no choices (`customize="never"`): Installer choices went unnoticed behind *Customize*, and their starting state cannot depend on what is installed. The pages come from `installer/macos/languages.txt` through `installer/macos/pkg-resources.sh`: one `.lproj` folder per language (the 14 of `installer/languages.nsh`) with the welcome and conclusion pages and the license page (hikari's license and `installer/macos/THIRD-PARTY-NOTICES.txt`).

The postinstall stops if it runs as root (whatever it writes must belong to the user), takes the user's home folder (`HOME`, or the directory service), and runs `installer/macos/install.sh pkg`. The texts are in the language of macOS (`installer/macos/languages.txt`). `install.sh pkg` first checks macOS and that no mpv is open (so it never asks and then stops), then asks the questions of the Windows installer in two dialogs of the user's session (`osascript`, `display dialog` with hikari's icon, the texts passed as arguments, never into the script): the interface, **uosc** or **suji**, with the one hikari has now as the default (`install.sh interface` reads it from the record, uosc without one), and *Open videos with hikari?*, **Yes** by default. **Cancel** (error -128) makes it exit 4 before anything is changed, so the Installer says the installation failed and nothing was touched. It only asks with a window session: not when `COMMAND_LINE_INSTALL` is set, and only when the user at the screen (`stat -f %Su /dev/console`) is the one installing. Without one, or when the first dialog fails or no one answers it in ten minutes, it does what `hikari.sh` does: the interface hikari has (uosc if none), video files left alone, and no dialogs at all; the same on the second dialog leaves video files alone with the interface chosen. Only the button is read from what `osascript` prints; what it says on stderr is kept apart, so a warning cannot change an answer, and the reason a dialog failed goes to the log and to the Installer's log. The log says which it was. Then `install.sh install <interface> <yes|no>` does the install: an mpv of Homebrew or MacPorts, `/Applications/mpv.app` or a `~/Applications/mpv.app` it did not put there is used as it is; otherwise it downloads the official macOS build of mpv for the Mac's processor (`hw.optional.arm64`) from `mpv-player/mpv`'s own release with `/usr/bin/curl` (HTTPS only, redirects included), checks the zip against the SHA256 pinned at the top of `install.sh`, unzips its `mpv.tar.gz` in a temporary folder inside `~/Applications`, and checks the tarball entry by entry before unpacking anything: only plain files and folders inside `mpv.app` (no symbolic or hard links, no absolute paths, no `..`), no setuid, setgid or sticky bit, no write for group or others, and no pax record but the extended attributes of the code signature (`com.apple.cs.*`; no ACLs or file flags). If the download, the SHA256 or a check fails, it stops with its own message and changes nothing. Then it unpacks it with `tar -xpzf` (`-p`, so that bsdtar restores the code signature, which is in extended attributes), moves it into `~/Applications/mpv.app`, takes the quarantine attribute off the files of that copy that have it (`find -xattrname`; `curl` and `unzip` set none, so usually there are none; a read-only file gets write access for its owner only while `xattr` runs), and records the SHA256 of its code signature in `~/Library/Application Support/hikari/mpv-app.txt`, which is how a later run knows that copy is its own and may replace it. Then it runs the `hikari.sh` inside the package with `--install --yes --interface uosc|suji`, so the config folder, backups, record, Anime4K and the language in `hikari-language.conf` are exactly those of a Terminal install (`hikari.sh` downloads uosc or suji, thumbfast and Anime4K there). Last, for *Open videos with hikari*, `installer/macos/default-app.js` (JavaScript for Automation, through `osascript`) makes that `mpv.app` the default app of the video types of the Windows list with Launch Services (`LSSetDefaultRoleHandlerForContentType`, by bundle identifier; only the types that conform to `public.audiovisual-content`, so `.ts` as TypeScript is left alone). The type of each extension comes from the C functions of CoreServices, `UTTypeCreatePreferredIdentifierForTag` and `UTTypeConformsTo` (deprecated, still there): the `UTType` class of `UniformTypeIdentifiers.framework` is not reachable from JavaScript for Automation (no BridgeSupport file, and on macOS 15 not even with the framework loaded), and the script passes no block to Objective-C. `default-app.js --check` changes nothing: it prints each extension's type, whether it is a video, and the types it would set. With an mpv without an app (Homebrew's), an app of the user's own called `/Applications/mpv.app` (an AppleScript or Automator launcher, whatever its executable is called) is the one set; with neither, nothing is set.

The Installer has no place for a message of a script. So what stops the install (mpv open, the download of mpv, `hikari.sh` failing) and what it could not do (open videos with mpv) are also shown in a dialog of the user's session (`osascript`, `display dialog` with hikari's icon, `stop` or `note` if it is missing; the text passed as an argument, never into the script), which waits for **OK** at most five minutes; only when the questions were asked in dialogs. A stop makes the postinstall fail, so the Installer says the installation failed; a video note leaves it successful. The conclusion page says where the log is. The record says no `hikari_install`, as a Terminal install: `hikari-update.lua` tells about new versions, and *Update now* stays a Windows thing. Everything is logged in `~/Library/Logs/hikari-installer.log` (and the output of the postinstall in the Installer's log).

**How it is built.** On a Mac, not on GitHub: `tools/build-macos-installer.sh vX.Y.Z` (or `preview`). It runs `tools/make-release.sh` with the same tag first (so it needs PowerShell 7 too: `brew install powershell`), so the same checks apply and the package holds exactly that release's `hikari.zip`, next to a copy of `install/hikari.sh` with only its version filled in, as in a copy of the repository. It holds no mpv, so one package serves both processors and hikari distributes no mpv binaries: `install.sh` downloads mpv on the user's Mac (see above). It makes hikari's icon for the dialogs (`hikari.icns`, from `docs/images/icon-512.png` with `sips` and `iconutil`), builds the package with `pkgbuild --nopayload --scripts`, the pages with `pkg-resources.sh`, fills the version into the distribution and runs `productbuild`, then checks with `pkgutil --expand` that the package is inside. The package is not signed with an Apple certificate (`productsign` needs a *Developer ID Installer* certificate, from a paid Apple developer account) and not notarized; the install page says how to allow it in *Privacy & Security*. The build stops if the notices do not name the mpv version and the two zips that `install.sh` pins. Next to the package it writes `<package>.built` (its SHA256, the tag, the commit). Renovate opens a pull request on `installer/macos/install.sh` when a new mpv release is out (the version, the release folder and the file names); as for the others, the two SHA256 and the notices are updated by hand.

**Signing.** The package is signed with minisign like the Windows installer, on the machine that holds the key: copy it, with its `.built` note, into its `dist/`, and run `tools/sign-installer.sh <tag> macos`. It signs only when the note names that tag, the commit the local tag points to and the package's SHA256 (the trusted comment is the file name, as for the `.exe`). What that signature vouches for is different, though: the `.exe` was built by the CI from the repository, with no cache and no human hand, while the package was built on the maintainer's Mac. Its signature means *published by the maintainer, from their Mac, for this tag and commit*, not *built by the CI*: it proves the file is the one that was published, not how that Mac built it.

**Testing.** `tests/macos-installer.test.sh` runs `install.sh` on Linux and macOS with stand-ins for `sw_vers`, `sysctl`, `defaults`, `pgrep`, `xattr` (which, as the real one, needs write access to remove an attribute), `osascript` (which answers the questions from a list), `stat` (the user at the screen), `find` (for its macOS-only `-xattrname`) and `tar` (which records its arguments and runs the real one), a fake system root (`HIKARI_MAC_ROOT`), a stand-in for `hikari.sh`, and, only with `HIKARI_MAC_ROOT` set, a stand-in for curl (`HIKARI_TEST_CURL`) that hands over mpv zips the test makes, with their SHA256 (`HIKARI_TEST_MPV_SHA256`): the language of each macOS language list, every text in every language, the check, each case of an mpv there or not (and of its own copy, which it replaces, and someone else's, which it never touches), the build for each processor, what stops it (mpv open, `hikari.sh` failing, a failed download, a wrong SHA256, and tarballs with a link, a hard link, a setuid bit, a group-writable file, a file outside `mpv.app`, a `..`, an ACL or another extended attribute, or no `mpv.app`), the questions (the default interface, Yes and No, Cancel on either, no window session, another user at the screen, the `installer` command), the dialogs it shows, the quarantine (only where it is, a read-only file too) and the usage errors. It also runs the postinstall (the answers, Cancel, root), checks the pages of every language and the distribution (well-formed, home folder only, macOS 15, no *Customize*, the package name the build makes), and the macOS part of `tools/sign-installer.sh` with a stand-in for minisign. The Installer, `default-app.js`, the build and a real install can only be tried on a Mac: `tools/test-macos.sh` runs `default-app.js --check`, compiles the AppleScript of the dialogs (`install.sh script alert|ask`) with `osacompile`, builds a package from the distribution (checking that every package it names is inside) and hikari's icon (see [Tests on a Mac](#tests-on-a-mac)), and the rest is tried by hand with the package before a release.
