# Design

## Two programs

A SwiftUI app keeps most of its memory after its window closes. One version of Headroom stayed at 88 MB. So the part that always runs is separate.

- `Headroom` is Objective-C with AppKit only. It draws the icon, reads memory every 15 seconds and the disk every 2 minutes, and listens for memory pressure events. It pauses while the screens are off, and redraws the icon only after a visible change.
- `HeadroomPanel` starts with the position of the icon when you click it. A second click sends it `SIGUSR1`. It quits 10 seconds after the panel closes, or later if a scan or a move to the Trash is still running.

`MallocSpaceEfficient=1`, set in `Info.plist`, saves about 2 MB in both.

## Scanning the disk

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
- Questions are drawn inside the panel, because a system alert would close a menu bar window.
- Rows keep their place while the pointer is over the process list, so a click hits the right one.
- Glass is only on the window, the controls and messages. Lists have a plain fill, so text stays readable.
- Colors that mean a warning always have words next to them.

## Signing

macOS stores the signature of an app together with its permissions. An ad hoc signature is different for every build, so each update lost Full Disk Access. `scripts/sign.sh` makes one certificate in its own keychain and uses it for every build.

The key and the password of that keychain are files that only your user can read. A program that already runs as you could use them to sign itself as Headroom and get the same access. If that worries you, do not allow Full Disk Access, or sign with your own Apple developer certificate.

## Pictures for checking the design

Debug builds can save pictures of every screen:

```sh
HEADROOM_SNAPSHOTS=/tmp/shots .build/debug/HeadroomPanel --panel 900 900
```

`HEADROOM_PART` picks a part: `glass` for the real window with its glass, `actions` for quit and move to Trash with a test process and a test file, `memory`, `timing`, `storage` or `compare`.
