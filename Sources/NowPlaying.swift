import AppKit

/// What Music or Spotify is playing. macOS has no public system-wide Now Playing API
/// (MediaRemote rejects unentitled apps since 15.4), so this asks the two players directly
/// over Apple Events. Other players (browsers, etc.) are not shown.
struct NowPlaying: Equatable {
    var bundleID: String
    var title: String
    var artist: String
    var isPlaying: Bool
    var duration: Double?
    var position: Double?

    var appName: String { NowPlayingService.players.first { $0.id == bundleID }?.name ?? "" }
}

enum MediaCommand: String {
    case playPause = "playpause"
    case next = "next track"
    case previous = "previous track"
}

/// Apple Events run on one serial queue (NSAppleScript is not thread-safe, and the first
/// call blocks on the Automation permission prompt).
final class NowPlayingService: @unchecked Sendable {   // confined to `queue`
    static let shared = NowPlayingService()
    let queue = DispatchQueue(label: "Glance.nowplaying", qos: .userInitiated)

    static let players: [(id: String, name: String)] = [
        ("com.apple.Music", "음악"),
        ("com.spotify.client", "Spotify"),
    ]

    /// Browsers whose tab titles we can read over Apple Events.
    static let safari = "com.apple.Safari"
    static let chromium: Set<String> = [
        "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser",
        "company.thebrowser.Browser", "com.vivaldi.Vivaldi",
    ]
    static func isBrowser(_ id: String?) -> Bool { id.map { $0 == safari || chromium.contains($0) } ?? false }

    /// Only players that are already running: `tell application` would launch them.
    static var runningPlayers: [String] {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return players.map(\.id).filter(running.contains)
    }

    /// Prefers a player that is playing, then one that has a track loaded.
    func fetch(_ ids: [String]) -> NowPlaying? {
        let items = ids.compactMap(query)
        return items.first(where: \.isPlaying) ?? items.first
    }

    func send(_ command: MediaCommand, to bundleID: String) {
        _ = run("tell application id \"\(bundleID)\" to \(command.rawValue)")
    }

    /// Artwork of Music's current track (Spotify only offers a web URL, which we don't fetch).
    func artwork(_ bundleID: String) -> NSImage? {
        guard bundleID == "com.apple.Music",
              let d = run("tell application id \"com.apple.Music\" to get raw data of artwork 1 of current track") else { return nil }
        return NSImage(data: d.data)
    }

    private func query(_ bundleID: String) -> NowPlaying? {
        let spotify = bundleID == "com.spotify.client"
        let src = """
        tell application id "\(bundleID)"
            if player state is stopped then return ""
            set t to current track
            set sep to character id 31
            return (player state as text) & sep & (name of t) & sep & (artist of t) & sep & ((duration of t) as text) & sep & ((player position) as text)
        end tell
        """
        guard let s = run(src)?.stringValue, !s.isEmpty else { return nil }
        let f = s.components(separatedBy: "\u{1F}")
        guard f.count == 5 else { return nil }
        // AppleScript formats reals with the user's decimal separator.
        func num(_ x: String) -> Double? { Double(x.replacingOccurrences(of: ",", with: ".")) }
        var duration = num(f[3])
        if spotify { duration = duration.map { $0 / 1000 } }   // Spotify reports milliseconds
        return NowPlaying(bundleID: bundleID, title: f[1], artist: f[2],
                          isPlaying: f[0] == "playing", duration: duration, position: num(f[4]))
    }

    /// Error number in `err`, if any. Call on `queue` only.
    func run(_ source: String, error: UnsafeMutablePointer<Int?>? = nil) -> NSAppleEventDescriptor? {
        var err: NSDictionary?
        let r = NSAppleScript(source: source)?.executeAndReturnError(&err)
        error?.pointee = err?[NSAppleScript.errorNumber] as? Int
        return err == nil ? r : nil
    }
}

extension ResourceMonitor {
    func refreshNowPlaying() {
        refreshBrowserMedia()
        let ids = NowPlayingService.runningPlayers
        guard !ids.isEmpty else {
            controls.nowPlaying = nil
            controls.artwork = nil
            return
        }
        NowPlayingService.shared.queue.async {
            let np = NowPlayingService.shared.fetch(ids)
            Task { @MainActor in
                let trackChanged = np?.title != self.controls.nowPlaying?.title || np?.bundleID != self.controls.nowPlaying?.bundleID
                self.controls.nowPlaying = np
                guard trackChanged else { return }
                self.controls.artwork = nil
                guard let np else { return }
                NowPlayingService.shared.queue.async {
                    let art = NowPlayingService.shared.artwork(np.bundleID)
                    Task { @MainActor in
                        if self.controls.nowPlaying?.title == np.title { self.controls.artwork = art }
                    }
                }
            }
        }
    }

    /// Music/Spotify get Apple Events; anything else (e.g. a browser) gets the media keys.
    /// When Music is paused but another app is making sound, the keys go to that app.
    func sendMedia(_ command: MediaCommand) {
        guard let np = controls.nowPlaying, np.isPlaying || otherPlayer == nil else {
            if command == .playPause, let app = otherPlayer {
                controls.playOverride = (app.bundleIdentifier, !otherPlaying, controls.audioApps.contains(app))
                if var m = controls.browserMedia, m.playing != nil { m.playing?.toggle(); controls.browserMedia = m }
            }
            switch command {
            case .playPause: sendMediaKey(.playPause)
            case .next: sendMediaKey(.next)
            case .previous: sendMediaKey(.previous)
            }
            return
        }
        let id = np.bundleID
        if command == .playPause { controls.nowPlaying?.isPlaying.toggle() }   // optimistic
        NowPlayingService.shared.queue.async {
            NowPlayingService.shared.send(command, to: id)
            Task { @MainActor in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.refreshNowPlaying() }
            }
        }
    }
}
