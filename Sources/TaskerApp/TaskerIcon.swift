import AppKit

enum TaskerIcon {
    static func menuBarImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let ink = CGColor(gray: 0, alpha: 1)
            drawChecklist(in: context, check: ink, completed: ink, pending: ink)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Tasker"
        return image
    }

    // Draw in an 18 × 18 canvas with the origin at the top left.
    static func drawChecklist(in context: CGContext, check: CGColor, completed: CGColor, pending: CGColor) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)
        context.setLineJoin(.round)

        context.setStrokeColor(check)
        context.setLineWidth(1.8)
        context.move(to: CGPoint(x: 1.9, y: 5.6))
        context.addLine(to: CGPoint(x: 4.05, y: 7.75))
        context.addLine(to: CGPoint(x: 7.8, y: 3.6))
        context.strokePath()

        context.setLineWidth(1.65)
        context.setStrokeColor(completed)
        context.move(to: CGPoint(x: 10.6, y: 5.7))
        context.addLine(to: CGPoint(x: 16.2, y: 5.7))
        context.strokePath()

        context.setStrokeColor(pending)
        context.strokeEllipse(in: CGRect(x: 2.6, y: 10.75, width: 4.1, height: 4.1))
        context.move(to: CGPoint(x: 10.6, y: 12.8))
        context.addLine(to: CGPoint(x: 14.65, y: 12.8))
        context.strokePath()
    }
}
