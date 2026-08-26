# HankReads

A Goodreads replacement for one person. Native SwiftUI iPhone app, backed by a
small sync server that runs on the mac mini.

Track books, start reading sessions, finish them with a rating and review, or
abandon them with a reason. Books are found through Open Library, and when you
add one you **pick which edition you own from a wall of every published cover**.

## Running the server

```sh
xcodegen generate
xcodebuild -project HankReads.xcodeproj -scheme hankreadsd \
  -configuration Debug -destination 'platform=macOS' build

hankreadsd                 # listens on 8780, prints its token and URLs
hankreadsd --token         # print the token again
hankreadsd --port 9000 --dir ~/somewhere
```

On startup it prints every address it can be reached at, including Tailscale
ones. Type the host, port, and token into the app's Settings screen once.

The library lives in one readable file:
`~/Library/Application Support/HankReads/library.json`.

## Running the app

```sh
./scripts/run-sim.sh                          # build + launch in the simulator
./scripts/run-sim.sh 127.0.0.1 8780 <token>   # ...pointed at a running server

./scripts/desktop-shortcut.sh                 # make the Desktop launcher
```

`desktop-shortcut.sh` creates **`~/Desktop/HankReads (Sim).app`** — double-click
it and the latest source is rebuilt and launched in the simulator. It rebuilds
every time, so it never goes stale, and it keeps working after a DerivedData
clean. If a build fails it opens `~/Library/Logs/HankReads-sim.log` in Console.

Enter the server host, port, and token in the app's Settings once; they survive
rebuilds because reinstalling preserves the simulator's data container.

For a real device, set `DEVELOPMENT_TEAM` in `project.yml` or pick your team in
Xcode. Simulator builds need no signing.

## How it fits together

The mac mini holds the canonical library; the phone keeps a full local copy.
The app renders from that cache instantly on launch and syncs behind it, so it
works with no signal — writes queue up and flush when the server is reachable
again.

See `CLAUDE.md` for the data model, the sync protocol, and the Open Library
quirks worth knowing before changing anything.
