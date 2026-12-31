import AppKit
import AudioToolbox
import CoreAudio
import CoreGraphics
import Darwin
import Foundation
import SwiftUI

// MARK: - HUD State

enum TrackpadHUDKind: Equatable {
    case volume
    case brightness
    case seek
    case toggle
}

struct TrackpadHUD: Equatable {
    var kind: TrackpadHUDKind
    var value: Double
    var label: String
    var icon: String
}

// MARK: - Gesture State Machine (pure & testable)

enum TrackpadZone: Equatable {
    case none
    case brightness // left edge
    case volume     // right edge
    case playback   // bottom edge
}

struct TouchSample: Equatable {
    var id: Int32
    var x: Float // 0 (left) ... 1 (right)
    var y: Float // 0 (bottom) ... 1 (top)
}

enum TrackpadSwitchDirection: Equatable {
    case previous
    case next
}

enum TrackpadEvent: Equatable {
    case began(TrackpadZone)
    case adjust(TrackpadZone, delta: Double)
    case tapToggle
    case armedSwitch(TrackpadSwitchDirection)
    case switchTrack(TrackpadSwitchDirection)
    case ended(TrackpadZone)
}

final class TrackpadGestureEngine {
    // Two-finger edge zones: single-finger cursor movement never triggers any gesture.
    static let leftEdgeMaxX: Float = 0.12
    static let rightEdgeMinX: Float = 0.88
    static let sideEdgeMinY: Float = 0.12
    static let sideEdgeMaxY: Float = 0.97
    static let bottomEdgeMaxY: Float = 0.11
    static let bottomEdgeMinX: Float = 0.12
    static let bottomEdgeMaxX: Float = 0.88
    static let armLeftX: Float = 0.12
    static let armRightX: Float = 0.88
    static let armMinTravel: Float = 0.20
    static let armWindowDuration: TimeInterval = 2.0
    static let doubleTapMaxInterval: TimeInterval = 0.45
    static let dragThreshold: Float = 0.008
    static let tapMaxDuration: TimeInterval = 0.30

    private(set) var activeZone: TrackpadZone = .none
    private(set) var engaged = false
    private(set) var armedDirection: TrackpadSwitchDirection?
    private var armedUntil: TimeInterval = 0
    private var lastTapTime: TimeInterval?
    private var trackingTwoFingers = false
    private var startX: Float = 0
    private var startY: Float = 0
    private var lastX: Float = 0
    private var lastY: Float = 0
    private var startTime: TimeInterval = 0
    private var cancelledByMultiTouch = false
    private var armedThisDrag: TrackpadSwitchDirection?

    static func classify(x: Float, y: Float) -> TrackpadZone {
        if x <= leftEdgeMaxX && y >= sideEdgeMinY && y <= sideEdgeMaxY {
            return .brightness
        }
        if x >= rightEdgeMinX && y >= sideEdgeMinY && y <= sideEdgeMaxY {
            return .volume
        }
        if y <= bottomEdgeMaxY && x >= bottomEdgeMinX && x <= bottomEdgeMaxX {
            return .playback
        }
        return .none
    }

    func reset() {
        activeZone = .none
        engaged = false
        trackingTwoFingers = false
        cancelledByMultiTouch = false
        armedThisDrag = nil
    }

    func clearArm() {
        armedDirection = nil
        armedUntil = 0
        lastTapTime = nil
    }

    func update(touches: [TouchSample], timestamp: TimeInterval) -> [TrackpadEvent] {
        // Expire armed track-switch window when idle.
        if armedDirection != nil, timestamp > armedUntil {
            clearArm()
        }

        // 3+ fingers always cancel so system gestures (Mission Control, spaces) pass through.
        if touches.count >= 3 {
            let previous = activeZone
            let wasEngaged = engaged
            reset()
            cancelledByMultiTouch = true
            if wasEngaged && previous != .none {
                return [.ended(previous)]
            }
            return []
        }

        if touches.isEmpty {
            let endedZone = activeZone
            let wasEngaged = engaged
            let wasCancelled = cancelledByMultiTouch
            let started = startTime
            let dragArmed = armedThisDrag
            reset()
            if wasCancelled { return [] }
            guard endedZone != .none else { return [] }
            if !wasEngaged && endedZone == .playback && (timestamp - started) <= Self.tapMaxDuration {
                if let dir = armedDirection, timestamp <= armedUntil {
                    if let prevTap = lastTapTime, (timestamp - prevTap) <= Self.doubleTapMaxInterval {
                        clearArm()
                        return [.switchTrack(dir)]
                    }
                    lastTapTime = timestamp
                    armedUntil = timestamp + Self.armWindowDuration
                    return []
                }
                return [.tapToggle]
            }
            if wasEngaged {
                if endedZone == .playback, let dir = dragArmed {
                    armedDirection = dir
                    armedUntil = timestamp + Self.armWindowDuration
                    lastTapTime = nil
                    return [.ended(endedZone), .armedSwitch(dir)]
                }
                return [.ended(endedZone)]
            }
            return []
        }

        if cancelledByMultiTouch { return [] }

        // Single finger: never start a gesture (allows normal cursor movement everywhere).
        if touches.count == 1 {
            if trackingTwoFingers && engaged {
                let endedZone = activeZone
                let dragArmed = armedThisDrag
                reset()
                if endedZone == .playback, let dir = dragArmed {
                    armedDirection = dir
                    armedUntil = timestamp + Self.armWindowDuration
                    lastTapTime = nil
                    return [.ended(endedZone), .armedSwitch(dir)]
                }
                return endedZone != .none ? [.ended(endedZone)] : []
            }
            // If a two-finger tap is in the middle of lifting (2 -> 1 -> 0), keep waiting for 0.
            return []
        }

        // Exactly 2 fingers touching
        let midX = (touches[0].x + touches[1].x) * 0.5
        let midY = (touches[0].y + touches[1].y) * 0.5

        if !trackingTwoFingers {
            let zone = Self.classify(x: midX, y: midY)
            guard zone != .none else { return [] }
            trackingTwoFingers = true
            activeZone = zone
            engaged = false
            armedThisDrag = nil
            startX = midX
            startY = midY
            lastX = midX
            lastY = midY
            startTime = timestamp
            return []
        }

        guard activeZone != .none else { return [] }

        if !engaged {
            let moved: Float
            switch activeZone {
            case .volume, .brightness:
                moved = abs(midY - startY)
            case .playback:
                moved = abs(midX - startX)
            case .none:
                moved = 0
            }
            guard moved >= Self.dragThreshold else { return [] }
            engaged = true
            let delta = Double(activeZone == .playback ? (midX - lastX) : (midY - lastY))
            lastX = midX
            lastY = midY
            return [.began(activeZone), .adjust(activeZone, delta: delta)]
        }

        let delta = Double(activeZone == .playback ? (midX - lastX) : (midY - lastY))
        lastX = midX
        lastY = midY
        if activeZone == .playback {
            if midX >= Self.armRightX && (midX - startX) >= Self.armMinTravel {
                armedThisDrag = .next
            } else if midX <= Self.armLeftX && (startX - midX) >= Self.armMinTravel {
                armedThisDrag = .previous
            }
        }
        guard abs(delta) > 0.0002 else { return [] }
        return [.adjust(activeZone, delta: delta)]
    }
}

// MARK: - System Volume & Display Brightness

enum SystemControls {
    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let dsHandle: UnsafeMutableRawPointer? = {
        dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    }()

    private static let getBrightnessSym: GetBrightnessFn? = {
        guard let h = dsHandle, let p = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(p, to: GetBrightnessFn.self)
    }()

    private static let setBrightnessSym: SetBrightnessFn? = {
        guard let h = dsHandle, let p = dlsym(h, "DisplayServicesSetBrightness") else { return nil }
        return unsafeBitCast(p, to: SetBrightnessFn.self)
    }()

    static var brightnessAvailable: Bool {
        getBrightnessSym != nil && setBrightnessSym != nil
    }

    static func targetDisplayID() -> CGDirectDisplayID {
        var count: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 8)
        if CGGetOnlineDisplayList(8, &displays, &count) == .success {
            for i in 0..<Int(count) where CGDisplayIsBuiltin(displays[i]) != 0 {
                return displays[i]
            }
        }
        return CGMainDisplayID()
    }

    static func getBrightness() -> Float? {
        guard let fn = getBrightnessSym else { return nil }
        var value: Float = 0
        guard fn(targetDisplayID(), &value) == 0 else { return nil }
        return min(1, max(0, value))
    }

    static func setBrightness(_ value: Float) {
        guard let fn = setBrightnessSym else { return }
        let clamped = min(1, max(0, value))
        _ = fn(targetDisplayID(), clamped)
    }

    private static func defaultOutputDevice() -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        return device
    }

    struct VolumeSession {
        var device: AudioDeviceID
        var hasVirtualVolume: Bool
        var hasMute: Bool
        var muted: Bool?
    }

    static func openVolumeSession() -> (session: VolumeSession, volume: Float)? {
        guard let device = defaultOutputDevice() else { return nil }
        var vAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let hasVirtual = AudioObjectHasProperty(device, &vAddr)
        var mAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let hasMute = AudioObjectHasProperty(device, &mAddr)
        var currentMute: Bool?
        if hasMute {
            var mVal: UInt32 = 0
            var mSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(device, &mAddr, 0, nil, &mSize, &mVal) == noErr {
                currentMute = mVal != 0
            }
        }
        var value: Float32 = 0.5
        var size = UInt32(MemoryLayout<Float32>.size)
        if hasVirtual, AudioObjectGetPropertyData(device, &vAddr, 0, nil, &size, &value) == noErr {
            return (VolumeSession(device: device, hasVirtualVolume: true, hasMute: hasMute, muted: currentMute), min(1, max(0, value)))
        }
        var chAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: 1
        )
        if AudioObjectHasProperty(device, &chAddr), AudioObjectGetPropertyData(device, &chAddr, 0, nil, &size, &value) == noErr {
            return (VolumeSession(device: device, hasVirtualVolume: false, hasMute: hasMute, muted: currentMute), min(1, max(0, value)))
        }
        return nil
    }

    @discardableResult
    static func applyVolume(_ value: Float, session: inout VolumeSession) -> Bool {
        var clamped: Float32 = min(1, max(0, value))
        let shouldMute = clamped <= 0.001
        if session.hasMute && session.muted != shouldMute {
            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var muted: UInt32 = shouldMute ? 1 : 0
            let muteSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectSetPropertyData(session.device, &muteAddr, 0, nil, muteSize, &muted) == noErr {
                session.muted = shouldMute
            }
        }
        let size = UInt32(MemoryLayout<Float32>.size)
        if session.hasVirtualVolume {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            return AudioObjectSetPropertyData(session.device, &addr, 0, nil, size, &clamped) == noErr
        }
        var ok = false
        for channel: UInt32 in [1, 2] {
            var chAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: channel
            )
            if AudioObjectSetPropertyData(session.device, &chAddr, 0, nil, size, &clamped) == noErr {
                ok = true
            }
        }
        return ok
    }

    static func getVolume() -> Float? {
        openVolumeSession()?.volume
    }

    static func setVolume(_ value: Float) {
        guard var s = openVolumeSession()?.session else { return }
        _ = applyVolume(value, session: &s)
    }

    static func volumeIcon(for value: Float) -> String {
        if value <= 0.005 { return "speaker.slash.fill" }
        if value < 0.33 { return "speaker.wave.1.fill" }
        if value < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    static func brightnessIcon(for value: Float) -> String {
        value < 0.4 ? "sun.min.fill" : "sun.max.fill"
    }
}

// MARK: - Private MultitouchSupport Binding

private struct MTPoint {
    var x: Float
    var y: Float
}

private struct MTVector {
    var position: MTPoint
    var velocity: MTPoint
}

private struct MTTouch {
    var frame: Int32
    var timestamp: Double
    var pathIndex: Int32
    var state: UInt32
    var fingerID: Int32
    var handID: Int32
    var normalizedVector: MTVector
    var zTotal: Float
    var field9: Int32
    var angle: Float
    var majorAxis: Float
    var minorAxis: Float
    var absoluteVector: MTVector
    var field14: Int32
    var field15: Int32
    var zDensity: Float
}

private typealias MTDeviceRef = UnsafeMutableRawPointer
private typealias MTContactCallback = @convention(c) (MTDeviceRef?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
private typealias MTRegisterCallbackFn = @convention(c) (MTDeviceRef?, MTContactCallback?) -> Void
private typealias MTUnregisterCallbackFn = @convention(c) (MTDeviceRef?, MTContactCallback?) -> Void
private typealias MTDeviceStartFn = @convention(c) (MTDeviceRef?, Int32) -> Void
private typealias MTDeviceStopFn = @convention(c) (MTDeviceRef?) -> Void

private weak var sharedTrackpadController: TrackpadController?

private func mtFrameCallback(
    device: MTDeviceRef?,
    data: UnsafeMutableRawPointer?,
    count: Int32,
    timestamp: Double,
    frame: Int32
) -> Int32 {
    guard let controller = sharedTrackpadController else { return 0 }
    var active = [TouchSample]()
    if let data, count > 0 {
        let touches = data.bindMemory(to: MTTouch.self, capacity: Int(count))
        active.reserveCapacity(Int(count))
        for i in 0..<Int(count) {
            let t = touches[i]
            // 3 = starting touch, 4 = active contact on surface
            if t.state == 3 || t.state == 4 {
                active.append(TouchSample(
                    id: t.fingerID,
                    x: t.normalizedVector.position.x,
                    y: t.normalizedVector.position.y
                ))
            }
        }
    }
    controller.handleFrame(active, timestamp: timestamp)
    return 0
}

final class TrackpadController {
    private unowned let model: Model
    private let engine = TrackpadGestureEngine()
    private let queue = DispatchQueue(label: "local.zero.OrbitIsland.trackpad", qos: .userInteractive)
    private let volumeQueue = DispatchQueue(label: "local.zero.OrbitIsland.trackpad.volume", qos: .userInteractive)
    private let ioQueue = DispatchQueue(label: "local.zero.OrbitIsland.trackpad.io", qos: .userInteractive)
    private var volumeSession: SystemControls.VolumeSession?
    private var deviceList: CFArray?
    private var devices = [MTDeviceRef]()
    private var running = false

    // Coalesced hardware writes so 120Hz trackpad frames never stall the main thread or IPC.
    private let ioLock = NSLock()
    private var pendingVolume: Float?
    private var pendingBrightness: Float?
    private var volumeWriteScheduled = false
    private var brightnessWriteScheduled = false

    private let createList: MTDeviceCreateListFn?
    private let registerCallback: MTRegisterCallbackFn?
    private let unregisterCallback: MTUnregisterCallbackFn?
    private let startDevice: MTDeviceStartFn?
    private let stopDevice: MTDeviceStopFn?

    // Gesture scratch state (accessed on main queue)
    private var currentVolume: Float = 0.5
    private var currentBrightness: Float = 0.5
    private var seekAnchor: Double = 0
    private var seekTarget: Double = 0
    private var seekDuration: Double = 0
    private var seekDeltaAccum: Double = 0
    private var lastNativeSeekAt = Date.distantPast
    private var pendingNativeSeek = false
    private var arrowSeekAccum: Double = 0
    private var videoSeekDuration: Double = 0
    private var videoSeekPosition: Double = 0
    private var chromeSeekBusy = false

    var onHUDChange: (() -> Void)?

    var isAvailable: Bool {
        createList != nil && registerCallback != nil && startDevice != nil && stopDevice != nil
    }

    init(model: Model) {
        self.model = model
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_LAZY) else {
            createList = nil; registerCallback = nil; unregisterCallback = nil
            startDevice = nil; stopDevice = nil
            return
        }
        func sym<T>(_ name: String, as type: T.Type) -> T? {
            guard let ptr = dlsym(handle, name) else { return nil }
            return unsafeBitCast(ptr, to: type)
        }
        createList = sym("MTDeviceCreateList", as: MTDeviceCreateListFn.self)
        registerCallback = sym("MTRegisterContactFrameCallback", as: MTRegisterCallbackFn.self)
        unregisterCallback = sym("MTUnregisterContactFrameCallback", as: MTUnregisterCallbackFn.self)
        startDevice = sym("MTDeviceStart", as: MTDeviceStartFn.self)
        stopDevice = sym("MTDeviceStop", as: MTDeviceStopFn.self)
    }

    func setEnabled(_ enabled: Bool) {
        if enabled { start() } else { stop() }
    }

    func start() {
        guard !running, isAvailable, let listCF = createList?()?.takeRetainedValue() else { return }
        sharedTrackpadController = self
        let count = CFArrayGetCount(listCF)
        var opened = [MTDeviceRef]()
        for i in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(listCF, i) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: raw)
            registerCallback?(dev, mtFrameCallback)
            startDevice?(dev, 0)
            opened.append(dev)
        }
        deviceList = listCF
        devices = opened
        running = !devices.isEmpty
    }

    func stop() {
        guard running else { return }
        for dev in devices {
            unregisterCallback?(dev, mtFrameCallback)
            stopDevice?(dev)
        }
        devices.removeAll()
        deviceList = nil
        running = false
        queue.async { [weak self] in self?.engine.reset() }
    }

    fileprivate func handleFrame(_ touches: [TouchSample], timestamp: Double) {
        queue.async { [weak self] in
            guard let self else { return }
            let events = self.engine.update(touches: touches, timestamp: timestamp)
            guard !events.isEmpty else { return }
            DispatchQueue.main.async { [weak self] in
                self?.process(events)
            }
        }
    }

    private func process(_ events: [TrackpadEvent]) {
        guard model.trackpadGestures else { return }
        for event in events {
            switch event {
            case .began(let zone):
                switch zone {
                case .volume:
                    if let opened = SystemControls.openVolumeSession() {
                        ioLock.lock()
                        volumeSession = opened.session
                        ioLock.unlock()
                        currentVolume = opened.volume
                    }
                case .brightness:
                    currentBrightness = SystemControls.getBrightness() ?? currentBrightness
                case .playback:
                    seekDeltaAccum = 0
                    arrowSeekAccum = 0
                    pendingNativeSeek = false
                    videoSeekDuration = 0
                    videoSeekPosition = 0
                    if let item = model.playback, item.duration > 0 {
                        let elapsed = item.playing ? max(0, Date().timeIntervalSince(model.sampleDate)) * item.rate : 0
                        seekDuration = item.duration
                        seekAnchor = min(item.duration, item.position + elapsed)
                        seekTarget = seekAnchor
                    } else {
                        seekDuration = 0
                        seekAnchor = 0
                        seekTarget = 0
                    }
                case .none:
                    break
                }

            case .adjust(let zone, let delta):
                switch zone {
                case .volume:
                    let next = min(1, max(0, currentVolume + Float(delta * 1.3)))
                    currentVolume = next
                    scheduleVolumeWrite(next)
                    let pct = Int(round(next * 100))
                    model.showHUD(TrackpadHUD(
                        kind: .volume,
                        value: Double(next),
                        label: "\(pct)%",
                        icon: SystemControls.volumeIcon(for: next)
                    ))
                    onHUDChange?()

                case .brightness:
                    guard SystemControls.brightnessAvailable else { return }
                    let next = min(1, max(0, currentBrightness + Float(delta * 1.3)))
                    currentBrightness = next
                    scheduleBrightnessWrite(next)
                    let pct = Int(round(next * 100))
                    model.showHUD(TrackpadHUD(
                        kind: .brightness,
                        value: Double(next),
                        label: "\(pct)%",
                        icon: SystemControls.brightnessIcon(for: next)
                    ))
                    onHUDChange?()

                case .playback:
                    if let item = model.playback, item.duration > 0 {
                        let secondsDelta = delta * min(180, max(45, item.duration * 0.65))
                        seekTarget = min(item.duration, max(0, seekTarget + secondsDelta))
                        model.seek(item, to: seekTarget)
                        let progress = seekTarget / max(1, item.duration)
                        model.showHUD(TrackpadHUD(
                            kind: .seek,
                            value: progress,
                            label: "\(Self.stamp(seekTarget)) / \(Self.stamp(item.duration))",
                            icon: delta >= 0 ? "goforward" : "gobackward"
                        ), duration: 1.0)
                        onHUDChange?()
                    } else if model.source == players[0] || model.source == players[1] {
                        seekDeltaAccum += delta * 60
                        pendingNativeSeek = true
                        let sign = seekDeltaAccum >= 0 ? "+" : "−"
                        let shown = Int(round(abs(seekDeltaAccum)))
                        let normalized = min(1, max(0, 0.5 + seekDeltaAccum / 60))
                        model.showHUD(TrackpadHUD(
                            kind: .seek,
                            value: normalized,
                            label: sign + String(format:tr("%d s"),shown),
                            icon: seekDeltaAccum >= 0 ? "forward.fill" : "backward.fill"
                        ), duration: 1.0)
                        onHUDChange?()
                        if Date().timeIntervalSince(lastNativeSeekAt) >= 0.22 && abs(seekDeltaAccum) >= 1 {
                            flushNativeSeek()
                        }
                    } else {
                        // Universal video/music seek (Chrome YouTube via JS, fallback to arrow keys)
                        let secondsStep = delta * 80
                        seekDeltaAccum += secondsStep
                        arrowSeekAccum += delta
                        pendingNativeSeek = true
                        let progress: Double
                        let label: String
                        if videoSeekDuration > 0 {
                            let est = min(videoSeekDuration, max(0, videoSeekPosition + seekDeltaAccum))
                            progress = est / videoSeekDuration
                            label = "\(Self.stamp(est)) / \(Self.stamp(videoSeekDuration))"
                        } else {
                            let sign = seekDeltaAccum >= 0 ? "+" : "−"
                            let shown = Int(round(abs(seekDeltaAccum)))
                            progress = min(1, max(0, 0.5 + seekDeltaAccum / 60))
                            label = sign + String(format:tr("%d s"),shown)
                        }
                        model.showHUD(TrackpadHUD(
                            kind: .seek,
                            value: progress,
                            label: label,
                            icon: delta >= 0 ? "goforward" : "gobackward"
                        ), duration: 1.0)
                        onHUDChange?()
                        if Date().timeIntervalSince(lastNativeSeekAt) >= 0.16 && abs(seekDeltaAccum) >= 1 {
                            flushUniversalSeek()
                        }
                    }
                case .none:
                    break
                }

            case .armedSwitch(let direction):
                model.showHUD(TrackpadHUD(
                    kind: .toggle,
                    value: direction == .next ? 1 : 0,
                    label: direction == .next ? tr("Double-tap → Next track") : tr("Double-tap → Previous track"),
                    icon: direction == .next ? "forward.end.fill" : "backward.end.fill"
                ), duration: TrackpadGestureEngine.armWindowDuration)
                onHUDChange?()

            case .switchTrack(let direction):
                let next = direction == .next
                model.transport(next ? .next : .previous)
                model.showHUD(TrackpadHUD(
                    kind: .toggle,
                    value: next ? 1 : 0,
                    label: next ? tr("Next track") : tr("Previous track"),
                    icon: next ? "forward.end.fill" : "backward.end.fill"
                ), duration: 0.9)
                onHUDChange?()

            case .tapToggle:
                let willPlay = !model.playing
                model.transport(.toggle)
                model.showHUD(TrackpadHUD(
                    kind: .toggle,
                    value: willPlay ? 1 : 0,
                    label: willPlay ? tr("Playing") : tr("Pause"),
                    icon: willPlay ? "play.fill" : "pause.fill"
                ), duration: 0.9)
                onHUDChange?()

            case .ended(let zone):
                if zone == .playback && pendingNativeSeek {
                    if model.source == players[0] || model.source == players[1] {
                        flushNativeSeek()
                    } else {
                        flushUniversalSeek()
                    }
                }
            }
        }
    }

    private func scheduleVolumeWrite(_ value: Float) {
        ioLock.lock()
        pendingVolume = value
        guard !volumeWriteScheduled else {
            ioLock.unlock()
            return
        }
        volumeWriteScheduled = true
        ioLock.unlock()
        volumeQueue.async { [weak self] in
            self?.drainVolumeWrites()
        }
    }

    private func drainVolumeWrites() {
        while true {
            ioLock.lock()
            guard let target = pendingVolume else {
                volumeWriteScheduled = false
                ioLock.unlock()
                return
            }
            let session = volumeSession
            pendingVolume = nil
            ioLock.unlock()
            if var active = session {
                let ok = SystemControls.applyVolume(target, session: &active)
                ioLock.lock()
                if ok {
                    volumeSession = active
                } else {
                    volumeSession = nil
                }
                ioLock.unlock()
                if !ok, var reopened = SystemControls.openVolumeSession()?.session {
                    _ = SystemControls.applyVolume(target, session: &reopened)
                    ioLock.lock()
                    volumeSession = reopened
                    ioLock.unlock()
                }
            } else if var reopened = SystemControls.openVolumeSession()?.session {
                _ = SystemControls.applyVolume(target, session: &reopened)
                ioLock.lock()
                volumeSession = reopened
                ioLock.unlock()
            }
        }
    }

    private func scheduleBrightnessWrite(_ value: Float) {
        ioLock.lock()
        pendingBrightness = value
        guard !brightnessWriteScheduled else {
            ioLock.unlock()
            return
        }
        brightnessWriteScheduled = true
        ioLock.unlock()
        ioQueue.async { [weak self] in
            self?.drainBrightnessWrites()
        }
    }

    private func drainBrightnessWrites() {
        while true {
            ioLock.lock()
            guard let target = pendingBrightness else {
                brightnessWriteScheduled = false
                ioLock.unlock()
                return
            }
            pendingBrightness = nil
            ioLock.unlock()
            SystemControls.setBrightness(target)
        }
    }

    private func flushUniversalSeek() {
        let shift = seekDeltaAccum
        guard abs(shift) >= 0.5 else { return }
        if model.source == players[2] && !chromeSeekBusy {
            chromeSeekBusy = true
            seekDeltaAccum = 0
            arrowSeekAccum = 0
            pendingNativeSeek = false
            lastNativeSeekAt = Date()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let result = seekChromeVideo(by: shift)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.chromeSeekBusy = false
                    if let result {
                        self.videoSeekPosition = result.position
                        self.videoSeekDuration = result.duration
                        self.model.showHUD(TrackpadHUD(
                            kind: .seek,
                            value: result.position / max(1, result.duration),
                            label: "\(Self.stamp(result.position)) / \(Self.stamp(result.duration))",
                            icon: shift >= 0 ? "goforward" : "gobackward"
                        ), duration: 1.0)
                        self.onHUDChange?()
                    } else {
                        let steps = max(1, min(4, Int(round(abs(shift) / 5))))
                        for _ in 0..<steps { seekArrowKey(forward: shift >= 0) }
                    }
                }
            }
            return
        }
        let stepSize = 0.065
        while abs(arrowSeekAccum) >= stepSize {
            let forward = arrowSeekAccum > 0
            arrowSeekAccum += forward ? -stepSize : stepSize
            seekArrowKey(forward: forward)
            lastNativeSeekAt = Date()
        }
        pendingNativeSeek = false
    }

    private func flushNativeSeek() {
        let shift = seekDeltaAccum
        guard abs(shift) >= 0.5, model.source == players[0] || model.source == players[1] else { return }
        let id = model.source
        seekDeltaAccum = 0
        pendingNativeSeek = false
        lastNativeSeekAt = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            _ = seekNativePlayer(id, by: shift)
        }
    }

    static func stamp(_ seconds: Double) -> String {
        let total = max(0, Int(round(seconds)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
