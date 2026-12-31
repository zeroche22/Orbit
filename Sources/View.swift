import SwiftUI
import UniformTypeIdentifiers

let mint = Color(red:0.45,green:0.96,blue:0.81)
let labels = [tr("Player"),tr("Clipboard"),tr("System")]
let icons = ["waveform","doc.on.clipboard","cpu"]

func mediaAccent(service: String, tint: Color?) -> Color {
    if let color = tint { return color }
    switch service {
    case "YouTube","YouTube Music": return Color(red:1,green:0.38,blue:0.44)
    case "Spotify": return .green
    case "Apple Music": return .pink
    default: return mint
    }
}

struct ArtworkTile: View {
    let cover: NSImage?
    let service: String
    let accent: Color
    let side: CGFloat
    let reduced: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors:[accent.opacity(0.75),accent.opacity(0.18)],startPoint:.topLeading,endPoint:.bottomTrailing)
            if let cover {
                Image(nsImage:cover).resizable().scaledToFill().id(ObjectIdentifier(cover)).transition(reduced ? .identity : .opacity.combined(with:.scale(scale:0.91)))
            } else {
                Image(systemName:service.hasPrefix("YouTube") ? "play.circle.fill" : "music.note").font(.system(size:side*0.48))
            }
        }.frame(width:side,height:side).clipShape(RoundedRectangle(cornerRadius:side*0.21,style:.continuous))
            .animation(reduced ? nil : .easeInOut(duration:0.25),value:cover)
    }
}

struct Meter: View {
    @ObservedObject var audio: Spectrum
    var active: Bool
    var color: Color
    @Environment(\.accessibilityReduceMotion) var reduced
    var body: some View {
        HStack(spacing:2) {
            ForEach(0..<5) { i in
                let value = reduced ? 0.36 : audio.levels[i]
                Capsule().frame(width:3,height:active ? 3+value*17 : 3)
            }
        }.foregroundStyle(audio.failed ? .orange : color)
        .animation(reduced ? nil : .easeInOut(duration:0.45),value:color)
        .animation(reduced ? nil : .linear(duration:0.06),value:audio.levels)
        .accessibilityHidden(true)
    }
}

struct Island: View {
    @Bindable var m: Model
    @Environment(\.accessibilityReduceMotion) var reduced
    @Namespace private var tabs
    var service: String { m.track.service.isEmpty ? m.name : m.track.service }
    var accent: Color { mediaAccent(service: service, tint: m.tint) }
    var body: some View {
        let visible = m.expanded || m.mediaVisible
        let shell = UnevenRoundedRectangle(bottomLeadingRadius:m.expanded ? 34 : m.announcing ? 23 : 14,bottomTrailingRadius:m.expanded ? 34 : m.announcing ? 23 : 14)
        VStack(spacing:0) {
            HStack(spacing:4) {
                artwork(min(23,m.height-6))
                    .scaleEffect(visible ? 1 : 0.56,anchor:.trailing)
                Spacer()
                Group {
                    if m.visualize {
                        Meter(audio:m.spectrum,active:m.playing,color:accent)
                    } else {
                        Image(systemName:m.playing ? "speaker.wave.2.fill" : "ellipsis").foregroundStyle(accent)
                    }
                }.scaleEffect(visible ? 1 : 0.56,anchor:.leading)
            }.padding(.horizontal,16).frame(height:m.height)
            .opacity(visible && !m.showsMonitor ? 1 : 0)
            .overlay {
                if m.showsMonitor {
                    CompactMonitor(monitor:m.monitor,mode:m.compactMode)
                        .transition(reduced ? .identity : .opacity.combined(with:.scale(scale:0.95)))
                }
            }
            .accessibilityHidden(!visible && !m.showsMonitor)
            .contentShape(Rectangle()).onTapGesture { if m.expanded { m.collapse() } }
            if let hud = m.hud, !m.expanded {
                HUDStrip(hud:hud,accent:accent)
                    .frame(width:m.hudWidth-34,height:Model.hudHeight-8)
                    .padding(.bottom,8)
                    .transition(reduced ? .identity : .opacity.combined(with:.offset(y:-8)))
            } else if m.announcing && !m.expanded {
                VStack(spacing:3) {
                    Text(m.track.title).font(.system(size:15,weight:.semibold))
                    Text(m.track.artist.isEmpty ? service : m.track.artist)
                        .font(.system(size:13,weight:.medium)).foregroundStyle(.white.opacity(0.76))
                }
                .lineLimit(1).truncationMode(.tail)
                .frame(width:m.noticeWidth-40,height:Model.noticeHeight-10)
                .padding(.bottom,10)
                .id([m.track.title,m.track.artist])
                .transition(reduced ? .identity : .opacity.combined(with:.offset(y:-11)))
                .animation(reduced ? nil : .easeInOut(duration:0.22),value:m.track.title)
            }
            if m.expanded {
                VStack(spacing:12) {
                    HStack(spacing:3) {
                        ForEach(labels.indices,id: \.self) { i in
                            Button {
                                withAnimation(reduced ? nil : .smooth(duration:0.22)) { m.tab = i }
                            } label: {
                                Label(labels[i],systemImage:icons[i]).font(.system(size:12,weight:.medium))
                                    .padding(.horizontal,7).frame(height:29).lineLimit(1)
                                    .foregroundStyle(.white.opacity(m.tab == i ? 1 : 0.66))
                                    .background {
                                        if m.tab == i { Capsule().fill(.white.opacity(0.15)).matchedGeometryEffect(id:"tab",in:tabs) }
                                    }.contentShape(Capsule())
                            }
                        }
                        Spacer()
                        Button(action:m.collapse) { Image(systemName:"chevron.up").font(.system(size:12,weight:.bold)).frame(width:32,height:30) }.accessibilityLabel(tr("Collapse"))
                    }
                    Group {
                        switch m.tab {
                        case 1: clipboard
                        case 2: SystemPanel(monitor:m.monitor)
                        default: player
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }.padding(.horizontal,22).padding(.bottom,17).padding(.top,4)
                .frame(width:420,height:Model.fullHeight)
                .transition(reduced ? .identity : .opacity.combined(with:.scale(scale:0.88,anchor:.top)).combined(with:.offset(y:-14)))
            }
        }
        .frame(width:m.panelWidth,height:m.panelHeight,alignment:.top)
        .background {
            ZStack {
                Color.black
                if m.announcing || (m.expanded && m.tab == 0) {
                    RadialGradient(colors:[accent.opacity(m.announcing ? 0.19 : 0.34),.clear],center:UnitPoint(x:0.12,y:0.55),startRadius:0,endRadius:212)
                        .animation(reduced ? nil : .easeInOut(duration:0.55),value:accent)
                }
            }
        }.clipShape(shell)
        .overlay {
            if m.dropTargeted {
                shell.strokeBorder(mint.opacity(0.85), lineWidth: 2)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $m.dropTargeted) { providers in
            handleFileDrop(providers)
        }
        .foregroundStyle(.white).buttonStyle(.plain).tint(mint).environment(\.colorScheme,.dark)
        .animation(reduced ? nil : (m.hud != nil ? .spring(duration:0.28,bounce:0.06) : .smooth(duration:0.26)),value:m.hud != nil)
        .animation(reduced ? nil : (m.announcing ? .spring(duration:0.36,bounce:0.08) : .smooth(duration:0.32)),value:m.announcing)
        .animation(reduced ? nil : .spring(duration:m.expanded ? 0.39 : 0.31,bounce:0.06),value:m.expanded)
        .animation(reduced || m.expanded ? nil : (m.mediaVisible
            ? .spring(duration:0.46,bounce:0.12)
            : .smooth(duration:0.32)),value:m.mediaVisible)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
    }
    func artwork(_ side: CGFloat) -> some View {
        ArtworkTile(cover: m.cover, service: service, accent: accent, side: side, reduced: reduced)
    }
    var player: some View {
        VStack(spacing:10) {
            HStack(spacing:16) {
                artwork(74)
                VStack(alignment:.leading,spacing:5) {
                    Text(service).font(.system(size:12,weight:.semibold)).foregroundStyle(accent)
                    Text(m.track.title.isEmpty ? (m.playing ? tr("Playing") : tr("Paused")) : m.track.title)
                        .font(.system(size:18,weight:.semibold)).contentTransition(.opacity)
                    Text(m.track.artist.isEmpty ? (m.track.service.isEmpty ? tr("System Player") : m.name) : m.track.artist)
                        .font(.system(size:13)).foregroundStyle(.white.opacity(0.68))
                }.lineLimit(1)
                .id([service,m.track.title,m.track.artist])
                .transition(reduced ? .identity : .asymmetric(insertion:.opacity.combined(with:.offset(y:7)),removal:.opacity.combined(with:.offset(y:-7))))
                Spacer(minLength:0)
            }
            .animation(reduced ? nil : .easeInOut(duration:0.32),value:[m.track.title,m.track.artist])
            if let item = m.playback, item.duration > 0 {
                Scrubber(m:m,item:item,accent:accent).id([String(item.tab),item.key])
            } else if service == "YouTube Music" && m.details {
                Text(m.playback == nil ? tr("Connect the Orbit extension in Chrome") : tr("Live or unknown duration"))
                    .font(.caption).foregroundStyle(.secondary).frame(height:24)
            }
            HStack(spacing:30) {
                control("backward.fill") { m.transport(.previous) }
                control(m.playing ? "pause.fill" : "play.fill",big:true) { m.transport(.toggle) }
                control("forward.fill") { m.transport(.next) }
            }

        }
    }
    func control(_ icon: String,big: Bool = false,action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 19)).frame(width: 46,height: 46)
                .foregroundStyle(big ? .black : .white).background(big ? Color.white : .clear,in: Circle())
        }
    }
    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        let group = DispatchGroup()
        var urls = [URL]()
        let lock = NSLock()
        for provider in matching {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                let resolved: URL?
                if let data = item as? Data {
                    resolved = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolved = url
                } else {
                    resolved = nil
                }
                if let resolved, resolved.isFileURL {
                    lock.lock()
                    urls.append(resolved)
                    lock.unlock()
                }
            }
        }
        group.notify(queue: .main) {
            guard !urls.isEmpty else { return }
            m.addFiles(urls)
            m.expandToClipboard()
        }
        return true
    }
    var clipboard: some View {
        VStack {
            HStack {
                Toggle("\(tr("History")) · \(m.clips.count)/30",isOn: $m.history).toggleStyle(OrbitSwitch()).controlSize(.small)
                Spacer()
                Button(tr("Clear")) { m.clips = [] }.foregroundStyle(mint).disabled(m.clips.isEmpty)
            }
            if m.clips.isEmpty {
                Spacer()
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 20)).foregroundStyle(m.dropTargeted ? mint : .secondary)
                    Text(m.history ? tr("Drop files here or copy text,\nimages, or files") : tr("Drop files here.\nClipboard history stays in memory."))
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack {
                        ForEach(m.clips) { item in
                            Button { m.copy(item) } label: {
                                HStack(spacing: 8) {
                                    if let files = item.files, let first = files.first {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: first.path))
                                            .resizable().scaledToFit().frame(width: 24, height: 24)
                                        Text(item.fileSummary).lineLimit(1)
                                    } else {
                                        if let data = item.image, let image = NSImage(data:data) {
                                            Image(nsImage:image).resizable().scaledToFit().frame(width: 52,height: 32)
                                        }
                                        Text(item.text ?? tr("Image")).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: item.files != nil ? "arrow.up.forward.app" : "doc.on.doc").foregroundStyle(mint)
                                }.padding(9).background(.white.opacity(0.09),in: RoundedRectangle(cornerRadius: 9))
                            }
                            .onDrag {
                                if let first = item.files?.first {
                                    return NSItemProvider(object: first as NSURL)
                                }
                                if let text = item.text {
                                    return NSItemProvider(object: text as NSString)
                                }
                                return NSItemProvider()
                            }
                        }
                    }
                }
                Text(tr("Select an item to paste with ⌘V or drag a file out")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct HUDStrip: View {
    let hud: TrackpadHUD
    let accent: Color
    private var tint: Color {
        switch hud.kind {
        case .volume: return mint
        case .brightness: return Color(red:1,green:0.82,blue:0.36)
        case .seek: return accent
        case .toggle: return .white
        }
    }
    var body: some View {
        HStack(spacing:10) {
            Image(systemName:hud.icon)
                .font(.system(size:14,weight:.semibold))
                .foregroundStyle(tint)
                .frame(width:20)
            if hud.kind == .toggle {
                Text(hud.label)
                    .font(.system(size:13,weight:.semibold))
                    .lineLimit(1)
                Spacer(minLength:0)
            } else {
                GeometryReader { geo in
                    let w = max(1,geo.size.width)
                    let clamped = min(1,max(0,hud.value))
                    ZStack(alignment:.leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(tint).frame(width:w * clamped)
                    }
                }.frame(height:6)
                Text(hud.label)
                    .font(.system(size:12,weight:.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .accessibilityElement(children:.combine)
        .accessibilityValue(hud.label)
    }
}

struct OrbitSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                configuration.label
                Capsule().fill(configuration.isOn ? mint : Color.white.opacity(0.22))
                    .frame(width: 33,height: 19)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 15,height: 15).padding(2)
                    }
            }
        }.accessibilityValue(configuration.isOn ? tr("On") : tr("Off"))
    }
}

final class ScrubState: ObservableObject {
    @Published var drag: Double?
    @Published var hover = false
}

struct Scrubber: View {
    let m: Model
    let item: Playback
    let accent: Color
    @StateObject private var state = ScrubState()

    func stamp(_ seconds: Double) -> String {
        String(format:"%d:%02d",Int(seconds)/60,Int(seconds)%60)
    }
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.2, paused: !item.playing || !m.displayAwake || state.drag != nil || m.locked || !m.islandVisible)) { tick in
            let elapsed = item.playing ? max(0,tick.date.timeIntervalSince(m.sampleDate))*item.rate : 0
            let pos = state.drag ?? min(item.duration,item.position+elapsed)
            HStack(spacing:9) {
                Text(stamp(pos))
                GeometryReader { proxy in
                    let width = max(1,proxy.size.width)
                    let offset = width * pos/item.duration
                    ZStack(alignment:.leading) {
                        Capsule().fill(.white.opacity(0.21))
                        Capsule().fill(accent).frame(width:offset)
                        Circle().fill(.white).frame(width:state.hover || state.drag != nil ? 12 : 8,height:state.hover || state.drag != nil ? 12 : 8)
                            .position(x:offset,y:state.hover || state.drag != nil ? 3 : 2)
                    }.frame(height:state.hover || state.drag != nil ? 6 : 4)
                    .frame(height:24).contentShape(Rectangle())
                    .onHover { state.hover = $0 }
                    .gesture(DragGesture(minimumDistance:0).onChanged {
                        state.drag = min(1,max(0,$0.location.x/width))*item.duration
                    }.onEnded { _ in
                        if let drag = state.drag { m.seek(item,to:drag) }
                        state.drag = nil
                    })
                }.frame(height:24)
                Text("−"+stamp(item.duration-pos))
            }.font(.system(size:11,weight:.medium).monospacedDigit()).foregroundStyle(.white.opacity(0.76))
            .accessibilityElement(children:.ignore).accessibilityLabel(tr("Playback position"))
            .accessibilityValue(stamp(pos))
            .accessibilityAdjustableAction { m.seek(item,to:pos+($0 == .increment ? 5 : -5)) }
        }
    }
}
