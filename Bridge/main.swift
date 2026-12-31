import Foundation

// Chrome sends a little-endian length before each JSON message.
let input = FileHandle.standardInput
func read(_ count: Int) -> Data? {
    var bytes = Data()
    while bytes.count < count {
        let chunk = input.readData(ofLength:count - bytes.count)
        if chunk.isEmpty { return nil }
        bytes.append(chunk)
    }
    return bytes
}

let outputLock = NSLock()
func send(_ data: Data) {
    var count = UInt32(data.count).littleEndian
    outputLock.lock()
    defer { outputLock.unlock() }
    FileHandle.standardOutput.write(Data(bytes:&count,count:4)+data)
}

let memoryCheck = CommandLine.arguments.contains("--memory-check")
func forwardFrame() -> Bool {
    guard let header = read(4) else { return false }
    let size = header.withUnsafeBytes { Int(UInt32(littleEndian:$0.loadUnaligned(as:UInt32.self))) }
    guard (1...65536).contains(size), let bytes = read(size) else { exit(1) }
    if memoryCheck { return true }
    guard let port = CFMessagePortCreateRemote(nil,"local.zero.OrbitIsland.music" as CFString) else { return true }
    var response: Unmanaged<CFData>?
    let status = CFMessagePortSendRequest(port,1,bytes as CFData,0.5,0.5,CFRunLoopMode.defaultMode.rawValue,&response)
    if let data = response?.takeRetainedValue() as Data?, status == 0, !data.isEmpty { send(data) }
    return true
}

// This notification carries no track data or command. The next tab update
// retrieves the command through the existing tab/key-validated channel.
let observer = DistributedNotificationCenter.default().addObserver(
    forName: Notification.Name("local.zero.OrbitIsland.requestPlayback"), object:nil, queue:.main
) { _ in send(Data(#"{"refresh":true}"#.utf8)) }

DispatchQueue.global(qos:.utility).async {
    // Include the header read in the pool. Otherwise FileHandle's temporary
    // buffers stay alive for the entire Chrome session.
    while autoreleasepool(invoking: forwardFrame) {}
    exit(0)
}
RunLoop.main.run()
