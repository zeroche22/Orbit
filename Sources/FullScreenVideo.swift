import AppKit
import Darwin
import IOKit.pwr_mgt

enum BrowserProbeResult: Equatable {
    case notBrowser
    case fullscreenVideo(Bool)
    case unavailable
}

final class FullScreenVideoDetector {
    static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.google.Chrome.beta",
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
        "org.chromium.Chromium",
        "company.thebrowser.Browser"
    ]

    static let safariBrowsers: Set<String> = [
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview"
    ]

    static let videoPlayers: Set<String> = [
        "com.colliderli.iina",
        "org.videolan.vlc",
        "com.apple.QuickTimePlayerX",
        "com.apple.TV",
        "com.firecore.infuse",
        "io.mpv",
        "org.xbmc.kodi",
        "tv.plex.desktop",
        "com.movist.MovistPro",
        "com.elmedia.ElmediaPlayer",
        "com.apple.dvdplayer"
    ]

    static func supportsBrowserProbe(_ bundleID: String) -> Bool {
        chromiumBrowsers.contains(bundleID) || safariBrowsers.contains(bundleID)
    }

    static func shouldHideForVideo(
        isFullScreenContext: Bool,
        bundleID: String?,
        browserProbe: BrowserProbeResult,
        hasDisplaySleepLock: Bool
    ) -> Bool {
        guard isFullScreenContext else { return false }
        if let bundleID, videoPlayers.contains(bundleID) {
            return true
        }
        switch browserProbe {
        case .fullscreenVideo(let active):
            return active
        case .unavailable, .notBrowser:
            return hasDisplaySleepLock
        }
    }

    // MARK: - Space & Window Coverage

    private static let skyLight: (conn: @convention(c) () -> Int32, spaces: @convention(c) (Int32) -> Unmanaged<CFArray>?)? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_LAZY),
              let c = dlsym(h, "SLSMainConnectionID"),
              let s = dlsym(h, "SLSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(c, to: (@convention(c) () -> Int32).self),
                unsafeBitCast(s, to: (@convention(c) (Int32) -> Unmanaged<CFArray>?).self))
    }()

    static func isFullScreenSpace(displayInfo: [[String: Any]], displayUUID: String? = nil) -> Bool {
        for display in displayInfo {
            if let uuid = displayUUID, let id = display["Display Identifier"] as? String, id != uuid {
                continue
            }
            if let current = display["Current Space"] as? [String: Any],
               let type = current["type"] as? Int, type == 4 {
                return true
            }
        }
        return false
    }

    func isActiveSpaceFullScreen(for screen: NSScreen?) -> Bool {
        guard let sky = Self.skyLight,
              let info = sky.spaces(sky.conn())?.takeRetainedValue() as? [[String: Any]] else { return false }
        var uuid: String?
        if let screen = screen ?? NSScreen.screens.first,
           let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
           let cfUUID = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(number.uint32Value))?.takeRetainedValue() {
            uuid = CFUUIDCreateString(nil, cfUUID) as String?
        }
        return Self.isFullScreenSpace(displayInfo: info, displayUUID: uuid)
    }

    static func coversScreen(_ bounds: CGRect, screen: CGRect) -> Bool {
        bounds.minX <= screen.minX + 2 &&
        bounds.minY <= screen.minY + 2 &&
        bounds.maxX >= screen.maxX - 2 &&
        bounds.maxY >= screen.maxY - 2
    }

    func isFrontmostCoveringScreen(screen: NSScreen?, frontPID: pid_t?) -> Bool {
        guard let screen = screen ?? NSScreen.screens.first,
              let frontPID,
              frontPID != ProcessInfo.processInfo.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let screenCG = CGRect(
            x: screen.frame.origin.x,
            y: primaryHeight - screen.frame.maxY,
            width: screen.frame.width,
            height: screen.frame.height
        )
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid == frontPID,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            if Self.coversScreen(bounds, screen: screenCG) {
                return true
            }
        }
        return false
    }

    // MARK: - IOKit Display Sleep Assertions

    private static func processPath(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard len > 0 else { return nil }
        return String(cString: buf)
    }

    static func hasDisplaySleepAssertion(for app: NSRunningApplication) -> Bool {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
              let dict = unmanaged?.takeRetainedValue() as? [Int32: [[String: Any]]] else {
            return false
        }
        let targetPID = app.processIdentifier
        let bundlePath = app.bundleURL?.path
        let isSafari = safariBrowsers.contains(app.bundleIdentifier ?? "")
        for (pid, assertions) in dict {
            let holdsDisplay = assertions.contains { a in
                let type = a[kIOPMAssertionTypeKey as String] as? String ?? ""
                return type == kIOPMAssertionTypePreventUserIdleDisplaySleep || type == kIOPMAssertionTypeNoDisplaySleep
            }
            guard holdsDisplay else { continue }
            if pid == targetPID { return true }
            if let bundlePath, let path = processPath(pid), path.hasPrefix(bundlePath + "/") {
                return true
            }
            if isSafari, let path = processPath(pid), path.contains("WebKit") {
                return true
            }
        }
        return false
    }

    // MARK: - Browser HTML5 Fullscreen Video Probe

    let probeQueue = DispatchQueue(label: "orbit.video.fullscreen", qos: .userInitiated)
    private var compiledScripts: [String: NSAppleScript] = [:]
    private var probeBackoffUntil: [String: Date] = [:]

    private static let fullscreenVideoJS = "(()=>{const f=document.fullscreenElement||document.webkitFullscreenElement;if(!f)return document.webkitIsFullScreen?'1':'0';if(f.tagName==='VIDEO'||f.tagName==='IFRAME')return '1';if(f.querySelector&&f.querySelector('video,iframe'))return '1';return document.querySelector('video')?'1':'0'})()"

    private static func browserScriptSource(for bundleID: String) -> String? {
        let js = fullscreenVideoJS
        if chromiumBrowsers.contains(bundleID) {
            return """
            with timeout of 1 seconds
            tell application id "\(bundleID)"
                if (count of windows) is 0 then return "0"
                set u to ""
                try
                    set rawU to URL of active tab of front window
                    if rawU is not missing value then set u to rawU as text
                end try
                if u does not start with "http://" and u does not start with "https://" and u does not start with "file://" then return "0"
                return execute (active tab of front window) javascript "\(js)"
            end tell
            end timeout
            """
        }
        if safariBrowsers.contains(bundleID) {
            return """
            with timeout of 1 seconds
            tell application id "\(bundleID)"
                if (count of windows) is 0 then return "0"
                set u to ""
                try
                    set rawU to URL of current tab of front window
                    if rawU is not missing value then set u to rawU as text
                end try
                if u does not start with "http://" and u does not start with "https://" and u does not start with "file://" then return "0"
                return do JavaScript "\(js)" in current tab of front window
            end tell
            end timeout
            """
        }
        return nil
    }

    // Must only be called on `probeQueue` because NSAppleScript is not thread-safe.
    func probeBrowserFullscreenVideo(bundleID: String) -> BrowserProbeResult {
        guard Self.supportsBrowserProbe(bundleID) else { return .notBrowser }
        let now = Date()
        if let until = probeBackoffUntil[bundleID], until > now {
            return .unavailable
        }
        let script: NSAppleScript
        if let cached = compiledScripts[bundleID] {
            script = cached
        } else {
            guard let source = Self.browserScriptSource(for: bundleID),
                  let created = NSAppleScript(source: source) else {
                return .unavailable
            }
            var compileError: NSDictionary?
            guard created.compileAndReturnError(&compileError) else {
                probeBackoffUntil[bundleID] = now.addingTimeInterval(30)
                return .unavailable
            }
            compiledScripts[bundleID] = created
            script = created
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            let message = (error[NSAppleScript.errorMessage] as? String ?? "").lowercased()
            if code == -1743 ||
                message.contains("javascript") ||
                message.contains("apple events") ||
                message.contains("allow javascript") {
                probeBackoffUntil[bundleID] = now.addingTimeInterval(30)
            }
            return .unavailable
        }
        return .fullscreenVideo(result.stringValue == "1")
    }
}
