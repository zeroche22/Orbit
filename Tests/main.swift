import Foundation
import Observation

// Compare the accelerated filters with the original scalar recurrence,
// including single samples and callbacks that cross the scratch buffer limit.
for rate in [44100.0,48000,96000] {
    let bands = Bands(rate:rate)
    let alpha = [150,500,1500,5000].map { Float(1-exp(-2 * Double.pi * $0 / rate)) }
    var low = [Float](repeating:0,count:4)
    for count in [1,2,63,480,1024,1025,4097,1,0] {
        let samples = (0..<count).map { Float(sin(Double($0)*0.13))*0.025 }
        samples.withUnsafeBufferPointer { bands.feed($0) }
        var peaks = [Float](repeating:0,count:5)
        for sample in samples {
            var previous: Float = 0
            for i in 0..<4 {
                low[i] += alpha[i] * (sample-low[i])
                peaks[i] = max(peaks[i],abs(low[i]-previous))
                previous = low[i]
            }
            peaks[4] = max(peaks[4],abs(sample-previous))
        }
        let result = bands.take()
        for i in 0..<5 {
            let expected = min(1,CGFloat(sqrt(peaks[i])) * (1.5+CGFloat(i)*0.45))
            precondition(abs(result[i]-expected) < 0.0001)
        }
        precondition(bands.take().allSatisfy { $0 == 0 })
    }
}
print("Audio filters passed")
let bridge = MusicBridge()
let item = Playback(tab:1,key:"k",title:"Test",artist:"",art:"",duration:100,position:10,playing:true,rate:1)
let bytes = try JSONEncoder().encode(item)
precondition(bridge.consume(bytes).isEmpty)
bridge.pending = MusicCommand(tab:1,key:"k",action:.toggle)
let command = try JSONDecoder().decode(MusicCommand.self,from:bridge.consume(bytes))
precondition(command.action == .toggle && bridge.consume(bytes).isEmpty)
bridge.pending = MusicCommand(tab:1,key:"k",action:.next)
var other = item
other.key = "other"
let otherBytes = try JSONEncoder().encode(other)
precondition(bridge.consume(otherBytes).isEmpty && bridge.pending == nil)
print("Command routing passed")
let model = Model()
model.compactMode = .automatic
precondition(model.needsMetrics)
model.expanded = true
precondition(!model.needsMetrics)
model.tab = 2
precondition(model.needsMetrics)
model.expanded = false
model.playback = item
model.mediaVisible = true
precondition(!model.needsMetrics)
model.setLocked(true)
precondition(model.lockSessionActive)
model.playback?.playing = false
model.handleDisplaySleep()
precondition(!model.lockSessionActive)
precondition(FullScreenVideoDetector.isFullScreenSpace(displayInfo:[["Current Space":["type":4]]]))
model.setLocked(false)
model.details = true
model.accept(item)
let anchor = model.sampleDate
model.accept(item)
precondition(model.sampleDate == anchor)
var seek = item
seek.position = 50
model.accept(seek)
precondition(model.playback?.position == 50)
print("Visibility and playback passed")
