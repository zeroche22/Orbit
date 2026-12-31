import Foundation

enum ChromeSetup {
    static func register(app: URL, library: URL) throws {
        let helper = app.appendingPathComponent("Contents/MacOS/OrbitMusic")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let id = try String(contentsOf: app.appendingPathComponent("Contents/Resources/BridgeID"),
                            encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.count == 32, id.allSatisfy({ ("a"..."p").contains($0) }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let name = "local.zero.orbit.music"
        let manifest: [String: Any] = [
            "name": name, "description": "Orbit YouTube Music", "type": "stdio",
            "path": helper.path, "allowed_origins": ["chrome-extension://\(id)/"]
        ]
        let directory = library.appendingPathComponent("Application Support/Google/Chrome/NativeMessagingHosts")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted])
        try data.write(to: directory.appendingPathComponent(name + ".json"), options: .atomic)
    }
}
