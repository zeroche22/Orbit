import SwiftUI
import Darwin

struct Bytes {
    let down, up: UInt64
    func delta(_ prior: Bytes) -> Bytes {
        Bytes(down:down >= prior.down ? down-prior.down : 0, up:up >= prior.up ? up-prior.up : 0)
    }
}

struct Counters {
    let time = ProcessInfo.processInfo.systemUptime
    let ticks: [UInt32]?
    let links: [UInt16:Bytes]?

    init() {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_,host) }
        var cores: natural_t = 0
        var count: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        if host_processor_info(host,PROCESSOR_CPU_LOAD_INFO,&cores,&info,&count) == KERN_SUCCESS, let info {
            let states = Int(CPU_STATE_MAX)
            var totals = [UInt32](repeating:0,count:states)
            for i in 0..<Int(count) { totals[i % states] &+= UInt32(bitPattern:info[i]) }
            ticks = cores > 0 ? totals : nil
            vm_deallocate(mach_task_self_,vm_address_t(bitPattern:info),vm_size_t(Int(count)*MemoryLayout<integer_t>.stride))
        } else { ticks = nil }
        links = Self.network()
    }

    // NET_RT_IFLIST2 supplies 64-bit counters even on fast links.
    private static func network() -> [UInt16:Bytes]? {
        var mib: [Int32] = [CTL_NET,PF_ROUTE,0,0,NET_RT_IFLIST2,0]
        var size = 0
        guard sysctl(&mib,6,nil,&size,nil,0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating:0,count:size)
        guard sysctl(&mib,6,&buffer,&size,nil,0) == 0 else { return nil }
        return buffer.withUnsafeBytes { raw in
            var offset = 0
            var links = [UInt16:Bytes]()
            while offset+4 <= size {
                let length = Int(raw.loadUnaligned(fromByteOffset:offset,as:UInt16.self))
                guard length >= 4, offset+length <= size else { return nil }
                defer { offset += length }
                guard raw[offset+3] == RTM_IFINFO2, length >= MemoryLayout<if_msghdr2>.size else { continue }
                let msg = raw.loadUnaligned(fromByteOffset:offset,as:if_msghdr2.self)
                var name = [CChar](repeating:0,count:Int(IF_NAMESIZE))
                guard if_indextoname(UInt32(msg.ifm_index),&name) != nil, String(cString:name).hasPrefix("en") else { continue }
                links[msg.ifm_index] = Bytes(down:msg.ifm_data.ifi_ibytes,up:msg.ifm_data.ifi_obytes)
            }
            return links
        }
    }
}

struct Metrics {
    var cpu: Double?
    var ram: Double?
    var disk: Double?
    var capacity = 0.0
    var down: Double?
    var up: Double?
    var uptime = "—"
    let memory = Double(ProcessInfo.processInfo.physicalMemory)/1073741824

    init() {}
    init(_ current: Counters, _ prior: Counters?) {
        if let prior, current.time > prior.time {
            if let a = current.ticks, let b = prior.ticks {
                let diff = zip(a,b).map { Double($0 &- $1) }
                let total = diff.reduce(0,+)
                if total > 0 { cpu = 1-diff[Int(CPU_STATE_IDLE)]/total }
            }
            if let a = current.links, let b = prior.links {
                let factor = 8e-6/(current.time-prior.time)
                var incoming = 0.0, outgoing = 0.0
                for (index,value) in a {
                    guard let previous = b[index] else { continue }
                    let d = value.delta(previous)
                    incoming += Double(d.down)*factor
                    outgoing += Double(d.up)*factor
                }
                down = incoming
                up = outgoing
            }
        }
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_,host) }
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue:vm)/4)
        let result = withUnsafeMutablePointer(to:&vm) {
            $0.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {
                host_statistics64(host,HOST_VM_INFO64,$0,&count)
            }
        }
        if result == KERN_SUCCESS {
            let pages = Double(vm.wire_count)+Double(vm.compressor_page_count)+max(0,Double(vm.internal_page_count)-Double(vm.purgeable_count))
            ram = min(memory,pages*Double(vm_kernel_page_size)/1073741824)
        }
        if let diskInfo = try? URL(fileURLWithPath:"/System/Volumes/Data").resourceValues(forKeys:[.volumeTotalCapacityKey,.volumeAvailableCapacityKey]),
           let bytes = diskInfo.volumeTotalCapacity, let free = diskInfo.volumeAvailableCapacity, bytes > 0 {
            capacity = Double(bytes)/1e9
            disk = Double(max(0,bytes-free))/1e9
        }
        var boot = timeval()
        var size = MemoryLayout.size(ofValue:boot)
        if sysctlbyname("kern.boottime",&boot,&size,nil,0) == 0 {
            let minutes = max(0,Int(Date().timeIntervalSince1970)-boot.tv_sec)/60
            uptime = (minutes >= 1440 ? String(format:tr("%d d "),minutes/1440) : "") + String(format:tr("%d h %d min"),minutes/60%24,minutes%60)
        }
    }

    var memoryFraction: Double? {
        guard let ram, memory > 0 else { return nil }
        return min(1,max(0,ram/memory))
    }

    static func rate(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format:value < 10 ? "%.2f" : "%.1f",value)
    }
}

final class Monitor: ObservableObject {
    @Published var data = Metrics()
    @Published var cpuHistory = [Double]()
    @Published var netHistory = [Double]()
    private var previous: Counters?
    private var timer: Timer?
    private var generation = 0
    private var busy = false

    func run(_ active: Bool) {
        guard active != (timer != nil) else { return }
        generation += 1
        previous = nil
        timer?.invalidate()
        timer = nil
        guard active else { return }
        cpuHistory = []
        netHistory = []
        sample()
        timer = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in self?.sample() }
        timer?.fireDate = Date().addingTimeInterval(0.25)
        timer?.tolerance = 0.1
    }

    private func sample() {
        guard !busy else { return }
        busy = true
        let old = previous, id = generation
        DispatchQueue.global(qos:.utility).async {
            let now = Counters()
            let data = Metrics(now,old)
            DispatchQueue.main.async {
                self.busy = false
                guard self.generation == id else { return }
                self.previous = now
                self.apply(data)
            }
        }
    }
    func apply(_ value: Metrics) {
        data = value
        if let cpu = value.cpu { cpuHistory = Array((cpuHistory+[cpu]).suffix(30)) }
        if let down = value.down, let up = value.up { netHistory = Array((netHistory+[down+up]).suffix(30)) }
    }
}

struct Spark: View {
    let values: [Double]
    let peak: Double
    let color: Color
    var body: some View {
        Canvas { context,size in
            let line = Path { path in
                for i in 0..<30 {
                    let index = i+values.count-30
                    let value = index < 0 ? 0 : values[index]
                    let fraction = CGFloat(min(1, value / peak))
                    let point = CGPoint(x: CGFloat(i) * size.width / CGFloat(29),
                                        y: (size.height - 2) * (1 - fraction) + 1)
                    if i == 0 { path.move(to:point) } else { path.addLine(to:point) }
                }
            }
            var area = line
            area.addLine(to:CGPoint(x:size.width,y:size.height))
            area.addLine(to:CGPoint(x:0,y:size.height))
            area.closeSubpath()
            context.fill(area,with:.color(color.opacity(0.18)))
            context.stroke(line,with:.color(color),lineWidth:1.6)
        }.accessibilityHidden(true)
    }
}

struct SystemPanel: View {
    @ObservedObject var monitor: Monitor
    var d: Metrics { monitor.data }
    let blue = Color(red:0.4,green:0.76,blue:1)
    let violet = Color(red:0.76,green:0.63,blue:1)

    func row(_ label:String,_ icon:String,_ color:Color,_ amount:Double?,_ value:String) -> some View {
        HStack(spacing:10) {
            Image(systemName:icon).foregroundStyle(color).frame(width:18)
            Text(label).frame(width:58,alignment:.leading)
            GeometryReader { geo in
                ZStack(alignment:.leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule().fill(color).frame(width:geo.size.width*(amount ?? 0))
                }
            }.frame(height:6)
            Text(value).frame(width:121,alignment:.trailing)
        }.frame(height:19)
    }

    var body: some View {
        VStack(spacing:9) {
            row("CPU","cpu",mint,d.cpu,d.cpu.map { String(format:"%.0f %%",$0*100) } ?? "—")
            row(tr("Memory"),"memorychip",blue,d.memoryFraction,d.ram.map { String(format:tr("%.1f / %.0f GB"),$0,d.memory) } ?? "—")
            row(tr("Disk"),"internaldrive",violet,d.disk.map { $0/d.capacity },d.disk.map { String(format:tr("%.0f / %.0f GB"),$0,d.capacity) } ?? "—")
            HStack(spacing:6) {
                Image(systemName:"arrow.down").foregroundStyle(mint)
                Text(Metrics.rate(d.down))
                Image(systemName:"arrow.up").foregroundStyle(blue)
                Text(Metrics.rate(d.up))
                Text(tr("Mbps")).foregroundStyle(.secondary)
                Spacer(minLength:2)
                Spark(values:monitor.netHistory,peak:max(1,monitor.netHistory.max() ?? 0),color:mint).frame(width:104,height:24)
            }.padding(.horizontal,12).frame(height:42).background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
            HStack {
                Label(tr("Uptime"),systemImage:"clock")
                Spacer()
                Text(d.uptime)
            }.font(.system(size:12)).foregroundStyle(.white.opacity(0.7))
        }.font(.system(size:13,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    }
}

struct CompactMonitor: View {
    @ObservedObject var monitor: Monitor
    let mode: CompactMode
    private func percent(_ fraction: Double?) -> String {
        fraction.map { String(format:"%.0f%%",$0*100) } ?? "—"
    }

    private func resource(_ label:String,_ fraction:Double?,_ tint:Color) -> some View {
        HStack(spacing:1) {
            Text(label).font(.system(size:9,weight:.semibold)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.8)
                .frame(width:22,alignment:.leading)
            Text(percent(fraction)).font(.system(size:fraction.map { $0 >= 0.995 } == true ? 9 : 11,weight:.semibold,design:.rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
                .frame(width:25,alignment:.trailing)
        }.accessibilityElement(children:.combine)
    }

    private func speed(_ rate: Double?, incoming: Bool) -> some View {
        let number = rate.map { $0 >= 100 ? String(format:"%.0f",$0) : Metrics.rate($0) } ?? "—"
        return HStack(spacing:2) {
            Image(systemName:incoming ? "arrow.down" : "arrow.up")
                .font(.system(size:10,weight:.bold)).foregroundStyle(incoming ? Color.cyan : mint)
                .frame(width:10)
            Text(number).font(.system(size:11,weight:.semibold,design:.rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
                .frame(width:31,alignment:.trailing)
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(incoming ? tr("Download") : tr("Upload"))
        .accessibilityValue("\(number) \(tr("Mbps"))")
    }

    var body: some View {
        if mode == .automatic {
            HStack(spacing:0) {
                VStack(spacing:0) {
                    resource("CPU",monitor.data.cpu,mint)
                    resource("RAM",monitor.data.memoryFraction,.cyan)
                }
                Spacer()
                VStack(spacing:0) {
                    speed(monitor.data.down,incoming:true)
                    speed(monitor.data.up,incoming:false)
                }.padding(.trailing,2).help(tr("↓ Download   ↑ Upload · Mbps"))
            }.padding(.horizontal,7)
        } else {
            HStack {
                Text(mode == .cpu ? percent(monitor.data.cpu) : "↓"+Metrics.rate(monitor.data.down))
                    .font(.system(size:11,weight:.semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7).frame(width:43)
                Spacer()
                Spark(values:mode == .cpu ? monitor.cpuHistory : monitor.netHistory,
                      peak:mode == .cpu ? 1 : max(1,monitor.netHistory.max() ?? 0),color:mint)
                    .frame(width:36,height:16)
            }.padding(.horizontal,10)
        }
    }
}
