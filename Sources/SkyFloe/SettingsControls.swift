import AppKit

enum SettingsPane: String, CaseIterable {
    case general = "General", models = "Models", voice = "Voice", privacy = "Privacy", developer = "Developer"

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .models: "square.3.layers.3d"
        case .voice: "waveform"
        case .privacy: "lock"
        case .developer: "chevron.left.forwardslash.chevron.right"
        }
    }

    var tint: NSColor {
        switch self {
        case .general: .systemGray
        case .models: .systemBlue
        case .voice: .systemPurple
        case .privacy: .systemGreen
        case .developer: .systemIndigo
        }
    }

    var subtitle: String {
        switch self {
        case .general: "Choose how SkyFloe works alongside you."
        case .models: "Choose where SkyFloe thinks."
        case .voice: "Tune listening and live captions."
        case .privacy: "Manage what SkyFloe can see and control."
        case .developer: "Inspect requests, decisions and desktop actions."
        }
    }
}

@MainActor
final class SettingsButton: NSButton {
    private var handler: (() -> Void)?

    convenience init(_ title: String, primary: Bool = false, handler: @escaping () -> Void) {
        self.init(title: title, target: nil, action: nil)
        self.handler = handler
        target = self
        action = #selector(invoke)
        controlSize = .large
        bezelStyle = .rounded
        #if compiler(>=6.2)
        if #available(macOS 26, *) { bezelStyle = .glass }
        #endif
        if primary { bezelColor = .systemBlue }
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @objc private func invoke() { handler?() }
}

@MainActor
final class SettingsSwitch: NSSwitch {
    private var handler: ((Bool) -> Void)?

    convenience init(_ label: String, on: Bool, handler: @escaping (Bool) -> Void) {
        self.init(frame: .zero)
        self.handler = handler
        state = on ? .on : .off
        setAccessibilityLabel(label)
        target = self
        action = #selector(invoke)
    }

    @objc private func invoke() { handler?(state == .on) }
}

@MainActor
final class SettingsPicker: NSPopUpButton {
    private var handler: ((Int) -> Void)?

    convenience init(_ label: String, options: [String], selected: Int, handler: @escaping (Int) -> Void) {
        self.init(frame: .zero, pullsDown: false)
        self.handler = handler
        controlSize = .large
        for option in options { menu?.addItem(withTitle: option, action: nil, keyEquivalent: "") }
        selectItem(at: selected)
        setAccessibilityLabel(label)
        target = self
        action = #selector(invoke)
    }

    @objc private func invoke() { handler?(indexOfSelectedItem) }
}

@MainActor
enum Form {
    static func label(_ string: String, size: CGFloat = 14, weight: NSFont.Weight = .regular,
                      color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: string)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    static func caption(_ string: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: string)
        field.font = .systemFont(ofSize: 13)
        field.textColor = .secondaryLabelColor
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    static func symbol(_ name: String, color: NSColor, size: CGFloat = 17) -> NSImageView {
        let view = NSImageView()
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
        view.contentTintColor = color
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        view.setContentHuggingPriority(.required, for: .horizontal)
        return view
    }

    static func stack(_ views: [NSView], vertical: Bool = false, spacing: CGFloat = 10) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = vertical ? .vertical : .horizontal
        stack.alignment = vertical ? .leading : .centerY
        stack.spacing = spacing
        stack.detachesHiddenViews = true
        for view in views { stack.setVisibilityPriority(.mustHold, for: view) }
        return stack
    }

    static func space() -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        return spacer
    }

    static func row(_ title: String, _ controls: NSView..., height: CGFloat = 50) -> NSStackView {
        let content = title.isEmpty ? [space()] : [label(title), space()]
        return rowWithViews(content + controls, height: height)
    }

    static func rowWithViews(_ content: [NSView], height: CGFloat = 50) -> NSStackView {
        let row = stack(content)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: height).isActive = true
        return row
    }

    static func group(_ rows: NSView...) -> NSView { group(rows: rows) }

    static func group(rows: [NSView]) -> NSView {
        let box = SettingsGroup()
        let column = stack([], vertical: true, spacing: 0)
        box.addSubview(column)
        column.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 16),
            column.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -16),
            column.topAnchor.constraint(equalTo: box.topAnchor, constant: 2),
            column.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -2)
        ])
        for (index, row) in rows.enumerated() {
            if index > 0 {
                let separator = NSBox()
                separator.boxType = .separator
                column.addArrangedSubview(separator)
                separator.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            }
            column.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        return box
    }

    static func field(_ field: NSTextField, title: String, value: String, placeholder: String, width: CGFloat) {
        field.controlSize = .large
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = placeholder
        field.stringValue = value
        field.setAccessibilityLabel(title)
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
    }
}

private final class SettingsGroup: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 13, yRadius: 13)
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        NSColor.white.withAlphaComponent(dark ? 0.052 : 0.8).setFill()
        path.fill()
        NSColor.separatorColor.withAlphaComponent(dark ? 0.19 : 0.14).setStroke()
        path.stroke()
    }
}

/// A static icon drawn at display resolution, with a soft colored reflection.
final class SettingsEmblem: NSView {
    var pane = SettingsPane.models { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let radius = min(40, bounds.height * 0.37)
        let tile = NSRect(x: bounds.midX - radius, y: bounds.midY - radius, width: radius * 2, height: radius * 2)
        let path = NSBezierPath(roundedRect: tile, xRadius: radius / 2, yRadius: radius / 2)
        let tint = pane == .models ? NSColor(srgbRed: 0.19, green: 0.39, blue: 1, alpha: 1) : pane.tint
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            let glow = NSGradient(starting: tint.withAlphaComponent(0.35), ending: tint.withAlphaComponent(0))
            let center = NSPoint(x: bounds.midX, y: bounds.midY)
            NSGraphicsContext.saveGraphicsState()
            let scale = NSAffineTransform()
            scale.translateX(by: center.x, yBy: center.y)
            scale.scaleX(by: 2, yBy: 1)
            scale.concat()
            glow?.draw(fromCenter: .zero, radius: 0, toCenter: .zero, radius: bounds.height / 2, options: [])
            NSGraphicsContext.restoreGraphicsState()
        }
        let start = tint.blended(withFraction: 0.25, of: .white) ?? tint
        let end = pane == .models ? NSColor(srgbRed: 0.29, green: 0.22, blue: 1, alpha: 1) : (tint.blended(withFraction: 0.67, of: .systemIndigo) ?? .systemIndigo)
        NSGradient(colors: [start, tint, end])?.draw(in: path, angle: -50)
        NSColor.white.withAlphaComponent(0.44).setStroke()
        path.lineWidth = 1.25
        path.stroke()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGradient(starting: NSColor.white.withAlphaComponent(0.3), ending: .clear)?
            .draw(in: NSRect(x: tile.minX, y: tile.maxY - 10, width: tile.width, height: 10), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class SettingsBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let color = dark ? NSColor(srgbRed: 0.089, green: 0.099, blue: 0.142, alpha: 1) :
                           NSColor(srgbRed: 0.955, green: 0.962, blue: 0.98, alpha: 1)
        color.setFill()
        dirtyRect.fill()
    }
}
