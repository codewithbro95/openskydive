import Foundation
import CoreGraphics

enum SessionMode: String, CaseIterable, Identifiable {
    case guide = "Guide"
    case control = "Control"

    var id: Self { self }
}

struct Decision: Codable, Equatable {
    enum Verification: String, Codable { case initial, confirmed, failed, uncertain }
    enum Action: String, Codable, CaseIterable {
        case click, point, type, key, scroll, open, wait, ask, finish
    }

    let action: Action
    let reason: String
    var target: Int?
    var x: Int?
    var y: Int?
    var text: String?
    var observation: String?
    var plan: [String]?
    var expectedResult: String?
    var targetLabel: String?
    var verification: Verification?

    func validate(in mode: SessionMode) throws {
        guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              reason.count <= 400 else { throw SkyFloeError.invalidDecision }
        if mode == .guide, ![.point, .finish, .ask, .wait].contains(action) {
            throw SkyFloeError.guideOnly
        }
        switch action {
        case .click, .point:
            guard text == nil else { throw SkyFloeError.invalidDecision }
            if let target {
                guard target > 0, x == nil, y == nil else { throw SkyFloeError.invalidDecision }
            } else {
                guard let x, let y,
                      (0...1000).contains(x), (0...1000).contains(y) else {
                    throw SkyFloeError.invalidDecision
                }
            }
        case .type, .open:
            guard target == nil, x == nil, y == nil else { throw SkyFloeError.invalidDecision }
            guard let text, !text.isEmpty, text.count <= (action == .open ? 90 : 1500),
                  !text.unicodeScalars.contains(where: {
                      CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\t"
                  }) else { throw SkyFloeError.invalidDecision }
        case .key:
            guard target == nil, x == nil, y == nil else { throw SkyFloeError.invalidDecision }
            guard let text, DesktopKey(rawValue: text.lowercased()) != nil else {
                throw SkyFloeError.invalidDecision
            }
        case .scroll:
            guard target == nil else { throw SkyFloeError.invalidDecision }
            guard let text, ["up", "down", "left", "right"].contains(text),
                  let x, let y, (0...1000).contains(x), (0...1000).contains(y) else {
                throw SkyFloeError.invalidDecision
            }
        case .wait, .ask, .finish:
            guard target == nil, x == nil, y == nil, text == nil else { throw SkyFloeError.invalidDecision }
        }
    }

    /// Constrain each action to its own arguments. Model clicks must identify a
    /// control from this observation. Only local label recognition can click pixels.
    static func schema(mode: SessionMode, controls: [NamedControl.Candidate],
                       hasHistory: Bool, requested: Action?) -> [String: Any] {
        typealias Schema = [String: Any]
        let sentence: Schema = ["type": "string", "minLength": 1, "maxLength": 120]
        let coordinate: Schema = ["type": "integer", "minimum": 0, "maximum": 1000]
        func variant(_ actions: [Action], _ arguments: Schema = [:]) -> Schema {
            var fields: Schema = [
                "observation": sentence,
                "verification": ["type": "string", "enum": hasHistory ? ["confirmed", "failed", "uncertain"] : ["initial"]],
                "plan": ["type": "array", "minItems": 1, "maxItems": 3,
                         "items": ["type": "string", "minLength": 1, "maxLength": 120]],
                "action": ["type": "string", "enum": actions.map(\.rawValue)],
                "reason": sentence, "expectedResult": sentence
            ]
            fields.merge(arguments) { _, arg in arg }
            return ["type": "object", "properties": fields, "required": fields.keys.sorted(), "additionalProperties": false]
        }
        var variants = [Schema]()
        let pointing = mode == .guide || requested == .point
        let selectable = controls.filter { pointing || $0.role != "AXStaticText" }
        if !selectable.isEmpty {
            let numbered = variant(pointing ? [.point] : [.click], [
                "target": ["type": "integer", "enum": selectable.map(\.id)],
                "targetLabel": ["type": "string", "enum": Array(Set(selectable.map(\.label))).sorted()]
            ])
            if requested != nil { return numbered }
            variants.append(numbered)
        }
        variants.append(variant([.finish, .ask, .wait]))
        if pointing { variants.append(variant([.point], ["x": coordinate, "y": coordinate])) }
        if mode == .control {
            variants.append(variant([.type, .open], ["text": ["type": "string", "minLength": 1, "maxLength": 1500]]))
            variants.append(variant([.key], ["text": ["type": "string", "enum": DesktopKey.allCases.map(\.rawValue)]]))
            variants.append(variant([.scroll], ["x": coordinate, "y": coordinate,
                "text": ["type": "string", "enum": ["up", "down", "left", "right"]]]))
        }
        return ["oneOf": variants]
    }

    /// Validate the complete model contract before any desktop input. Native
    /// decisions use the same action validation without model-only metadata.
    static func decodeModel(_ content: String, mode: SessionMode,
                            controls: [NamedControl.Candidate], hasHistory: Bool = false) throws -> Self {
        let data = Data(content.utf8)
        let fields: Set<String> = ["observation", "verification", "plan", "action", "target", "targetLabel", "x", "y", "text", "reason", "expectedResult"]
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys).isSubset(of: fields), !object.values.contains(where: { $0 is NSNull }) else { throw SkyFloeError.invalidDecision }
        let result = try JSONDecoder().decode(Self.self, from: data)
        try result.validate(in: mode)
        guard let observation = result.observation, !observation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              observation.count <= 200, let plan = result.plan, (1...3).contains(plan.count),
              plan.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 120 }),
              let expected = result.expectedResult, !expected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              expected.count <= 200, let verification = result.verification,
              hasHistory ? verification != .initial : verification == .initial else { throw SkyFloeError.invalidDecision }
        if hasHistory, verification != .confirmed, ![.ask, .wait, .point].contains(result.action) {
            throw SkyFloeError.invalidDecision
        }
        if result.action == .click && result.target == nil { throw SkyFloeError.targetUnavailable }
        if let target = result.target {
            guard let label = result.targetLabel,
                  controls.contains(where: { $0.id == target && $0.label == label &&
                      (result.action != .click || $0.role != "AXStaticText") }) else {
                throw SkyFloeError.targetUnavailable
            }
        } else if result.targetLabel != nil { throw SkyFloeError.invalidDecision }
        return result
    }

    var planningDetail: String {
        "Observed: \(observation ?? "Native request")\nPlan: \((plan ?? [reason]).joined(separator: " → "))\nExpected: \(expectedResult ?? reason)"
    }

    func point(in frame: CGRect) -> CGPoint? {
        guard let x, let y, (0...1000).contains(x), (0...1000).contains(y),
              !frame.isEmpty else { return nil }
        return CGPoint(
            x: frame.minX + CGFloat(x) / 1000 * (frame.width - 1),
            y: frame.minY + CGFloat(y) / 1000 * (frame.height - 1)
        )
    }

    var identity: String {
        [action.rawValue, String(target ?? -1), String(x ?? -1), String(y ?? -1), text ?? ""]
            .joined(separator: "|")
    }

    var actionDescription: String {
        switch action {
        case .type: "Type “\(text ?? "")” into the current field."
        case .key: "Press \(text ?? "") in the current app."
        case .open: "Open \(text ?? "the app")."
        case .scroll, .click, .point, .wait, .ask, .finish: reason
        }
    }
}

enum DesktopKey: String, CaseIterable {
    case tab, escape, returnKey = "return", space, up, down, left, right
    case location = "cmd+l", selectAll = "cmd+a", new = "cmd+n", save = "cmd+s", find = "cmd+f"
    case undo = "cmd+z", nextTab = "ctrl+tab", backspace = "delete"

    var code: UInt16 {
        switch self {
        case .tab, .nextTab: 48
        case .escape: 53
        case .returnKey: 36
        case .space: 49
        case .up: 126
        case .down: 125
        case .left: 123
        case .right: 124
        case .location: 37
        case .selectAll: 0
        case .new: 45
        case .save: 1
        case .find: 3
        case .undo: 6
        case .backspace: 51
        }
    }

    var flags: CGEventFlags {
        switch self {
        case .location, .selectAll, .new, .save, .find, .undo: .maskCommand
        case .nextTab: .maskControl
        default: []
        }
    }

}

enum SkyFloeError: LocalizedError {
    case screenPermission, accessibilityPermission, screenUnavailable, focusChanged
    case invalidDecision, guideOnly, targetUnavailable, inputFailed, appNotFound(String)
    case runtimeOffline, modelUnavailable(String), runtime(String), voiceUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .screenPermission: "Allow Screen Recording in Settings to share the desktop."
        case .accessibilityPermission: "Allow Accessibility in Settings to control apps."
        case .screenUnavailable: "The desktop feed is unavailable. Check Screen Recording in Settings."
        case .focusChanged: "The frontmost app or focused control changed. Run again from the desired screen."
        case .invalidDecision: "The model returned an unsupported action."
        case .guideOnly: "Guide mode only allows explanations and on-screen pointers."
        case .targetUnavailable: "The selected control is no longer available."
        case .inputFailed: "macOS could not create the requested input."
        case .appNotFound(let app): "Couldn’t find the installed app “\(app)”."
        case .runtimeOffline: "Check the provider connection in Settings → Models."
        case .modelUnavailable(let name): "Install the local vision model \(name) in Settings."
        case .runtime(let message), .voiceUnavailable(let message): message
        }
    }
}
