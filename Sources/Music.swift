import SwiftUI

struct Playback: Codable, Equatable {
    var tab: Int
    var key: String
    var title: String
    var artist: String
    var art: String
    var duration: Double
    var position: Double
    var playing: Bool
    var rate: Double
}

enum Transport: String, Codable {
    case previous, toggle, next, seek
}

struct MusicCommand: Codable {
    var tab: Int
    var key: String
    var action: Transport
    var seconds: Double?
}

final class MusicBridge {
    var port: CFMessagePort?
    var current: Playback?
    var received = Date.distantPast
    var pending: MusicCommand? {
        didSet {
            if pending != nil && !CommandLine.arguments.contains("--check") {
                DistributedNotificationCenter.default().postNotificationName(
                    Notification.Name("local.zero.OrbitIsland.requestPlayback"),
                    object:nil, userInfo:nil, deliverImmediately:true)
            }
        }
    }
    var onChange: ((Playback) -> Void)?
    var fresh: Bool { Date().timeIntervalSince(received) < 5 }

    func start() {
        var context = CFMessagePortContext(version:0,info:Unmanaged.passUnretained(self).toOpaque(),retain:nil,release:nil,copyDescription:nil)
        port = CFMessagePortCreateLocal(nil,"local.zero.OrbitIsland.music" as CFString, { _,_,bytes,info in
            guard let info, let bytes else { return nil }
            let bridge = Unmanaged<MusicBridge>.fromOpaque(info).takeUnretainedValue()
            return Unmanaged.passRetained(bridge.consume(bytes as Data) as CFData)
        },&context,nil)
        if let port {
            CFRunLoopAddSource(CFRunLoopGetMain(),CFMessagePortCreateRunLoopSource(nil,port,0),.commonModes)
        }
    }

    func stop() {
        if let port { CFMessagePortInvalidate(port) }
        port = nil
        onChange = nil
    }

    func consume(_ data: Data) -> Data {
        guard data.count <= 65536, let value = try? JSONDecoder().decode(Playback.self,from:data),
              (0...864000).contains(value.duration), value.position >= 0, (0...16).contains(value.rate),
              !value.title.isEmpty else { return Data() }
        if fresh, current?.tab != value.tab, !value.playing { return Data() }
        if !fresh || current?.key != value.key || current?.tab != value.tab { pending = nil }
        current = value
        received = Date()
        if let pending, pending.key == value.key, pending.tab == value.tab {
            self.pending = nil
            return (try? JSONEncoder().encode(pending)) ?? Data()
        }
        onChange?(value)
        return Data()
    }
}

extension Model {
    func accept(_ item: Playback) {
        guard details, item.playing || source == players[2] || !sounding else { return }
        if source != players[2] { source = players[2] }
        update(Track(service:"YouTube Music",title:item.title,artist:item.artist,art:allowedArt(item.art) ? item.art : "",playing:item.playing))
        let now = Date()
        // Keep the original clock anchor when a heartbeat agrees with it.
        // Scrubbers extrapolate locally, so these packets need no UI update.
        if var predicted = playback {
            if predicted.playing {
                predicted.position += max(0,now.timeIntervalSince(sampleDate))*predicted.rate
            }
            let drift = abs(predicted.position-item.position)
            predicted.position = item.position
            if predicted == item && drift < (item.playing ? 0.15 : 0.001) { return }
        }
        playback = item
        sampleDate = now
    }
    func transport(_ action: Transport) {
        guard action != .seek else { return }
        if let item = playback {
            guard bridge.fresh, item.key == bridge.current?.key, item.tab == bridge.current?.tab else { return }
            bridge.pending = MusicCommand(tab:item.tab,key:item.key,action:action)
        } else if source == players[0] || source == players[1] {
            let id = source
            let command = action == .previous ? "previous track" : action == .next ? "next track" : "playpause"
            DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                let ok = controlNativePlayer(id, command: command)
                DispatchQueue.main.async {
                    if !ok { mediaKey(action == .previous ? 18 : action == .next ? 17 : 16) }
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
                        self?.refreshTitle(force:true)
                    }
                }
            }
        } else {
            mediaKey(action == .previous ? 18 : action == .next ? 17 : 16)
        }
    }
    func seek(_ item: Playback, to seconds: Double) {
        guard bridge.fresh, item.key == bridge.current?.key, item.tab == bridge.current?.tab else { return }
        let target = min(item.duration,max(0,seconds))
        bridge.pending = MusicCommand(tab:item.tab,key:item.key,action:.seek,seconds:target)
        playback?.position = target
        sampleDate = Date()
    }
}

func artworkTint(_ image: NSImage) -> Color? {
    guard let cg = image.cgImage(forProposedRect:nil,context:nil,hints:nil),
          let ctx = CGContext(data:nil,width:24,height:24,bitsPerComponent:8,bytesPerRow:96,
                              space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(cg,in:CGRect(x:0,y:0,width:24,height:24))
    guard let data = ctx.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
    var bins = [Double](repeating:0,count:24)
    for i in stride(from:0,to:2304,by:4) {
        let color = NSColor(srgbRed:CGFloat(data[i])/255,green:CGFloat(data[i+1])/255,blue:CGFloat(data[i+2])/255,alpha:1)
        let hue = Int(color.hueComponent*24)%24
        bins[hue] += pow(color.saturationComponent,2)*color.brightnessComponent
    }
    guard let best = bins.indices.max(by:{ bins[$0]<bins[$1] }),bins[best]>1 else { return Color(white:0.84) }
    return Color(hue:(Double(best)+0.5)/24,saturation:0.48,brightness:1)
}
