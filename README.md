# Arrange

![Two displays arranged edge to edge in Arrange](screenshot.png)

Place Hyprland displays the way they sit on your desk. Drag the rectangles until
their edges meet, press <kbd>Space</kbd>, and the pointer can walk from one
screen to the other. The arrangement is applied live and written to
`~/.config/hypr/monitors.lua`, so it survives a reboot.

Hyprland positions displays in **logical** pixels. A 4K panel at 2× scale is
1920 pixels wide in the layout, not 3840, so a layout can look right in a config
file while leaving a gap the pointer can never cross. Arrange works in the same
coordinates Hyprland does, draws the displays to scale, snaps their edges
together, and says so when two screens do not touch.

## Use

Drag a display, or select one and nudge it with the keyboard. Press Apply when
the arrangement is what you want.

| Key | Action |
| --- | --- |
| Drag | Move a display; edges and middles snap |
| Arrows | Nudge the selected display by 1 px |
| Shift + arrows | Nudge by 10 px |
| 1 – 9 | Select a display |
| Space | Apply the layout |
| R | Revert to the live layout |
| Escape | Cancel a drag, close help |
| ? | Show or hide the keyboard help |
| Q | Quit (asks first if changes are unapplied) |

The footer shows the selected display's live position in logical pixels, which
is handy for matching a layout exactly. A warning appears while no two displays
touch, because that is the state in which the pointer cannot cross.

## Install

On Omarchy, install it into your own `~/.local` without root:

```sh
./bin/install-local
```

Or build the Arch package and install it system-wide:

```sh
./bin/install        # makepkg -fsi, needs your sudo password
```

After either, Arrange is in the app launcher (`Super + Space`).

## Build and test

```sh
./bin/build          # qmake6 + make -> build/arrange
./bin/test           # backend, theme and translator tests, offscreen
```

`arrange --print` (or `--json`) prints the current displays as JSON without
opening a window. It exits 1 with a message on stderr when Hyprland cannot be
reached, which makes it useful from scripts.

## What it changes

Apply moves the displays with `hyprctl eval`, the runtime API Hyprland 0.56+
uses with its Lua config. It then edits `~/.config/hypr/monitors.lua` (or
`monitors.conf` on an older, non-Lua setup) in place:

- Only a marked block at the end of the file is added or replaced. Your
  comments and rules above it are left alone; the block overrides them.
- Before the first write of a run, the config is copied to
  `monitors.lua.bak.<epoch>`, the same backup style Omarchy uses when it edits
  a config.
- Each entry keeps that display's current mode, scale and rotation and only
  changes its position.
- If no monitors config exists, the layout applies for this session and the app
  says it could not save. It never creates a config from nothing or touches
  Omarchy's own files.

To undo everything, delete the `-- >>> arrange` … `-- <<< arrange <<<` block (or
restore the newest `.bak.*` file) and run `hyprctl reload`.

## Limits

- Hyprland only. It reads displays with `hyprctl monitors all -j` and applies
  them with `hyprctl eval`.
- It arranges positions. Resolution, refresh rate, scale and rotation stay as
  they are; use Omarchy's monitor panel or `monitors.lua` for those.
- Mirrored and disabled outputs are not arranged. Hotplugged displays show up
  while the window is open.
- English is the only shipped catalog; every string is `qsTr()`, so adding
  `src/i18n/<code>.json` translates the app and follows Omarchy's language
  setting live.

The screenshot at the top uses made-up displays ("DP-1", "HDMI-A-1" and
fictional models), not real hardware.

## License

MIT. The theme watcher and translator follow
[Omacut](https://github.com/omacom-io/omacut) (MIT, David Heinemeier Hansson);
see [LICENSE](LICENSE).
