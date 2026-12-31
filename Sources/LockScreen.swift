import AppKit
import Darwin
import SwiftUI

// Manages a private SkyLight Space at the Lock Screen overlay level (400 =
// NotificationCenterAtScreenLock) so the Orbit player card stays visible and
// interactive while macOS is locked without stealing keyboard focus from login.
final class LockSky {
    private typealias MainConnFn = @convention(c) () -> Int32
    private typealias SpaceCreateFn = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SpaceDestroyFn = @convention(c) (Int32, UInt64) -> Int32
    private typealias SpaceSetLevelFn = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowSpacesFn = @convention(c) (Int32, CFArray) -> Void
    private typealias HideSpacesFn = @convention(c) (Int32, CFArray) -> Void
    private typealias SpaceAddRemFn = @convention(c) (Int32, UInt64, CFArray, Int32) -> Void
    private typealias RemoveWinsFn = @convention(c) (Int32, CFArray, CFArray) -> Void

    private static let lockOverlayLevel: Int32 = 400

    private let mainConn: MainConnFn?
    private let spaceCreate: SpaceCreateFn?
    private let spaceDestroy: SpaceDestroyFn?
    private let spaceSetLevel: SpaceSetLevelFn?
    private let showSpaces: ShowSpacesFn?
    private let hideSpaces: HideSpacesFn?
    private let spaceAddRem: SpaceAddRemFn?
    private let removeWins: RemoveWinsFn?

    private var connection: Int32 = 0
    private var spaceID: UInt64 = 0
    private var attachedWindow: Int?

    var isAvailable: Bool {
        mainConn != nil && spaceCreate != nil && spaceDestroy != nil &&
            spaceSetLevel != nil && showSpaces != nil && hideSpaces != nil &&
            spaceAddRem != nil && removeWins != nil
    }

    init() {
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight"
        guard let handle = dlopen(path, RTLD_LAZY) else {
            mainConn = nil; spaceCreate = nil; spaceDestroy = nil; spaceSetLevel = nil
            showSpaces = nil; hideSpaces = nil; spaceAddRem = nil; removeWins = nil
            return
        }
        func sym<T>(_ name: String, as type: T.Type) -> T? {
            guard let ptr = dlsym(handle, name) else { return nil }
            return unsafeBitCast(ptr, to: type)
        }
        mainConn = sym("SLSMainConnectionID", as: MainConnFn.self)
        spaceCreate = sym("SLSSpaceCreate", as: SpaceCreateFn.self)
        spaceDestroy = sym("SLSSpaceDestroy", as: SpaceDestroyFn.self)
        spaceSetLevel = sym("SLSSpaceSetAbsoluteLevel", as: SpaceSetLevelFn.self)
        showSpaces = sym("SLSShowSpaces", as: ShowSpacesFn.self)
        hideSpaces = sym("SLSHideSpaces", as: HideSpacesFn.self)
        spaceAddRem = sym("SLSSpaceAddWindowsAndRemoveFromSpaces", as: SpaceAddRemFn.self)
        removeWins = sym("SLSRemoveWindowsFromSpaces", as: RemoveWinsFn.self)
    }

    func attach(_ window: NSWindow) {
        guard isAvailable, window.windowNumber > 0 else { return }
        if spaceID == 0 {
            guard let cid = mainConn?(), let sid = spaceCreate?(cid, 1, 0), sid != 0 else { return }
            connection = cid
            spaceID = sid
            _ = spaceSetLevel?(cid, sid, Self.lockOverlayLevel)
        }
        let spaces = [NSNumber(value: spaceID)] as CFArray
        showSpaces?(connection, spaces)
        let wid = window.windowNumber
        if attachedWindow != wid {
            spaceAddRem?(connection, spaceID, [NSNumber(value: wid)] as CFArray, 7)
            attachedWindow = wid
        }
    }

    func detach(_ window: NSWindow? = nil) {
        guard spaceID != 0 else { return }
        let spaces = [NSNumber(value: spaceID)] as CFArray
        if let wid = window?.windowNumber ?? attachedWindow, wid > 0 {
            removeWins?(connection, [NSNumber(value: wid)] as CFArray, spaces)
        }
        attachedWindow = nil
        hideSpaces?(connection, spaces)
        _ = spaceDestroy?(connection, spaceID)
        spaceID = 0
        connection = 0
    }
}

final class LockPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class LockHost: NSHostingView<LockPlayer> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct LockControlStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.68 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct LockLayout {
    static let gap: CGFloat = 16
    static let shadowInset: CGFloat = 28
    static let artworkCorner: CGFloat = 18
    static let controlCorner: CGFloat = 24

    static func controlHeight(scrubber: Bool) -> CGFloat {
        scrubber ? 126 : 100
    }

    static func metrics(for screen: NSRect, scrubber: Bool) -> (artworkSide: CGFloat, controlWidth: CGFloat, controlHeight: CGFloat, frame: NSRect) {
        let bottomSafe = max(190, round(screen.height * 0.20))
        let topSafe = max(230, round(screen.height * 0.25))
        let bandHeight = max(320, screen.height - bottomSafe - topSafe)
        let ctrlH = controlHeight(scrubber: scrubber)
        let artworkSide = min(300, max(190, floor(bandHeight - ctrlH - gap - 28)))
        let controlWidth = min(290, max(256, artworkSide - 8))
        let contentWidth = max(artworkSide, controlWidth)
        let contentHeight = artworkSide + gap + ctrlH
        let totalWidth = contentWidth + shadowInset * 2
        let totalHeight = contentHeight + shadowInset * 2
        let originX = round(screen.midX - totalWidth / 2)
        // Centered vertically in the safe band between the login avatar/password prompt and the Lock Screen clock.
        let bandCenterY = screen.minY + bottomSafe + bandHeight / 2
        var bottomEdge = round(bandCenterY - contentHeight / 2)
        bottomEdge = max(screen.minY + bottomSafe, min(bottomEdge, screen.maxY - topSafe - contentHeight))
        let originY = round(bottomEdge - shadowInset)
        let frame = NSRect(x: originX, y: originY, width: totalWidth, height: totalHeight)
        return (artworkSide, controlWidth, ctrlH, frame)
    }
}

struct LockGlassBackdrop: NSViewRepresentable {
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.layer?.cornerRadius = cornerRadius
    }
}

struct LockScrubber: View {
    let m: Model
    let item: Playback
    @StateObject private var state = ScrubState()

    func stamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.2, paused: !item.playing || !m.displayAwake || state.drag != nil || !m.shouldShowLockPlayer)) { tick in
            let elapsed = item.playing ? max(0, tick.date.timeIntervalSince(m.sampleDate)) * item.rate : 0
            let pos = state.drag ?? min(item.duration, max(0, item.position + elapsed))
            let ratio = item.duration > 0 ? min(1, max(0, pos / item.duration)) : 0
            let active = state.hover || state.drag != nil
            HStack(spacing: 8) {
                Text(stamp(pos))
                    .frame(minWidth: 28, alignment: .leading)
                GeometryReader { proxy in
                    let width = max(1, proxy.size.width)
                    let offset = width * ratio
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.24)).frame(height: 4)
                        Capsule().fill(.white).frame(width: max(0, offset), height: 4)
                        Circle()
                            .fill(.white)
                            .frame(width: 10, height: 10)
                            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                            .position(x: min(width, max(0, offset)), y: 9)
                            .opacity(active ? 1 : 0)
                            .scaleEffect(active ? 1 : 0.6)
                    }
                    .frame(height: 18)
                    .contentShape(Rectangle())
                    .onHover { state.hover = $0 }
                    .animation(.easeOut(duration: 0.14), value: active)
                    .gesture(DragGesture(minimumDistance: 0).onChanged {
                        state.drag = min(1, max(0, $0.location.x / width)) * item.duration
                    }.onEnded { _ in
                        if let drag = state.drag { m.seek(item, to: drag) }
                        state.drag = nil
                    })
                }
                .frame(height: 18)
                Text("−" + stamp(item.duration - pos))
                    .frame(minWidth: 32, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.75))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("Playback position"))
            .accessibilityValue(stamp(pos))
            .accessibilityAdjustableAction { m.seek(item, to: pos + ($0 == .increment ? 5 : -5)) }
        }
    }
}

struct LockPlayer: View {
    let m: Model
    var artworkSide: CGFloat = 300
    @Environment(\.accessibilityReduceMotion) var reduced

    var service: String { m.track.service.isEmpty ? m.name : m.track.service }
    var accent: Color { mediaAccent(service: service, tint: m.tint) }
    var hasScrubber: Bool { (m.playback?.duration ?? 0) > 0 }
    var controlWidth: CGFloat { min(290, max(256, artworkSide - 8)) }
    var controlHeight: CGFloat { LockLayout.controlHeight(scrubber: hasScrubber) }

    var body: some View {
        let artShape = RoundedRectangle(cornerRadius: LockLayout.artworkCorner, style: .continuous)
        let cardShape = RoundedRectangle(cornerRadius: LockLayout.controlCorner, style: .continuous)

        VStack(spacing: LockLayout.gap) {
            ZStack {
                LinearGradient(
                    colors: [accent.opacity(0.45), Color(white: 0.10), Color.black.opacity(0.95)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                if let cover = m.cover {
                    Image(nsImage: cover)
                        .resizable()
                        .scaledToFill()
                        .id(ObjectIdentifier(cover))
                        .transition(reduced ? .identity : .opacity.combined(with: .scale(scale: 0.97)))
                } else {
                    Image(systemName: service.hasPrefix("YouTube") ? "play.circle.fill" : "music.note")
                        .font(.system(size: artworkSide * 0.28, weight: .regular))
                        .foregroundStyle(.white.opacity(0.84))
                }
            }
            .frame(width: artworkSide, height: artworkSide)
            .clipShape(artShape)
            .overlay(artShape.strokeBorder(.white.opacity(0.10), lineWidth: 1))
            .shadow(color: .black.opacity(0.48), radius: 24, y: 12)
            .animation(reduced ? nil : .easeInOut(duration: 0.3), value: m.cover)

            VStack(spacing: hasScrubber ? 6 : 8) {
                VStack(spacing: 2) {
                    Text(m.track.title.isEmpty ? (m.playing ? tr("Playing") : tr("Paused")) : m.track.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .contentTransition(.opacity)
                    Text(m.track.artist.isEmpty ? (m.track.service.isEmpty ? tr("System Player") : m.name) : m.track.artist)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .id([service, m.track.title, m.track.artist])
                .transition(reduced ? .identity : .opacity)
                .animation(reduced ? nil : .easeInOut(duration: 0.26), value: [m.track.title, m.track.artist])

                if let item = m.playback, item.duration > 0 {
                    LockScrubber(m: m, item: item)
                        .id([String(item.tab), item.key])
                }

                HStack(spacing: 32) {
                    lockButton("backward.fill", size: 18, width: 34, label: tr("Previous track")) {
                        m.transport(.previous)
                    }
                    lockButton(m.playing ? "pause.fill" : "play.fill", size: 22, width: 38, label: m.playing ? tr("Pause") : tr("Play")) {
                        m.transport(.toggle)
                    }
                    lockButton("forward.fill", size: 18, width: 34, label: tr("Next track")) {
                        m.transport(.next)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(width: controlWidth, height: controlHeight)
            .background {
                ZStack {
                    if !CommandLine.arguments.contains("--check") {
                        LockGlassBackdrop(cornerRadius: LockLayout.controlCorner)
                    }
                    Color.black.opacity(0.46)
                    RadialGradient(
                        colors: [accent.opacity(0.18), .clear],
                        center: UnitPoint(x: 0.5, y: 0.0),
                        startRadius: 0,
                        endRadius: 190
                    )
                    .animation(reduced ? nil : .easeInOut(duration: 0.5), value: accent)
                    LinearGradient(
                        colors: [.white.opacity(0.14), .white.opacity(0.03), .clear],
                        startPoint: .top,
                        endPoint: UnitPoint(x: 0.5, y: 0.55)
                    )
                }
            }
            .clipShape(cardShape)
            .overlay(
                cardShape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.36), .white.opacity(0.16), .white.opacity(0.24)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
            )
            .shadow(color: .black.opacity(0.38), radius: 18, y: 10)
        }
        .frame(width: max(artworkSide, controlWidth), height: artworkSide + LockLayout.gap + controlHeight)
        .foregroundStyle(.white)
        .tint(.white)
        .environment(\.colorScheme, .dark)
        .padding(LockLayout.shadowInset)
    }

    private func lockButton(_ icon: String, size: CGFloat, width: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: width, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(LockControlStyle())
        .accessibilityLabel(label)
    }
}

final class LockScreenController {
    private let model: Model
    private let sky = LockSky()
    private let host: LockHost
    let panel: LockPanel
    private var visible = false
    private var lastScrubber: Bool?
    private var lastArtworkSide: CGFloat?

    var onLockChange: ((Bool) -> Void)?

    init(model: Model) {
        self.model = model
        self.panel = LockPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        panel.collectionBehavior = [.stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = false

        let initialSide = Self.activeScreen().map { LockLayout.metrics(for: $0.frame, scrubber: (model.playback?.duration ?? 0) > 0).artworkSide } ?? 300
        self.lastArtworkSide = initialSide
        self.host = LockHost(rootView: LockPlayer(m: model, artworkSide: initialSide))
        host.sizingOptions = []
        panel.contentView = host
    }

    private static func activeScreen() -> NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    func startObserving() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(handleLocked), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(handleUnlocked), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        let wsnc = NSWorkspace.shared.notificationCenter
        wsnc.addObserver(self, selector: #selector(handleSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(handleWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        if let info = CGSessionCopyCurrentDictionary() as? [String: Any],
           info["CGSSessionScreenIsLocked"] as? Bool == true {
            model.setLocked(true)
            sync()
        }
    }

    @objc private func handleLocked() {
        DispatchQueue.main.async {
            self.model.setLocked(true)
            self.onLockChange?(true)
            self.sync()
        }
    }

    @objc private func handleUnlocked() {
        DispatchQueue.main.async {
            self.model.setLocked(false)
            self.sync()
            self.onLockChange?(false)
        }
    }

    @objc private func handleSleep() {
        DispatchQueue.main.async {
            self.model.displayAwake = false
            self.model.handleDisplaySleep()
            self.sync()
        }
    }

    @objc private func handleWake() {
        DispatchQueue.main.async {
            self.model.displayAwake = true
            let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? self.model.locked
            if locked != self.model.locked {
                self.model.setLocked(locked)
                self.onLockChange?(locked)
            }
            self.sync(forcePosition: locked)
        }
    }

    static func frame(for screen: NSRect, scrubber: Bool) -> NSRect {
        LockLayout.metrics(for: screen, scrubber: scrubber).frame
    }

    func position() {
        guard let screen = Self.activeScreen() else { return }
        let scrubber = (model.playback?.duration ?? 0) > 0
        let layout = LockLayout.metrics(for: screen.frame, scrubber: scrubber)
        lastScrubber = scrubber
        if lastArtworkSide != layout.artworkSide {
            lastArtworkSide = layout.artworkSide
            host.rootView = LockPlayer(m: model, artworkSide: layout.artworkSide)
        }
        panel.setFrame(layout.frame, display: true)
    }

    func sync(forcePosition: Bool = false) {
        model.updateLockSession()
        guard model.displayAwake && model.shouldShowLockPlayer else {
            if visible {
                visible = false
                panel.orderOut(nil)
                sky.detach(panel)
            }
            return
        }
        let scrubber = (model.playback?.duration ?? 0) > 0
        if visible && !forcePosition && lastScrubber == scrubber { return }
        position()
        panel.orderFrontRegardless()
        sky.attach(panel)
        visible = true
    }

    func teardown() {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        visible = false
        panel.orderOut(nil)
        sky.detach(panel)
    }
}
