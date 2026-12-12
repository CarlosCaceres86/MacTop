import AppKit
import QuartzCore

/// Native, opaque artwork: no restoration work or input handling lives in the veil.
@MainActor
final class RestorationOverlayView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private(set) var illustration = RestorationOverlayIllustrationView(frame: .zero)
    private var phase: LayoutCoordinator.RestorationPhase?
    private var activity: RestorationActivity?
    private var profileName = ""

    override var isOpaque: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        titleLabel.font = .systemFont(ofSize: 23, weight: .semibold)
        titleLabel.textColor = NSColor(srgbRed: 0.965, green: 0.984, blue: 0.984, alpha: 1)
        detailLabel.font = .systemFont(ofSize: 16)
        detailLabel.textColor = NSColor(srgbRed: 0.69, green: 0.80, blue: 0.82, alpha: 1)
        for label in [titleLabel, detailLabel] {
            label.alignment = .center
            label.maximumNumberOfLines = 2
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
        }
        illustration.translatesAutoresizingMaskIntoConstraints = false
        addSubview(illustration)
        NSLayoutConstraint.activate([
            illustration.widthAnchor.constraint(equalToConstant: 244),
            illustration.heightAnchor.constraint(equalToConstant: 112),
            illustration.centerXAnchor.constraint(equalTo: centerXAnchor),
            illustration.bottomAnchor.constraint(equalTo: centerYAnchor, constant: 16),
            titleLabel.topAnchor.constraint(equalTo: illustration.bottomAnchor, constant: 26),
            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            titleLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 7),
            detailLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            detailLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48)
        ])
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(motionPreferenceChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    deinit { NSWorkspace.shared.notificationCenter.removeObserver(self) }

    override func draw(_ dirtyRect: NSRect) {
        NSGradient(colorsAndLocations:
            (NSColor(srgbRed: 0.086, green: 0.239, blue: 0.255, alpha: 1), 0),
            (NSColor(srgbRed: 0.063, green: 0.161, blue: 0.20, alpha: 1), 0.47),
            (NSColor(srgbRed: 0.059, green: 0.114, blue: 0.161, alpha: 1), 1))?
            .draw(in: bounds, relativeCenterPosition: NSPoint(x: 0, y: 0.14))
    }

    func update(phase: LayoutCoordinator.RestorationPhase, profileName: String, activity: RestorationActivity?) {
        let changed = self.phase != phase || self.activity != activity || self.profileName != profileName
        self.phase = phase
        self.activity = activity
        self.profileName = profileName
        guard changed else { return }
        switch activity {
        case .move, .create: titleLabel.stringValue = String(localized: "Recovering desktops")
        case .windows: titleLabel.stringValue = String(localized: "Placing windows")
        case .verify: titleLabel.stringValue = String(localized: "Verifying layout")
        case nil:
            switch phase {
            case .recoveringDesktops: titleLabel.stringValue = String(localized: "Recovering desktops")
            case .placingWindows: titleLabel.stringValue = String(localized: "Placing windows")
            case .verifying: titleLabel.stringValue = String(localized: "Verifying layout")
            }
        }
        switch activity {
        case let .move(_, _, _, display, position, _):
            detailLabel.stringValue = String(localized: "\(display) · Position \(position)")
        case let .create(_, display): detailLabel.stringValue = String(localized: "\(display) · Creating a desktop")
        case let .windows(_, display): detailLabel.stringValue = display
        case .verify, nil: detailLabel.stringValue = profileName
        }
        let description = "\(titleLabel.stringValue). \(detailLabel.stringValue)"
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(description)
        setAccessibilityChildren([])
        illustration.update(phase: phase, activity: activity,
                            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    @objc private func motionPreferenceChanged() {
        guard let phase else { return }
        illustration.update(phase: phase, activity: activity,
                            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

@MainActor
final class RestorationOverlayIllustrationView: NSView {
    private let artwork = CALayer()
    private var lastPhase: LayoutCoordinator.RestorationPhase?
    private var lastActivity: RestorationActivity?
    private var lastReduceMotion: Bool?
    private(set) var renderCount = 0
    private(set) var displayedPositions: [Int] = []
    private(set) var highlightedPosition: Int?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(artwork)
        artwork.frame = CGRect(x: 0, y: 0, width: 244, height: 112)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    func update(phase: LayoutCoordinator.RestorationPhase, activity: RestorationActivity?, reduceMotion: Bool) {
        // Inventory phases can change during one action; keep its animation continuous.
        guard activity != lastActivity || reduceMotion != lastReduceMotion || (activity == nil && phase != lastPhase) else { return }
        let transition = lastPhase != nil && !reduceMotion
        lastPhase = phase
        lastActivity = activity
        lastReduceMotion = reduceMotion
        renderCount += 1
        displayedPositions = []
        highlightedPosition = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        artwork.removeAllAnimations()
        artwork.sublayers = []

        let builtInPresent = NSScreen.screens.contains { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(number.uint32Value) != 0
        }
        var sourceBuiltIn = builtInPresent
        var targetBuiltIn = !NSScreen.screens.contains { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(number.uint32Value) == 0
        }
        var sameDisplay = NSScreen.screens.count < 2
        switch activity {
        case let .move(source, target, same, _, _, _):
            sourceBuiltIn = source; targetBuiltIn = target; sameDisplay = same
        case let .create(builtIn, _), let .windows(builtIn, _):
            targetBuiltIn = builtIn
            sourceBuiltIn = builtInPresent && !builtIn
            sameDisplay = NSScreen.screens.count < 2
        case .verify, nil: break
        }
        let targetScreen: CGRect
        let sourceScreen: CGRect
        if sameDisplay {
            targetScreen = device(builtIn: targetBuiltIn, at: CGPoint(x: targetBuiltIn ? 77 : 57, y: targetBuiltIn ? 30 : 10))
            sourceScreen = targetScreen
        } else {
            sourceScreen = device(builtIn: sourceBuiltIn, at: CGPoint(x: 4, y: sourceBuiltIn ? 45 : 28), compact: !sourceBuiltIn)
            targetScreen = device(builtIn: targetBuiltIn, at: CGPoint(x: targetBuiltIn ? 150 : 115, y: targetBuiltIn ? 39 : 4))
        }

        switch activity {
        case let .move(_, _, _, _, position, count):
            let actualCount = max(1, count, position)
            let destination = min(max(1, position), actualCount)
            let visible = min(actualCount, 5)
            let first = min(max(1, destination - visible / 2), actualCount - visible + 1)
            displayedPositions = Array(first..<(first + visible))
            highlightedPosition = destination
            let gap: CGFloat = visible > 3 ? 4 : 6
            let tileWidth = min(27, (targetScreen.width - 14 - CGFloat(visible - 1) * gap) / CGFloat(visible))
            let tileHeight = min(21, tileWidth * 0.8)
            let start = targetScreen.midX - (CGFloat(visible) * tileWidth + CGFloat(visible - 1) * gap) / 2
            var endpoint = CGPoint(x: targetScreen.midX, y: targetScreen.midY)
            for (index, number) in displayedPositions.enumerated() {
                let active = number == destination
                let rect = CGRect(x: start + CGFloat(index) * (tileWidth + gap),
                                  y: targetScreen.midY - tileHeight / 2 - (active ? 3 : 0), width: tileWidth, height: tileHeight)
                let tile = rounded(rect, radius: 4, fill: active ? mint : color(0.055, 0.21, 0.25, 0.55),
                                   border: active ? color(0.94, 1, 0.97) : color(0.91, 1, 1, 0.55), width: active ? 2 : 1)
                if active { glow(tile, opacity: 0.6, radius: 9); endpoint = CGPoint(x: rect.midX, y: rect.midY) }
                if actualCount > 5 { numberLabel(number, in: rect, active: active) }
            }
            let startPoint = sameDisplay
                ? CGPoint(x: targetScreen.minX + 13, y: targetScreen.maxY - 9)
                : CGPoint(x: sourceScreen.midX, y: sourceScreen.midY)
            traveler(from: startPoint, to: endpoint, reduceMotion: reduceMotion)
        case .create:
            let tile = rounded(CGRect(x: targetScreen.midX - 14, y: targetScreen.midY - 11, width: 28, height: 22),
                               radius: 4, fill: mint, border: .white, width: 1)
            plus(in: tile.frame)
            if !reduceMotion { pulse(tile) }
        case .windows:
            for index in (0...2).reversed() {
                let offset = CGFloat(index) * -5
                let rect = CGRect(x: targetScreen.midX - 23 + offset, y: targetScreen.midY - 14 + offset, width: 46, height: 29)
                let window = rounded(rect, radius: 4, fill: color(0.80, 1, 0.92, index == 0 ? 0.72 : 0.25),
                                     border: color(0.86, 1, 0.96, 0.95), width: 1)
                if index == 0 && !reduceMotion { pulse(window) }
            }
        case .verify:
            verification(in: targetScreen, reduceMotion: reduceMotion)
        case nil:
            if phase == .verifying {
                verification(in: targetScreen, reduceMotion: reduceMotion)
            }
        }
        CATransaction.commit()
        if transition {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.22
            artwork.add(fade, forKey: "activityTransition")
        }
    }

    private var mint: NSColor { color(0.74, 1, 0.90) }

    private func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    @discardableResult
    private func rounded(_ rect: CGRect, radius: CGFloat, fill: NSColor, border: NSColor? = nil, width: CGFloat = 0) -> CALayer {
        let shape = CALayer()
        shape.frame = rect
        shape.cornerRadius = radius
        shape.backgroundColor = fill.cgColor
        shape.borderColor = border?.cgColor
        shape.borderWidth = width
        shape.contentsScale = window?.backingScaleFactor ?? 2
        artwork.addSublayer(shape)
        return shape
    }

    /// The glass rect is the only geometry callers need for desktops, windows and verification.
    private func device(builtIn: Bool, at origin: CGPoint, compact: Bool = false) -> CGRect {
        let size = builtIn ? CGSize(width: 90, height: 61) : (compact ? CGSize(width: 96, height: 65) : CGSize(width: 129, height: 85))
        let rect = CGRect(origin: origin, size: size)
        _ = rounded(rect, radius: builtIn ? 7 : 9, fill: color(0.09, 0.17, 0.20), border: color(0.73, 0.84, 0.86), width: 2)
        let glass = rect.insetBy(dx: 6, dy: 6)
        let screen = rounded(glass, radius: 2, fill: color(0.03, 0.43, 0.38))
        screen.masksToBounds = true
        let gradient = CAGradientLayer()
        gradient.frame = CGRect(origin: .zero, size: glass.size)
        gradient.colors = builtIn
            ? [color(0.22, 0.34, 0.42).cgColor, color(0.14, 0.23, 0.30).cgColor]
            : [color(0.07, 0.38, 0.39).cgColor, color(0.03, 0.53, 0.40).cgColor, color(0.22, 0.73, 0.51).cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        screen.addSublayer(gradient)
        for (index, opacity) in [0.25, 0.19].enumerated() {
            let wave = CAShapeLayer()
            let path = CGMutablePath()
            let h = glass.height, w = glass.width
            path.move(to: CGPoint(x: -10, y: h + 5))
            path.addCurve(to: CGPoint(x: w + 12, y: h * (index == 0 ? 0.16 : 0.48)),
                          control1: CGPoint(x: w * 0.35, y: h * 0.23), control2: CGPoint(x: w * 0.6, y: h * 0.48))
            path.addLine(to: CGPoint(x: w + 12, y: h + 6)); path.closeSubpath()
            wave.path = path
            wave.fillColor = (builtIn ? color(0.65, 0.81, 0.88, opacity) : color(0.55, 1, 0.79, opacity)).cgColor
            screen.addSublayer(wave)
        }
        if builtIn {
            _ = rounded(CGRect(x: rect.minX - 6, y: rect.maxY - 1, width: rect.width + 12, height: 6),
                        radius: 3, fill: color(0.68, 0.79, 0.82))
        } else {
            _ = rounded(CGRect(x: rect.midX - 9, y: rect.maxY, width: 18, height: 17), radius: 0, fill: color(0.54, 0.67, 0.70))
            _ = rounded(CGRect(x: rect.midX - 23, y: rect.maxY + 17, width: 46, height: 4), radius: 2, fill: color(0.75, 0.84, 0.85))
        }
        return glass
    }

    private func traveler(from start: CGPoint, to end: CGPoint, reduceMotion: Bool) {
        let tile = rounded(CGRect(x: 0, y: 0, width: 26, height: 19), radius: 4, fill: mint, border: color(0.81, 1, 0.94), width: 1)
        tile.position = CGPoint(x: start.x + (end.x - start.x) * 0.53, y: start.y + (end.y - start.y) * 0.53)
        glow(tile, opacity: 0.55, radius: 10)
        let header = CALayer()
        header.frame = CGRect(x: 0, y: 4, width: 26, height: 1)
        header.backgroundColor = color(0.03, 0.39, 0.32, 0.3).cgColor
        tile.addSublayer(header)
        guard !reduceMotion else { return }
        let travel = CAKeyframeAnimation(keyPath: "position")
        travel.values = [NSValue(point: start), NSValue(point: CGPoint(x: (start.x + end.x) / 2, y: min(start.y, end.y) - 7)), NSValue(point: end)]
        travel.keyTimes = [0, 0.55, 1]
        travel.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0, 1, 1, 0]
        opacity.keyTimes = [0, 0.12, 0.80, 1]
        let group = CAAnimationGroup()
        group.animations = [travel, opacity]
        group.duration = 1.45
        group.repeatCount = .infinity
        tile.add(group, forKey: "desktopTravel")
    }

    private func glow(_ layer: CALayer, opacity: Float, radius: CGFloat) {
        layer.shadowColor = color(0.39, 1, 0.77).cgColor
        layer.shadowOpacity = opacity
        layer.shadowRadius = radius
        layer.shadowOffset = .zero
    }

    private func pulse(_ layer: CALayer) {
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.6; pulse.toValue = 1
        pulse.duration = 0.8; pulse.autoreverses = true; pulse.repeatCount = .infinity
        layer.add(pulse, forKey: "working")
    }

    private func plus(in rect: CGRect) {
        let shape = CAShapeLayer()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.midX - 6, y: rect.midY)); path.addLine(to: CGPoint(x: rect.midX + 6, y: rect.midY))
        path.move(to: CGPoint(x: rect.midX, y: rect.midY - 6)); path.addLine(to: CGPoint(x: rect.midX, y: rect.midY + 6))
        shape.path = path; shape.strokeColor = color(0.05, 0.30, 0.25).cgColor
        shape.fillColor = nil; shape.lineWidth = 2; shape.lineCap = .round; shape.lineJoin = .round
        artwork.addSublayer(shape)
    }

    private func verification(in screen: CGRect, reduceMotion: Bool) {
        let glass = CAShapeLayer()
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: screen.midX - 12, y: screen.midY - 13, width: 20, height: 20))
        path.move(to: CGPoint(x: screen.midX + 5, y: screen.midY + 4))
        path.addLine(to: CGPoint(x: screen.midX + 13, y: screen.midY + 12))
        glass.path = path
        glass.strokeColor = mint.cgColor
        glass.fillColor = color(0.06, 0.32, 0.29, 0.3).cgColor
        glass.lineWidth = 3
        glass.lineCap = .round
        artwork.addSublayer(glass)
        if !reduceMotion { pulse(glass) }
    }

    private func numberLabel(_ number: Int, in rect: CGRect, active: Bool) {
        let label = CATextLayer()
        label.frame = rect.insetBy(dx: 0, dy: 2)
        label.string = String(number)
        label.fontSize = 8
        label.alignmentMode = .center
        label.foregroundColor = (active ? color(0.04, 0.29, 0.24) : mint).cgColor
        label.contentsScale = window?.backingScaleFactor ?? 2
        artwork.addSublayer(label)
    }
}
