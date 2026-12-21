import AppKit
import QuicklyKit

/// Words as they're heard, on one line that slides left to keep the newest
/// ones in view, the way the field does while typing. An edge with more
/// text past it fades out.
///
/// It draws the line itself. A label wraps styled text and hides the rest,
/// and leaves gaps when it's moved.
final class DictationPreview: NSView {
    private static let fadeWidth: CGFloat = 28
    /// Where the field editor starts its text, as in `QueryPrompt`.
    private static let inset: CGFloat = 3
    private static let slideTime = 0.28

    private var line = NSAttributedString()
    private var lineSize = NSSize.zero
    private let fade = CAGradientLayer()
    private var offset: CGFloat = 0
    private var slide: (from: CGFloat, to: CGFloat, began: CFTimeInterval)?
    private var link: CADisplayLink?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        isHidden = true
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.mask = fade
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func clear() {
        isHidden = true
        line = NSAttributedString()
        setAccessibilityValue(nil)
        stop()
        offset = 0
    }

    /// - Parameter end: the UTF-16 offset where the spoken words stop.
    func show(_ text: NSAttributedString, through end: Int) {
        let starting = isHidden
        isHidden = false
        line = text
        lineSize = text.size()
        setAccessibilityValue(text.string)
        let spoken = text.attributedSubstring(from: NSRange(location: 0, length: min(end, text.length))).size().width + Self.inset
        // Words after the insertion point fade at the right edge, so the
        // spoken ones have to stop short of it.
        let margin = end < text.length ? Self.fadeWidth + 12 : 12
        let target = CGFloat(DictatedQuery.scroll(spoken: spoken, visible: bounds.width, margin: margin)).rounded()
        if starting || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stop()
            offset = target
        } else if target != slide?.to ?? offset {
            slide = (offset, target, CACurrentMediaTime())
            if link == nil {
                let link = displayLink(target: self, selector: #selector(frame(_:)))
                link.add(to: .main, forMode: .common)
                self.link = link
            }
        }
        redraw()
    }

    private func stop() {
        link?.invalidate()
        link = nil
        slide = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        guard let slide, window?.isVisible == true else { return stop() }
        let progress = min(1, max(0, (link.targetTimestamp - slide.began) / Self.slideTime))
        offset = slide.from + (slide.to - slide.from) * (1 - pow(1 - progress, 3))
        if progress == 1 { stop() }
        redraw()
    }

    private func redraw() {
        needsDisplay = true
        let edge = Double(Self.fadeWidth / max(bounds.width, 1))
        // Ease the fades in with the text that goes under them.
        func alpha(_ hidden: CGFloat) -> CGColor {
            NSColor.black.withAlphaComponent(1 - min(1, max(0, hidden / Self.fadeWidth))).cgColor
        }
        let opaque = NSColor.black.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        fade.colors = [alpha(offset), opaque, opaque, alpha(Self.inset + lineSize.width - offset - bounds.width)]
        fade.locations = [0, NSNumber(value: edge), NSNumber(value: 1 - edge), 1]
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        line.draw(at: NSPoint(x: Self.inset - offset, y: ((bounds.height - lineSize.height) / 2).rounded()))
    }
}
