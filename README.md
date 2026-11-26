<p align="center">
  <img src="docs/hero.svg" alt="Arrange — Hyprland displays, placed the way they sit on your desk" width="100%">
</p>

<p align="center">
  <img alt="Hyprland 0.56+" src="https://img.shields.io/badge/Hyprland-0.56%2B-58e1ff?style=flat-square&labelColor=151a20">
  <img alt="Qt 6 Quick" src="https://img.shields.io/badge/Qt%206-Quick-41cd52?style=flat-square&labelColor=151a20">
  <img alt="C++" src="https://img.shields.io/badge/C%2B%2B-17-a8c4e4?style=flat-square&labelColor=151a20">
  <img alt="Omarchy" src="https://img.shields.io/badge/Omarchy-ready-e0a46b?style=flat-square&labelColor=151a20">
  <img alt="MIT license" src="https://img.shields.io/badge/license-MIT-c9d6e5?style=flat-square&labelColor=151a20">
</p>

<p align="center">
  <a href="#profiles">Profiles</a> ·
  <a href="#top-bar-widget">Top-bar widget</a> ·
  <a href="#keys">Keys</a> ·
  <a href="#install">Install</a> ·
  <a href="#what-it-changes">What it changes</a>
</p>

---

Place Hyprland displays the way they sit on your desk, set their mode and scaling,
then save the whole setup as a named profile — one for work, one for gaming, as
many as you like. Brightness and night-light warmth are part of the profile too.

Arranging saves to `~/.config/hypr/monitors.lua`, so the layout survives a reboot.
Profiles live in `~/.config/arrange/profiles.json`.

<p align="center">
  <img src="screenshot.png" alt="Arrange with two displays and saved profiles" width="88%">
</p>

Hyprland positions displays in **logical** pixels. A 4K panel at 2× scale is
1920 pixels wide in the layout, not 3840, so a layout can look right in a config
file while leaving a gap the pointer can never cross. Arrange works in the same
coordinates Hyprland does, draws the displays to scale, snaps their edges
together, and says so when two screens do not touch.

Scales follow the same rule: Hyprland only accepts scales that divide the mode
into whole logical pixels, in 1/120 steps. The picker lists the effective
values, so a 2560×1440 display offers 1.6× rather than a 1.5× that the
compositor would silently turn into 1.6×; a 4K display can do 1.5×.

## Profiles

<p align="center">
  <img src="docs/profiles.svg" alt="Switching between a Work and a Gaming profile" width="100%">
</p>

A profile stores, for every display:

- position and rotation
- resolution and refresh rate
- scale (1×, 1.25×, 1.6×, 2×, …)
- DDC brightness (per display)
- warmth (one night-light temperature for all displays)

To make one:

1. Select a display on the canvas and pick its resolution, scale and rotation in
   the panel on the right. Drag the displays edge to edge. Press <kbd>Space</kbd>
   to apply the arrangement.
2. Set brightness with the slider. Adjust warmth if you want a warmer screen.
   Both take effect immediately.
3. Press **Save profile** (or <kbd>Ctrl</kbd>+<kbd>S</kbd>), type a name such as
   `Work` or `Gaming`, and save.

Click a profile chip to switch to it. If there are unapplied changes, Arrange
asks first. The chip with the dot is the profile the live layout currently
matches. Saving under an existing name replaces that profile; delete a profile
with the × that appears when hovering its chip.

Profiles with a display that is not connected still apply to the displays that
are there, and the status line names the missing one.

## Top-bar widget

![Screens bar widget](bar-widget.png)

A sun icon sits in the top bar next to the display icon. Click it for a panel
with a brightness slider for every monitor and one warmth slider for all of
them. Right-click the sun to re-read the displays.

Install it with:

```sh
./bin/install-bar
```

`bin/install-local` runs this too. The widget is a small local Omarchy shell
plugin (`kowalski.arrange`) in `~/.config/omarchy/plugins`; it does not need the
Arrange window to be running. If the shell does not show the sun immediately,
place it once the plugin is discovered and restart the shell:

```sh
omarchy bar put kowalski.arrange --before omarchy.monitor
omarchy-restart-shell
```

It reads brightness through Omarchy's `omarchy-brightness-display` (DDC/CI) and
sets warmth through `hyprsunset`, and it shares `~/.config/arrange/warmth` with
the app so a profile saved in the window records what the bar applied.

## Brightness and warmth

**Brightness** is written to the monitor itself over DDC/CI with `ddcutil`, so
each display keeps its own level — and most monitors remember it across power
cycles. If a display does not answer DDC, its slider says *Unavailable* and the
rest of the profile still applies.

**Warmth** is Hyprland's night light through `hyprsunset`, which tints every
output at once. Moving the slider starts `hyprsunset` if it is not running, then
sets the temperature (6500 K is off / identity, 2500 K is very warm). Profiles
store the temperature. After a reboot, Hyprland's monitor layout is restored by
`monitors.lua`, and brightness is kept by the monitor; warmth needs the profile
applied again (or `hyprsunset` started at login with Omarchy's night-light).

## Keys

| Key | Action |
| --- | --- |
| Drag | Move a display; edges and middles snap |
| Arrows | Nudge the selected display by 1 px |
| Shift + arrows | Nudge by 10 px |
| 1 – 9 | Select a display |
| Ctrl + S | Save the current setup as a profile |
| Space | Apply the layout |
| R | Revert to the live layout |
| Escape | Cancel a drag, close a dialog |
| ? | Show or hide help |
| Q | Quit (asks first if changes are unapplied) |

The footer shows the selected display's live position in logical pixels. A
warning appears while no two displays touch, because that is the state in which
the pointer cannot cross.

## Install

On Omarchy, install into your own `~/.local` without root:

```sh
./bin/install-local
```

Or build the Arch package and install it system-wide:

```sh
./bin/install        # makepkg -fsi, needs your sudo password
```

After either, Arrange is in the app launcher (`Super + Space`), and the Screens
sun is in the top bar.

Arrange is a settings window. If Hyprland tiles it into a column narrower than
860 px, it floats itself once at 1080×720, centred, so the canvas and the
inspector both fit. It also keeps its own window opaque for the session, so the
labels stay readable over busy windows. Press `Super + T` to put it back into
the tiling layout if you prefer.

`ddcutil` provides brightness, `hyprsunset` provides warmth. Both are in
Omarchy; the package lists them as optional dependencies, and the app says so
when one is missing.

## Build and test

```sh
./bin/build          # qmake6 + make -> build/arrange
./bin/test           # backend, profiles, DDC, theme and translator tests, offscreen
```

`arrange --print` (or `--json`) prints the current displays as JSON without
opening a window. It exits 1 with a message on stderr when Hyprland cannot be
reached.

## What it changes

Applying a layout moves the displays with `hyprctl eval`, the runtime API
Hyprland 0.56+ uses with its Lua config. It then edits
`~/.config/hypr/monitors.lua` (or `monitors.conf` on an older, non-Lua setup) in
place:

- Only a marked block at the end of the file is added or replaced. Your
  comments and rules above it are left alone; the block overrides them.
- Before the first write of a run, the config is copied to
  `monitors.lua.bak.<epoch>`, the same backup style Omarchy uses when it edits
  a config.
- Each entry keeps the display's mode, scale, rotation and position from the
  profile or the editor.
- If no monitors config exists, the layout applies for this session and the app
  says it could not save. It never creates a config from nothing or touches
  Omarchy's own files.

To undo everything, delete the `-- >>> arrange` … `-- <<< arrange <<<` block (or
restore the newest `.bak.*` file) and run `hyprctl reload`.

Profiles are plain JSON:

```json
{
  "version": 1,
  "profiles": [
    {
      "name": "Work",
      "temperature": 5600,
      "displays": [
        { "name": "DP-1", "x": 0, "y": 0, "mode": "2560x1440@60.00",
          "scale": 1, "transform": 0, "brightness": 45 },
        { "name": "HDMI-A-1", "x": 2560, "y": -240, "mode": "1920x1080@60.00",
          "scale": 1, "transform": 1, "brightness": 70 }
      ]
    }
  ]
}
```

The last warmth set by the app is remembered in `~/.config/arrange/warmth`, so
the slider reflects what Arrange applied the next time it opens. Saving a
profile also keeps a `profiles.json.bak.<epoch>` copy before the first change of
a run.

## Limits

- Hyprland only. Displays are read with `hyprctl monitors all -j` and applied
  with `hyprctl eval`.
- Brightness needs DDC/CI and permission to the i2c bus (`ddcutil detect`
  should list the displays). Unsupported displays show *Unavailable*.
- Warmth is one temperature for every display, because `hyprsunset` works that
  way. Brightness is per display.
- Wallpapers are per display. Arrange writes the rendered file and updates
  `~/.config/omarchy/monitor-backgrounds.json`, which the Omarchy shell
  watches — so what the cards show is what the screens show. A trim keeps a
  region of the picture, Fill/Fit/Stretch and a zoom decide how it covers the
  display, and the rotation either follows the display's own rotation or is
  picked by hand. Profiles carry the wallpaper recipe along with the layout.
- Mirrored and disabled outputs are not arranged. Hotplugged displays show up
  while the window is open.
- The top-bar widget is a user-level Omarchy shell plugin, so `bin/install` (the
  system package) leaves it to `bin/install-bar`.
- English is the only shipped catalog; every string is `qsTr()`, so adding
  `src/i18n/<code>.json` translates the app and follows Omarchy's language
  setting live.

The screenshot at the top uses made-up displays ("DP-1", "HDMI-A-1" and
fictional models), not real hardware.

## License

MIT. The theme watcher and translator follow
[Omacut](https://github.com/omacom-io/omacut) (MIT, David Heinemeier Hansson);
see [LICENSE](LICENSE).
