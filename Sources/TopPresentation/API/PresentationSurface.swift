import SwiftUI
import UIKit

// MARK: - Surface and background effects

/// An optional background for the presented content. Styling is owned by the caller.
@MainActor
public enum PresentationSurface {
    /// Draws no container surface or container shadow. Presented content is responsible
    /// for any local backgrounds it needs.
    case none
    /// A caller-provided UIKit effect, rendered in the presentation container.
    case visualEffect(UIVisualEffect)
    /// A UIKit material blur, optionally washed with a SwiftUI tint.
    case material(style: UIBlurEffect.Style, tint: Color?)
    /// An opaque or translucent SwiftUI color surface.
    case color(Color)
    /// A completely custom, type-erased SwiftUI surface.
    case custom(AnyView)
    /// A custom surface with an explicit opaque replacement for Reduce Transparency.
    case customWithReducedTransparencyFallback(surface: AnyView, fallback: AnyView)

    /// Creates a material surface without requiring the caller to spell the case labels.
    public static func material(
        _ style: UIBlurEffect.Style = .systemMaterial,
        tint: Color? = nil
    ) -> PresentationSurface {
        .material(style: style, tint: tint)
    }

    /// Type-erases a custom SwiftUI presentation surface.
    public static func custom<Content: View>(
        @ViewBuilder _ content: () -> Content
    ) -> PresentationSurface {
        .custom(AnyView(content()))
    }

    /// Type-erases a custom surface and its Reduce Transparency replacement.
    public static func custom<Content: View, Fallback: View>(
        @ViewBuilder _ content: () -> Content,
        @ViewBuilder reducedTransparencyFallback: () -> Fallback
    ) -> PresentationSurface {
        .customWithReducedTransparencyFallback(
            surface: AnyView(content()),
            fallback: AnyView(reducedTransparencyFallback())
        )
    }

    var drawsContainerBackground: Bool {
        if case .none = self {
            return false
        }
        return true
    }
}

/// Parameters for a uniform blur behind the presented presentation.
public nonisolated struct PresentationBlurConfiguration: Equatable {
    public var style: UIBlurEffect.Style
    /// A value from zero (clear) through one (the material's normal strength).
    public var intensity: CGFloat
    /// An optional black scrim composited with the blur, from zero through one.
    public var dimOpacity: CGFloat

    public init(
        style: UIBlurEffect.Style = .systemUltraThinMaterial,
        intensity: CGFloat = 0.9,
        dimOpacity: CGFloat = 0.08
    ) {
        self.style = style
        self.intensity = intensity
        self.dimOpacity = dimOpacity
        self = normalized
    }

    /// A finite copy safe to pass to UIKit after callers mutate public properties.
    var normalized: PresentationBlurConfiguration {
        var copy = self
        copy.intensity = intensity.finiteClamped(to: 0 ... 1, fallback: 0.9)
        copy.dimOpacity = dimOpacity.finiteClamped(to: 0 ... 1, fallback: 0.08)
        return copy
    }
}

/// Parameters for blur that is strongest near the presentation and falls off with distance.
public nonisolated struct PresentationProgressiveBlurConfiguration: Equatable {
    /// The preferred peak blur radius, normalized to `0...24` and used to map the
    /// perceived material strength (`24` is the full supported material strength).
    /// UIKit has no public live variable-radius backdrop filter, so the presenter applies
    /// a radial opacity mask to a supported material blur.
    public var maximumBlurRadius: CGFloat
    /// A black scrim opacity applied beneath the progressive blur.
    public var dimOpacity: CGFloat
    /// Multiplies the presentation's largest dimension to determine the blur's radial reach.
    public var radiusScale: CGFloat

    public init(
        maximumBlurRadius: CGFloat = 20,
        dimOpacity: CGFloat = 0.08,
        radiusScale: CGFloat = 1.75
    ) {
        self.maximumBlurRadius = maximumBlurRadius
        self.dimOpacity = dimOpacity
        self.radiusScale = radiusScale
        self = normalized
    }

    /// A finite copy safe to pass to UIKit after callers mutate public properties.
    var normalized: PresentationProgressiveBlurConfiguration {
        var copy = self
        copy.maximumBlurRadius = maximumBlurRadius.finiteClamped(
            to: 0 ... PresentationNormalization.maximumBlurRadius,
            fallback: 20
        )
        copy.dimOpacity = dimOpacity.finiteClamped(to: 0 ... 1, fallback: 0.08)
        copy.radiusScale = radiusScale.finiteClamped(
            to: PresentationNormalization.blurRadiusScaleRange,
            fallback: 1.75
        )
        return copy
    }
}

/// The treatment applied to all content behind a presentation.
public nonisolated enum PresentationBackgroundEffect: Equatable {
    case none
    /// Applies only a black scrim. Opacity is interpreted in the zero-to-one range.
    case dim(opacity: CGFloat)
    /// Applies a uniform material blur and optional dimming.
    case blur(PresentationBlurConfiguration)
    /// Applies blur that radiates outward from the presentation and gradually becomes clear.
    case progressiveBlur(PresentationProgressiveBlurConfiguration)

    /// Creates a uniform blur with concise call-site syntax, such as `.blur()`.
    public static func blur(
        style: UIBlurEffect.Style = .systemUltraThinMaterial,
        intensity: CGFloat = 0.9,
        dimOpacity: CGFloat = 0.08
    ) -> PresentationBackgroundEffect {
        .blur(
            PresentationBlurConfiguration(
                style: style,
                intensity: intensity,
                dimOpacity: dimOpacity
            )
        )
    }

    /// Creates a radial progressive blur with concise call-site syntax.
    public static func progressiveBlur(
        maximumRadius: CGFloat = 20,
        dimOpacity: CGFloat = 0.08,
        radiusScale: CGFloat = 1.75
    ) -> PresentationBackgroundEffect {
        .progressiveBlur(
            PresentationProgressiveBlurConfiguration(
                maximumBlurRadius: maximumRadius,
                dimOpacity: dimOpacity,
                radiusScale: radiusScale
            )
        )
    }

    /// A finite copy safe to render after callers mutate a nested configuration.
    var normalized: PresentationBackgroundEffect {
        switch self {
        case .none:
            .none
        case let .dim(opacity):
            .dim(opacity: opacity.finiteClamped(to: 0 ... 1, fallback: 0))
        case let .blur(configuration):
            .blur(configuration.normalized)
        case let .progressiveBlur(configuration):
            .progressiveBlur(configuration.normalized)
        }
    }
}
