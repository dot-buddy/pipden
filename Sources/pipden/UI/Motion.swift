import AppKit

/// Smooth movement. Immediate on Macs with "Reduce motion" turned on.
@MainActor
enum Motion {
    /// For testing: slows things down to capture the middle.
    static var slow = 1.0

    static func run(_ seconds: Double = 0.2, _ body: () -> Void, done: (@MainActor () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : seconds * slow
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            c.allowsImplicitAnimation = true
            body()
        }, completionHandler: { MainActor.assumeIsolated { done?() } })
    }
}

extension NSView {
    /// Makes it float as if held.
    func floatShadow() {
        let s = NSShadow()
        s.shadowColor = .black.withAlphaComponent(0.25)
        s.shadowBlurRadius = 10
        s.shadowOffset = NSSize(width: 0, height: -3)
        shadow = s
    }
}
