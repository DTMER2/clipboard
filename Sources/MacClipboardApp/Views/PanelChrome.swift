import AppKit
import QuartzCore
import SwiftUI

// Look and motion shared by the quick panel and the translation popup.

enum QuickPanelAppearance {
    static let cornerRadius: CGFloat = 40
    static let width: CGFloat = 520
    static let listHeight: CGFloat = 430
    static let toolbarHeight: CGFloat = 44
    static let spacing: CGFloat = 12
    static let contentPadding: CGFloat = 20
    static let height = listHeight + toolbarHeight + spacing
    static let transitionScale: CGFloat = 1.2
    static let dismissalScale: CGFloat = 1.2
    static let animationCanvasScale: CGFloat = 1.4
    static let appearanceDuration: TimeInterval = 0.12
    static let disappearanceDuration: TimeInterval = 0.14
}

struct QuickPanelSurface<SurfaceShape: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let shape: SurfaceShape
    var solidBackground: Color?

    func body(content: Content) -> some View {
        Group {
            if let solidBackground {
                content.background(solidBackground)
            } else if #available(macOS 26.0, *) {
                content.glassEffect(
                    .regular.tint(colorScheme == .dark ? .black.opacity(0.30) : .white.opacity(0.15)),
                    in: shape
                )
            } else {
                content.background(QuickPanelMaterial())
            }
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(0.24), radius: 12, y: 6)
    }
}

private struct QuickPanelMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Scale animation shared by the quick panel and the translation popup.
@MainActor
enum PanelScaleAnimation {
    static func animate(
        _ view: NSView, key: String, to scale: CGFloat,
        initialScale: CGFloat? = nil, duration: TimeInterval? = nil
    ) {
        guard let layer = view.layer else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let target = transform(for: reduceMotion ? 1 : scale, layer: layer)
        let current = initialScale.map { transform(for: reduceMotion ? 1 : $0, layer: layer) }
            ?? layer.presentation()?.transform ?? layer.transform
        layer.removeAnimation(forKey: key)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = target
        CATransaction.commit()
        guard !reduceMotion else { return }

        let animation: CABasicAnimation
        if let duration {
            // Dismiss without compressing a spring's overshoot into a few frames.
            animation = CABasicAnimation(keyPath: "transform")
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        } else {
            let spring = CASpringAnimation(keyPath: "transform")
            spring.mass = 1
            spring.stiffness = 400
            spring.damping = 28
            spring.duration = spring.settlingDuration
            animation = spring
        }
        animation.fromValue = NSValue(caTransform3D: current)
        animation.toValue = NSValue(caTransform3D: target)
        layer.add(animation, forKey: key)
    }

    private static func transform(for scale: CGFloat, layer: CALayer) -> CATransform3D {
        // Scale around the visual center without changing AppKit's layer anchor.
        let pivotX = layer.bounds.width * (0.5 - layer.anchorPoint.x)
        let pivotY = layer.bounds.height * (0.5 - layer.anchorPoint.y)
        var value = CATransform3DMakeTranslation(pivotX, pivotY, 0)
        value = CATransform3DScale(value, scale, scale, 1)
        return CATransform3DTranslate(value, -pivotX, -pivotY, 0)
    }
}
