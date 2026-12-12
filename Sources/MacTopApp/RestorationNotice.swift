import AppKit

/// A brief, nonactivating failure notice; restoration remains the caller's responsibility.
@MainActor
final class RestorationNotice {
    private(set) var panel: RestorationNoticePanel?
    private(set) var expirationTimer: Timer?
    private var retryHandler: (() -> Void)?

    func show(retry: @escaping () -> Void) {
        dismiss()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let panel = RestorationNoticePanel()
        self.panel = panel
        retryHandler = retry
        panel.onRetry = { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { return }
            let retry = self.retryHandler
            self.dismiss()
            retry?()
        }
        panel.onDismiss = { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { return }
            self.dismiss()
        }
        let visible = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: visible.maxX - panel.frame.width - 16,
                                     y: visible.maxY - panel.frame.height - 16))
        panel.orderFrontRegardless()
        let timer = Timer(timeInterval: 10, repeats: false) { [weak self, weak panel] _ in
            // This timer is installed only on the main run loop.
            MainActor.assumeIsolated {
                guard let self, let panel, self.panel === panel else { return }
                self.dismiss()
            }
        }
        expirationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func dismiss() {
        expirationTimer?.invalidate()
        expirationTimer = nil
        retryHandler = nil
        panel?.onRetry = nil
        panel?.onDismiss = nil
        panel?.retryButton.target = nil
        panel?.dismissButton.target = nil
        panel?.close()
        panel = nil
    }
}

@MainActor
final class RestorationNoticePanel: NSPanel {
    let retryButton = NSButton(title: String(localized: "Retry"), target: nil, action: nil)
    let dismissButton = NSButton()
    fileprivate var onRetry: (() -> Void)?
    fileprivate var onDismiss: (() -> Void)?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 132),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        title = String(localized: "Couldn’t restore the layout")

        let surface = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        surface.material = .hudWindow
        surface.blendingMode = .behindWindow
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 16
        surface.layer?.masksToBounds = true
        surface.layer?.borderWidth = 0.5
        surface.layer?.borderColor = NSColor.separatorColor.cgColor
        contentView = surface

        let icon = NSImageView()
        icon.image = MacTopIcon.applicationImage ?? NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyDown
        icon.setAccessibilityElement(false)
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        let message = NSTextField(wrappingLabelWithString: String(localized: "Try again when your displays and desktops are ready."))
        message.font = .systemFont(ofSize: 12)
        message.textColor = .secondaryLabelColor
        message.maximumNumberOfLines = 2

        retryButton.bezelStyle = .rounded
        retryButton.controlSize = .small
        retryButton.target = self
        retryButton.action = #selector(retry)
        dismissButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: String(localized: "Dismiss"))
        dismissButton.bezelStyle = .accessoryBarAction
        dismissButton.isBordered = false
        dismissButton.contentTintColor = .secondaryLabelColor
        dismissButton.target = self
        dismissButton.action = #selector(dismissNotice)
        dismissButton.setAccessibilityLabel(String(localized: "Dismiss"))
        dismissButton.toolTip = String(localized: "Dismiss")

        for view in [icon, heading, message, retryButton, dismissButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            surface.addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 16),
            icon.topAnchor.constraint(equalTo: surface.topAnchor, constant: 18),
            icon.widthAnchor.constraint(equalToConstant: 40), icon.heightAnchor.constraint(equalToConstant: 40),
            heading.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            heading.topAnchor.constraint(equalTo: surface.topAnchor, constant: 18),
            heading.trailingAnchor.constraint(equalTo: dismissButton.leadingAnchor, constant: -8),
            message.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            message.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 5),
            message.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -20),
            retryButton.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            retryButton.topAnchor.constraint(equalTo: message.bottomAnchor, constant: 10),
            retryButton.bottomAnchor.constraint(lessThanOrEqualTo: surface.bottomAnchor, constant: -14),
            dismissButton.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -10),
            dismissButton.topAnchor.constraint(equalTo: surface.topAnchor, constant: 10),
            dismissButton.widthAnchor.constraint(equalToConstant: 24),
            dismissButton.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    @objc private func retry() { onRetry?() }
    @objc private func dismissNotice() { onDismiss?() }
}
