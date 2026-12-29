# Design

## Three programs

A SwiftUI app keeps most of its memory after its window closes. One version of Headroom stayed at 88 MB. So the part that always runs is separate.

- `Headroom` is Objective-C with AppKit only. It draws Buddy, reads memory and CPU every 15 seconds and the disk every 2 minutes, and listens for memory pressure events, so a warning does not wait for the timer. It pauses while the screens are off, and draws again only when Buddy's size changes by a pixel or its state changes.
- `HeadroomPanel` starts when the pointer rests on the icon for 50 ms. It gets the first page ready and waits, so the panel is there 3 to 9 ms after the click instead of 140. Without a click it quits after 20 seconds. Each click writes the position of the icon into a pipe that the panel reads, so a click during the start is not lost. The panel quits 5 minutes after it closes, or at once when memory gets tight, or later if a scan or a move to the Trash is still running.

- `HeadroomPanel --pick <name>` shows one of the windows a shortcut opens. While it still runs, the menu bar part writes the name of the next window to its input.
  macOS needs about 135 ms to start any program with a window, and a window that is still loaded opens in about 25 ms. So this one stays loaded for 30 minutes after its last use, with 16 to 30 MB. It quits at once when macOS reports memory pressure, after 30 seconds when memory is tight already, and 2 seconds after the menu bar part quit.
- `HeadroomPanel --welcome` shows the welcome window, once after the first start and again from the settings. It is large and always dark, with one thing per page. It asks macOS for the state of the permissions every second while it is open, and comes back to the front when one was turned on in System Settings. It is not made the key window when it opens by itself, so it takes no keys from the app the user types in.
- `HeadroomClip` saves one copy or inserts one snippet and quits. A picture can take many megabytes to convert, and a program that quits gives all of it back.

`MallocSpaceEfficient=1`, set in `Info.plist`, saves a quarter of the memory in all three: about 2.5 MB in the menu bar part and 5 MB in the windows. The value must be 1. With 2 nothing is saved. `MallocMaxMagazines=1` saves another 1 to 2 MB, because all cores share one pool of memory. The panel does not get that one, because its scan works on several cores at once.

## Scanning the disk

The saved list of files is kept compressed by macOS (`DiskCompression`), which takes 4 MB instead of 7. The installed app is compressed the same way.

`CDiskWalk` reads folders with `getattrlistbulk` on eight threads that share one waiting list. Sixteen threads were barely faster and used 60 percent more CPU time.

- Hard links and APFS clones count once. Chrome's signature copies alone can look like many gigabytes that are not there.
- The scan does not follow symbolic links or cross to other volumes.
- It runs at normal priority. macOS slows the disk reads of low priority threads so much that the scan took minutes.

### Quick rescan

A full scan saves an index: every folder with the total of its small files, its large files, and files that can share blocks. A rescan replays the macOS change log (FSEvents) from the saved position and reads only the changed folders.

- macOS reports a write only when the file closes, so folders with open files are always read.
- The saved position is the last event macOS delivered. A change from a moment ago reaches the log about 50 ms later.
- A new hard link is not reported for the folder of the original, so a small linked file can count twice until the next full scan.
- A full scan runs instead when the index is missing, damaged, older than 7 days or made with other permissions, when macOS dropped events, or when more than 60,000 folders changed.

## Deleting

Every delete goes through `Trasher`, which asks these questions right before the move:

1. Does `PathGuard` allow this path? It resolves links in the parent folder first. In `~/Library` it allows only caches, logs, Xcode build files and exact paths from the clean up rules. It refuses hidden folders, `.git`, photo, music and TV libraries, and other volumes.
2. Is it still the same item? The device and inode must match the ones from the scan.
3. Does a program use it? No process of yours may run from it, work in it, name it in its arguments or hold a file in it open.
4. Did a tool that fills this cache start in the last five minutes? npm can write to its cache without a file being open at that moment.
5. Is it a Git worktree with work in it?

## Git worktrees

`Worktree` finds linked worktrees through the repositories in your home folder. The folder and the repository must point at each other.

A worktree is finished when it is not locked, has no unfinished merge or rebase, has no uncommitted files, and its work is in the main branch of the remote. A squash merge makes new commits, so in that case Headroom tries the merge and checks that nothing would change. The trial writes its objects to a temporary folder, not to your repository.

Moving the folder to the Trash keeps the branch and Git's notes, so "Put Back" makes the worktree work again.

## The panel

- `AppModel` holds the state. Screens only show it.
- Lists scroll inside their own round frame (`listArea`), so rows never touch the tiles above or the button below.
- Movement answers a click and runs once (`Motion.swift`). It is off with "Reduce motion". Nothing moves when a number changes, because rolling digits doubled the CPU use of the open panel. `HEADROOM_STILL=1` turns movement off in debug builds, to measure what it costs, and `HEADROOM_AWAY=1` keeps the panel at the edge of the screen without taking keys.
- Questions are drawn inside the panel, because a system alert would close a menu bar window.
- Rows keep their place while the pointer is over the process list, so a click hits the right one.
- CPU use is a difference between two samples. The panel takes the first one while its window is being made, and then one every 2 seconds on every tab while it is open. A sample takes about 2 ms, so tabs never wait for one. Disk space and the login setting take several ms each, so they are read in the background.
- Processes of other users, and ones that ended between two samples, cannot be measured one by one. Their work is in the macOS row, so the rows add up to the total.
- Glass is only on the window, the controls and messages. Lists have a plain fill, so text stays readable.
- Keys and buttons never have a colored rim or edge. Soft light sits only behind the main thing of a page, such as Buddy or the keys of the shortcut, and never on a button or another control.
- The panel is gray. Orange marks the open tab, ticked boxes, the main button and the keep awake button while it is on. At the top, a warning color marks a low number, and the help text says why. The three tiles there are the tabs, so there is no second row with the same words. Clean up opens from a button below the lists and has a back button. Memory, CPU and disk show one number each, the percent that is free. The help text has what is used and the gigabytes. In the lists of apps, the gray words next to a name show only while the pointer is over the row.
- The top line has the name, the keep awake button and the settings. One click keeps the Mac awake until the next click, and a tooltip under the button says what is on while the pointer is over it. The other tools have no button here, because `⌥Space` opens them. `HEADROOM_AWAKE=<words>` makes debug builds draw the button as on, with its tooltip.

## Clipboard and emoji

- macOS has no event for a copy. The menu bar part asks for the number of copies twice a second, or every two seconds while nobody uses the Mac. That takes some microseconds. When the number changed it starts `HeadroomClip`. It stops asking while the screens are off or the history is turned off.
- `HeadroomClip` reads the clipboard, skips what is marked private (nspasteboard.org), and keeps only the types that are useful for pasting. TIFF pictures become PNG. It also asks which app is in front. In the menu bar part that one question would cost 1.5 MB for as long as it runs.
- `ClipStore` is one SQLite file, so the saver and the window can use it at the same time. Lists read only titles. The data of a clip is read when it is shown or pasted.
- What Headroom itself puts on the clipboard carries a mark, so it is not saved a second time.
- The windows never become the front app. After a choice the window closes and Headroom presses `⌘V`, or types the emoji as text.
- The settings are in the app's defaults. The menu bar part observes them, so a new shortcut works at once.
- `scripts/make-emoji.py` makes the emoji list from Unicode's files.

`HEADROOM_SUPPORT=<folder>` makes debug builds use other data, for tests and pictures.

## Snippets

- The menu bar part knows only the keywords, which come from the settings. When one was typed it starts `HeadroomClip`, which reads the text, takes the keyword back and inserts the text.
- Short lines are typed. Longer texts and texts with line breaks are pasted, because a typed line break sends a message in most chat apps. The clipboard gets back what it had.
- Key presses made by Headroom carry a number, and the ones for its own windows are left out, so neither can set off a snippet.
- Typing a keyword in the search field of Headroom does not replace it. The home list and the snippets window find the snippet by its name, its keyword or the words in its text, and Return puts the text into the app below.
- A keyword that starts with a letter must start a word.
- `⌘S` in the clipboard history opens the form with the text of the clip. Escape there leads back to the history. After saving, the list shows the new snippet, and Escape leads back from there. A draft that was still open waits, and is in the form again the next time the snippets window opens.

## Answers, ports and uninstalling

- `Answer` reads a search as a sum, a change of units or a time in another place. It returns nothing unless the whole text makes sense, so names such as "7-zip" find apps as usual. It has its own unit table, because the values in Foundation are rounded.
- `Ports` asks macOS for the open sockets of your processes when the search starts with `:` or `port`, and again every 0.7 seconds while that list is open.
- `AppRemoval` looks only at items directly in the Library folders where apps must use their identifier or name. It opens `PathGuard` for these items of one app, and for nothing else. A file that also fits an installed app with a longer identifier is left out.
- The app quits first and moves first. Its files follow only when that worked.
- `HEADROOM_UNINSTALL=<app>` prints what an uninstall would take and moves nothing.

## Keeping the Mac awake

- The menu bar part holds a power assertion, the same thing `caffeinate` uses, without another process. macOS drops it if Headroom quits.
- An assertion does not hold off the sleep of a closed lid. For that Headroom sets the lid switch of the power manager, which needs no admin rights. macOS does not undo this one by itself, so Headroom turns it off when it quits and when it starts.
- What the user asked for is in the settings. The menu bar part compares that with what is on whenever a setting, an app, the clock or the power source changes, and sets one timer for the next change.
- `CSchedule` decides whether a weekly time is on. It is C, so the menu bar part and the Swift tests use the same code.

## Signing

macOS stores the signature of an app together with its permissions. An ad hoc signature is different for every build, so each update lost Full Disk Access. `scripts/sign.sh` makes one certificate in its own keychain and uses it for every build.

The key and the password of that keychain are files that only your user can read. A program that already runs as you could use them to sign itself as Headroom and get the same access. If that worries you, do not allow Full Disk Access, or sign with your own Apple developer certificate.

## Pictures for checking the design

Debug builds can save pictures of every screen:

```sh
HEADROOM_SNAPSHOTS=/tmp/shots .build/debug/HeadroomPanel --panel 900 900
```

`HEADROOM_PART` picks a part: `glass` for the real window with its glass, `top` for one quick picture in dark and light, `cpu` for one quick picture of every tab, `actions` for quit and move to Trash with a test process and a test file, `memory`, `timing`, `storage` or `compare`. With `HEADROOM_README=1`, `glass` takes the pictures for the README from example data. For the other windows, use it with `--pick apps`, `clipboard` or `emoji` and an empty folder in `HEADROOM_SUPPORT`. `HEADROOM_ICONS=<folder> .build/debug/Headroom` saves Buddy in all its states. `HEADROOM_FIND=<text>` prints what the home list finds and opens no window.
