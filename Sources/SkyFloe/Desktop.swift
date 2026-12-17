import AppKit
import ApplicationServices
import CoreImage
import ScreenCaptureKit

struct DesktopFrame {
    let image: Data
    let bounds: CGRect
    let displayID: CGDirectDisplayID
}

@MainActor
final class DesktopCapture {
    private var stream: SCStream?
    private var output: FrameBuffer?
    private var displayID: CGDirectDisplayID?

    func frame(near point: CGPoint) async throws -> DesktopFrame {
        let display = NSScreen.screens.map(\.displayID).first {
            CGDisplayBounds($0).contains(point)
        } ?? CGMainDisplayID()
        if displayID != display {
            await stop()
            try Task.checkCancellation()
            try await start(display)
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if let image = await output?.jpeg() {
                try Task.checkCancellation()
                return DesktopFrame(image: image, bounds: CGDisplayBounds(display), displayID: display)
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw SkyFloeError.screenUnavailable
    }

    private func start(_ id: CGDirectDisplayID) async throws {
        guard CGPreflightScreenCaptureAccess() else { throw SkyFloeError.screenPermission }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == id }) else {
            throw SkyFloeError.screenUnavailable
        }
        let excluded = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let ownWindows = content.windows.filter {
            $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
        }
        let filter = excluded.isEmpty
            ? SCContentFilter(display: display, excludingWindows: ownWindows)
            : SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let ratio = min(1.0, 1440.0 / Double(max(display.width, display.height)))
        config.width = max(2, Int(Double(display.width) * ratio) / 2 * 2)
        config.height = max(2, Int(Double(display.height) * ratio) / 2 * 2)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 8)
        config.queueDepth = 3
        config.showsCursor = false
        config.capturesAudio = false
        config.pixelFormat = kCVPixelFormatType_32BGRA

        let buffer = FrameBuffer()
        let stream = SCStream(filter: filter, configuration: config, delegate: buffer)
        try stream.addStreamOutput(buffer, type: .screen, sampleHandlerQueue: buffer.queue)
        self.stream = stream
        output = buffer
        displayID = id
        try await stream.startCapture()
    }

    func stop() async {
        let previous = stream
        stream = nil
        output = nil
        displayID = nil
        try? await previous?.stopCapture()
    }
}

private final class FrameBuffer: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "org.skyfloe.screen", qos: .userInitiated)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var latest: CVPixelBuffer?
    private var stopped = false

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, !stopped,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        latest = sampleBuffer.imageBuffer
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        queue.async {
            self.stopped = true
            self.latest = nil
        }
    }

    func jpeg() async -> Data? {
        await withCheckedContinuation { continuation in
            queue.async {
                let image = self.latest.flatMap {
                    self.context.jpegRepresentation(
                        of: CIImage(cvPixelBuffer: $0), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                        options: [CIImageRepresentationOption(rawValue: "kCGImageDestinationLossyCompressionQuality"): 0.75]
                    )
                }
                continuation.resume(returning: image)
            }
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    func appKitPoint(fromQuartz point: CGPoint) -> CGPoint {
        let quartz = CGDisplayBounds(displayID)
        return CGPoint(x: frame.minX + point.x - quartz.minX, y: frame.maxY - (point.y - quartz.minY))
    }
}

struct AccessControl {
    let id: Int
    let element: AXUIElement
    let role: String
    let label: String
    let point: CGPoint
    var candidate: NamedControl.Candidate { (id, role, label) }
}

struct AccessSnapshot: @unchecked Sendable {
    let controls: [AccessControl]
    let focused: AXUIElement?
    let focusedRole: String?
    let focusedLabel: String?

    var editable: Bool {
        guard let focused, ["AXTextField", "AXTextArea", "AXComboBox"].contains(focusedRole ?? ""),
              !isSecure else { return false }
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(focused, kAXValueAttribute as CFString, &settable) == .success
            && settable.boolValue
    }

    var isSecure: Bool {
        guard let focused else { return false }
        return DesktopAccess.string(focused, kAXSubroleAttribute) == "AXSecureTextField"
    }

    static let empty = AccessSnapshot(controls: [], focused: nil, focusedRole: nil, focusedLabel: nil)
}

enum DesktopAccess {
    static func validate(_ control: AccessControl, pid: pid_t) throws -> CGPoint {
        var owner: pid_t = 0
        guard AXUIElementGetPid(control.element, &owner) == .success, owner == pid,
              string(control.element, kAXRoleAttribute) == control.role,
              let label = label(control.element),
              String(label.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80)) == control.label,
              let live = center(control.element),
              hypot(live.x - control.point.x, live.y - control.point.y) < 12,
              (attribute(control.element, kAXEnabledAttribute) as? Bool) != false else {
            throw SkyFloeError.targetUnavailable
        }
        return live
    }

    static func supportsPress(_ element: AXUIElement) -> Bool {
        var actions: CFArray?
        return AXUIElementCopyActionNames(element, &actions) == .success &&
            (actions as? [String])?.contains(kAXPressAction) == true
    }

    static func isWithin(_ element: AXUIElement, control: AXUIElement) -> Bool {
        var current: AXUIElement? = element
        for _ in 0..<12 {
            guard let item = current else { return false }
            if CFEqual(item, control) { return true }
            current = attribute(item, kAXParentAttribute).flatMap(asElement)
        }
        return false
    }

    struct DockTarget: @unchecked Sendable {
        let element: AXUIElement
        let point: CGPoint
    }

    static func dockTarget(pid: pid_t, appURL: URL, names: [String], displays: [CGRect]) async -> DockTarget? {
        guard AXIsProcessTrusted() else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let dock = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(dock, 0.12)
            var stack = [dock]
            var inspected = 0
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(210))
            while let element = stack.popLast(), inspected < 130, ContinuousClock.now < deadline {
                inspected += 1
                let role = string(element, kAXRoleAttribute)
                if role == "AXDockItem" {
                    let url = attribute(element, kAXURLAttribute) as? URL
                    let title = string(element, kAXTitleAttribute) ?? ""
                    let sameApp = url?.standardizedFileURL == appURL.standardizedFileURL
                    let sameName = names.contains { title.caseInsensitiveCompare($0) == .orderedSame }
                    if (sameApp || (url == nil && sameName)), let point = center(element),
                       displays.contains(where: { $0.insetBy(dx: 4, dy: 4).contains(point) }) {
                        var hit: AXUIElement?
                        let system = AXUIElementCreateSystemWide()
                        AXUIElementSetMessagingTimeout(system, 0.12)
                        var owner: pid_t = 0
                        if AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
                           let hit, AXUIElementGetPid(hit, &owner) == .success, owner == pid {
                            return DockTarget(element: element, point: point)
                        }
                    }
                }
                stack.append(contentsOf: children(element).reversed())
            }
            return nil
        }.value
    }

    static func visibleValues(_ snapshot: AccessSnapshot) -> [String] {
        snapshot.controls.compactMap { item in
            guard ["AXStaticText", "AXScrollArea", "AXTextField"].contains(item.role),
                  string(item.element, kAXSubroleAttribute) != "AXSecureTextField" else { return nil }
            if let value = string(item.element, kAXValueAttribute), !value.isEmpty { return String(value.prefix(120)) }
            if let id = string(item.element, kAXIdentifierAttribute), let range = id.range(of: ";value:") {
                return String(id[range.upperBound...].prefix(120))
            }
            return nil
        }
    }

    static func window(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        return attribute(app, kAXFocusedWindowAttribute).flatMap(asElement)
            ?? attribute(app, kAXMainWindowAttribute).flatMap(asElement)
    }

    static func isGmailWindow(_ window: AXUIElement) -> Bool {
        guard let document = string(window, kAXDocumentAttribute),
              let url = URL(string: document) else { return false }
        return url.scheme == "https" && url.host == "mail.google.com"
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        var result: CFArray?
        guard AXUIElementCopyAttributeValues(element, kAXChildrenAttribute as CFString, 0, 75, &result) == .success else { return [] }
        return result as? [AXUIElement] ?? []
    }

    static func snapshot(pid: pid_t, bounds: CGRect, composing: Bool = false) async -> AccessSnapshot {
        guard AXIsProcessTrusted() else { return .empty }
        let task = Task.detached(priority: .userInitiated) { read(pid: pid, bounds: bounds, composing: composing) }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    static func focus(_ pid: pid_t) -> AccessSnapshot {
        guard AXIsProcessTrusted() else { return .empty }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.10)
        let focused = attribute(app, kAXFocusedUIElementAttribute).flatMap(asElement)
        return AccessSnapshot(
            controls: [], focused: focused, focusedRole: focused.flatMap { string($0, kAXRoleAttribute) },
            focusedLabel: focused.flatMap(label)
        )
    }

    static func label(_ element: AXUIElement) -> String? {
        if let value = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute]
            .lazy.compactMap({ string(element, $0) }).first(where: { !$0.isEmpty }) { return value }
        guard let label = attribute(element, kAXTitleUIElementAttribute).flatMap(asElement) else { return nil }
        return string(label, kAXValueAttribute) ?? string(label, kAXTitleAttribute)
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    static func center(_ element: AXUIElement) -> CGPoint? {
        guard let position = attribute(element, kAXPositionAttribute),
              let size = attribute(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions),
              point.x.isFinite, point.y.isFinite, dimensions.width > 0, dimensions.height > 0,
              dimensions.width.isFinite, dimensions.height.isFinite else { return nil }
        return CGPoint(x: point.x + dimensions.width / 2, y: point.y + dimensions.height / 2)
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    private static func asElement(_ value: CFTypeRef) -> AXUIElement? {
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func read(pid: pid_t, bounds: CGRect, composing: Bool) -> AccessSnapshot {
        let focus = focus(pid)
        guard let window = window(pid) else { return focus }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(composing ? 480 : 250))
        let roles = composing ? Set(["AXButton", "AXTextField", "AXTextArea", "AXComboBox", "AXWebArea"]) : Set(["AXButton", "AXPopUpButton", "AXTextField", "AXTextArea", "AXCheckBox",
                         "AXRadioButton", "AXLink", "AXTab", "AXMenuButton", "AXComboBox",
                         "AXSlider", "AXStaticText", "AXMenuItem", "AXRow", "AXScrollArea"])
        var controls = [AccessControl]()
        var queue = [window]
        var cursor = 0

        let limit = composing ? 950 : 440
        while cursor < queue.count, controls.count < (composing ? 110 : 55), cursor < limit,
              ContinuousClock.now < deadline, !Task.isCancelled {
            let item = queue[cursor]
            cursor += 1
            if let role = string(item, kAXRoleAttribute), roles.contains(role),
               let label = label(item) ?? (role == "AXStaticText" ? string(item, kAXValueAttribute) : nil)
                    ?? (role == "AXScrollArea" && string(item, kAXIdentifierAttribute)?.contains(";value:") == true
                        ? "Display" : nil),
               !label.isEmpty, let point = center(item), bounds.contains(point) {
                let cleaned = String(label.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80))
                controls.append(AccessControl(id: controls.count + 1, element: item, role: role, label: cleaned, point: point))
            }
            if queue.count < limit + 60 { queue.append(contentsOf: children(item)) }
        }
        return AccessSnapshot(controls: controls, focused: focus.focused, focusedRole: focus.focusedRole, focusedLabel: focus.focusedLabel)
    }
}

@MainActor
enum DesktopInput {
    static let marker: Int64 = 0x4F534B59

    static func installedApp(_ name: String) async -> URL? {
        let lookup = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let coreApps = [
            "calculator": "com.apple.calculator", "finder": "com.apple.finder", "textedit": "com.apple.TextEdit",
            "notes": "com.apple.Notes", "safari": "com.apple.Safari", "preview": "com.apple.Preview",
            "system settings": "com.apple.systempreferences", "calendar": "com.apple.iCal",
            "google chrome": "com.google.Chrome", "mail": "com.apple.mail"
        ]
        let workspace = NSWorkspace.shared
        if let id = coreApps[lookup], let url = workspace.urlForApplication(withBundleIdentifier: id) { return url }
        if name.contains("."), let url = workspace.urlForApplication(withBundleIdentifier: name) { return url }
        let running = workspace.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleURL)
        let directories = ["/Applications", "/System/Applications", "/System/Library/CoreServices/Applications",
                           FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        return await Task.detached(priority: .userInitiated) {
            let urls = InstalledApps.discover(in: directories.map { URL(fileURLWithPath: $0) })
            return InstalledApps.match(name, in: urls + running)
        }.value
    }

    static func open(_ name: String) async throws {
        guard let url = await installedApp(name) else { throw SkyFloeError.appNotFound(name) }
        try await launch(url)
    }

    static func launch(_ url: URL) async throws {
        try Task.checkCancellation()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    static func click(_ point: CGPoint, pid: pid_t) throws {
        guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else {
            throw SkyFloeError.inputFailed
        }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        post(down, pid: pid)
        post(up, pid: pid)
    }

    static func scroll(_ direction: String, at point: CGPoint, pid: pid_t) throws {
        let vertical: Int32 = direction == "down" ? -4 : direction == "up" ? 4 : 0
        let horizontal: Int32 = direction == "right" ? -4 : direction == "left" ? 4 : 0
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                                  wheel1: vertical, wheel2: horizontal, wheel3: 0) else {
            throw SkyFloeError.inputFailed
        }
        event.location = point
        post(event, pid: pid)
    }

    static func key(_ key: DesktopKey) throws {
        let (down, up) = try keyEvents(key.code)
        down.flags = key.flags
        up.flags = key.flags
        post(down)
        post(up)
    }

    static func type(_ text: String, pid: pid_t, focused: AXUIElement?, takeover: Takeover) async throws {
        var remaining = text[...]
        while !remaining.isEmpty {
            try await takeover.checkpoint()
            let current = DesktopAccess.focus(pid)
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  !current.isSecure, sameControl(focused, current.focused) else {
                throw SkyFloeError.focusChanged
            }
            let chunk = remaining.prefix(12)
            remaining = remaining.dropFirst(chunk.count)
            let (down, up) = try keyEvents(0)
            let buffer = Array(chunk.utf16)
            down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer)
            up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer)
            post(down)
            post(up)
            try await Task.sleep(for: .milliseconds(12))
        }
    }

    static func sameControl(_ first: AXUIElement?, _ second: AXUIElement?) -> Bool {
        switch (first, second) {
        case (nil, nil): true
        case let (first?, second?): CFEqual(first, second)
        default: false
        }
    }

    private static func keyEvents(_ key: CGKeyCode) throws -> (CGEvent, CGEvent) {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else {
            throw SkyFloeError.inputFailed
        }
        return (down, up)
    }

    private static func post(_ event: CGEvent, pid: pid_t? = nil) {
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        if let pid {
            event.postToPid(pid)
        } else {
            event.post(tap: .cghidEventTap)
        }
    }
}
