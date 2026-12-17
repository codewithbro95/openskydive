import AppKit

/// The overlay uses the same top-left coordinate system as the vision model.
@MainActor
final class SketchView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(_ sketch: Sketch, size: CGSize, scale: CGFloat) {
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        setAccessibilityLabel(sketch.caption)
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let now = CACurrentMediaTime()
        let duration = min(0.35, 2.4 / Double(max(1, sketch.marks.count)))
        for (index, mark) in sketch.marks.enumerated() {
            let time = now + duration * Double(index)
            let color: NSColor
            switch mark.color {
            case .blue: color = NSColor(srgbRed: 0.25, green: 0.65, blue: 1, alpha: 1)
            case .mint: color = .systemMint
            case .pink: color = .systemPink
            case .gold: color = .systemYellow
            case .white: color = .white
            }
            let points = stride(from: 0, to: mark.points.count, by: 2).map { offset in
                CGPoint(x: CGFloat(mark.points[offset]) * size.width / 1000,
                        y: CGFloat(mark.points[offset + 1]) * size.height / 1000)
            }
            guard let start = points.first, let end = points.last else { continue }
            let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                              width: abs(end.x - start.x), height: abs(end.y - start.y))
            let path = CGMutablePath()
            switch mark.shape {
            case .box:
                let corner = min(14, rect.width / 4, rect.height / 4)
                path.addRoundedRect(in: rect, cornerWidth: corner, cornerHeight: corner)
            case .ellipse: path.addEllipse(in: rect)
            case .path, .line, .arrow:
                path.addLines(between: points)
                if mark.shape == .arrow {
                    let angle = atan2(end.y - start.y, end.x - start.x)
                    for turn in [-0.48, 0.48] {
                        path.move(to: end)
                        path.addLine(to: CGPoint(x: end.x - 18 * cos(angle + turn), y: end.y - 18 * sin(angle + turn)))
                    }
                }
            case .curve:
                guard points.count == 4 else { continue }
                path.move(to: start)
                path.addCurve(to: end, control1: points[1], control2: points[2])
            case .label:
                let label = NSTextField(labelWithString: mark.text)
                label.font = .systemFont(ofSize: 17, weight: .semibold)
                label.textColor = .white
                label.lineBreakMode = .byTruncatingTail
                label.alignment = .center
                let width = min(size.width - 12, label.intrinsicContentSize.width + 26)
                let x = min(max(6, start.x - width / 2), size.width - width - 6)
                let y = min(max(6, start.y - 18), size.height - 42)
                let pill = NSView(frame: CGRect(x: x, y: y, width: width, height: 36))
                pill.wantsLayer = true
                pill.layer?.cornerRadius = 12
                pill.layer?.borderWidth = 1.5
                pill.layer?.borderColor = color.cgColor
                pill.layer?.backgroundColor = NSColor(white: 0.07, alpha: 0.96).cgColor
                label.frame = pill.bounds.insetBy(dx: 8, dy: 7)
                pill.addSubview(label)
                addSubview(pill)
                if animate { reveal(pill.layer, key: "opacity", start: time, duration: 0.15) }
                continue
            }
            for outline in [true, false] {
                let stroke = CAShapeLayer()
                stroke.path = path
                stroke.frame = bounds
                stroke.contentsScale = scale
                stroke.lineCap = .round
                stroke.lineJoin = .round
                stroke.lineWidth = outline ? 7 : 3.8
                stroke.strokeColor = outline ? NSColor.black.withAlphaComponent(0.76).cgColor : color.cgColor
                stroke.fillColor = nil
                layer?.addSublayer(stroke)
                if animate { reveal(stroke, key: "strokeEnd", start: time, duration: duration) }
            }
        }
    }

    private func reveal(_ layer: CALayer?, key: String, start: CFTimeInterval, duration: Double) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = 0
        animation.toValue = 1
        animation.beginTime = start
        animation.duration = duration
        animation.fillMode = .backwards
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(animation, forKey: key)
    }

    required init?(coder: NSCoder) { fatalError() }
}
