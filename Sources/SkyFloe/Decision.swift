import Foundation
import CoreGraphics

enum SessionMode: String, CaseIterable, Identifiable {
    case guide = "Guide"
    case control = "Control"

    var id: Self { self }
}

struct Decision: Codable, Equatable {
    enum Action: String, Codable, CaseIterable {
        case click, point, type, key, scroll, open, wait, ask, finish
    }

    let action: Action
    let reason: String
    var target: Int?
    var x: Int?
    var y: Int?
    var text: String?

    func validate(in mode: SessionMode) throws {
        guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              reason.count <= 400 else { throw SkyFloeError.invalidDecision }
        if mode == .guide, ![.point, .finish, .ask, .wait].contains(action) {
            throw SkyFloeError.guideOnly
        }
        switch action {
        case .click, .point:
            if let target {
                guard target > 0 else { throw SkyFloeError.invalidDecision }
            } else {
                guard let x, let y,
                      (0...1000).contains(x), (0...1000).contains(y) else {
                    throw SkyFloeError.invalidDecision
                }
            }
        case .type, .open:
            guard let text, !text.isEmpty, text.count <= (action == .open ? 90 : 1500),
                  !text.unicodeScalars.contains(where: {
                      CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\t"
                  }) else { throw SkyFloeError.invalidDecision }
        case .key:
            guard let text, DesktopKey(rawValue: text.lowercased()) != nil else {
                throw SkyFloeError.invalidDecision
            }
        case .scroll:
            guard let text, ["up", "down", "left", "right"].contains(text),
                  let x, let y, (0...1000).contains(x), (0...1000).contains(y) else {
                throw SkyFloeError.invalidDecision
            }
        case .wait, .ask, .finish:
            break
        }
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

    var reviewDescription: String {
        switch action {
        case .type: "Type “\(text ?? "")” into the current field."
        case .key: "Press \(text ?? "") in the current app."
        case .open: "Open \(text ?? "the app")."
        case .scroll, .click, .point, .wait, .ask, .finish: reason
        }
    }
}

enum DesktopKey: String {
    case tab, escape, returnKey = "return", space, up, down, left, right
    case selectAll = "cmd+a", new = "cmd+n", save = "cmd+s", find = "cmd+f"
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
        case .selectAll, .new, .save, .find, .undo: .maskCommand
        case .nextTab: .maskControl
        default: []
        }
    }

    var needsReview: Bool {
        switch self {
        case .tab, .escape, .up, .down, .left, .right, .nextTab: false
        default: true
        }
    }
}

enum ActionReview: Equatable {
    case none
    case required(String)

    static func assess(
        _ decision: Decision, role: String?, label: String?, appID: String?, editable: Bool
    ) -> Self {
        let sensitiveApp = ["com.apple.Terminal", "com.googlecode.iterm2", "com.apple.systempreferences"]
            .contains(appID ?? "")
        let terms = #"\b(send|submit|post|publish|share|buy|purchase|pay|delete|erase|remove|trash|empty|replace|install|authorize|allow|grant|sign in|log ?in|run|execute|confirm|save)\b"#
        let sensitiveLabel = (label ?? "").range(of: terms, options: [.regularExpression, .caseInsensitive]) != nil

        switch decision.action {
        case .open:
            return .required("Switch from the current app to a different app.")
        case .click:
            if sensitiveApp || sensitiveLabel || label?.isEmpty != false {
                return .required("Review this click on your screen.")
            }
            // Web controls can assign any effect to an otherwise innocuous label.
            let knownNativeApps = ["com.apple.calculator", "com.apple.finder", "com.apple.TextEdit", "com.apple.Preview"]
            let knownRoles = ["AXButton", "AXTextField", "AXTextArea", "AXRadioButton", "AXCheckBox"]
            return knownNativeApps.contains(appID ?? "") && knownRoles.contains(role ?? "")
                ? .none : .required("Review this click on your screen.")
        case .type:
            return sensitiveApp || !editable || decision.text?.contains(where: \.isNewline) == true
                ? .required("Review the text and the focused field before typing.") : .none
        case .key:
            return sensitiveApp || decision.text.flatMap { DesktopKey(rawValue: $0.lowercased()) }?.needsReview != false
                ? .required("This key press can trigger an app action.") : .none
        case .point, .scroll, .wait, .ask, .finish:
            return .none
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
        case .runtimeOffline: "Start Ollama locally, then check the connection in Settings."
        case .modelUnavailable(let name): "Install the local vision model \(name) in Settings."
        case .runtime(let message), .voiceUnavailable(let message): message
        }
    }
}
