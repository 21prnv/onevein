# OneVein and Flutter

`flutter/` is the example app Tasks once more, written in Flutter: the same screens, colours, sizes and 10,000 rows. It
has no reminders, because Flutter needs an extra plugin for them. That makes it a little smaller than it would be.

Measured on 29 and 30 December 2026 on a MacBook with an M5 chip, with finished builds of OneVein at Blood 0.0.25 and
of Flutter 3.47.7. Each number is the middle one of all runs, and the two apps took turns.

## Mac

| | OneVein | Flutter | |
| --- | --- | --- | --- |
| App, for Apple chips only | 1.9 MB | 19.9 MB | 10 times smaller |
| The same, zipped | 0.9 MB | 8.0 MB | 9 times smaller |
| From start to the first frame | 132 ms | 187 ms | 1.4 times faster |
| Memory after the start | 42 MB | 71 MB | 41% less |
| Memory after scrolling | 92 MB | 127 MB | 27% less |
| Processor time for a frame while scrolling | 1.1 ms | 2.4 ms | half as much |
| Graphics time for a frame while scrolling | 2.2 ms | 0.4 ms | **about 5 times more** |
| Frames a second, on a 120 Hz screen | 120 | 120 | the same |

## Web

Flutter was built with `--wasm`, its faster way.

| | OneVein | Flutter | |
| --- | --- | --- | --- |
| Download, compressed with gzip | 554 KB | 2,334 KB | 4 times smaller |
| From opening the page to the first picture, without a network | 185 ms | 282 ms | 1.5 times faster |
| Processor time for a frame, all parts of the browser | 6.6 ms | 6.2 ms | about the same |
| Frames a second, on a 60 Hz screen | 60 | 60 | the same |

## What this does not show

- Phones, Windows and Linux were not compared.
- It is one app with one simple list, on one fast computer. An app with many pictures or effects may turn out differently.
- The windows on the Mac were open but out of sight. Both apps still drew every frame.
- The graphics time was measured in one way only, and it moves with the speed the chip picks: from 1.8 to 3.4 ms for
  OneVein and from 0.2 to 0.6 ms for Flutter. OneVein took more in every run.
- The two count their first frame at slightly different moments: OneVein when it hands the frame to macOS, and Flutter
  when it puts the picture into its window.

## Do it again

You need a Mac with an Apple chip, Flutter 3.47.7, Node 24 and a browser made from Chromium.

```bash
(cd examples/tasks && ../../bin/onevein build mac && ../../bin/onevein build web)
cd compare/flutter
flutter build macos --release
flutter build web --release --wasm --no-web-resources-cdn
cd ../measure
ditto --arch arm64 ../flutter/build/macos/Build/Products/Release/FlutterTasks.app build/FlutterTasks.app
codesign --force --deep -s - build/FlutterTasks.app
./mac.sh ../../examples/tasks/build/mac/Tasks.app         # or build/FlutterTasks.app
./mac.sh ../../examples/tasks/build/mac/Tasks.app start
node web.mjs ../../examples/tasks/build/web onevein       # or ../flutter/build/web flutter
```

Leave out the first run after a build: macOS checks a new app then, which takes seconds. `mac.sh` loads the same small
library into both apps. It sends the wheel events and counts frames and time.
