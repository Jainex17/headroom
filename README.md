<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Headroom icon">
</p>

<h1 align="center">Headroom</h1>

<p align="center">
  A small Mac menu bar app that shows what uses your memory, CPU and disk, and cleans up what you do not need.<br>
  It also opens apps, keeps a clipboard history, expands snippets, finds emoji and keeps your Mac awake.
</p>

<p align="center">
  <a href="docs/video/headroom.mp4"><img src="docs/video/preview.webp" width="800" alt="Headroom in use: quitting an app, cleaning up the disk, keeping the Mac awake, and pasting a snippet, a picture and an emoji"></a><br>
  <a href="docs/video/headroom.mp4">Watch it with sound</a>
</p>

<p align="center">
  <img src="docs/images/memory.png" width="270" alt="The Memory tab in dark mode">
  <img src="docs/images/cpu.png" width="270" alt="The CPU tab">
  <img src="docs/images/storage.png" width="270" alt="The Disk tab">
</p>
<p align="center">
  <img src="docs/images/clean-up.png" width="270" alt="The Clean up page">
  <img src="docs/images/details.png" width="270" alt="Why Headroom offers one item for removal">
  <img src="docs/images/light.png" width="270" alt="The Memory tab in light mode">
</p>
<p align="center">
  <img src="docs/images/apps.png" width="410" alt="The list that ⌥Space opens">
  <img src="docs/images/clipboard.png" width="410" alt="The clipboard history with a picture">
</p>
<p align="center">
  <img src="docs/images/emoji.png" width="410" alt="The emoji search">
</p>

The video is an animation made from the sizes, colors and icons of the app. The pictures are the app itself. Both show example data.

## What it does

- **Menu bar.** Buddy lives in a small room and grows with the memory in use. The space above its head is the memory that is free. When memory gets tight, Buddy is squeezed with its eyes shut and turns orange or red. The room turns red when the disk has less than 10 GB free. Hover over it for the numbers.

  <img src="docs/images/buddy.png" width="360" alt="Buddy at rest, growing, squeezed, and in orange and red">

- **Free space at a glance.** Three tiles show how much memory, CPU and disk is free, in percent. They are also the tabs. Point at one to see the gigabytes.
- **Memory.** Lists apps and command line tools by the memory they use. You can quit or force quit them. Ten `node` processes show which script each one runs and where.
- **CPU.** Shows how busy your Mac is, which apps and tools cause it, and when macOS slows down because of heat. The numbers are parts of the whole Mac, so they add up to the total.
- **Disk.** Shows what fills your disk, folder by folder. The first scan takes about 15 seconds on an M series MacBook Air with 2.3 million files. A rescan usually takes under a second, because it reads only the folders that changed.
- **Clean up.** The button below the lists. Finds caches that tools can download or build again, packages of projects you have not touched for 30 days, and Git worktrees whose work is already merged.
- **One shortcut.** `⌥Space` opens Headroom. It lists what you opened last, then your apps and the windows below with the most used first. Type to find any of them, or a snippet by its name, its keyword or the words in it. Escape in one of the windows goes back to this list, and Escape here closes it.
- **Clipboard history.** Lists what you copied: text, links, pictures and files. Type to search, press Return to paste, `⇧↩` to paste without the look (a setting swaps these two), or `⌘1` to `⌘9` for the first nine. `⌘S` makes a snippet from a text. It is off until you turn it on in the settings.
- **Snippets.** Save a text once with a keyword such as `!email`. Type the keyword in any app and it turns into the text. A text can contain the clipboard, the date, the time or the place for the cursor. Snippets exported from Raycast can be imported.
- **Keep awake.** Stops your Mac from sleeping until you turn it off, for a time, while an app runs, or every week. Type `2h`, `until 5pm`, `while Slack` or `mon-fri 9-17`. It can stop when you close the laptop, or keep running with the laptop closed until the battery is at 10%. Buddy's eyes are wide open while it is on. The cup at the top of the panel turns it on and off with one click. The list also shows what else keeps your Mac awake.
- **Answers.** Type `20% off 150`, `72 f to c` or `3pm pst in ist`, and Return copies the result. It works without the internet, so it knows no currencies.
- **Ports.** Type `:3000` to see which program uses that port, and Return quits it. `:` lists every port your programs use. A whole app, or a program from the longer list, quits only on a second Return.
- **Uninstall.** Press `⌘⌫` on an app, or type `uninstall slack`. Headroom shows the app and the files it leaves behind. `⌘↩` moves them to the Trash.
- **Emoji.** Finds emoji by name or meaning and types them into the app you are in. Your clipboard stays as it is.

You can change the shortcut in the settings, and give each window one of its own.

On its first start Headroom shows a welcome window. There you pick the shortcut, allow pasting and the disk scan, and turn on the clipboard history and snippets. The settings can show it again.

## How it keeps your files safe

- Every item goes to the Trash. Headroom never deletes a file directly. Emptying the Trash is a separate button that always asks first.
- Each item shows the checks that ran, such as "No program of yours has it open".
- The checks run again right before each move. If something changed, the item stays.
- Only items that can be made again are ticked at the start. Everything else is under "Look first".
- A cache is locked while its app or tool uses it.
- A worktree is offered only when it is merged, has no uncommitted files, and was not used for 12 hours. Files that Git ignores and that exist only there are named in a warning.
- Settings, keys, mail, photo libraries and other app data are refused. Only an uninstall may move the settings and data of that one app.
- An uninstall ticks only files named after the exact identifier of the app. Files that have a similar name are listed under "Look first" and stay unless you tick them. When the app itself cannot be moved, its files stay too.

Headroom makes no network calls and sends nothing anywhere.

## What the clipboard history keeps

- It is one file in `~/Library/Application Support/Headroom/clipboard` that only your user can read. It is not encrypted.
- It holds the last 1,000 copies, for up to 90 days and up to 200 MB. A single copy over 20 MB is skipped.
- Copies that a password manager marks as private are not saved. A password copied from a normal text field is saved like any text. Delete it with `⌘⌫`.
- Deleted copies are overwritten in the file.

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

This is optional. Without it, Headroom skips Desktop, Documents, Downloads, Pictures and other private folders, and says so in the Disk tab. To include them, choose **Allow...** there and turn on Headroom in System Settings.

### Pasting and snippets

To paste into other apps and to expand snippets, Headroom needs the Accessibility permission. Choose **Allow...** next to "Paste into other apps" in the settings. Without it, Return copies your choice and you press `⌘V`.

Expanding snippets is off until you turn it on. Then Headroom looks at the keys you press in other apps, to find your keywords. It keeps only as many characters as your longest keyword has, only in memory, and forgets them when you click or press Return. macOS does not send it what you type in password fields.

### Uninstall

Turn off "Open at login", quit Headroom from its settings, then remove `/Applications/Headroom.app` and `~/Library/Application Support/Headroom`.

## How light it is

The app takes 1.3 MB on the disk. It is three programs. The menu bar part is written in Objective-C, runs all the time and needs about 8 MB of memory and less than 0.05% of one CPU core while nobody uses the Mac. The panel is written in SwiftUI, starts when the pointer rests on the icon, so it is there within 10 ms of the click. It needs about 15 to 30 MB, and quits 5 minutes after you close it, or at once when memory gets tight. The windows for apps, clipboard, snippets, emoji and keep awake need about 16 to 30 MB. They stay loaded for 30 minutes after use, so they open in about 25 ms instead of 135, and quit at once when memory gets tight. The third one runs for a moment to save a copy or insert a snippet.

These numbers come from one M series MacBook Air with macOS 26.

## Limits

- It lists only your own processes. Quitting other users' processes needs admin rights. The CPU tab counts their work in the macOS row.
- It does not find leftovers of apps you already removed. An uninstall can miss files with another name, such as the Chrome profile in the folder "Google", and lists the private folders only with Full Disk Access.
- Two copies within half a second count as one, or within two seconds while nobody uses the Mac, because macOS does not tell apps about a copy and Headroom has to look.
- Pasting presses the key that is V on a US keyboard, so it does not work with layouts such as Dvorak.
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
| `Sources/HeadroomPanel` | The panel and the windows a shortcut opens |
| `Sources/HeadroomClip` | Saves a copy, inserts a snippet |
| `Sources/CSchedule` | Weekly times to stay awake |
| `Sources/HeadroomCore` | Processes, clean up rules, safety checks, the clipboard file |
| `Sources/CDiskWalk` | The disk scanner in C |
| `Tests` | Tests for everything without a window |

[docs/DESIGN.md](docs/DESIGN.md) explains how the parts work and why.

## License

[MIT](LICENSE). The emoji list in `Resources/emoji.tsv` comes from Unicode, under the [Unicode License](https://www.unicode.org/license.txt).
