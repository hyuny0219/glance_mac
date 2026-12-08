import AppKit

/// What a browser tab is playing. Without JavaScript only the tab title is known;
/// with the browser's "Allow JavaScript from Apple Events" on, the page's Media Session
/// metadata (what sites hand to the OS: YouTube, Netflix, …) and the real paused state.
struct BrowserMedia: Equatable {
    var bundleID: String
    var url: String
    var title: String?
    /// The title came from the page (Media Session / site player), not the tab title.
    var titleFromPage = false
    var artist: String?
    /// nil when unknown (JavaScript from Apple Events is off).
    var playing: Bool?
    var jsBlocked: Bool
}

extension NowPlayingService {
    /// Sites whose tab is most likely the one making sound.
    private static let mediaHosts = [
        "youtube.com", "youtu.be", "soundcloud.com", "open.spotify.com", "netflix.com", "twitch.tv",
        "vimeo.com", "music.apple.com", "tv.apple.com", "podcasts.apple.com", "chzzk.naver.com",
        "tv.naver.com", "vibe.naver.com", "melon.com", "genie.co.kr", "music.bugs.co.kr", "flo.com",
        "tving.com", "wavve.com", "coupangplay.com", "disneyplus.com", "laftel.net", "sooplive.co.kr",
        "afreecatv.com", "tidal.com", "deezer.com",
    ]

    /// Reads the media in the tab that is probably playing: the front window's active tab if it
    /// is on a media site, else the first media-site tab, else the front active tab. Call on `queue`.
    func browserMedia(_ bundleID: String) -> BrowserMedia? {
        let safari = bundleID == Self.safari
        let titleProp = safari ? "name" : "title"
        let activeIndex = safari ? "index of current tab of w" : "active tab index of w"
        let list = """
        tell application id "\(bundleID)"
            set sep to character id 31
            set rs to character id 30
            set out to ""
            repeat with wi from 1 to count of windows
                set w to window wi
                set ai to \(activeIndex)
                repeat with ti from 1 to count of tabs of w
                    set t to tab ti of w
                    set out to out & wi & sep & ti & sep & (ti = ai) & sep & (\(titleProp) of t) & sep & (URL of t) & rs
                end repeat
            end repeat
            return out
        end tell
        """
        var listErr: Int?
        guard let s = run(list, error: &listErr)?.stringValue, !s.isEmpty else {
            mediaLog("\(bundleID): tab list failed (error \(listErr.map(String.init) ?? "none, empty"))")
            return nil
        }
        struct Tab { var w: Int; var t: Int; var active: Bool; var title: String; var url: String }
        let tabs = s.components(separatedBy: "\u{1E}").compactMap { rec -> Tab? in
            let f = rec.components(separatedBy: "\u{1F}")
            guard f.count == 5, let w = Int(f[0]), let t = Int(f[1]) else { return nil }
            return Tab(w: w, t: t, active: f[2] == "true", title: f[3], url: f[4])
        }
        func isMedia(_ tab: Tab) -> Bool {
            guard let host = URL(string: tab.url)?.host?.lowercased() else { return false }
            return Self.mediaHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
        let frontActive = tabs.first { $0.w == 1 && $0.active }
        guard let tab = frontActive.flatMap({ isMedia($0) ? $0 : nil }) ?? tabs.first(where: isMedia) ?? frontActive
        else { return nil }
        mediaLog("\(bundleID): \(tabs.count) tabs, picked w\(tab.w) t\(tab.t) host=\(URL(string: tab.url)?.host ?? "?")")

        var media = BrowserMedia(bundleID: bundleID, url: tab.url, title: Self.cleanTitle(tab.title), artist: nil,
                                 playing: nil, jsBlocked: false)
        // Single quotes only: the script is embedded in an AppleScript string literal.
        // Media Session first; Netflix leaves it empty, so read its player's title overlay
        // (only in the page while the player controls are showing — see the cache below).
        var js = "(function(){var m=navigator.mediaSession&&navigator.mediaSession.metadata;"
            + "var t=m?m.title:'',a=m?m.artist:'';"
            + "if(!t){var e=document.querySelector('[data-uia=video-title]');if(e){var h=e.querySelector('h4');"
            + "var sp=Array.prototype.slice.call(e.querySelectorAll('span')).map(function(x){return x.textContent.trim();})"
            + ".filter(function(x){return x;});if(h){t=h.textContent.trim();a=sp.join(' ');}else{t=e.textContent.trim();}}}"
            + "var els=Array.prototype.slice.call(document.querySelectorAll('video,audio'));"
            + "var on=els.filter(function(e){return !e.paused&&!e.ended;});"
            + "var p=els.length?on.length>0:null;"
            + "return JSON.stringify({t:t,a:a,p:p});})()"
        // Debug only: RM_DEBUG_JS=<file> runs that script instead (to inspect a site's page).
        if ProcessInfo.processInfo.environment["RM_DEBUG"] != nil,
           let path = ProcessInfo.processInfo.environment["RM_DEBUG_JS"],
           let custom = try? String(contentsOfFile: path, encoding: .utf8) {
            js = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let target = "tab \(tab.t) of window \(tab.w)"
        let exec = safari ? "do JavaScript \"\(js)\" in \(target)" : "execute \(target) javascript \"\(js)\""
        var errNo: Int?
        guard let json = run("tell application id \"\(bundleID)\" to \(exec)", error: &errNo)?.stringValue,
              let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            mediaLog("\(bundleID): javascript failed (error \(errNo.map(String.init) ?? "none"))")
            // -128 is a declined Automation prompt; anything else is JavaScript being off.
            media.jsBlocked = errNo != -128
            return media
        }
        mediaLog("\(bundleID): javascript → \(json)")
        if let t = obj["t"] as? String, !t.isEmpty { media.title = t; media.titleFromPage = true }
        if let a = obj["a"] as? String, !a.isEmpty { media.artist = a }
        media.playing = obj["p"] as? Bool
        return media
    }

    private func mediaLog(_ msg: String) {
        if ProcessInfo.processInfo.environment["RM_DEBUG"] != nil { NSLog("media: %@", msg) }
    }

    /// Brings the tab with `url` to the front of its browser (falls back to just activating it).
    /// Call on `queue`.
    func focusTab(_ bundleID: String, url: String) {
        let safari = bundleID == Self.safari
        let select = safari ? "set current tab of w to t" : "set active tab index of w to i"
        let u = url.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        _ = run("""
        tell application id "\(bundleID)"
            repeat with w in windows
                set i to 0
                repeat with t in tabs of w
                    set i to i + 1
                    if (URL of t) is "\(u)" then
                        \(select)
                        set index of w to 1
                        activate
                        return
                    end if
                end repeat
            end repeat
            activate
        end tell
        """)
    }

    /// "(3) Song - YouTube" → "Song".
    static func cleanTitle(_ t: String) -> String {
        var s = t.replacingOccurrences(of: #"^\(\d+\)\s*"#, with: "", options: .regularExpression)
        for suffix in [" - YouTube Music", " - YouTube", " | Netflix", " - Twitch", " | SoundCloud", " on Vimeo"]
        where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count))
        }
        return s.trimmingCharacters(in: .whitespaces)
    }
}

extension ResourceMonitor {
    /// The non-Music/Spotify app shown in Now Playing: the one making sound, or the one that
    /// was until it paused (kept while it runs, so the play button can resume it).
    var otherPlayer: NSRunningApplication? {
        let players = Set(NowPlayingService.players.map(\.id))
        if let app = controls.audioApps.first(where: { !players.contains($0.bundleIdentifier ?? "") }) { return app }
        if let app = controls.recentPlayer, !app.isTerminated { return app }
        return nil
    }

    /// Whether the other player is playing: the page's own state when JavaScript is allowed,
    /// else what the user just pressed (browsers keep audio running while paused), else the sound.
    var otherPlaying: Bool {
        guard let app = otherPlayer else { return controls.audioActive }
        let sounding = controls.audioApps.contains(app)
        if let m = controls.browserMedia, m.bundleID == app.bundleIdentifier, let p = m.playing { return p }
        if let o = controls.playOverride, o.bundleID == app.bundleIdentifier, o.sounding == sounding { return o.playing }
        return sounding
    }

    /// Clicking Now Playing: Music/Spotify open; a browser shows the playing tab; other apps activate.
    func openNowPlaying(other: Bool) {
        if !other, let np = controls.nowPlaying,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: np.bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        } else if other, let app = otherPlayer {
            if let id = app.bundleIdentifier, let media = controls.browserMedia, media.bundleID == id {
                let url = media.url
                NowPlayingService.shared.queue.async { NowPlayingService.shared.focusTab(id, url: url) }
            } else {
                app.activate()
            }
        } else { return }
        actions.close()
    }

    /// While the panel is closed: keep reading a browser that is making sound, so a title the
    /// page only shows briefly (Netflix's player overlay) is already known when the panel opens.
    func trackBrowserMedia() {
        let apps = Audio.playingApps()
        guard apps.contains(where: { NowPlayingService.isBrowser($0.bundleIdentifier) }) else { return }
        controls.audioApps = apps
        controls.recentPlayer = apps.first { NowPlayingService.isBrowser($0.bundleIdentifier) }
        refreshBrowserMedia()
    }

    /// Reads the browser tab (Automation permission per browser, asked once it plays something).
    func refreshBrowserMedia() {
        if ProcessInfo.processInfo.environment["RM_DEBUG"] != nil {
            NSLog("media: audio apps=%@ other=%@", controls.audioApps.compactMap(\.bundleIdentifier).joined(separator: ","),
                  otherPlayer?.bundleIdentifier ?? "nil")
        }
        guard let app = otherPlayer, let id = app.bundleIdentifier, NowPlayingService.isBrowser(id) else {
            controls.browserMedia = nil
            return
        }
        NowPlayingService.shared.queue.async {
            let media = NowPlayingService.shared.browserMedia(id)
            Task { @MainActor in
                var media = media
                // Keep a page title read earlier for the same video while the page hides it.
                if let new = media, !new.titleFromPage, let old = self.controls.browserMedia,
                   old.titleFromPage, old.url == new.url {
                    media?.title = old.title
                    media?.artist = old.artist
                    media?.titleFromPage = true
                }
                self.controls.browserMedia = media
            }
        }
    }
}
