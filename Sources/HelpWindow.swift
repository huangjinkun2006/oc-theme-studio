import AppKit

/// Scrollable replacement for the old NSAlert-based help sheet. The help text
/// is much longer than a modal alert can show, so it lives in a real window
/// with an NSScrollView and a styled attributed string.
final class HelpWindowController: NSWindowController {
    private let closeBtn = NSButton(title: L("知道了"), target: nil, action: nil)

    convenience init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 580),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = L("OC Theme Studio · 原生 Swift 版") + " " + AppUpdater.currentVersion
        w.minSize = NSSize(width: 520, height: 380)
        self.init(window: w)
        w.contentView = buildContent()
    }

    private func buildContent() -> NSView {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 580))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor

        let title = NSTextField(labelWithString:
            L("OC Theme Studio · 原生 Swift 版") + " " + AppUpdater.currentVersion)
        title.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
        title.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(title)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = false
        scroll.borderType = .bezelBorder
        scroll.drawsBackground = true

        let text = NSTextView()
        text.isEditable = false
        text.isSelectable = true
        text.font = NSFont.systemFont(ofSize: 12.5)
        text.textColor = .labelColor
        text.backgroundColor = .textBackgroundColor
        text.textContainerInset = NSSize(width: 16, height: 14)
        text.textContainer?.widthTracksTextView = true
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        scroll.documentView = text
        root.addSubview(scroll)

        closeBtn.bezelStyle = .rounded
        closeBtn.target = self
        closeBtn.action = #selector(closeWindow)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(closeBtn)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            title.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 14),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scroll.bottomAnchor.constraint(equalTo: closeBtn.topAnchor, constant: -14),

            closeBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            closeBtn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            closeBtn.widthAnchor.constraint(equalToConstant: 88),
        ])

        let body = NSMutableAttributedString()
        let headingFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let bodyFont = NSFont.systemFont(ofSize: 12.5)
        for (index, pair) in L10n.helpPairs().enumerated() {
            if index > 0 {
                body.append(NSAttributedString(string: "\n\n",
                    attributes: [.font: bodyFont]))
            }
            body.append(NSAttributedString(string: pair.0 + "\n",
                attributes: [.font: headingFont, .foregroundColor: NSColor.controlAccentColor]))
            body.append(NSAttributedString(string: pair.1,
                attributes: [.font: bodyFont, .foregroundColor: NSColor.labelColor]))
        }
        text.textStorage?.setAttributedString(body)
        text.layoutManager?.ensureLayout(for: text.textContainer!)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        text.scrollRangeToVisible(NSRange(location: 0, length: 0))
        return root
    }

    @objc private func closeWindow() { window?.close() }
}
