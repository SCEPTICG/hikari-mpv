# hikari-mpv on the AUR

The files of the [AUR](https://aur.archlinux.org) package `hikari-mpv`:

- `PKGBUILD`: builds the package from the tarball GitHub serves for the release tag. It puts `install/hikari.sh` and `portable_config/` in `/usr/share/hikari-mpv`, the license in `/usr/share/licenses/hikari-mpv` and the `hikari` command in `/usr/bin`.
- `hikari`: the command. A package cannot write in anyone's home folder, so `hikari` runs the installer from `/usr/share/hikari-mpv` into the user's own mpv config folder, with the installer's options (`hikari --yes`, `hikari --version`, `hikari --uninstall`...). It tells the installer the package version (`HIKARI_PACKAGE=aur`, `HIKARI_PACKAGE_VERSION`), which goes to `hikari-installed.txt` with `hikari_install=aur`: `hikari-update.lua` then checks for new releases and says to update with the package manager instead of the `curl` line.
- `hikari` is also the command of the Debian package: `tools/build-deb.sh` changes the lines that name the package, so change them there too.
- `hikari-mpv.install`: the messages pacman shows after installing, updating and removing.
- `.SRCINFO`: what `makepkg --printsrcinfo` writes for the `PKGBUILD`, which the AUR reads.

The `hikari` command and packaged installs came after 0.15.0: the first release that has them is the first one that can go to the AUR (0.15.1 or 0.16.0). `pkgver=0.15.0` here is only the starting point; the `PKGBUILD` refuses to build a version without them, and so does `tools/update-aur.sh`.

uosc and thumbfast (and suji and Anime4K, when chosen) are not packaged: `hikari` downloads them into the mpv config folder at the versions pinned in `install/hikari.sh`, each checked against its SHA256, as the other ways of installing do.

## After each release

Update the AUR right after each release: hikari tells AUR users about a new version as soon as it is out on GitHub, and they can only follow once the package has it. Once the tag `vX.Y.Z` is on GitHub (see "Making a release" in `docs/development.md`):

```
tools/update-aur.sh vX.Y.Z
```

It downloads the tarball of the tag, checks that it holds the same files as the tag in your clone (so fetch the tags first) and that its installer supports packaged installs, and writes the version and the SHA256 in `PKGBUILD` and `.SRCINFO` (`pkgrel` back to 1). Commit the change. The CI (`tests/aur.test.sh`, in an Arch Linux container) checks that `.SRCINFO` matches the `PKGBUILD`, that the SHA256 match, and builds, installs and runs the package. When only the package changes (this folder, same version), raise `pkgrel` by hand in `PKGBUILD` and `.SRCINFO`.

## Publishing

The AUR keeps each package in its own git repository. With an AUR account and its SSH key:

```
git clone ssh://aur@aur.archlinux.org/hikari-mpv.git aur-hikari-mpv
cp packaging/aur/PKGBUILD packaging/aur/hikari packaging/aur/hikari-mpv.install aur-hikari-mpv/
cd aur-hikari-mpv
makepkg --printsrcinfo > .SRCINFO
makepkg -si          # try it: build, install, then run hikari
git add PKGBUILD hikari hikari-mpv.install .SRCINFO
git commit -m "hikari-mpv X.Y.Z-1"
git push
```

The first push creates the package. Keep the files at the root of the AUR repository (it refuses folders) and push to its `master` branch.
