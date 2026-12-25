<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Headroom icon">
</p>

<h1 align="center">Headroom</h1>

<p align="center">
  A small Mac menu bar app that shows what uses your memory, CPU and disk, and cleans up what you do not need.
</p>

<p align="center">
  <img src="docs/images/memory.png" width="380" alt="The Memory tab in dark mode">
  <img src="docs/images/cpu.png" width="380" alt="The CPU tab">
</p>
<p align="center">
  <img src="docs/images/clean-up.png" width="380" alt="The Clean up tab">
  <img src="docs/images/details.png" width="380" alt="Why Headroom offers one item for removal">
</p>
<p align="center">
  <img src="docs/images/storage.png" width="380" alt="The Storage tab">
  <img src="docs/images/light.png" width="380" alt="The Memory tab in light mode">
</p>

The pictures show example data.

## What it does

- **Menu bar.** Buddy lives in a small room and grows with the memory in use. The space above its head is the memory that is free. When memory gets tight, Buddy is squeezed with its eyes shut and turns orange or red. The room turns red when the disk has less than 10 GB free. Hover over it for the numbers.

  <img src="docs/images/buddy.png" width="360" alt="Buddy at rest, growing, squeezed, and in orange and red">

- **Memory.** Lists apps and command line tools by the memory they use. You can quit or force quit them. Ten `node` processes show which script each one runs and where.
- **CPU.** Shows how busy your Mac is, which apps and tools cause it, and when macOS slows down because of heat. The numbers are parts of the whole Mac, so they add up to the total.
- **Storage.** Shows what fills your disk, folder by folder. The first scan takes about 15 seconds on an M series MacBook Air with 2.3 million files. A rescan usually takes under a second, because it reads only the folders that changed.
- **Clean up.** Finds caches that tools can download or build again, packages of projects you have not touched for 30 days, and Git worktrees whose work is already merged.

## How it keeps your files safe

- Every item goes to the Trash. Headroom never deletes a file directly. Emptying the Trash is a separate button that always asks first.
- Each item shows the checks that ran, such as "No program of yours has it open".
- The checks run again right before each move. If something changed, the item stays.
- Only items that can be made again are ticked at the start. Everything else is under "Look first".
- A cache is locked while its app or tool uses it.
- A worktree is offered only when it is merged, has no uncommitted files, and was not used for 12 hours. Files that Git ignores and that exist only there are named in a warning.
- Settings, keys, mail, photo libraries and other app data are refused.

Headroom makes no network calls and collects nothing.

## Install

You need macOS 15 or later and the Swift 6 tools. Xcode is not needed.

```sh
xcode-select --install   # only if you do not have the Command Line Tools
git clone https://github.com/Jainex17/headroom.git
cd headroom
./scripts/install.sh
```

The script builds the app, copies it to `/Applications` and opens it. It also turns on "Open at login" the first time. You can turn that off in the settings.

The first build makes a signing certificate that stays on your Mac, in `~/Library/Application Support/Headroom/signing`. macOS ties Full Disk Access to the signature, so without a fixed one you would have to allow access after every update.

### Full Disk Access

This is optional. Without it, Headroom skips Desktop, Documents, Downloads, Pictures and other private folders, and says so in the Storage tab. To include them, choose **Allow...** there and turn on Headroom in System Settings.

### Uninstall

Turn off "Open at login", quit Headroom from its settings, then remove `/Applications/Headroom.app` and `~/Library/Application Support/Headroom`.

## How light it is

Headroom is two programs. The menu bar part is written in Objective-C, runs all the time and needs about 9 MB of memory and less than 0.05% of one CPU core. The panel is written in SwiftUI, starts when you click the icon, needs about 15 to 30 MB, and quits 10 seconds after you close it.

These numbers come from one M series MacBook Air with macOS 26.

## Limits

- It lists only your own processes. Quitting other users' processes needs admin rights. The CPU tab counts their work in the macOS row.
- It does not find leftovers of apps you removed.
- It knows about a merge only after Git has fetched it.
- The Liquid Glass look needs macOS 26. Earlier versions show a normal blur.

## Development

```sh
swift build            # debug build
./scripts/test.sh      # all tests, in temporary folders only
./scripts/build.sh     # dist/Headroom.app
```

| Folder | What is in it |
|---|---|
| `Sources/Headroom` | The menu bar program |
| `Sources/HeadroomPanel` | The panel |
| `Sources/HeadroomCore` | Processes, clean up rules, safety checks |
| `Sources/CDiskWalk` | The disk scanner in C |
| `Tests` | Tests for everything without a window |

[docs/DESIGN.md](docs/DESIGN.md) explains how the parts work and why.

## License

[MIT](LICENSE)
