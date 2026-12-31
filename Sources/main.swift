import SwiftUI

final class IslandHost: NSHostingView<Island> {
    var pointerChanged: (() -> Void)?
    private var area: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect:.zero, options:[.activeAlways,.inVisibleRect,.mouseEnteredAndExited,.enabledDuringMouseDrag],owner:self,userInfo:nil)
        addTrackingArea(next)
        area = next
    }
    override func mouseEntered(with event: NSEvent) { pointerChanged?() }
    override func mouseExited(with event: NSEvent) { pointerChanged?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
final class Delegate: NSObject, NSApplicationDelegate {
    let loginItem = NSMenuItem(title:"Запускать при входе в систему",action:#selector(toggleLogin(_:)),keyEquivalent:"")
    let model = Model()
    lazy var lockScreen = LockScreenController(model: model)
    lazy var trackpad = TrackpadController(model: model)
    let panel = NSPanel(contentRect: .zero,styleMask: [.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var top = NSPoint.zero
    private let audio = AudioWatcher()
    private let clipboard = ClipboardWatcher()
    private var hoverTimer: Timer?
    private var mediaTimer: Timer?
    private var videoTimer: Timer?
    private var playbackTimer: Timer?
    private var servicesStarted = false
    private var entered: Date?
    var left: Date?
    var blocked = false
    var hiddenForFullScreen = false
    weak var targetScreen: NSScreen?
    let fullScreenVideo = FullScreenVideoDetector()
    private var videoCheckGeneration = 0
    private var videoCheckBusy = false
    private var pendingForcedVideoCheck = false
    private var lastVideoCheck = Date.distantPast
    private var lastCheckedBundleID: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        status.button?.image = NSImage(systemSymbolName:"capsule.tophalf.filled",accessibilityDescription:"Orbit") ?? NSImage(systemSymbolName:"waveform",accessibilityDescription:"Orbit")
        let menu = NSMenu()
        for i in labels.indices {
            let item = menu.addItem(withTitle:labels[i],action:#selector(selectTab(_:)),keyEquivalent:"")
            item.target = self
            item.tag = i
        }
        menu.addItem(.separator())
        for (title, action, enabled) in [
            ("Треки и обложки", #selector(toggleDetails(_:)), model.details),
            ("Эквалайзер", #selector(toggleMeter(_:)), model.visualize),
            ("Плеер на экране блокировки", #selector(toggleLockScreen(_:)), model.lockScreen),
            ("Жесты трекпада", #selector(toggleTrackpad(_:)), model.trackpadGestures)
        ] {
            let item = menu.addItem(withTitle:title,action:action,keyEquivalent:"")
            item.target = self
            item.state = enabled ? .on : .off
        }
        let compact = menu.addItem(withTitle:"Свёрнутый остров",action:nil,keyEquivalent:"")
        let modes = NSMenu()
        for mode in CompactMode.allCases {
            let item = modes.addItem(withTitle:mode.title,action:#selector(selectMode(_:)),keyEquivalent:"")
            item.tag = mode.rawValue
            item.target = self
            item.state = mode == model.compactMode ? .on : .off
        }
        compact.submenu = modes
        let catalog = menu.addItem(withTitle:"Искать обложки в iTunes…", action:#selector(toggleCatalog(_:)),keyEquivalent:"")
        catalog.target = self
        catalog.state = model.catalog ? .on : .off
        menu.delegate = self
        let chrome = menu.addItem(withTitle:"Подключить Chrome…", action:#selector(connectChrome(_:)), keyEquivalent:"")
        chrome.target = self
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(withTitle:"Выйти из Orbit",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        status.menu = menu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .init(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        let view = IslandHost(rootView: Island(m:model))
        view.sizingOptions = []
        panel.contentView = view
        view.pointerChanged = { [weak self] in self?.hover() }
        model.collapse = { [weak self] in self?.show(false) }
        model.expandToClipboard = { [weak self] in
            guard let self else { return }
            self.model.tab = 1
            self.show(true)
            self.left = Date().addingTimeInterval(2.5)
        }
        position()
        NotificationCenter.default.addObserver(self,selector:#selector(position),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(spaceChanged),name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(spaceChanged),name:NSWorkspace.didActivateApplicationNotification,object:nil)
        if CommandLine.arguments.contains("--media-check") {
            let live = readTrack(players[2])
            print("Service",live.service,"title present", !live.title.isEmpty,"artist present", !live.artist.isEmpty,"art available", !live.art.isEmpty,"error",live.service.isEmpty ? live.artist : "")
            NSApp.terminate(nil)
            return
        }
        if !CommandLine.arguments.contains("--check") {
            model.bridge.onChange = { [weak self] in
                self?.model.accept($0)
            }
            model.bridge.start()
            lockScreen.onLockChange = { [weak self] locked in
                guard let self else { return }
                if locked {
                    self.videoCheckGeneration += 1
                    self.syncPlayback(Date())
                    self.show(false)
                    self.panel.orderOut(nil)
                } else {
                    self.hiddenForFullScreen = false
                    self.model.islandVisible = true
                    self.position()
                }
            }
            lockScreen.startObserving()
            model.onHUDDismiss = { [weak self] in self?.syncHUDLayout() }
            trackpad.onHUDChange = { [weak self] in self?.syncHUDLayout() }
            trackpad.setEnabled(model.trackpadGestures)
        }
        if CommandLine.arguments.contains("--live-check") {
            if CommandLine.arguments.contains("--preview") {
                Timer.scheduledTimer(withTimeInterval:0.8,repeats:true) { _ in
                    self.model.tick()
                    self.model.syncMeter(visible:true)
                }
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+5) {
                let p = self.model.playback
                print("Extension",self.model.bridge.fresh,"title",p?.title.isEmpty == false,"artist",p?.artist.isEmpty == false,"decoded",self.model.cover != nil,"color",self.model.tint != nil,"seekable",(p?.duration ?? 0)>0)
                if CommandLine.arguments.contains("--preview") {
                    self.model.mediaVisible = self.model.playing
                    print("Meter", self.model.spectrum.levels, "failed",self.model.spectrum.failed)
                    let compact = ImageRenderer(content:Island(m:self.model).frame(width:self.model.width,height:self.model.height))
                    compact.scale = 2
                    if let image = compact.cgImage {
                        let rep = NSBitmapImageRep(cgImage:image)
                        try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:"build/compact.png"))
                    }
                    self.model.expanded = true
                    let renderer = ImageRenderer(content:Island(m:self.model).frame(width:420,height:self.model.height+Model.fullHeight))
                    if let image = renderer.cgImage {
                        let rep = NSBitmapImageRep(cgImage:image)
                        try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:"build/player.png"))
                    }
                }
                NSApp.terminate(nil)
            }
            return
        }
        if !CommandLine.arguments.contains("--check") {
            servicesStarted = true
            audio.changed = { [weak self] in self?.scanAudio() }
            NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(motionChanged),
                name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
            scanAudio()
            observeState()
        }
        if CommandLine.arguments.contains("--check") {
            let test = youtube("https://music.youtube.com/watch?v=abcdef12345","Song • Artist - YouTube Music")
            precondition(test.service == "YouTube Music" && test.artist == "Artist" && test.art.contains("abcdef12345"))
            precondition(youtube("https://music.youtube.com/browse/album","Song - YouTube Music").title == "Song")
            precondition(youtube("https://music.youtube.com/","Song | Artist Name").artist == "Artist Name")
            let catalogTest = Catalog(results:[.init(trackName:"Song",artistName:"Artist",artworkUrl100:"https://is1-ssl.mzstatic.com/100x100bb.jpg")])
            precondition(catalogTest.artwork(for:test)?.path == "/600x600bb.jpg")
            precondition(highResArtURL("https://lh3.googleusercontent.com/abc=w120-h120-l90-rj")?.absoluteString == "https://lh3.googleusercontent.com/abc=w600-h600-l90-rj")
            precondition(highResArtURL("https://yt3.ggpht.com/abc=w60-h60-l90-rj")?.absoluteString == "https://yt3.ggpht.com/abc=w600-h600-l90-rj")
            precondition(highResArtURL("https://lh3.googleusercontent.com/abc=w1200-h1200-l90-rj")?.absoluteString == "https://lh3.googleusercontent.com/abc=w1200-h1200-l90-rj")
            precondition(highResArtURL("https://i.scdn.co/image/abc")?.absoluteString == "https://i.scdn.co/image/abc")
            precondition(highResArtURL("http://lh3.googleusercontent.com/abc=w60-h60") == nil)
            precondition(catalogTest.artwork(for:Track(title:"Other")) == nil)
            precondition(catalogTest.artwork(for:Track(title:"Song")) != nil)
            var ambiguous = catalogTest
            ambiguous.results.append(.init(trackName:"Song",artistName:"Someone else",artworkUrl100:"https://is1-ssl.mzstatic.com/100x100bb.jpg"))
            precondition(ambiguous.artwork(for:Track(title:"Song")) == nil)
            let bands = Bands(rate:48000)
            let wave = (0..<4800).map { Float(sin(Double($0)*2*Double.pi*80/48000))*0.2 }
            wave.withUnsafeBufferPointer { bands.feed($0) }
            let levels = bands.take()
            precondition(levels[0] > levels[4] && levels[0] > 0)
            show(true)
            let board = NSPasteboard.withUniqueName()
            model.history = true
            for s in ["one","two","one"] {
                board.clearContents()
                board.setString(s,forType:.string)
                model.change = -1
                model.capture(board)
            }
            precondition(model.clips.compactMap(\.text) == ["one","two"])
            board.clearContents()
            board.setString("secret",forType:.string)
            board.setString("",forType:.init("org.nspasteboard.ConcealedType"))
            model.capture(board)
            precondition(model.clips.count == 2)
            board.releaseGlobally()
            model.history = false
            precondition(model.clips.isEmpty)
            // Verify file shelf support inside Clipboard tab
            let tmpFile = URL(fileURLWithPath: "/tmp")
            model.addFiles([tmpFile])
            model.addFiles([tmpFile])
            precondition(model.clips.count == 1 && model.clips[0].files == [tmpFile])
            precondition(model.clips[0].fileSummary == "tmp")
            model.clips = []
            model.sounding = true
            model.track = Track(service:"YouTube Music",title:"Midnight City",artist:"M83")
            let sample = Playback(tab:3,key:"song",title:"Midnight City",artist:"M83",art:"",duration:243,position:84,playing:true,rate:1)
            model.bridge.onChange = { self.model.accept($0) }
            let bytes = try! JSONEncoder().encode(sample)
            _ = model.bridge.consume(bytes)
            for action in [Transport.previous,.toggle,.next] {
                model.transport(action)
                let reply = try! JSONDecoder().decode(MusicCommand.self,from:model.bridge.consume(bytes))
                precondition(reply.action == action && reply.tab == sample.tab && reply.key == sample.key)
                precondition(model.bridge.consume(bytes).isEmpty)
            }
            model.seek(sample,to:99)
            precondition(!model.bridge.consume(bytes).isEmpty)
            model.seek(sample,to:100)
            var changed = sample
            changed.key = "new"
            precondition(model.bridge.consume(try! JSONEncoder().encode(changed)).isEmpty)
            model.visualize = true
            model.spectrum.levels = [0.4,0.9,0.55,0.26,0.65]
            print("Screens",NSScreen.screens.count,"panel",panel.frame,"camera strip",model.height,"audio active", model.sounding)
            precondition(panel.frame.width == 420 && panel.isVisible)
            var baseline = Counters()
            for _ in 0..<5 {
                Thread.sleep(forTimeInterval:0.18)
                let current = Counters()
                model.monitor.apply(Metrics(current,baseline))
                baseline = current
            }
            let d = model.monitor.data
            print("CPU",d.cpu ?? -1,"RAM",d.ram ?? -1,d.memory,"Disk",d.disk ?? -1,d.capacity,"Network",d.down ?? -1,d.up ?? -1,"Uptime",d.uptime)
            fflush(stdout)
            precondition((0...1).contains(d.cpu ?? -1) && d.ram != nil && d.disk != nil && d.down != nil && d.uptime != "—")
            precondition(Bytes(down:1,up:40).delta(Bytes(down:99,up:10)).down == 0)
            for i in labels.indices {
                model.tab = i
                let renderer = ImageRenderer(content: Island(m:model).frame(width:420,height:model.height+Model.fullHeight))
                let rep = NSBitmapImageRep(cgImage:renderer.cgImage!)
                try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/tab-\(i).png"))
            }
            model.compactMode = .automatic
            let now = Date()
            syncPlayback(now)
            show(false)
            let wide = panel.frame.width
            precondition(wide == model.notchWidth + 112)
            model.playback?.playing = false
            syncPlayback(now)
            syncPlayback(now.addingTimeInterval(0.1))
            precondition(panel.frame.width == wide && !model.showsMonitor && model.needsMetrics)
            syncPlayback(now.addingTimeInterval(0.3))
            precondition(model.showsMonitor && panel.frame.width == wide)
            let idle = ImageRenderer(content:Island(m:model).frame(width:model.panelWidth,height:model.panelHeight))
            idle.scale = 2
            let snapshot = NSBitmapImageRep(cgImage:idle.cgImage!)
            try! snapshot.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/idle.png"))
            var fast = d
            fast.cpu = 1
            fast.ram = fast.memory / 2
            precondition(fast.memoryFraction == 0.5)
            fast.ram = fast.memory
            precondition(fast.memoryFraction == 1)
            fast.down = 12345.67
            fast.up = 0.04
            model.monitor.apply(fast)
            let rates = ImageRenderer(content:Island(m:model).frame(width:model.panelWidth,height:model.panelHeight))
            rates.scale = 2
            let testRates = NSBitmapImageRep(cgImage:rates.cgImage!)
            try! testRates.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/rates.png"))
            model.monitor.apply(d)
            model.compactMode = .music
            show(false)
            precondition(panel.frame.width == model.notchWidth && target.midX == top.x)
            print("Music-only pause",panel.frame)
            model.compactMode = .automatic
            show(true)
            precondition(panel.frame.width == 420)
            show(false)
            model.playback?.playing = true
            syncPlayback(now.addingTimeInterval(0.4))
            precondition(panel.frame.width == wide && !panel.ignoresMouseEvents)
            precondition(!model.showsMonitor && !model.needsMetrics)
            print("Playing",panel.frame)
            precondition(!model.announcing)
            model.track = Track(service:"YouTube Music",title:"Night Drive",artist:"Orbit")
            syncPlayback(now.addingTimeInterval(1))
            precondition(model.announcing && panel.frame.height == model.height + Model.noticeHeight)
            let preview = ImageRenderer(content:Island(m:model).frame(width:model.panelWidth,height:model.panelHeight))
            preview.scale = 2
            let notice = NSBitmapImageRep(cgImage:preview.cgImage!)
            try! notice.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/notice.png"))
            print("Notice",panel.frame)
            model.track.title = "Fast switch"
            syncPlayback(now.addingTimeInterval(2))
            syncPlayback(now.addingTimeInterval(3.5))
            precondition(model.announcing)
            syncPlayback(now.addingTimeInterval(4.3))
            precondition(!model.announcing && panel.frame.width == wide)
            model.track.title = "Hover"
            syncPlayback(now.addingTimeInterval(5))
            show(true)
            syncPlayback(now.addingTimeInterval(8))
            precondition(model.expanded && !model.announcing && panel.frame.width == 420)
            model.track.title = "From full player"
            syncPlayback(Date())
            show(false)
            precondition(model.announcing && panel.frame.height == model.panelHeight)
            // Verify Lock Screen player layout, session gating, and snapshot
            let sampleScreen = NSRect(x:0,y:0,width:1512,height:982)
            let lockLayout = LockLayout.metrics(for:sampleScreen,scrubber:true)
            let lockRect = LockScreenController.frame(for:sampleScreen,scrubber:true)
            precondition(lockRect == lockLayout.frame)
            precondition(lockLayout.artworkSide == 300 && lockLayout.controlWidth == 290)
            precondition(lockRect.midX == sampleScreen.midX && lockRect.minY >= 165 && lockRect.maxY <= sampleScreen.maxY - 200)
            // Scenario 1: Locking while NOT playing (even with stale metadata / paused playback) keeps widget hidden.
            model.lockScreen = true
            model.mediaVisible = false
            model.sounding = false
            model.track = Track(service:"YouTube Music",title:"Midnight City",artist:"M83")
            model.playback = Playback(tab:3,key:"song",title:"Midnight City",artist:"M83",art:"",duration:243,position:84,playing:false,rate:1)
            model.setLocked(true)
            model.updateLockSession()
            precondition(!model.lockSessionActive && !model.shouldShowLockPlayer)
            // Starting playback while locked activates the session and shows the widget.
            model.playback?.playing = true
            model.updateLockSession()
            precondition(model.lockSessionActive && model.shouldShowLockPlayer)
            model.setLocked(false)
            // Scenario 2: Locking while playing shows the widget and renders snapshot with sample cover art.
            _ = model.bridge.consume(bytes)
            model.sounding = true
            syncPlayback(Date())
            model.setLocked(true)
            model.updateLockSession()
            precondition(model.hasLockMedia && model.shouldShowLockPlayer)
            let sampleCover = ImageRenderer(content:
                ZStack {
                    LinearGradient(colors:[Color(red:0.06,green:0.07,blue:0.12),Color(red:0.19,green:0.07,blue:0.18),Color(red:0.05,green:0.11,blue:0.16)],startPoint:.topLeading,endPoint:.bottomTrailing)
                    Circle().fill(RadialGradient(colors:[Color(red:0.96,green:0.44,blue:0.56).opacity(0.75),.clear],center:.center,startRadius:10,endRadius:150)).offset(x:40,y:-20)
                    Circle().strokeBorder(.white.opacity(0.28),lineWidth:2).frame(width:168,height:168)
                }.frame(width:300,height:300)
            )
            sampleCover.scale = 2
            if let cg = sampleCover.cgImage {
                model.cover = NSImage(cgImage:cg,size:NSSize(width:300,height:300))
            }
            let lockRenderer = ImageRenderer(content:
                ZStack {
                    LinearGradient(colors:[Color(red:0.18,green:0.19,blue:0.22),Color(red:0.11,green:0.12,blue:0.15)],startPoint:.top,endPoint:.bottom)
                    LockPlayer(m:model,artworkSide:lockLayout.artworkSide)
                }
            )
            lockRenderer.scale = 2
            let lockShot = NSBitmapImageRep(cgImage:lockRenderer.cgImage!)
            try! lockShot.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/lockscreen.png"))
            model.cover = nil
            // Scenario 3: Pausing during an active lock session keeps the widget visible so Play/Pause toggle works.
            model.playback?.playing = false
            model.mediaVisible = false
            model.sounding = false
            model.updateLockSession()
            precondition(model.lockSessionActive && model.shouldShowLockPlayer)
            // Display sleep while paused clears the session so waking with no music playing stays clean.
            model.handleDisplaySleep()
            model.updateLockSession()
            precondition(!model.lockSessionActive && !model.shouldShowLockPlayer)
            // Reactivate, unlock, and re-lock while still paused -> widget stays hidden.
            model.playback?.playing = true
            model.updateLockSession()
            precondition(model.shouldShowLockPlayer)
            model.playback?.playing = false
            model.updateLockSession()
            precondition(model.shouldShowLockPlayer)
            model.setLocked(false)
            precondition(!model.lockSessionActive && !model.shouldShowLockPlayer)
            model.setLocked(true)
            model.updateLockSession()
            precondition(!model.lockSessionActive && !model.shouldShowLockPlayer)
            // Clearing media completely clears an active session too.
            model.playback?.playing = true
            model.updateLockSession()
            precondition(model.shouldShowLockPlayer)
            model.playback = nil
            model.sounding = false
            model.track = Track()
            model.updateLockSession()
            precondition(!model.hasLockMedia && !model.lockSessionActive && !model.shouldShowLockPlayer)
            model.setLocked(false)
            // Verify two-finger Trackpad gesture state machine and HUD layout
            let tp = TrackpadGestureEngine()
            precondition(TrackpadGestureEngine.classify(x:0.95,y:0.5) == .volume)
            precondition(TrackpadGestureEngine.classify(x:0.05,y:0.5) == .brightness)
            precondition(TrackpadGestureEngine.classify(x:0.5,y:0.06) == .playback)
            precondition(TrackpadGestureEngine.classify(x:0.20,y:0.5) == .none)
            precondition(TrackpadGestureEngine.classify(x:0.80,y:0.5) == .none)
            precondition(TrackpadGestureEngine.classify(x:0.5,y:0.5) == .none)
            precondition(TrackpadGestureEngine.classify(x:0.05,y:0.05) == .none)
            precondition(TrackpadGestureEngine.classify(x:0.95,y:0.05) == .none)
            // Single finger on any edge is ignored (no accidental triggers)
            precondition(tp.update(touches:[TouchSample(id:1,x:0.95,y:0.3)],timestamp:0).isEmpty)
            precondition(tp.update(touches:[TouchSample(id:1,x:0.95,y:0.7)],timestamp:0.1).isEmpty)
            precondition(tp.update(touches:[],timestamp:0.2).isEmpty)
            // Two-finger right edge vertical drag -> volume
            precondition(tp.update(touches:[TouchSample(id:1,x:0.93,y:0.3),TouchSample(id:2,x:0.97,y:0.3)],timestamp:0.3).isEmpty)
            precondition(tp.update(touches:[TouchSample(id:1,x:0.93,y:0.304),TouchSample(id:2,x:0.97,y:0.304)],timestamp:0.35).isEmpty)
            let volEv = tp.update(touches:[TouchSample(id:1,x:0.93,y:0.41),TouchSample(id:2,x:0.97,y:0.41)],timestamp:0.4)
            precondition(volEv.first == .began(.volume) && volEv.count == 2)
            precondition(tp.update(touches:[],timestamp:0.5) == [.ended(.volume)])
            // Two-finger left edge vertical drag -> brightness
            precondition(tp.update(touches:[TouchSample(id:2,x:0.03,y:0.6),TouchSample(id:3,x:0.07,y:0.6)],timestamp:1.0).isEmpty)
            let briEv = tp.update(touches:[TouchSample(id:2,x:0.03,y:0.5),TouchSample(id:3,x:0.07,y:0.5)],timestamp:1.1)
            precondition(briEv.first == .began(.brightness))
            // Three fingers cancel active gesture
            precondition(tp.update(touches:[TouchSample(id:2,x:0.03,y:0.5),TouchSample(id:3,x:0.07,y:0.5),TouchSample(id:4,x:0.4,y:0.5)],timestamp:1.15) == [.ended(.brightness)])
            precondition(tp.update(touches:[],timestamp:1.2).isEmpty)
            // Two-finger bottom edge quick tap -> play/pause toggle
            precondition(tp.update(touches:[TouchSample(id:4,x:0.48,y:0.07),TouchSample(id:5,x:0.52,y:0.07)],timestamp:2.0).isEmpty)
            precondition(tp.update(touches:[],timestamp:2.12) == [.tapToggle])
            // Two-finger bottom edge horizontal drag -> seek
            precondition(tp.update(touches:[TouchSample(id:5,x:0.38,y:0.07),TouchSample(id:6,x:0.42,y:0.07)],timestamp:3.0).isEmpty)
            let seekEv = tp.update(touches:[TouchSample(id:5,x:0.50,y:0.07),TouchSample(id:6,x:0.54,y:0.07)],timestamp:3.1)
            precondition(seekEv.first == .began(.playback))
            precondition(tp.update(touches:[],timestamp:3.2) == [.ended(.playback)])
            // Two-finger bottom edge drag from center to right edge arms next track; double-tap switches
            precondition(tp.update(touches:[TouchSample(id:6,x:0.48,y:0.06),TouchSample(id:7,x:0.52,y:0.06)],timestamp:4.0).isEmpty)
            _ = tp.update(touches:[TouchSample(id:6,x:0.73,y:0.06),TouchSample(id:7,x:0.77,y:0.06)],timestamp:4.1)
            _ = tp.update(touches:[TouchSample(id:6,x:0.93,y:0.06),TouchSample(id:7,x:0.97,y:0.06)],timestamp:4.2)
            precondition(tp.update(touches:[],timestamp:4.25) == [.ended(.playback), .armedSwitch(.next)])
            precondition(tp.update(touches:[TouchSample(id:8,x:0.48,y:0.06),TouchSample(id:9,x:0.52,y:0.06)],timestamp:4.6).isEmpty)
            precondition(tp.update(touches:[],timestamp:4.65).isEmpty)
            precondition(tp.update(touches:[TouchSample(id:10,x:0.48,y:0.06),TouchSample(id:11,x:0.52,y:0.06)],timestamp:4.8).isEmpty)
            precondition(tp.update(touches:[],timestamp:4.85) == [.switchTrack(.next)])
            // Two-finger bottom edge drag from center to left edge arms previous track; double-tap switches
            precondition(tp.update(touches:[TouchSample(id:12,x:0.48,y:0.06),TouchSample(id:13,x:0.52,y:0.06)],timestamp:6.0).isEmpty)
            _ = tp.update(touches:[TouchSample(id:12,x:0.23,y:0.06),TouchSample(id:13,x:0.27,y:0.06)],timestamp:6.1)
            _ = tp.update(touches:[TouchSample(id:12,x:0.03,y:0.06),TouchSample(id:13,x:0.07,y:0.06)],timestamp:6.2)
            precondition(tp.update(touches:[],timestamp:6.25) == [.ended(.playback), .armedSwitch(.previous)])
            precondition(tp.update(touches:[TouchSample(id:14,x:0.48,y:0.06),TouchSample(id:15,x:0.52,y:0.06)],timestamp:6.5).isEmpty)
            precondition(tp.update(touches:[],timestamp:6.55).isEmpty)
            precondition(tp.update(touches:[TouchSample(id:16,x:0.48,y:0.06),TouchSample(id:17,x:0.52,y:0.06)],timestamp:6.7).isEmpty)
            precondition(tp.update(touches:[],timestamp:6.75) == [.switchTrack(.previous)])
            // Render HUD snapshot
            model.expanded = false
            model.announcing = false
            model.showHUD(TrackpadHUD(kind:.volume,value:0.68,label:"68%",icon:"speaker.wave.2.fill"))
            let hudRenderer = ImageRenderer(content:Island(m:model).frame(width:model.panelWidth,height:model.panelHeight))
            hudRenderer.scale = 2
            let hudShot = NSBitmapImageRep(cgImage:hudRenderer.cgImage!)
            precondition(hudShot.representation(using:.png,properties:[:]) != nil)
            model.hud = nil
            // Verify fullscreen bounds, SkyLight Space type, and video-only hiding decisions
            let cgScreen = CGRect(x:0,y:0,width:1512,height:982)
            precondition(FullScreenVideoDetector.coversScreen(CGRect(x:0,y:0,width:1512,height:982), screen: cgScreen))
            precondition(FullScreenVideoDetector.coversScreen(CGRect(x:-1,y:0,width:1514,height:982), screen: cgScreen))
            precondition(!FullScreenVideoDetector.coversScreen(CGRect(x:0,y:37,width:1512,height:945), screen: cgScreen))
            precondition(!FullScreenVideoDetector.coversScreen(CGRect(x:100,y:100,width:800,height:600), screen: cgScreen))
            precondition(FullScreenVideoDetector.isFullScreenSpace(displayInfo: [["Display Identifier": "A", "Current Space": ["type": 4]]], displayUUID: "A"))
            precondition(!FullScreenVideoDetector.isFullScreenSpace(displayInfo: [["Display Identifier": "A", "Current Space": ["type": 0]]], displayUUID: "A"))
            precondition(!FullScreenVideoDetector.isFullScreenSpace(displayInfo: [["Display Identifier": "B", "Current Space": ["type": 4]]], displayUUID: "A"))
            precondition(!FullScreenVideoDetector.shouldHideForVideo(isFullScreenContext: true, bundleID: "com.google.antigravity", browserProbe: .notBrowser, hasDisplaySleepLock: false))
            precondition(!FullScreenVideoDetector.shouldHideForVideo(isFullScreenContext: true, bundleID: "com.google.Chrome", browserProbe: .fullscreenVideo(false), hasDisplaySleepLock: true))
            precondition(FullScreenVideoDetector.shouldHideForVideo(isFullScreenContext: true, bundleID: "com.google.Chrome", browserProbe: .fullscreenVideo(true), hasDisplaySleepLock: false))
            precondition(FullScreenVideoDetector.shouldHideForVideo(isFullScreenContext: true, bundleID: "com.google.Chrome", browserProbe: .unavailable, hasDisplaySleepLock: true))
            precondition(!FullScreenVideoDetector.shouldHideForVideo(isFullScreenContext: true, bundleID: "com.google.Chrome", browserProbe: .unavailable, hasDisplaySleepLock: false))
            precondition(FullScreenVideoDetector.shouldHideForVideo(isFullScreenContext: true, bundleID: "com.colliderli.iina", browserProbe: .notBrowser, hasDisplaySleepLock: false))
            precondition(!FullScreenVideoDetector.shouldHideForVideo(isFullScreenContext: false, bundleID: "com.colliderli.iina", browserProbe: .notBrowser, hasDisplaySleepLock: true))
            precondition(FullScreenVideoDetector.shouldHideForVideo(isFullScreenContext: true, bundleID: "ru.keepcoder.Telegram", browserProbe: .notBrowser, hasDisplaySleepLock: true))
            precondition(!FullScreenVideoDetector.shouldHideForVideo(isFullScreenContext: true, bundleID: "ru.keepcoder.Telegram", browserProbe: .notBrowser, hasDisplaySleepLock: false))
            NSApp.terminate(nil)
        }
    }
    @objc func connectChrome(_ sender: NSMenuItem) {
        let alert = NSAlert()
        do {
            let library = try FileManager.default.url(for: .libraryDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: false)
            try ChromeSetup.register(app: Bundle.main.bundleURL, library: library)
            alert.messageText = "OrbitMusic зарегистрирован"
            alert.informativeText = "Загрузите или обновите расширение Orbit for YouTube Music на chrome://extensions/ и перезагрузите вкладку YouTube Music."
        } catch {
            alert.alertStyle = .warning
            alert.messageText = "Не удалось подключить Chrome"
            alert.informativeText = error.localizedDescription
        }
        alert.runModal()
    }
    @objc func toggleDetails(_ sender:NSMenuItem) {
        model.details.toggle()
        scanAudio()
        sender.state = model.details ? .on : .off
    }
    @objc func toggleMeter(_ sender:NSMenuItem) {
        model.visualize.toggle()
        sender.state = model.visualize ? .on : .off
    }
    @objc func toggleLockScreen(_ sender:NSMenuItem) {
        model.lockScreen.toggle()
        sender.state = model.lockScreen ? .on : .off
        lockScreen.sync()
    }
    @objc func toggleTrackpad(_ sender:NSMenuItem) {
        model.trackpadGestures.toggle()
        sender.state = model.trackpadGestures ? .on : .off
        trackpad.setEnabled(model.trackpadGestures)
        if !model.trackpadGestures {
            model.hud = nil
            syncHUDLayout()
        }
    }
    @objc func toggleCatalog(_ sender:NSMenuItem) {
        if !model.catalog {
            let alert = NSAlert()
            alert.messageText = "Искать недостающие обложки?"
            alert.informativeText = "Если у YouTube Music нет обложки, Orbit отправит название трека и исполнителя в каталог iTunes компании Apple."
            alert.addButton(withTitle:"Включить")
            alert.addButton(withTitle:"Отмена")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        model.catalog.toggle()
        sender.state = model.catalog ? .on : .off
    }
    @objc func spaceChanged() {
        guard !model.locked else { return }
        syncFullScreenVideo(force: true)
    }
    @objc func position() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else { return }
        targetScreen = screen
        model.height = max(25,screen.safeAreaInsets.top)
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea, r.minX > l.maxX {
            model.notchWidth = r.minX-l.maxX
        } else { model.notchWidth = 46 }
        top = NSPoint(x:screen.frame.midX,y:screen.frame.maxY)
        if model.locked {
            lockScreen.sync(forcePosition:true)
        } else {
            show(model.expanded)
            if !hiddenForFullScreen {
                panel.orderFrontRegardless()
            }
            syncFullScreenVideo(force: true)
        }
    }
    private func applyFullScreenVideoHidden(_ hide: Bool) {
        guard hide != hiddenForFullScreen else { return }
        hiddenForFullScreen = hide
        model.islandVisible = !hide
        if hide {
            show(false)
            panel.orderOut(nil)
        } else {
            show(false)
            panel.orderFrontRegardless()
        }
    }
    private func syncFullScreenVideo(force: Bool = false) {
        guard !CommandLine.arguments.contains("--check"), model.displayAwake, !model.locked else { return }
        let screen = targetScreen ?? NSScreen.screens.first
        let frontApp = NSWorkspace.shared.frontmostApplication
        let isSelf = frontApp?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        let isFSContext = !isSelf && (fullScreenVideo.isActiveSpaceFullScreen(for: screen) || fullScreenVideo.isFrontmostCoveringScreen(screen: screen, frontPID: frontApp?.processIdentifier))
        guard isFSContext else {
            videoCheckGeneration += 1
            lastCheckedBundleID = nil
            applyFullScreenVideoHidden(false)
            return
        }
        let bundleID = frontApp?.bundleIdentifier
        if let bundleID, FullScreenVideoDetector.videoPlayers.contains(bundleID) {
            videoCheckGeneration += 1
            lastCheckedBundleID = bundleID
            applyFullScreenVideoHidden(true)
            return
        }
        if let bundleID, FullScreenVideoDetector.supportsBrowserProbe(bundleID), let frontApp {
            let switched = bundleID != lastCheckedBundleID
            if switched {
                lastCheckedBundleID = bundleID
                videoCheckGeneration += 1
            }
            let shouldForce = force || switched
            if videoCheckBusy {
                if shouldForce { pendingForcedVideoCheck = true }
                return
            }
            let now = Date()
            if !shouldForce && now.timeIntervalSince(lastVideoCheck) < 0.35 {
                return
            }
            videoCheckBusy = true
            lastVideoCheck = now
            videoCheckGeneration += 1
            let token = videoCheckGeneration
            let detector = fullScreenVideo
            detector.probeQueue.async { [weak self] in
                let probe = detector.probeBrowserFullscreenVideo(bundleID: bundleID)
                let hasLock = (probe == .unavailable) ? FullScreenVideoDetector.hasDisplaySleepAssertion(for: frontApp) : false
                let hide = FullScreenVideoDetector.shouldHideForVideo(
                    isFullScreenContext: true,
                    bundleID: bundleID,
                    browserProbe: probe,
                    hasDisplaySleepLock: hasLock
                )
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.videoCheckBusy = false
                    if self.videoCheckGeneration == token && !self.model.locked {
                        self.applyFullScreenVideoHidden(hide)
                    }
                    if self.pendingForcedVideoCheck {
                        self.pendingForcedVideoCheck = false
                        self.syncFullScreenVideo(force: true)
                    }
                }
            }
            return
        }
        let now = Date()
        let switched = bundleID != lastCheckedBundleID
        guard force || switched || now.timeIntervalSince(lastVideoCheck) >= 0.30 else { return }
        lastCheckedBundleID = bundleID
        lastVideoCheck = now
        videoCheckGeneration += 1
        let hasLock = frontApp.map { FullScreenVideoDetector.hasDisplaySleepAssertion(for: $0) } ?? false
        let hide = FullScreenVideoDetector.shouldHideForVideo(
            isFullScreenContext: true,
            bundleID: bundleID,
            browserProbe: .notBrowser,
            hasDisplaySleepLock: hasLock
        )
        applyFullScreenVideoHidden(hide)
    }
    @objc func selectMode(_ sender:NSMenuItem) {
        guard let mode = CompactMode(rawValue:sender.tag) else { return }
        model.compactMode = mode
        UserDefaults.standard.set(sender.tag,forKey:"compactDisplayMode")
        sender.menu?.items.forEach { $0.state = $0.tag == sender.tag ? .on : .off }
        show(false)
    }
    @objc func selectTab(_ sender: NSMenuItem) {
        model.tab = sender.tag
        show(true)
        left = Date().addingTimeInterval(2)
    }
    func applicationWillTerminate(_ notification: Notification) {
        servicesStarted = false
        [hoverTimer,mediaTimer,videoTimer,playbackTimer].forEach { $0?.invalidate() }
        audio.stop()
        clipboard.run(false,model:model)
        model.monitor.run(false)
        model.bridge.stop()
        model.spectrum.stop()
        trackpad.stop()
        lockScreen.teardown()
    }
    var target = NSRect.zero
    private var resizeID = 0
    private var pausedSince: Date?

    private var hudLayoutActive = false

    private func syncHUDLayout() {
        guard !model.expanded, !model.locked, !hiddenForFullScreen else { return }
        let wantHUD = model.hud != nil
        guard wantHUD != hudLayoutActive else { return }
        hudLayoutActive = wantHUD
        if wantHUD {
            layoutPanel(open:false,width:model.hudWidth,hud:true)
        } else {
            let notice = model.announcing
            layoutPanel(open:false,width:notice ? model.noticeWidth : model.width,notice:notice)
        }
    }

    // Give SwiftUI room to animate. Shrink the native hit area only after the
    // old content has moved behind the notch, cancelling stale completions.
    private func layoutPanel(open: Bool, width: CGFloat, notice: Bool = false, hud: Bool = false) {
        resizeID += 1
        let id = resizeID
        let height = model.height + (open ? Model.fullHeight : hud ? Model.hudHeight : notice ? Model.noticeHeight : 0)
        target = NSRect(x:top.x-width/2,y:top.y-height,width:width,height:height)
        let shrinking = panel.frame.width > width || panel.frame.height > height
        if shrinking && panel.frame.midX == top.x && panel.frame.maxY == top.y &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !CommandLine.arguments.contains("--check") {
            panel.ignoresMouseEvents = true
            DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {
                guard self.resizeID == id else { return }
                self.panel.setFrame(self.target,display:true)
                self.panel.ignoresMouseEvents = false
                self.hover()
            }
        } else {
            panel.ignoresMouseEvents = false
            panel.setFrame(target,display:true)
        }
    }

    private var lastSong: [String]?
    private var noticeUntil: Date?

    private func syncPlayback(_ now: Date) {
        let playing = model.playing
        if playing {
            pausedSince = nil
            if !model.track.title.isEmpty && model.details {
                let song = [model.track.service,model.track.title,model.track.artist]
                if let old = lastSong, old != song,
                   old.prefix(2) != song.prefix(2) || (!old[2].isEmpty && !song[2].isEmpty) {
                    noticeUntil = now.addingTimeInterval(2.25)
                }
                lastSong = song
            }
        } else if model.mediaVisible {
            // Ignore brief gaps while the player replaces a track.
            if pausedSince == nil { pausedSince = now }
            guard let start = pausedSince, now.timeIntervalSince(start) >= 0.22 else { return }
        }
        if !playing || !model.details || model.track.title.isEmpty || (noticeUntil ?? .distantPast) <= now { noticeUntil = nil }
        pausedSince = nil
        if !model.details { lastSong = nil }
        let notice = !model.expanded && (noticeUntil ?? .distantPast) > now
        guard playing != model.mediaVisible || notice != model.announcing else { return }
        if !model.expanded && model.hud == nil {
            layoutPanel(open:false,width:notice ? model.noticeWidth : model.notchWidth + (playing || model.compactMode != .music ? 112 : 0),notice:notice)
        }
        if model.mediaVisible != playing {
            model.mediaVisible = playing
            if model.locked { lockScreen.sync() }
        }
        if model.announcing != notice { model.announcing = notice }
    }

    func show(_ open: Bool) {
        // When Next was clicked in the full player, show the remaining
        // notification time after the pointer leaves.
        if open { noticeUntil = nil }
        let notice = !open && model.playing && (noticeUntil ?? .distantPast) > Date()
        let showHUD = !open && model.hud != nil
        hudLayoutActive = showHUD
        layoutPanel(open:open,width:open ? 420 : showHUD ? model.hudWidth : notice ? model.noticeWidth : model.width,notice:notice,hud:showHUD)
        model.announcing = notice
        model.expanded = open
        blocked = !open && target.contains(NSEvent.mouseLocation)
        entered = nil
        left = nil
        if servicesStarted { DispatchQueue.main.async { [weak self] in self?.hover() } }
    }

    private var visible: Bool { model.displayAwake && !model.locked && !hiddenForFullScreen }

    @objc private func motionChanged() {
        model.syncMeter(visible:visible)
    }

    private func scanAudio() {
        guard servicesStarted, model.displayAwake else { return }
        model.tick(audio.scan())
        model.syncMeter(visible:visible)
        mediaTimer?.invalidate()
        let interval = !audio.reliable ? 0.8 : (model.sounding && model.playback == nil && model.details ? 1.6 : 4.0)
        mediaTimer = Timer.scheduledTimer(withTimeInterval:interval,repeats:false) { [weak self] _ in self?.scanAudio() }
        mediaTimer?.tolerance = 0.15
    }

    // Swift Observation fires before mutation. Coalesce related changes and
    // evaluate the resulting state on the next main-loop turn.
    private func observeState() {
        guard servicesStarted else { return }
        let awake = model.displayAwake
        syncPlayback(Date())
        if model.locked { lockScreen.sync() }
        model.monitor.run(visible && model.needsMetrics)
        model.syncMeter(visible:visible)
        clipboard.run(awake && model.history && !model.locked,model:model)
        trackpad.setEnabled(awake && model.trackpadGestures)
        if !awake { mediaTimer?.invalidate() }
        if !awake || model.locked {
            videoTimer?.invalidate()
            videoTimer = nil
        } else if videoTimer == nil {
            videoTimer = Timer.scheduledTimer(withTimeInterval:1.5,repeats:true) { [weak self] _ in
                self?.syncFullScreenVideo()
                self?.hover() // recover missed exits during window resizing
            }
            videoTimer?.tolerance = 0.15
        }
        playbackTimer?.invalidate()
        let deadline = pausedSince?.addingTimeInterval(0.22) ?? noticeUntil
        if let deadline {
            playbackTimer = Timer.scheduledTimer(withTimeInterval:max(0.005,deadline.timeIntervalSinceNow + 0.005),repeats:false) { [weak self] _ in
                self?.syncPlayback(Date())
            }
        }
        let refresh: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            if !awake && self.model.displayAwake {
                self.scanAudio()
                self.spaceChanged()
            }
            self.observeState()
        }
        withObservationTracking {
            _ = (model.displayAwake,model.locked,model.islandVisible,model.history,model.visualize,
                 model.trackpadGestures,model.expanded,model.tab,model.compactMode,model.hud,
                 model.announcing,model.mediaVisible,model.playback,model.track,model.details,model.sounding)
        } onChange: {
            DispatchQueue.main.async(execute:refresh)
        }
    }

    private func scheduleHover(_ delay: TimeInterval) {
        hoverTimer = Timer.scheduledTimer(withTimeInterval:max(0.005,delay),repeats:false) { [weak self] _ in self?.hover() }
    }

    func hover() {
        hoverTimer?.invalidate()
        guard servicesStarted, visible else { return }
        let now = Date()
        // A notification or HUD should not expand just because it appeared under the pointer.
        let hoverArea = (model.announcing || model.hud != nil) ? NSRect(x:top.x-model.width/2,y:top.y-model.height,width:model.width,height:model.height) : target
        if hoverArea.insetBy(dx:0,dy:-1).contains(NSEvent.mouseLocation) {
            left = nil
            if !model.expanded && !blocked {
                if entered == nil { entered = now }
                let remaining = 0.15 - now.timeIntervalSince(entered!)
                if remaining <= 0 { show(true) } else { scheduleHover(remaining) }
            }
        } else {
            blocked = false
            entered = nil
            if model.expanded {
                if left == nil { left = now }
                let remaining = 0.55 - now.timeIntervalSince(left!)
                if remaining <= 0 { show(false) } else { scheduleHover(remaining) }
            }
        }
    }
}
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--login-item" {
    LoginItem.run(CommandLine.arguments[2])
}
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let delegate = Delegate()
application.delegate = delegate
application.run()
