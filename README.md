# Starmap Navigator

A Mac app that shows the real stars within 100 light years of the Sun in 3D. Turn the map, filter it, centre it on any star, plan routes with hops, see how long a flight takes outside and on board, watch how people could spread from star to star, and keep notes and views.

It has six looks with the same features. Everything works with the keyboard too, and nothing is loaded from the internet.

| Bridge | Dial | Chart |
|---|---|---|
| ![Bridge: dark blue panels around the map](pictures/bridge.png) | ![Dial: the map in a round scale](pictures/dial.png) | ![Chart: a bright printed star chart with a list](pictures/chart.png) |
| **Dark** | **Green** | **Blood** |
| ![Dark: iron, brass and parchment](pictures/dark.png) | ![Green: a green screen with large keys beside it](pictures/green.png) | ![Blood: black, white and red stamps](pictures/blood.png) |

For a route, the route view shows only what matters: the map moves to the middle of the route, lays it across the window, and leaves out what is farther away. The other stars are dim, or hidden.

![The route view: the way to TRAPPIST-1 with its stops, and a few dim stars around it](pictures/route-view.png)

*Written in [Blood](https://github.com/anomalyco/blood), an early pre-alpha language.*

## Get it

There is no release yet, so build it yourself. It takes a minute, see below.

A finished app from someone else is not notarized by Apple, so macOS blocks it the first time. Open it once, then go to System Settings, Privacy & Security, and choose "Open Anyway". An app that you build yourself opens at once.

## Build it

You need a Mac with Apple silicon, macOS 15 or newer, the Xcode Command Line Tools, and Blood 0.0.28.

```sh
tools/bundle.sh
open "build/Starmap Navigator.app"
```

The app has everything inside, so you can move it to Applications. While you work on the code:

```sh
cd app
blood test --release
blood run --release
```

If Blood says that it refused `libLLVM.dylib`, it found an old LLVM for Intel. Set `BLOOD_LIBLLVM` to the path of a newer one, for example from `brew install llvm@20`.

## Keys

| Key | What it does |
|---|---|
| Command-1 to 6 | Bridge, Dial, Chart, Dark, Green, Blood |
| Command-F | find a star |
| L | the list of stars |
| E | the expansion planner |
| N | the note of the selected star. Escape goes back to the map |
| R | the route view, once there is a route |
| O | the other stars in the route view |
| V | the saved views |
| Command-S | save this view |
| [ and ] | radius down or up by 1 light year |
| Arrow keys | turn the map |
| I | hide or show the facts in a narrow window |
| Command-comma | settings |

In a note: Command-B is bold, Command-I italic, Command-K a link, and Command-Return ticks a checkbox. `#`, `>`, `-`, `1.` or `[]` with a space at the beginning of a line format it. Tab moves a line of a list to the right.

## Where your notes are

On your Mac only, in `~/Library/Application Support/Starmap Navigator/`. `notes.json` has the notes as Markdown, and the folder `older notes` keeps the last ten versions. The saved views are in `views.json`.

## Data

9,219 stars with the Sun, 792 brown dwarfs or borderline objects and 542 planets, from ESA's Gaia mission, SIMBAD and the NASA Exoplanet Archive. Many temperatures, sizes and masses are estimates, and the app marks them. "About the data" in the settings has the credits. Details, credits and known gaps: [data/README.md](data/README.md).

## Licence

- **Code:** MIT, see [LICENSE](LICENSE).
- **Data:** not MIT. `data/stars.csv` is for non-commercial use only ([CC BY-NC 3.0 IGO](LICENSES/CC-BY-NC-3.0-IGO.txt)), and `data/names.csv` is under the [ODbL](LICENSES/ODbL-1.0.txt). See [data/README.md](data/README.md).
- **Fonts:** Anton, Archivo, Chakra Petch, Courier Prime, Grenze, Grenze Gotisch, IBM Plex Mono, JetBrains Mono, Michroma, OpenMono, Saira Condensed, Sora and VT323, under the SIL Open Font License, see [LICENSES](LICENSES).
- **The Blood look** follows the website of the Blood language, [blood-lang.org](https://blood-lang.org), copyright 2026 Anomaly, MIT, see [LICENSES/MIT-Blood.txt](LICENSES/MIT-Blood.txt). OpenMono is also by Anomaly. This app is not made or endorsed by them.
- **A finished app contains the code and both data files,** so you may share it freely, but not sell it or use it commercially without asking ESA.
