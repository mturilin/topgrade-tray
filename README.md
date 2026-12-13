# topgrade tray

A KDE Plasma 6 system tray widget for [topgrade](https://github.com/topgrade-rs/topgrade):
it shows what topgrade would update, category by category, and runs topgrade
when you click **Update all**.

topgrade upgrades everything in one run (system packages, AUR, Flatpak, mise
tools, firmware, …) but cannot tell you beforehand what is pending
([topgrade-rs/topgrade#2274](https://github.com/topgrade-rs/topgrade/issues/2274)).
This widget asks each of those sources itself, using the same
`~/.config/topgrade.toml` topgrade reads, so what the tray lists is what
topgrade will touch.

<p>
  <img src="docs/screenshots/popup.png" width="420" alt="topgrade tray popup: categories with their status">
  <img src="docs/screenshots/popup-expanded.png" width="420" alt="topgrade tray popup with System packages opened">
</p>

## What it shows

Every category your topgrade config covers, each with a status:

| Status | Meaning |
|---|---|
| **N updates** | updates waiting; click the category to see the table (Package · Installed · Available) |
| **Up to date** | nothing waiting |
| **Offline** / **Failed** | the check could not run; hover for the reason |
| **N/A** | topgrade runs this step, but it cannot be previewed (for example topgrade's `shell` step, shown as *Fish plugins*) |

The tray icon shows the total. It checks again whenever the last result is
more than 2 hours old (configurable), also right after login or waking from
sleep, and when you click the refresh button. When the popup is too narrow for
both versions, it shows only the new one.

## What is checked

| topgrade step / command | Check |
|---|---|
| `system` on Arch and Arch-based (Omarchy, Manjaro, EndeavourOS, …) | `checkupdates` (pacman-contrib) and `paru -Qua` / `yay -Qua` |
| `system` on openSUSE | `zypper list-updates`, from zypper's cached metadata (as fresh as the last refresh by Discover/PackageKit or `zypper refresh`) |
| `system` elsewhere (Debian/Ubuntu, Fedora) | N/A for now |
| `flatpak` | `flatpak remote-ls --updates` |
| `mise` | `mise outdated --json` (installed tools only) |
| `firmware` | `fwupdmgr get-updates` |
| `omarchy update` as a command | Omarchy's updater: pacman + AUR + mise |
| your own `[commands]` | a check you declare (below), else N/A |

A step missing its tool (no flatpak installed, say) is left out, as topgrade
skips it too. Without an `only` list in `topgrade.toml` topgrade runs every
step it finds; the widget cannot know which, and says so.

## Install

From a release: download `topgrade-tray-<version>.plasmoid` from
[Releases](https://github.com/mturilin/topgrade-tray/releases), then

```sh
kpackagetool6 -t Plasma/Applet -i topgrade-tray-<version>.plasmoid
```

and add **topgrade tray** in *Configure System Tray → Entries*.

Arch (AUR): `yay -S plasma6-applets-topgrade-tray` (or the PKGBUILD in
`packaging/aur/`).

From source: `make install` copies `package/` into
`~/.local/share/plasma/plasmoids/io.github.mturilin.topgradetray/`.

Needs: Plasma 6, Python 3.11+, topgrade, and the tools of the checks you use.

**Upgrading:** replace the files in place (`make install`, or unzip the new
`.plasmoid` over the old folder) and restart plasmashell. Avoid
`kpackagetool6 -u`: it uninstalls first, and the system tray then drops the
widget, so you would have to add it again.

## Settings

Right-click the icon → *Configure*:

- **Terminal command** for Update all, e.g. `ghostty -e` or `konsole -e`.
  Empty: `xdg-terminal-exec`, else `konsole -e`. The widget runs
  `<terminal> sh -c 'topgrade --keep; <check again>'`.
- **Check every N hours** (default 2).

## Custom checks

topgrade runs your own commands from `[commands]` (and `[pre_commands]`,
`[post_commands]`). The widget cannot know what such a command updates, so it
shows N/A for it, unless you tell it how to check, in
`~/.config/topgrade-tray/checks.toml`, keyed by the command's name in
`topgrade.toml`.

A tool you install from GitHub releases:

```toml
# topgrade.toml:  [commands]  "Voxtype" = "voxtype-install.fish"
[checks."Voxtype"]
type = "github-release"
repo = "peteonrails/voxtype"          # owner/name on GitHub
version_command = "voxtype --version" # its output must contain the version
```

Anything else: a command that prints one line per pending update, as
`name current -> new`:

```toml
[checks."My tool"]
type = "command"
command = "my-tool --outdated"
```

## How it works

`package/contents/code/topgrade-tray-check` (Python, standard library) reads
`topgrade.toml` and `checks.toml`, runs the checks, and writes
`$XDG_STATE_HOME/topgrade-tray/state.json` (default `~/.local/state/…`). The
widget runs it in the background and only reads that file, so a slow check
never blocks the panel. Run it in a terminal to see the same result:

```sh
python3 ~/.local/share/plasma/plasmoids/io.github.mturilin.topgradetray/contents/code/topgrade-tray-check
```

## Development

```sh
make test       # unit tests, and a check that no personal details slipped in
make plasmoid   # dist/topgrade-tray-<version>.plasmoid
make install    # into ~/.local/share/plasma/plasmoids/
plasmawindowed io.github.mturilin.topgradetray   # the popup in a window
```

Releases: bump `Version` in `package/metadata.json`, tag `v<version>`; the
workflow builds the `.plasmoid` and attaches it to the release.

## License

MIT
