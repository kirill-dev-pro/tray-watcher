<img src="docs/img/icon.png" width="96" alt="">

# Tray Watcher

A Mac menu bar app that turns orange when an app, a process or a browser tab takes far more processor or memory than it usually does, and shows which one.

**[tray-watcher.kcrz.dev](https://tray-watcher.kcrz.dev/)** · [Download](https://github.com/kirill-dev-pro/tray-watcher/releases/latest/download/Tray-Watcher.zip) (macOS 14 or later, Apple silicon)

<img src="docs/img/panel.webp" width="350" alt="The panel: what is unusually high, the busiest apps, the biggest in memory, and browser tabs by name">

## What it does

- **Unusual, not just big.** It remembers how much each app and site usually takes, and flags what goes well past that. Processor load is a one-minute average, so short bursts don't count. "This Is Normal" quiets a line.
- **Apps as a whole.** Helper processes are added up under their app, as Activity Monitor groups them; scripts are shown by their own name, not as `node` or `python3`.
- **Browser tabs by name**, in Google Chrome and Ardia, with buttons to go to a tab or close it. Other browsers are one line each.
- **Set up by itself.** At the first start it offers to move to Applications and adds itself to the login items; later it installs new releases on its own. Both can be turned off in its menu.
- **English and Russian**, as the Mac is set; the panel's menu can fix either.

100% is one processor core.

## Chrome tabs

Chrome doesn't tell other programs which process a tab is in. Tray Watcher asks over Chrome's remote debugging, which you turn on in `chrome://inspect/#remote-debugging` (Chrome 144 or later; the panel opens the page). Chrome then asks for permission each time it starts, and shows a bar saying that it's controlled by automated software while Tray Watcher is connected.

That access lets a program do anything in Chrome. Tray Watcher uses it to read tab titles, addresses and processor time, and to show or close a tab when you click; see [`Sources/Browsers.swift`](Sources/Browsers.swift). It's off until you turn it on.

## Privacy

It goes online for one thing: to ask GitHub for its latest release, at the start and every six hours, and to download it. "Update Automatically" in the menu turns that off. There is no account and no analytics. What it learns is in `~/Library/Application Support/Tray Watcher/habits.json`; sites are stored there as hashes.

## How it works

- Every ten seconds it reads all processes with `ps`, and the user's own with `proc_pid_rusage`.
- "Usually" is the level something stays under 90% of the time, known after its first hour. The limits are in `Limits` in [`Sources/Engine.swift`](Sources/Engine.swift).
- A tab reports how much CPU time its process has used; the process with the same number is the tab's.

- A new release is installed only if it's signed with the same Developer ID as the running app; see [`Sources/Updater.swift`](Sources/Updater.swift). A build of your own isn't signed with it and doesn't update itself.

## Build

```sh
./build.sh                # build, check, install to /Applications and open
./build.sh --no-install   # build and check
```

It needs Xcode. For a look without the interface: `"build/Tray Watcher.app/Contents/MacOS/Tray Watcher" --print 20`.

`make-icon.mjs` and `make-pictures.sh` draw the icon and the page's pictures; `release.sh` makes a signed and notarized release. The page is `docs/`.

## License

MIT
