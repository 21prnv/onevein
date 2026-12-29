# OneVein

Write one app in [Blood](https://github.com/anomalyco/blood) and run it on Mac, Windows, Linux, web, iPhone and Android.

Blood's official `ui` library draws the screens. OneVein adds what turns them into an app: a folder for
each platform, and one command to create, run and build.

> **Early days.** Blood itself is pre-alpha, and OneVein is newer still. Try it and tell us what breaks, but
> don't ship an app with it yet. [What is missing](#what-is-missing) is a long list.

![The same app on Mac, Windows, Linux, web, iPhone and Android](docs/all-platforms.png)

## Set up

You need [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25) and a Mac, or a computer with
[Linux or Windows](#linux-and-windows), which can't build for Mac and iPhone.

```sh
git clone https://github.com/21prnv/onevein.git
cd onevein
blood pkg fetch
blood build onevein.main -o bin/onevein
export PATH="$PATH:$PWD/bin"
```

| To build for | You also need |
| --- | --- |
| Mac, iPhone | Xcode, on a Mac |
| Linux | clang 19 and a few packages, on Linux |
| Windows | LLVM and Microsoft's Build Tools, on Windows |
| Android | Android Studio, with the NDK ticked in SDK Manager |
| Web | On a Mac the same NDK, for its WebAssembly linker. Elsewhere clang and lld |

## Use

```sh
onevein create my_app
cd my_app
onevein run            # or: run web, run ios, run android
onevein build          # all that your computer can, or name one
onevein test
```

`run` builds the app and opens it, on your own computer if you name no platform. For a phone it uses one that is
already on, or starts a simulator or emulator. `--device NAME` picks one. `onevein help` lists every option.

## Linux and Windows

Blood builds for Linux only on Linux, and for Windows only on Windows. Without such a computer, GitHub builds your app
there for free if its code is public: [check.yml](.github/workflows/check.yml) does that for the examples, and has
every command it takes.

**Linux** needs clang 19 or newer, some packages, and wgpu-native, which draws the app. If one of them is missing,
`onevein build linux` tells you the commands to get it. The finished app is a folder in `build/linux`, with the program,
one library, your assets, an icon and a `.desktop` file for the system's menu. It was tried on X11. Blood also
supports Wayland, but there we did not try it.

**Windows** needs [LLVM](https://releases.llvm.org) and Microsoft's
[Build Tools](https://visualstudio.microsoft.com/downloads/) with "Desktop development with C++". Build `onevein`
itself with `-o bin/onevein.exe`. The finished app is a folder in `build/windows` with one `.exe` and your assets.

Neither has an installer or a signature yet, so Windows warns people before they open an app they downloaded.

## Live changes

Leave `onevein run` running and save a change in `app/` or `assets/`. About one to four seconds later the
running app has it, and is still where you were: the same page, the same place in the list, the same half
typed text. If the code has a mistake, you read about it in the terminal and the app goes on as it was.

- What stays is `State`. That is why it has `@derive(std.Json)` above it, which every type inside it
  needs too. A new field needs a value to start with, such as `count: u64 = 0`. Without one, the app
  starts again from the beginning.
- The keyboard closes. On Android the screen is empty for about a second, because the app starts again.
- A change in `platforms/`, `onevein.json` or `icon.png` needs a new `onevein run`.
- These builds are about six times slower than finished ones, which is still 0.24 ms for a frame in
  `bench`. `onevein run --release` runs a finished one, without live changes.

## What is in an app

| Path | What it is |
| --- | --- |
| `app/` | Your code. Every platform runs it. |
| `onevein.json` | The app's name, ID and version, in one place. |
| `icon.png` | The app's icon. |
| `platforms/` | One small folder per platform, for permissions and other platform settings. |
| `.onevein/` | The framework itself. `onevein` puts it here and keeps it up to date, so Git ignores it. |
| `build/` | The finished apps. |

`app/app.blood` must have `State` (with an `env` field and `@derive(std.Json)`), `Msg` (with a `Vein` case), `State.new`,
`draw` and `on`. The starter app shows all of them.

## The icon

`icon.png` is one square picture, best 1024 by 1024 and filled up to its edges. `onevein` makes the rest
from it: every size, round corners and a margin on the Mac, a version for Android that phones can cut into
their own shape, and icons for a browser, which can also install the page as an app.

Android shows the icon while the app starts, on white or on almost black, as the phone is set. To change
those colours, make `platforms/android/res/values/onevein.xml` and `values-night/onevein.xml` with your
own `onevein_paper`.

## Pages and tabs

Every page has a path, such as `settings` or `task/12`. `vein.pages` draws the one on screen:

```blood
vein.pages(mut v, s.env, |e| Msg.Vein(e)) { mut v, move page =>
    match page.part(0) {
        "task" => task(s, page, mut v)
        _ => home(s, page, mut v)
    }
}
```

`s.env.open("task/12")` opens a page and `s.env.back()` closes it. Each platform gets its own way back:

| Platform | Pages | Going back |
| --- | --- | --- |
| iPhone | Slide in from the right | A swipe from the left edge, which the page follows |
| Android | Fade | The back gesture or button. On the first page it leaves the app. |
| Web | Fade | The browser's back button. Each page has its own link. |
| Mac | Slide in from the right | Escape or Command-[ |
| Windows, Linux | Fade | Escape or Alt and the left arrow |

`vein.header` draws a title and a back button. For tabs, call `env.tabs(["tasks", "settings"])` in
`State.new` and put `vein.tabs` under the pages. Each tab keeps its own pages. `vein.icon` has twelve icons that look the same
everywhere. `examples/tasks` uses all of it.

Leave `s.env.top` points free at the top of a page and `s.env.bottom` at the bottom. `vein.header`,
`vein.tabs` and `vein.list` do that by themselves.

## Light and dark

Draw with `s.env.colours()` and the app is light or dark, as the phone or computer is. It changes at once
when the user switches, and so do the status bar icons.

- `s.env.look` is what the user picked in the app: `Device`, `Light` or `Dark`. `Msg.Vein(.Look(.Dark))` sets it.
- `s.env.accent` is your app's own colour. Set it in `State.new`.
- `vein.button` and `vein.switch` use these colours, and words on your colour are white or black, whichever
  is easier to read. Blood's own `ui.kit` controls work too, with `s.env.theme()`, but their colour is always red.

## Lists

`vein.list` draws a list of any length and scrolls it the way each platform does. On the iPhone and Mac
it hangs past its end and swings back. Everywhere else it stops. Only the rows on screen are drawn,
and each one is as tall as what is in it. `56.0` is how tall you expect a row to be, for the rows nobody saw yet.

```blood
vein.list(mut v, s.env, "tasks", s.tasks.len(), 56.0, |e| Msg.Vein(e)) { mut v, i =>
    v.text("name", s.tasks[i].name)
}
```

`vein.scroll` does the same for a page that may be taller than the screen:

```blood
vein.scroll(mut v, s.env, "about", |e| Msg.Vein(e)) { mut v => about(s, mut v) }
```

- `s.env.scroll_to("tasks", 0.0)` goes to the top and `s.env.scroll_to_row("tasks", 40)` to a row.
- `s.env.scroll_to_end("chat")` goes to the end, and stays there when rows come in, until somebody scrolls.
- `s.env.at_end("chat")` tells whether the end is in sight, and `s.env.offset("tasks")` how far it is scrolled.
- A new page starts at its top, and the page below keeps its place.
- A field that gets the focus scrolls into sight, also when the keyboard would cover it.

## Typing

`vein.field` is a line of text that people can type in. Your app keeps the text, and gets the new one after
every change:

```blood
let f = vein.Field { label: "Email", hint: "you@example.com", purpose: .Email, enter: .Next }
vein.field(mut v, s.env, "email", s.email, f, |move t| Msg.Email(move t), .None)
```

- `purpose` picks the keyboard on a phone: `Text`, `Email`, `Number`, `Link` or `Secret`, which shows dots.
- `enter` is what the Enter key says and does. `Next` moves to the next field, `Send` stays in this one, and
  `Done`, `Search` and `Go` close the keyboard. The last argument is a message to send when it is pressed.
- `s.env.type_in("email")` lets people type in that field right away.

`vein.area` is the same for longer texts. It grows with what is typed, and is as good in a page that scrolls:

```blood
let a = vein.Area { label: "Note", lines: 3, most: 8 }
vein.area(mut v, s.env, "note", s.note, a, |move t| Msg.Note(move t), .None)
```

It starts with room for 3 lines and stops growing at 8. Without `most` it never stops. The last argument is a
message for the Enter key, as in a chat: on a computer, Enter then sends it, and Shift and Enter start a new
line. On a phone, Enter always starts a new line.

While the keyboard is open, the app gets the space above it and `vein.tabs` hides.

## Saving

```blood
s.env.save("name", s.name)          // keep it on the device
let name = env.saved("name") ?? ""  // read it back in State.new, the next time the app starts
```

This is for settings and short lists, because all of it is read when the app starts. It is not a place for
passwords. What the user picked in `s.env.look` is saved by itself.

## The internet

`s.env.get` asks a server for something, under a name you choose, and the app goes on while it waits:

```blood
s.env.get("pets", "https://example.com/pets")
```

When the answer is there, `on` gets an event, and reads it as JSON or as text:

```blood
.Vein(e) => {
    s.env.on(e)
    if e.answers("pets") { s.pets = s.env.json<Vec<Pet>>("pets") ?? [] }
}
```

`Pet` needs `@derive(std.Json)` and only the parts your app uses. While drawing, `s.env.load("pets")` is
`Idle`, `Waiting`, `Done` or `Failed`, and `s.env.trouble("pets")` says what went wrong in a sentence you can show.

- `s.env.ask("save", vein.Ask { url, method: "POST", headers: [("Authorization", token)], body })` sends anything else.
- `vein.encoded(words)` makes any text fit in an address.
- Asking again under the same name drops the older request. `s.env.cancel("pets")` drops it too.
- In a test, `s.env.pretend("pets", 200, "[]")` answers for the server.

A server that stays silent for 30 seconds counts as failed. OneVein keeps no cookies. Phones only allow
`https` unless you change the files in `platforms/`, and a browser only lets a page read a server that
[allows it](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/CORS). `examples/weather` uses all of it.

## Pictures

```blood
vein.picture(mut v, s.env, "cat", vein.Picture { from: "https://example.com/cat.jpg", label: "A cat", h: .Fixed(200.0) })
```

`from` is an address, or the name of a file in your app's `assets` folder, which goes into every build. The
picture loads by itself, fades in, and stays on the device for the next time if the server allows it. It is
cut to the size it has on screen, so a large photo doesn't take more memory than a small one.

- `fit` is `Fill`, which cuts off what doesn't fit the box, or `Inside`, which shows all of the picture.
- `w` and `h` are the size of the box. It fills the space it gets if you leave them out.
- `radius` makes the corners round.
- `label` is what a screen reader says. Leave it out for a picture that is only decoration.

JPEG, PNG, WebP and GIF work everywhere, but a GIF doesn't move. A picture that can't be loaded leaves an empty
box and a note in the log, and is tried again the next time it comes on screen. `examples/photos` is a
gallery of 100 photos.

## What the device can do

```blood
let _ = s.env.launch("https://example.com")  // or mailto:, tel: and sms:
s.env.share("https://example.com")           // the device's own share menu
s.env.clip("Some text")                      // puts it on the clipboard
s.env.buzz(.Done)                            // a short vibration: .Tap, .Done or .Wrong
```

`launch` returns false for any other kind of link, so an address from a server cannot do harm. A browser
without a share menu copies the text instead, and says so. Windows and Linux copy it too. Vibration works on phones, on a Mac with a finger
on its trackpad, and on the web only in some Android browsers.

## Photos from the camera and the library

```blood
s.env.photo("me", .Camera)   // or .Library
```

When the user is done, `on` gets an event, as with an answer from the internet:

```blood
.Vein(e) => {
    s.env.on(e)
    if e.answers("me") && s.env.picked("me") is .Some(photo) { s.me = photo.clone() }
}
```

`photo` is a name such as `photo:3f2a.jpg`. Give it to `vein.Picture` to show the photo, to `s.env.save` to find
it again next time, and to a request to send it: `vein.Ask { url, method: "PUT", photo }`. The device keeps the
photo until you call `s.env.discard(photo)`.

- Every photo is an upright JPEG of at most 4096 pixels a side, without the place where it was taken.
- If the user closes the camera or the library, nothing happens. If something is wrong, `s.env.trouble("me")` says it.
- A computer opens a window to pick a file for both. A browser opens the camera only on a phone.
- An iPhone shows the user why you want the camera. The sentence is in `platforms/ios/Info.plist`.
- The app never sees the rest of the library, so it needs no permission for it.

`examples/photos` uses all of it.

## Where the device is

```blood
s.env.locate("here", .Area)   // or .Spot
```

The first time, the device asks the user. The answer comes as an event, like all others:

```blood
if e.answers("here") && s.env.place("here") is .Some(at) { ... }   // at.lat, at.lon and at.within, in metres
```

`Area` is the part of town. It is quick, and enough for the weather or for shops nearby. `Spot` is as exact as the
device can. If there is no place, `s.env.trouble("here")` says why: the user said no, location is turned off, or
nothing was found within 30 seconds. It is always asked once, and an app can't follow the user.

- **Android** needs a line in `platforms/android/AndroidManifest.xml`, which new apps don't have, because the Play
  Store shows it to people: `<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />`. For
  `Spot`, add another one with `ACCESS_FINE_LOCATION`.
- **iPhone and Mac** show the user why you want to know. The sentence is in the `Info.plist` files in `platforms/`.
- **The web** only allows it on `https` pages and on your own computer.
- **Windows and Linux** can't do it yet, and `s.env.trouble("here")` says so.

`examples/weather` has a button for the weather where you are.

## Reminders

A reminder is a notification that the app plans itself. The phone shows it also while the app is closed, without
a server or the internet.

```blood
s.env.remind("water", vein.Reminder {
    title: "Water the plants",
    text: "The fern looks dry.",
    when: .After(3600.0),              // or .Daily { hour: 8, minute: 30 }
    page: "plant/2",                   // opens when the user taps it
})
s.env.drop_reminder("water")
```

A new reminder takes the place of an older one with the same name. The first time, the device asks the user, and
the answer comes as an event for `"water"`. `s.env.trouble("water")` says it if the user does not want any.

- **Android** needs two lines in `platforms/android/AndroidManifest.xml`, which new apps don't have:
  `<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />` to show them, and one with
  `RECEIVE_BOOT_COMPLETED` to plan them again after the phone restarts. A resting phone may show one some
  minutes late.
- **The web** only shows them while the page is open, and phones' browsers mostly don't show them at all.
- **Windows and Linux** can't do it yet, and `s.env.trouble("water")` says so.
- Messages from a server (push) are not there yet.

`examples/tasks` has a button that reminds you of a task.

## What is in this folder

| Path | What it is |
| --- | --- |
| `cli/` | The `onevein` command, written in Blood. |
| `framework/vein/` | What the framework gives your app. |
| `framework/host/` | What all platforms share: the running app, its input and its window. |
| `framework/mac`, `web`, `ios`, `android` | The code that runs an app on each platform. |
| `framework/desk/` | The same for Linux and Windows. |
| `template/` | What `onevein create` copies. |
| `examples/tasks/` | A task list with 10,000 rows, and a speed test in `bench/`. |
| `examples/weather/` | The weather in any city and where you are, from a public server. |
| `examples/photos/` | A gallery of 100 photos from a public server, and your own. |

`bin/onevein` finds `framework/` and `template/` next to `bin/`, so keep them together.

## Results

A new app builds for Mac, iPhone, Android and the web in 19 seconds. Work for one frame while scrolling the 10,000 row
list, where a 60 Hz screen allows 16.7 ms:

| Platform | Typical | 95% of frames under | App size |
| --- | --- | --- | --- |
| iPhone 17 Pro simulator | 0.57 ms | 1.1 ms | 2.9 MB |
| Android emulator | 1.1 ms | 2.6 ms | 0.7 MB |
| Web, in a Chromium browser | 0.4 ms | 0.8 ms | 1.3 MB app file (0.5 MB compressed), plus 0.2 MB of page code |

These times are from the first version, on 28 December 2026. Android then drew 60 frames a second, with 5 of
645 frames late. The sizes are from 29 December.

`bench` leaves out real text and the GPU. There a frame takes 39 microseconds, for 1,000 rows and for
1 million. In the first version, which had no tabs, search or themes, it was 27.

The phones, the web and the Mac app ran on one Mac, and Linux and Windows on GitHub's computers, which draw without
a graphics card. No real phone was tested.

### Next to Flutter

The same Tasks app, written in both and measured in the same way on one Mac:

| | OneVein | Flutter |
| --- | --- | --- |
| Mac app | 1.9 MB | 19.9 MB |
| Mac: start to first frame | 132 ms | 187 ms |
| Mac: memory after scrolling | 92 MB | 127 MB |
| Mac: processor time for a frame | 1.1 ms | 2.4 ms |
| Mac: graphics time for a frame | 2.2 ms | 0.4 ms |
| Web: download, compressed | 554 KB | 2,334 KB |
| Web: processor time for a frame | 6.6 ms | 6.2 ms |

Both keep up with the screen while scrolling. OneVein is smaller and starts sooner, and Flutter
is easier on the graphics card. Phones, Windows and Linux were not compared. [How it was measured](compare/README.md).

## What is missing

- **Stores:** builds are for testing. iPhone builds run only in the simulator, and Android builds are
  signed with Android Studio's test key.
- **Lists:** they only scroll up and down, and have no scroll bar.
- **Web:** finger scrolling was tried with simulated touches, not on a real phone.
- **Typing:** the words in a `vein.area` all look the same, with no bold or links. Android has no @ key in
  front for `Email`.
- **Screen readers:** rows have no name of their own on the web, and are plain text on the iPhone.
- **Windows and Linux:** no installers, camera, location, reminders or screen readers. In a `vein.area`, a word in
  Chinese or Japanese only shows once it is finished.
- **Pictures:** Android has room for 16 MB of them at a time, which is nearly three full screens at two
  pixels per point.
- **Notifications:** only those the app plans itself, not from a server. On the Mac they were built but not
  tried.
- Following the user's location while they move.
- Video, and picking more than one photo at a time.

## License

MIT. See [LICENSE](LICENSE) and [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
