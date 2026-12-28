# OneVein

Write one app in [Blood](https://github.com/anomalyco/blood) and run it on Mac, web, iPhone and Android.

Blood's official `ui` library draws the screens. OneVein adds what turns them into an app: a folder for
each platform, and one command to create, run and build.

> **Early days.** Blood itself is pre-alpha, and OneVein is newer still. Try it and tell us what breaks, but
> don't ship an app with it yet. [What is missing](#what-is-missing) is a long list.

![The same app on Mac, web, iPhone and Android](docs/all-platforms.png)

## Set up

You need a Mac and [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25).

```sh
git clone https://github.com/21prnv/onevein.git
cd onevein
blood pkg fetch
blood build onevein.main -o bin/onevein
export PATH="$PATH:$PWD/bin"
```

| To build for | You also need |
| --- | --- |
| Mac, iPhone | Xcode |
| Android | Android Studio, with the NDK ticked in SDK Manager |
| Web | The same NDK, for its WebAssembly linker |

## Use

```sh
onevein create my_app
cd my_app
onevein run            # or: run web, run ios, run android
onevein build          # all four, or name one
onevein test
```

`run` builds the app and opens it. It uses a phone that is already on, or starts a simulator or
emulator. `--device NAME` picks one. `onevein help` lists every option.

## What is in an app

| Path | What it is |
| --- | --- |
| `app/` | Your code. Every platform runs it. |
| `onevein.json` | The app's name, ID and version, in one place. |
| `platforms/` | One small folder per platform, for permissions and other platform settings. |
| `.onevein/` | The framework itself. `onevein` puts it here and keeps it up to date, so Git ignores it. |
| `build/` | The finished apps. |

`app/app.blood` must have `State` (with a `top` field), `Msg`, `State.new`, `theme`, `draw` and `on`.
The starter app shows all of them.

## What is in this folder

| Path | What it is |
| --- | --- |
| `cli/` | The `onevein` command, written in Blood. |
| `framework/vein/` | What the framework gives your app. |
| `framework/mac`, `web`, `ios`, `android` | The code that runs an app on each platform. |
| `template/` | What `onevein create` copies. |
| `examples/tasks/` | A task list with 10,000 rows, and a speed test in `bench/`. |

`bin/onevein` finds `framework/` and `template/` next to `bin/`, so keep them together.

## Results, 28 December 2026

A new app builds for all four platforms in 19 seconds. Work for one frame while scrolling the 10,000 row
list, where a 60 Hz screen allows 16.7 ms:

| Platform | Typical | 95% of frames under | App size |
| --- | --- | --- | --- |
| iPhone 17 Pro simulator | 0.57 ms | 1.1 ms | 2.2 MB |
| Android emulator | 1.1 ms | 2.6 ms | 1.1 MB |
| Web, in a Chromium browser | 0.4 ms | 0.8 ms | 0.8 MB app file (0.3 MB compressed), plus 0.2 MB of page code |

Android drew 60 frames a second, with 5 of 645 frames late. In `bench`, which leaves out real text and
the GPU, a frame takes 26 microseconds for 1,000 rows and for 1 million rows. All of it ran on one Mac. No real phone was tested, and
nothing was compared with Flutter.

## What is missing

- **Stores:** builds are for testing. iPhone builds run only in the simulator, and Android builds are
  signed with Android Studio's test key.
- **App icons:** every app has the platform's blank icon.
- **iPhone:** the list stops when the finger lifts. `ui` has no glide there yet.
- **Web:** a finger can't scroll the list on a phone's browser. Text width is estimated, not measured, so
  give big text a full-width box, as the starter app does.
- **Android:** the status bar icons stay white on the light theme.
- **Mac:** `ui` drops a scroll if the list moved more than about a screen since the last frame. Android had
  the same problem, and `framework/vein/wheel.blood` fixes it there.
- **Screen readers:** rows have no name of their own on the web, and are plain text on the iPhone.
- **Windows and Linux:** no builds, and the command itself was only tried on a Mac.
- Not started: more than one page, text entry, saved data, camera and other phone features, live reload.

## License

MIT. See [LICENSE](LICENSE) and [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
