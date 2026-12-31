import AppKit
import CoreAudio

// Register both kinds of listener. A process may already exist when it starts
// producing sound. Reconcile the subscriptions again on the fallback scan.
final class AudioWatcher {
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var subscribed = Set<AudioObjectID>()
    private var watchingList = false
    var reliable: Bool { watchingList && !subscribed.isEmpty }
    private var pending: Timer?
    var changed: (() -> Void)?
    private lazy var listener: AudioObjectPropertyListenerBlock = { [weak self] _,_ in
        guard let self, self.pending == nil else { return }
        self.pending = Timer.scheduledTimer(withTimeInterval:0.08,repeats:false) { [weak self] _ in
            self?.pending = nil
            self?.changed?()
        }
    }

    private func watch(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ enabled: Bool) -> Bool {
        var address = property(selector)
        if enabled {
            return AudioObjectAddPropertyListenerBlock(id,&address,.main,listener) == noErr
        }
        return AudioObjectRemovePropertyListenerBlock(id,&address,.main,listener) == noErr
    }

    func scan() -> [(String,AudioObjectID)] {
        if !watchingList { watchingList = watch(system,kAudioHardwarePropertyProcessObjectList,true) }
        let ids = audioProcessIDs()
        reconcile(Set(ids))
        return audioSources(ids)
    }

    private func reconcile(_ ids: Set<AudioObjectID>) {
        for id in subscribed.subtracting(ids) {
            _ = watch(id,kAudioProcessPropertyIsRunningOutput,false)
            subscribed.remove(id)
        }
        for id in ids.subtracting(subscribed) {
            if watch(id,kAudioProcessPropertyIsRunningOutput,true) { subscribed.insert(id) }
        }
    }

    func stop() {
        changed = nil
        pending?.invalidate()
        pending = nil
        reconcile([])
        if watchingList { _ = watch(system,kAudioHardwarePropertyProcessObjectList,false) }
        watchingList = false
    }
}

final class ClipboardWatcher {
    private var timer: Timer?
    func run(_ active: Bool, model: Model) {
        if !active {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            schedule(model, delay:0.35)
        }
    }

    private func schedule(_ model: Model, delay: TimeInterval) {
        timer = Timer.scheduledTimer(withTimeInterval:delay,repeats:false) { [weak self,weak model] _ in
            guard let self else { return }
            self.timer = nil
            guard let model, model.history, !model.locked, model.displayAwake else { return }
            let previous = model.change
            model.capture()
            let next = model.change == previous && !(model.expanded && model.tab == 1)
                ? min(1,delay*1.25) : 0.25
            self.schedule(model,delay:next)
        }
        timer?.tolerance = delay*0.1
    }
}
