# HankReads

A Goodreads replacement for one person. A native SwiftUI iPhone app, and nothing
else — no account, no server, no cloud service.

Track books, start reading sessions, finish them with a rating and review, or
abandon them with a reason. Books are found through Open Library, and when you
add one you **pick which edition you own from a wall of every published cover**.

## Running it

```sh
./scripts/run-sim.sh            # build + launch in the simulator
./scripts/desktop-shortcut.sh   # make the Desktop launcher
```

`desktop-shortcut.sh` creates **`~/Desktop/HankReads (Sim).app`** — double-click
it and the latest source is rebuilt and launched in the simulator. It rebuilds
every time, so it never goes stale, and it keeps working after a DerivedData
clean. If a build fails it opens `~/Library/Logs/HankReads-sim.log` in Console.

For a real device, set `DEVELOPMENT_TEAM` in `project.yml` or pick your team in
Xcode. Simulator builds need no signing.

## How it fits together

The library lives in one JSON file in the app's own storage. That's the whole
architecture: every edit is applied and saved immediately, and nothing waits on
a network.

Two optional folders, each granted once through the document picker:

- **A backup folder**, ideally in iCloud Drive. Every time you close the app the
  library is written there as a new timestamped file. Nothing is ever
  overwritten, and restoring on a new phone means picking one from a list. This
  is the only copy of your library off the device.
- **Your Obsidian vault**, read-only and never written to, so a book's page can
  show the note you wrote about it.

There used to be a `hankreadsd` sync server on the mac mini holding the
canonical library, with the phone keeping a cache and an outbox. It was retired
on 2026-08-31: the backup folder covers the one thing it was really needed for,
which is getting the library onto a new phone.

See `CLAUDE.md` for the data model, the backup rules that are load-bearing, and
the Open Library quirks worth knowing before changing anything.
