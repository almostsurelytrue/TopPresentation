import SwiftUI
import UIKit

/// Expansion and collapse feedback for an arbitrary presentation.
public nonisolated struct PresentationHaptics: Hashable, Sendable {
    public var presentation: PresentationHapticFeedback
    public var dismissal: PresentationHapticFeedback

    public init(
        presentation: PresentationHapticFeedback = .impact(
            style: .light,
            intensity: 0.7
        ),
        dismissal: PresentationHapticFeedback = .impact(
            style: .soft,
            intensity: 0.55
        )
    ) {
        self.presentation = presentation.normalized
        self.dismissal = dismissal.normalized
    }

    public static let subtle = PresentationHaptics()
    public static let none = PresentationHaptics(
        presentation: .none,
        dismissal: .none
    )

    var normalized: PresentationHaptics {
        PresentationHaptics(presentation: presentation, dismissal: dismissal)
    }
}

/// Size and safe-area constraints for arbitrary presented content.
public nonisolated struct PresentationLayout {
    public var preferredWidth: CGFloat
    public var maximumWidth: CGFloat
    public var maximumHeight: CGFloat?
    public var minimumHeight: CGFloat
    public var cornerRadius: CGFloat
    public var screenEdgeInsets: EdgeInsets

    public init(
        preferredWidth: CGFloat = 280,
        maximumWidth: CGFloat = 360,
        maximumHeight: CGFloat? = nil,
        minimumHeight: CGFloat = 44,
        cornerRadius: CGFloat = 24,
        screenEdgeInsets: EdgeInsets = EdgeInsets(
            top: 12,
            leading: 12,
            bottom: 12,
            trailing: 12
        )
    ) {
        self.preferredWidth = preferredWidth
        self.maximumWidth = maximumWidth
        self.maximumHeight = maximumHeight
        self.minimumHeight = minimumHeight
        self.cornerRadius = cornerRadius
        self.screenEdgeInsets = screenEdgeInsets
    }

    /// A finite, HIG-safe copy used after callers mutate public properties.
    @_spi(PresentationInternals)
    public var normalized: PresentationLayout {
        var copy = self
        let normalizedMaximumWidth = maximumWidth.finiteClamped(
            to: PresentationNormalization.minimumInteractiveLength ... PresentationNormalization.maximumLayoutDimension,
            fallback: 360
        )
        copy.maximumWidth = normalizedMaximumWidth
        copy.preferredWidth = preferredWidth.finiteClamped(
            to: PresentationNormalization.minimumInteractiveLength ... normalizedMaximumWidth,
            fallback: min(280, normalizedMaximumWidth)
        )
        copy.maximumHeight = maximumHeight.map {
            $0.finiteClamped(
                to: PresentationNormalization.minimumInteractiveLength ... PresentationNormalization.maximumLayoutDimension,
                fallback: PresentationNormalization.maximumLayoutDimension
            )
        }
        copy.minimumHeight = minimumHeight.finiteClamped(
            to: PresentationNormalization.minimumInteractiveLength ... PresentationNormalization.maximumMinimumHeight,
            fallback: PresentationNormalization.minimumInteractiveLength
        )
        copy.cornerRadius = cornerRadius.finiteClamped(
            to: 0 ... PresentationNormalization.maximumCornerRadius,
            fallback: 24
        )
        copy.screenEdgeInsets = screenEdgeInsets.normalized(
            fallback: EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        )
        return copy
    }
}

/// Styling, placement, interaction, and motion for an arbitrary presented view.
@MainActor
public struct PresentationConfiguration {
    @_spi(PresentationInternals)
    public var transitionRegistry: PresentationTransitionRegistry? = nil
    public var placement: PresentationPlacement
    public var surface: PresentationSurface
    public var backgroundEffect: PresentationBackgroundEffect
    public var haptics: PresentationHaptics
    public var layout: PresentationLayout
    public var animation: PresentationAnimationConfiguration
    public var dismissesOnTapOutside: Bool

    public init(
        placement: PresentationPlacement = .automatic,
        surface: PresentationSurface = .none,
        backgroundEffect: PresentationBackgroundEffect = .dim(opacity: 0.12),
        haptics: PresentationHaptics = .subtle,
        layout: PresentationLayout = PresentationLayout(),
        animation: PresentationAnimationConfiguration =
            PresentationAnimationConfiguration(
                sourceTransition: .fade,
                containerTransition: .scale(factor: 0.96, anchor: .source),
                contentTransition: .moveFromSource(distance: 8)
            ),
        dismissesOnTapOutside: Bool = true
    ) {
        self.placement = placement
        self.surface = surface
        self.backgroundEffect = backgroundEffect
        self.haptics = haptics
        self.layout = layout
        self.animation = animation
        self.dismissesOnTapOutside = dismissesOnTapOutside
    }

    @_spi(PresentationInternals)
    public var normalized: PresentationConfiguration {
        var copy = self
        copy.backgroundEffect = backgroundEffect.normalized
        copy.haptics = haptics.normalized
        copy.layout = layout.normalized
        copy.animation = animation.normalized
        return copy
    }
}
