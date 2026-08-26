import Foundation

// hankreadsd — the HankReads sync server.
//
// Holds the canonical library and answers the phone. Runs on the mac mini in
// production; run it on the laptop while developing and point the phone there.
//
//   hankreadsd [--port 8780] [--dir <path>]

let arguments = CommandLine.arguments

func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name),
          arguments.index(after: index) < arguments.endIndex else { return nil }
    return arguments[arguments.index(after: index)]
}

if arguments.contains("--help") || arguments.contains("-h") {
    print("""
    hankreadsd — HankReads sync server

      --port <n>     port to listen on (default 8780)
      --dir <path>   data directory (default ~/Library/Application Support/HankReads)
      --token        print the token and exit
    """)
    exit(0)
}

let port = option("--port").flatMap(UInt16.init) ?? 8780
let directory = option("--dir").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
    ?? LibraryFileStore.defaultDirectory()

do {
    let token = try ServerToken.loadOrCreate(in: directory)

    if arguments.contains("--token") {
        print(token)
        exit(0)
    }

    let store = try LibraryFileStore(directory: directory)
    let server = SyncServer(store: store, token: token, port: port)
    try server.start()

    print("hankreadsd listening on port \(port)")
    print("  data   \(directory.appending(path: "library.json").path)")
    print("  token  \(token)")
    for address in LocalAddresses.ipv4() {
        print("  url    http://\(address):\(port)")
    }
    print("\nPoint the phone at one of those URLs with the token above.")

} catch {
    FileHandle.standardError.write(Data("hankreadsd: \(error)\n".utf8))
    exit(1)
}

// Park the main thread; the listener runs on its own queue.
dispatchMain()
