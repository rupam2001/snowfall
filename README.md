# Snowfall ❄️

A native macOS menu-bar app that makes it snow on your desktop, built with Swift, AppKit and Metal.

- Realistic snowflakes fall across every display, with depth, wind and gusts.
- Snow **piles up** along the bottom of the screen and on the **top edges of your windows**.
- Dig through it with a **snow shovel** by holding ⌥ Option.
- Snow **melts** naturally, so it never takes over your screen.
- On Apple Silicon MacBooks, **tilt** the Mac and the snow slides off. **Shake** it and the snow jumps.
- Every so often **Santa's sleigh** flies across the sky, pulled by galloping reindeer led by Rudolph and trailing golden sparkles.
- The overlay lets clicks, scrolling and typing straight through, so your Mac works normally.

Free, with no ads or tracking. If you enjoy it, you can **[☕ buy me a coffee](https://rjdas.com/coffee?app=snowfall)**. There's also a link in the app's menu.

## Download

**[⬇ Download Snowfall.dmg](https://github.com/rupam2001/snowfall/releases/latest/download/Snowfall.dmg)**: works on Apple Silicon and Intel Macs, macOS 13 or later.

1. Open the downloaded `Snowfall.dmg` and drag **Snowfall** into **Applications**.
2. Open **Snowfall** from Applications. The ❄️ icon appears in your menu bar.

**The first launch shows a security warning.** Snowfall is free and open source, but it isn't signed with a paid Apple Developer ID, so macOS says it "cannot be verified". It's a one-time step:

1. Open Snowfall once and click **Done** (or **OK**) on the warning.
2. Go to **System Settings → Privacy & Security**, scroll to the *Security* section, and click **Open Anyway** next to "Snowfall was blocked".
3. Confirm with your password or Touch ID, and click **Open**.

Or, if you prefer Terminal: `xattr -dr com.apple.quarantine /Applications/Snowfall.app`

You can also [build it from source](#installation) instead, which has no warning.

## Requirements

- macOS 13 Ventura or later. Apple Silicon or Intel.
- Xcode or the Xcode command-line tools (`xcode-select --install`) to build it.
- Tilt and shake need a MacBook with a built-in motion sensor (Apple Silicon MacBooks). Everything else works on any Mac.

## Installation

### Option 1: install script (recommended)

```sh
git clone https://github.com/rupam2001/snowfall.git
cd snowfall
./scripts/install.sh
```

This builds a release version, copies `Snowfall.app` into `/Applications` and launches it. A ❄️ icon appears in the menu bar. There is no Dock icon.

### Option 2: build manually

```sh
git clone https://github.com/rupam2001/snowfall.git
cd snowfall
./scripts/build-app.sh          # creates build/Snowfall.app
open build/Snowfall.app         # or drag it into /Applications
```

For development you can also run it straight from SwiftPM with `swift run`.

### Start at login (optional)

Open **System Settings → General → Login Items & Extensions**. Click **+** under *Open at Login* and choose `/Applications/Snowfall.app`.

### Permissions

None are needed. Snowfall doesn't ask for Accessibility, Input Monitoring or Screen Recording access:
- It reads the cursor position and modifier keys without capturing any events.
- The global shortcuts are standard hot keys.
- It reads window positions (never window contents).
- It reads the motion sensor through the public IOKit HID interface.

### Updating

```sh
cd snowfall
git pull
./scripts/install.sh
```

### Uninstalling

1. Quit Snowfall from the ❄️ menu, or run `pkill -x Snowfall`.
2. Delete the app: `rm -rf /Applications/Snowfall.app`
3. Optionally remove its settings: `defaults delete com.macthemes.snowfall`
4. If you added it to Login Items, remove it there too.

## Usage

### Quick start

1. Launch Snowfall. Snow starts falling right away.
2. Wait a minute and snow starts collecting along the bottom of the screen and on top of your windows.
3. Hold **⌥ Option** and move the mouse: a shovel appears and digs through the snow under it.
4. Tilt your MacBook to one side and the snow slides off the screen.
5. Click the **❄️** menu-bar icon to change any setting.

### Keyboard shortcuts

| Shortcut | Action |
|---|---|
| hold **⌥ Option** | Shovel snow while held (the key can be changed in the menu) |
| **⌃⌥⌘S** | Interaction mode on/off: the shovel follows the mouse without holding a key |
| **⌃⌥⌘C** | Clear all snow (it melts away) |
| **⌃⌥⌘P** | Pause / resume the animation |
| **⌃⌥⌘X** | Send Santa's sleigh across the screen your mouse is on |

### Menu reference

| Menu item | What it does |
|---|---|
| **Snowing** | Turn snowfall on or off. Snow that has already settled stays until it melts. |
| **Pause Animation** | Freeze everything and use no CPU while paused. |
| **Intensity** | Flurry, Light, Moderate (default), Heavy, Blizzard. |
| **Wind** | Calm, Light Breeze (default), Windy, Stormy. |
| **Wind Gusts** | Occasional strong gusts that sweep across the screen and lift powder off the drifts. |
| **Accumulate Snow** | Let snow settle at all. Turn it off for falling snow only. |
| **Snow Settles on Windows** | Let snow collect on the top edges of app windows. |
| **Windows Shield Snow** | Windows block the snow: it stops at the top edge and never falls across the window, so what you are working on stays clear. On by default. |
| **Melting** | Never, Slow, Natural (default), Fast. Controls how deep the snow gets before melting balances the snowfall. |
| **Maximum Depth** | The hard limit on how deep a drift can get. |
| **Clear All Snow** | Melt all settled snow quickly. |
| **Interaction Mode** | Shovel without holding a key. Turn it off again to use the mouse normally. |
| **Scrape Modifier** | The key that brings out the shovel: ⌥, ⌃, ⌘⌥ or ⇧⌥. |
| **Brush Size** | How big the shovel is: Small, Medium, Large or Huge. |
| **Show Shovel** | Show or hide the shovel at the cursor. |
| **Tilt & Shake to Slide Snow** | Use the MacBook's motion sensor. |
| **Reverse Tilt Direction** | Turn this on if snow slides uphill on your Mac. |
| **Set Current Position as Level** | Treat the way the Mac is sitting right now as flat. Use it if snow drifts off on its own while the Mac is on a sloped surface. |
| **Santa's Sleigh** | How often Santa flies by: Never, Rarely (about every 15 min), Occasionally (about every 5 min, the default) or Often (about every 90 s). The first flight comes about half a minute after launch. |
| **Send Santa Now** | Send the sleigh across the display your mouse is on right away. |
| **Snow Layer** | *Above All Windows* (default) or *On Desktop*, where snow falls behind your windows and window ledges are off. |

### Tips

- **Snow on windows**: drag a window quickly and its snow falls off and lands on what is below. Moving it slowly keeps the snow on top.
- **Tilting**: snow starts sliding at about 4°. Thin dustings stick, and deeper snow slides off as a slab.
- **Shaking**: a sharp bump knocks snow off window tops and makes the ground drift jump.
- **Battery**: lower the intensity or pause when you're on battery. Snowfall uses a few percent of one CPU core at Moderate, and pauses itself while the displays sleep.
- **Multiple monitors**: each display has its own snow. Tilt only affects the built-in screen.

### Troubleshooting

| Problem | Fix |
|---|---|
| No ❄️ icon in the menu bar | The menu bar may be full. Hide other icons, or quit and relaunch with `open /Applications/Snowfall.app`. |
| The shovel never appears | Check **Scrape Modifier** in the menu. Make sure you are holding exactly that key combination and no extra modifiers. |
| A shortcut does nothing | Another app may already use it. The same actions are in the ❄️ menu. |
| Snow slides the wrong way | Turn on **Reverse Tilt Direction**. |
| Snow keeps sliding while the Mac sits still | Choose **Set Current Position as Level**. |
| The menu says *no motion sensor found* | This Mac has no supported accelerometer. Everything else still works. |
| Snow gets too deep | Set **Melting** to *Fast*, or lower **Maximum Depth**. |
| No snow on windows | Turn on **Snow Settles on Windows** and set **Snow Layer** to *Above All Windows*. |

## How it works

- **`OverlayWindow`**: one borderless, transparent, click-through `NSWindow` per `NSScreen`. It joins all Spaces and full-screen apps. Windows are rebuilt when displays change, and the pile is kept when the size stays the same.
- **`SnowRenderer`**: an `MTKView` delegate with triple-buffered instance and height buffers. The drawable follows the backing scale, so Retina is rendered at native resolution.
- **`SnowSimulation`** (CPU, in points):
  - **Flakes.** Each flake has a depth (parallax): far flakes are small, soft, dim and slow. Near flakes are large crystals that spin. Flakes have a terminal-velocity fall, a sideways sway, and drag toward the local wind.
  - **Height map.** Columns are 2 pt wide. A landing flake adds a Gaussian splat scaled by its size. Wind-drift noise and banking against the screen edges build dunes, and clumps add bumps. Snow slumps when a slope is steeper than its angle of repose, and gentle smoothing keeps the surface soft while preserving grooves.
  - **Window ledges.** Every visible app window gets its own snow pile on its top edge. The windows are read about 30 times a second with `CGWindowListCopyWindowInfo`, which needs no Screen Recording permission. Only parts of a top edge that no window covers collect or show snow. Distant flakes fall behind windows and only nearer ones settle on them. Snow slides off a ledge's ends, sheds when you drag the window fast or shake the Mac, and falls as clumps that land on whatever is below. When a window disappears (closed, minimised, another Space), its snow is kept for 15 minutes in case it comes back. Ledges are turned off in "On Desktop" layer mode.
  - **Shovelling.** The shovel sweeps along the mouse path and carves a circular profile out of each column. About 30% of the removed snow is pushed into berms beside the groove, and the rest sprays out as particles that arc, land and melt.
  - **Gusts.** Strong gusts lift powder off the drifts, and it lands again downwind.
  - **Melting.** Snow melts all the time, and deeper columns lose more, so the pile settles at a steady depth instead of filling the screen. Slow warm spells make it grow and shrink over a few minutes. Melt speed varies along the pile, so it thins into bare patches of grey slush.
  - **Sliding.** Snow slides once the tilt passes about 4°, roughly the friction angle. Thin snow sticks while deep snow slides as a slab. Snow that reaches the low edge leaves the screen as particles. Falling snow and airborne fragments fall along the tilted gravity too.
- **`SnowPile`**: one height map (ground or window ledge) with deposit, slumping, melting, tilt sliding, carving and spilling.
- **`WindowTracker`**: on-screen app windows, front to back, used for ledges and to work out which parts of each top edge are covered.
- **`TiltSensor`**: reads the built-in accelerometer on Apple Silicon MacBooks through IOKit HID (vendor usage page `0xFF00`, usage 3, `AppleSPUHIDDevice`), 100 times a second, with no root or permissions. The filtered gravity gives the tilt angle, and sudden changes in it count as shakes. The tilt only applies to the built-in display; external monitors don't move. If snow slides the wrong way, use **Reverse Tilt Direction**. **Set Current Position as Level** sets a new zero point. Macs without the sensor ignore the feature.
- **`SantaArt`** / **`Santa`**: the sleigh, Santa (two waving poses), four reindeer gallop frames, a glow and a solid cell are drawn with Core Graphics into one mip-mapped texture atlas at launch. No image files are bundled. A flight follows a gentle sine-wave path. Each reindeer follows the same curve a little ahead, so the team snakes along it. Each one bobs and gallops out of step with the others, and they're joined by reins. Rudolph's nose glows, and a trail of golden four-point sparkles drifts down behind the sleigh. Flights are shared across displays, so only one display has Santa at a time.
- **`WindField`**: one wind field shared by all displays. It combines a slowly wandering prevailing wind, turbulence, and occasional gusts that travel across the screen as a wave.
- **`Shaders.swift`**: flakes are drawn procedurally: soft blobs, six-armed dendrites, hexagonal plates and needles. Each has a faint cool halo so it shows up on white windows. The shovel is drawn the same way: a red blade with ribs and a metal wear strip, a wooden shaft and a D-grip. Snow fills the blade as you dig. The ground pass samples the height map with Catmull-Rom interpolation and adds slope lighting, subsurface blue at depth, valley shading, grain, sparkles and a soft powdery edge.

### Testing tilt without moving the Mac

```sh
defaults write com.macthemes.snowfall debugTiltDegrees -float 20   # tilt right 20°
defaults delete com.macthemes.snowfall debugTiltDegrees            # back to the real sensor
```
