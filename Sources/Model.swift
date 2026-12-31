import SwiftUI
import ImageIO
import CoreAudio

struct Clip: Identifiable {
    let id = UUID()
    let text: String?
    let image: Data?
    var files: [URL]? = nil
    var bytes: Int { image?.count ?? text?.utf8.count ?? 0 }
    var fileSummary: String {
        guard let files, !files.isEmpty else { return "" }
        if files.count == 1 { return files[0].lastPathComponent }
        let names = files.prefix(2).map(\.lastPathComponent).joined(separator: ", ")
        return String(format:tr("%d files"),files.count) + ": \(names)\(files.count > 2 ? "…" : "")"
    }
}

enum CompactMode: Int, CaseIterable {
    case automatic, music, cpu, network
    var title: String {
        switch self {
        case .automatic: return tr("Auto · Music or CPU, RAM and Network")
        case .music: return tr("Music")
        case .cpu: return tr("CPU Usage")
        case .network: return tr("Network · Mbps")
        }
    }
}

@Observable final class Model {
    let monitor = Monitor()
    var compactMode = CompactMode(rawValue:UserDefaults.standard.integer(forKey:"compactDisplayMode")) ?? .automatic
    var showsMonitor: Bool {
        guard !expanded && !announcing && hud == nil else { return false }
        switch compactMode {
        case .automatic: return !mediaVisible
        case .music: return false
        case .cpu, .network: return true
        }
    }
    var needsMetrics: Bool {
        if expanded { return tab == 2 }
        return showsMonitor || (compactMode == .automatic && !playing && hud == nil && !announcing)
    }
    var expanded = false
    var tab = 0
    var dropTargeted = false
    var notchWidth: CGFloat = 185
    var mediaVisible = false
    var announcing = false
    var hud: TrackpadHUD?
    private var hudToken = 0
    var onHUDDismiss: (() -> Void)?
    static let fullHeight: CGFloat = 236
    static let noticeHeight: CGFloat = 55
    static let hudHeight: CGFloat = 46
    var noticeWidth: CGFloat { max(326,notchWidth + 112) }
    var hudWidth: CGFloat { max(284,notchWidth + 112) }
    var panelWidth: CGFloat { expanded ? 420 : hud != nil ? hudWidth : announcing ? noticeWidth : width }
    var panelHeight: CGFloat { height + (expanded ? Self.fullHeight : hud != nil ? Self.hudHeight : announcing ? Self.noticeHeight : 0) }
    var width: CGFloat { notchWidth + (mediaVisible || compactMode != .music ? 112 : 0) }
    var height: CGFloat = 32
    var history = false { didSet {
        change = NSPasteboard.general.changeCount
        if !history { clips.removeAll() }
    }}
    var clips = [Clip]()
    var source = ""
    var sounding = false
    var details = UserDefaults.standard.object(forKey:"metadata") as? Bool ?? true {
        didSet {
            if !CommandLine.arguments.contains("--check") { UserDefaults.standard.set(details,forKey:"metadata") }
            playback = nil
            bridge.pending = nil
            update(Track())
            lastRead = .distantPast
        }
    }
    var visualize = UserDefaults.standard.object(forKey:"visualize") as? Bool ?? true {
        didSet {
            if !CommandLine.arguments.contains("--check") { UserDefaults.standard.set(visualize,forKey:"visualize") }
            if !visualize { spectrum.listen([]) }
        }
    }
    var lockScreen = UserDefaults.standard.object(forKey:"lockScreen") as? Bool ?? true {
        didSet {
            if !CommandLine.arguments.contains("--check") { UserDefaults.standard.set(lockScreen,forKey:"lockScreen") }
        }
    }
    var trackpadGestures = UserDefaults.standard.object(forKey:"trackpadGestures") as? Bool ?? true {
        didSet {
            if !CommandLine.arguments.contains("--check") { UserDefaults.standard.set(trackpadGestures,forKey:"trackpadGestures") }
        }
    }
    func showHUD(_ next: TrackpadHUD, duration: TimeInterval = 0.85) {
        hudToken += 1
        let token = hudToken
        hud = next
        guard !CommandLine.arguments.contains("--check") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.hudToken == token else { return }
            self.hud = nil
            self.onHUDDismiss?()
        }
    }
    var displayAwake = true
    var islandVisible = true
    var locked = false
    var lockSessionActive = false
    var hasLockMedia: Bool { playing || sounding || !track.title.isEmpty || playback != nil }
    var shouldShowLockPlayer: Bool { locked && lockScreen && lockSessionActive && hasLockMedia }
    func setLocked(_ next: Bool) {
        locked = next
        lockSessionActive = next && (playing || mediaVisible)
    }
    func updateLockSession() {
        guard locked else {
            lockSessionActive = false
            return
        }
        if playing {
            lockSessionActive = true
        } else if !hasLockMedia {
            lockSessionActive = false
        }
    }
    func handleDisplaySleep() {
        if locked && !playing {
            lockSessionActive = false
        }
    }
    let spectrum = Spectrum()
    var track = Track()
    let bridge = MusicBridge()
    var playback: Playback?
    var sampleDate = Date()
    var tint: Color?
    var cover: NSImage? {
        didSet { tint = cover.flatMap(artworkTint) }
    }
    private var download: URLSessionDataTask?
    @ObservationIgnored private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: config)
    }()
    private static func thumbnail(_ data: Data) -> NSImage? {
        guard data.count <= 8_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 600
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: .zero)
    }
    var playing: Bool { playback?.playing ?? (sounding && (track.playing ?? true)) }
    var catalog = UserDefaults.standard.bool(forKey:"catalog") {
        didSet {
            UserDefaults.standard.set(catalog,forKey:"catalog")
            loadCover()
        }
    }
    private var generation = 0
    func update(_ next: Track) {
        guard next != track else { return }
        var previous = track
        previous.playing = next.playing
        track = next
        if next != previous { loadCover() }
    }
    private func loadCover() {
        generation += 1
        let token = generation
        download?.cancel()
        // Keep the outgoing cover briefly so a cached image crossfades directly.
        if cover != nil && !track.art.isEmpty && track.service != "Apple Music" {
            let outgoing = cover
            DispatchQueue.main.asyncAfter(deadline:.now()+0.55) { [weak self] in
                if let self, self.generation == token, self.cover === outgoing { self.cover = nil }
            }
        } else { cover = nil }
        if track.service == "Apple Music" {
            if let data = Data(base64Encoded:track.art) { cover = Self.thumbnail(data) }
        } else if allowedArt(track.art), let original = URL(string:track.art) {
            let target = highResArtURL(track.art) ?? original
            fetchImage(target,token,fallback:target == original ? nil : original)
        } else if catalog, track.service == "YouTube Music", !track.title.isEmpty {
            var url = URLComponents(string:"https://itunes.apple.com/search")!
            url.queryItems = [URLQueryItem(name:"term",value:track.title+" "+track.artist),
                              URLQueryItem(name:"entity",value:"song"),URLQueryItem(name:"limit",value:"8")]
            guard let request = url.url else { return }
            download = session.dataTask(with:request) { [weak self] data,_,_ in
                guard let data, let matches = try? JSONDecoder().decode(Catalog.self,from:data) else { return }
                DispatchQueue.main.async {
                    guard let self, self.generation == token, let url = matches.artwork(for:self.track) else { return }
                    self.fetchImage(url,token)
                }
            }
            download?.resume()
        }
    }
    private func fetchImage(_ url:URL,_ token:Int,fallback:URL? = nil) {
        download = session.dataTask(with:url) { [weak self] data,response,_ in
            if let data, data.count < 8_000_000, response?.mimeType?.hasPrefix("image/") == true,
               let image = Self.thumbnail(data) {
                DispatchQueue.main.async {
                    if self?.generation == token { self?.cover = image }
                }
                return
            }
            guard let fallback else { return }
            DispatchQueue.main.async {
                if self?.generation == token { self?.fetchImage(fallback,token) }
            }
        }
        download?.resume()
    }
    var collapse: () -> Void = {}
    var expandToClipboard: () -> Void = {}
    var change = NSPasteboard.general.changeCount
    var busy = false
    var lastRead = Date.distantPast
    var app: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: source).first }
    var name: String { app?.localizedName ?? source.split(separator: ".").last.map(String.init) ?? tr("System Player") }

    func refreshTitle(force: Bool = false) {
        guard details, (sounding || force), !busy, players.contains(source) else { return }
        busy = true
        lastRead = Date()
        let id = source
        DispatchQueue.global(qos:.utility).async {
            let result = readTrack(id)
            DispatchQueue.main.async {
                self.busy = false
                if self.details && self.source == id && self.playback == nil { self.update(result) }
            }
        }
    }

    @ObservationIgnored private var inputs = [AudioObjectID]()
    func syncMeter(visible: Bool) {
        let active = visible && visualize && playing && !showsMonitor &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        spectrum.listen(active ? inputs : [])
    }

    func tick(_ processes: [(String,AudioObjectID)] = audioSources()) {
        let ids = processes.map { $0.0 }
        if playback != nil && !bridge.fresh { playback = nil; lastRead = .distantPast }
        let activeMusic = playback?.playing == true
        let current = activeMusic ? players[2] : players.first(where: ids.contains) ?? ids.first
        if let current, current != source { playback = nil; source = current; update(Track()); lastRead = .distantPast }
        if sounding != (current != nil) { sounding = current != nil }
        inputs = processes.filter { $0.0 == current }.map { $0.1 }.sorted()
        if playback == nil && Date().timeIntervalSince(lastRead) > (track.service.isEmpty && !track.artist.isEmpty ? 30 : 1.5) { refreshTitle() }
    }

    func addFiles(_ urls: [URL]) {
        let valid = urls.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { return }
        let item = Clip(text: nil, image: nil, files: valid)
        clips.removeAll { $0.files == item.files }
        clips.insert(item, at: 0)
        while clips.count > 30 || clips.reduce(0, { $0 + $1.bytes }) > 32_000_000 { clips.removeLast() }
    }

    func capture(_ board: NSPasteboard = .general) {
        guard history, board.changeCount != change else { return }
        change = board.changeCount
        let types = board.types ?? []
        guard !types.contains(where: { ["concealed","transient","autogenerated","1password"].contains(where: $0.rawValue.lowercased().contains) }) else { return }
        let item: Clip
        if let rawURLs = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !rawURLs.isEmpty {
            let valid = rawURLs.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
            guard !valid.isEmpty else { return }
            item = Clip(text: nil, image: nil, files: valid)
        } else if let text = board.string(forType: .string), !text.isEmpty, text.utf8.count <= 500_000 {
            item = Clip(text: text, image: nil)
        } else if let data = board.data(forType: .png) ?? board.data(forType: .tiff),
                  data.count <= 8_000_000, NSImage(data: data) != nil {
            item = Clip(text: nil, image: data)
        } else { return }
        guard change == board.changeCount else { return }
        clips.removeAll { $0.text == item.text && $0.image == item.image && $0.files == item.files }
        clips.insert(item,at: 0)
        while clips.count > 30 || clips.reduce(0, { $0 + $1.bytes }) > 32_000_000 { clips.removeLast() }
    }

    func copy(_ item: Clip) {
        let board = NSPasteboard.general
        board.clearContents()
        if let files = item.files, !files.isEmpty { board.writeObjects(files as [NSURL]) }
        if let text = item.text { board.setString(text,forType: .string) }
        if let data = item.image, let image = NSImage(data: data) { board.writeObjects([image]) }
        change = board.changeCount
        collapse()
    }
}
