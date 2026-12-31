import Accelerate
import CoreAudio
import SwiftUI

// Four first-order low-pass filters. Reserve scratch space once, including
// the two history slots required by vDSP_deq22. Only one prior output matters.
final class Bands {
    private static let capacity = 1024
    private final class Buffer {
        let base = UnsafeMutablePointer<Float>.allocate(capacity: Bands.capacity + 2)
        init() { base.initialize(repeating:0,count:Bands.capacity + 2) }
        deinit { base.deallocate() }
    }
    private let input = Buffer()
    private let output = (0..<4).map { _ in Buffer() }
    private let difference = Buffer()
    private let coefficients: [[Float]]
    private let lock = NSLock()
    private var peaks = [Float](repeating:0,count:5)

    init(rate: Double) {
        coefficients = [150,500,1500,5000].map { frequency in
            let alpha = Float(1-exp(-2 * Double.pi * frequency / rate))
            return [alpha,0,0,alpha-1,0]
        }
    }

    func feed(_ samples: UnsafeBufferPointer<Float>) {
        guard let start = samples.baseAddress, lock.try() else { return }
        defer { lock.unlock() }
        var offset = 0
        while offset < samples.count {
            let count = min(Self.capacity, samples.count-offset)
            let n = vDSP_Length(count)
            (input.base+2).update(from:start+offset,count:count)
            for i in 0..<4 {
                let dst = output[i].base
                vDSP_deq22(input.base,1,coefficients[i],dst,1,n)
                dst[1] = dst[count+1]
            }
            for i in 0...4 {
                let signal = (i == 4 ? input : output[i]).base+2
                var peak: Float = 0
                if i == 0 {
                    vDSP_maxmgv(signal,1,&peak,n)
                } else {
                    vDSP_vsub(output[i-1].base+2,1,signal,1,difference.base,1,n)
                    vDSP_maxmgv(difference.base,1,&peak,n)
                }
                peaks[i] = max(peaks[i],peak)
            }
            offset += count
        }
    }

    func take() -> [CGFloat] {
        lock.lock()
        defer { lock.unlock() }
        let levels = peaks.enumerated().map { min(1,CGFloat(sqrt($0.element)) * (1.5+CGFloat($0.offset)*0.45)) }
        for i in peaks.indices { peaks[i] = 0 }
        return levels
    }
}

final class Spectrum: ObservableObject {
    @Published var levels = Array(repeating:CGFloat.zero,count:5)
    @Published var failed = false
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var proc: AudioDeviceIOProcID?
    private var timer: Timer?
    private var inputs: [AudioObjectID] = []

    func stop() {
        inputs = []
        timer?.invalidate()
        timer = nil
        if let proc {
            AudioDeviceStop(device,proc)
            AudioDeviceDestroyIOProcID(device,proc)
        }
        proc = nil
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
        levels = Array(repeating:0,count:5)
    }

    func listen(_ ids: [AudioObjectID]) {
        guard inputs != ids else { return }
        stop()
        inputs = ids
        failed = false
        guard !ids.isEmpty else { return }
        let description = CATapDescription(monoMixdownOfProcesses:ids)
        description.isPrivate = true
        description.name = "Orbit"
        description.muteBehavior = .unmuted
        var started = false
        defer { if !started { stop(); inputs = ids; failed = true } }
        guard AudioHardwareCreateProcessTap(description,&tap) == noErr else { return }
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue:format))
        var address = property(kAudioTapPropertyFormat)
        guard AudioObjectGetPropertyData(tap,&address,0,nil,&size,&format) == noErr,
              format.mSampleRate > 0, format.mBitsPerChannel == 32, format.mFormatFlags & kAudioFormatFlagIsFloat != 0 else { return }
        let config: [String:Any] = [
            kAudioAggregateDeviceNameKey:"Orbit",
            kAudioAggregateDeviceUIDKey:UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey:true,
            kAudioAggregateDeviceTapAutoStartKey:true,
            kAudioAggregateDeviceTapListKey:[[kAudioSubTapUIDKey:description.uuid.uuidString]]
        ]
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary,&device) == noErr else { return }
        let bands = Bands(rate:format.mSampleRate)
        let queue = DispatchQueue(label:"orbit.audio",qos:.userInteractive)
        guard AudioDeviceCreateIOProcIDWithBlock(&proc,device,queue,{ _,input,_,_,_ in
            let buffer = input.pointee.mBuffers
            guard let data = buffer.mData else { return }
            bands.feed(UnsafeBufferPointer(start:data.assumingMemoryBound(to:Float.self),count:Int(buffer.mDataByteSize)/4))
        }) == noErr, AudioDeviceStart(device,proc) == noErr else { return }
        started = true
        timer = Timer.scheduledTimer(withTimeInterval:1/25,repeats:true) { [weak self] _ in
            guard let self else { return }
            let next = zip(self.levels,bands.take()).map { max($1,$0 < 0.002 ? 0 : $0*0.78) }
            if next != self.levels { self.levels = next }
        }
    }
}
