import AppKit
import CoreAudio

func mediaKey(_ key: Int) {
    for down in [true, false] {
        let flag = down ? 0xa00 : 0xb00
        let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
            modifierFlags: .init(rawValue: UInt(flag)), timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0, context: nil, subtype: 8,
            data1: (key << 16) | flag, data2: -1)
        event?.cgEvent?.post(tap: .cghidEventTap)
    }
}

func seekArrowKey(forward: Bool) {
    let keyCode: CGKeyCode = forward ? 124 : 123
    for down in [true, false] {
        CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down)?
            .post(tap: .cghidEventTap)
    }
}

// Direct Apple Events control for Spotify and Apple Music so transport buttons
// also work reliably from the macOS Lock Screen when HID media keys are gated.
func controlNativePlayer(_ id: String, command: String) -> Bool {
    guard id == players[0] || id == players[1],
          !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return false }
    let script = NSAppleScript(source: "with timeout of 4 seconds\ntell application id \"\(id)\" to \(command)\nend timeout")
    var error: NSDictionary?
    _ = script?.executeAndReturnError(&error)
    return error == nil
}

func seekNativePlayer(_ id: String, by delta: Double) -> Bool {
    guard id == players[0] || id == players[1],
          !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return false }
    let step = String(format: "%.2f", delta)
    let source = """
    with timeout of 4 seconds
    tell application id "\(id)"
        set p to player position + (\(step))
        if p < 0 then set p to 0
        set player position to p
    end tell
    end timeout
    """
    let script = NSAppleScript(source: source)
    var error: NSDictionary?
    _ = script?.executeAndReturnError(&error)
    return error == nil
}

func seekChromeVideo(by delta: Double) -> (position: Double, duration: Double)? {
    guard !NSRunningApplication.runningApplications(withBundleIdentifier: players[2]).isEmpty else { return nil }
    let step = String(format: "%.2f", delta)
    let js = "(()=>{const v=[...document.querySelectorAll('video')].find(x=>!x.paused&&isFinite(x.duration))||document.querySelector('video');if(!v||!isFinite(v.duration)||v.duration<=0)return '';v.currentTime=Math.max(0,Math.min(v.duration,v.currentTime+(\(step))));return v.currentTime+','+v.duration})()"
    let source = """
    with timeout of 2 seconds
    tell application id "com.google.Chrome"
        if (count of windows) is 0 then return ""
        try
            set r to execute (active tab of front window) javascript "\(js)"
            if r is not "" then return r
        end try
        repeat with w in windows
            repeat with t in tabs of w
                set u to URL of t
                if u starts with "https://www.youtube.com/" or u starts with "https://music.youtube.com/" then
                    try
                        set r to execute t javascript "\(js)"
                        if r is not "" then return r
                    end try
                end if
            end repeat
        end repeat
        return ""
    end tell
    end timeout
    """
    let script = NSAppleScript(source: source)
    var error: NSDictionary?
    guard let raw = script?.executeAndReturnError(&error).stringValue, error == nil, !raw.isEmpty else { return nil }
    let parts = raw.split(separator: ",")
    guard parts.count == 2, let pos = Double(parts[0]), let dur = Double(parts[1]), dur > 0 else { return nil }
    return (pos, dur)
}

func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
}

func audioProcessIDs() -> [AudioObjectID] {
    var addr = property(kAudioHardwarePropertyProcessObjectList)
    var size: UInt32 = 0
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(system,&addr,0,nil,&size) == 0, size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0,count: Int(size)/4)
    guard AudioObjectGetPropertyData(system,&addr,0,nil,&size,&ids) == 0 else { return [] }
    return Array(ids.prefix(Int(size)/4))
}

func audioSources(_ ids: [AudioObjectID] = audioProcessIDs()) -> [(String,AudioObjectID)] {
    ids.compactMap { id in
        var running: UInt32 = 0
        var count: UInt32 = 4
        var active = property(kAudioProcessPropertyIsRunningOutput)
        guard AudioObjectGetPropertyData(id,&active,0,nil,&count,&running) == 0, running != 0 else { return nil }
        var bundle = property(kAudioProcessPropertyBundleID)
        var name: Unmanaged<CFString>?
        count = UInt32(MemoryLayout.size(ofValue: name))
        guard AudioObjectGetPropertyData(id,&bundle,0,nil,&count,&name) == 0,
              let value = name?.takeRetainedValue() as String?, !value.isEmpty else { return nil }
        return (players.first(where: { value.hasPrefix($0) }) ?? value,id)
    }
}

let players = ["com.spotify.client","com.apple.Music","com.google.Chrome"]

struct Track: Equatable {
    var service = ""
    var title = ""
    var artist = ""
    var art = ""
    var playing: Bool?
}

func youtube(_ address: String, _ title: String) -> Track {
    guard let url = URLComponents(string: address), ["music.youtube.com","www.youtube.com"].contains(url.host) else { return Track() }
    let music = url.host == "music.youtube.com"
    var name = title
    for suffix in [" - YouTube Music"," - YouTube"," | YouTube Music"," | YouTube"] where name.hasSuffix(suffix) { name.removeLast(suffix.count) }
    let service = music ? "YouTube Music" : "YouTube"
    let parts = name.components(separatedBy:music && name.contains(" | ") ? " | " : " • ")
    var result = Track(service:service,title:name == service ? "" : parts[0],artist:parts.dropFirst().joined(separator:" • "))
    if let video = url.queryItems?.first(where: { $0.name == "v" })?.value,
       video.range(of:"^[A-Za-z0-9_-]{11}$",options:.regularExpression) != nil {
        result.art = "https://i.ytimg.com/vi/\(video)/hqdefault.jpg"
    }
    return result
}

// Return only matching media tabs. Media Session improves selection if Chrome already permits it.
let chromeScript = """
set mediaResults to {}
set allURLs to URL of tabs of windows
repeat with wi from 1 to count of allURLs
    set links to item wi of allURLs
    repeat with ti from 1 to count of links
        set u to item ti of links
        if u starts with "https://music.youtube.com/" or u starts with "https://www.youtube.com/watch" then
            set t to a reference to tab ti of window wi
            set meta to ""
            try
                with timeout of 1 second
                set meta to execute t javascript "(()=>{if(!['music.youtube.com','www.youtube.com'].includes(location.hostname))return '';let s=navigator.mediaSession,m=s.metadata;return JSON.stringify({title:m?.title,artist:m?.artist,art:m?.artwork?.at(-1)?.src,state:s.playbackState})})()"
                end timeout
            end try
            set end of mediaResults to {u,title of t,meta}
        end if
    end repeat
end repeat
return mediaResults
"""

struct SessionInfo: Decodable {
    var title: String?
    var artist: String?
    var art: String?
    var state: String?
}

func readTrack(_ id: String) -> Track {
    guard players.contains(id), !NSRunningApplication.runningApplications(withBundleIdentifier:id).isEmpty else { return Track() }
    let native = """
    set coverData to ""
    try
        set coverData to \(id == players[0] ? "artwork url of current track" : "raw data of artwork 1 of current track")
    end try
    return {name of current track, artist of current track,coverData,player state is playing}
    """
    let script = NSAppleScript(source:"with timeout of 12 seconds\ntell application id \"\(id)\"\n\(id == players[2] ? chromeScript : native)\nend tell\nend timeout")
    var error: NSDictionary?
    let result = script?.executeAndReturnError(&error)
    if let error {
        if CommandLine.arguments.contains("--media-check") { print("Apple Event", error[NSAppleScript.errorNumber] ?? 0, error[NSAppleScript.errorRange] ?? "") }
        let denied = error[NSAppleScript.errorNumber] as? Int == -1743
        return Track(artist:denied ? tr("Allow Automation in System Settings") : tr("Track details unavailable"))
    }
    guard let result, result.numberOfItems > 0 else { return Track() }
    if id != players[2] {
        let art = result.atIndex(3)
        return Track(service:id == players[0] ? "Spotify" : "Apple Music",
                     title:result.atIndex(1)?.stringValue ?? "",artist:result.atIndex(2)?.stringValue ?? "",
                     art:id == players[0] ? art?.stringValue ?? "" : art?.data.base64EncodedString() ?? "",
                     playing:result.atIndex(4)?.booleanValue)
    }
    var best = Track()
    var rank = -1
    for i in 1...result.numberOfItems {
        guard let tab = result.atIndex(i), let address = tab.atIndex(1)?.stringValue else { continue }
        var candidate = youtube(address,tab.atIndex(2)?.stringValue ?? "")
        if let json = tab.atIndex(3)?.stringValue, let info = try? JSONDecoder().decode(SessionInfo.self,from:Data(json.utf8)) {
            if let title = info.title, !title.isEmpty { candidate.title = title }
            candidate.artist = info.artist ?? candidate.artist
            if let art = info.art, allowedArt(art) { candidate.art = art }
            if info.state == "playing" || info.state == "paused" { candidate.playing = info.state == "playing" }
        }
        let score = (candidate.playing == true ? 16 : candidate.playing == false ? -8 : 0) + (candidate.service == "YouTube Music" ? 4 : 0) + (candidate.title.isEmpty ? 0 : 2) + (candidate.art.isEmpty ? 0 : 1)
        if score > rank || best.service.isEmpty { best = candidate; rank = score }
    }
    return best
}

func allowedArt(_ address: String) -> Bool {
    guard let url = URL(string:address), url.scheme == "https", let host = url.host else { return false }
    return host == "i.scdn.co" || host == "i.ytimg.com" || host.hasSuffix(".googleusercontent.com") || host.hasSuffix(".ggpht.com")
}

func highResArtURL(_ address: String) -> URL? {
    guard allowedArt(address), let url = URL(string: address) else { return nil }
    guard let host = url.host, host.hasSuffix(".googleusercontent.com") || host.hasSuffix(".ggpht.com") else {
        return url
    }
    guard let regex = try? NSRegularExpression(pattern: "=w\\d+-h\\d+"),
          let match = regex.firstMatch(in: address, range: NSRange(address.startIndex..., in: address)),
          let range = Range(match.range, in: address) else {
        return url
    }
    let dims = address[range].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    if dims.count == 2 && max(dims[0], dims[1]) >= 600 { return url }
    var upgraded = address
    upgraded.replaceSubrange(range, with: "=w600-h600")
    return URL(string: upgraded) ?? url
}

struct Catalog: Decodable {
    struct Song: Decodable {
        var trackName: String
        var artistName: String
        var artworkUrl100: String
    }
    var results: [Song]
    func artwork(for track: Track) -> URL? {
        func words(_ string: String) -> String {
            string.lowercased().filter { $0.isNumber || $0.isLetter }
        }
        let query = words(track.title + track.artist)
        let exact = results.filter { words($0.trackName) == query }
        let unique = Set(exact.map { words($0.artistName) }).count == 1 ? exact.first : nil
        let match = results.first(where: {
            let title = words($0.trackName)
            let artist = words($0.artistName)
            return !title.isEmpty && !artist.isEmpty && query.contains(title) && query.contains(artist)
        })
        guard let song = match ?? unique, let url = URL(string:song.artworkUrl100.replacingOccurrences(of:"100x100bb",with:"600x600bb")),
        url.scheme == "https", url.host?.hasSuffix(".mzstatic.com") == true else { return nil }
        return url
    }
}
