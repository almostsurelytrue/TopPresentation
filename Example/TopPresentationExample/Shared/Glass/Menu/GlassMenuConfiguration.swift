import SwiftUI
import TopPresentation
import enum TopPresentation.PresentationPlacement
import UIKit

/// Haptic feedback emitted at the three meaningful menu interaction points.
nonisolated struct GlassMenuHaptics: Hashable, Sendable {
    var expansion: PresentationHapticFeedback
    var collapse: PresentationHapticFeedback
    var selection: PresentationHapticFeedback

    init(
        expansion: PresentationHapticFeedback = .impact(style: .light, intensity: 0.7),
        collapse: PresentationHapticFeedback = .impact(style: .soft, intensity: 0.55),
        selection: PresentationHapticFeedback = .selection
    ) {
        self.expansion = expansion
        self.collapse = collapse
        self.selection = selection
    }

    static let subtle = GlassMenuHaptics()
    static let none = GlassMenuHaptics(
        expansion: .none,
        collapse: .none,
        selection: .none
    )

    /// A finite copy safe to play after callers mutate properties.
    var normalized: GlassMenuHaptics {
        var copy = self
        copy.expansion = expansion.exampleNormalized
        copy.collapse = collapse.exampleNormalized
        copy.selection = selection.exampleNormalized
        return copy
    }
}

/// Geometry values used by smart anchoring and by the menu convenience content.
nonisolated struct GlassMenuLayout {
    /// The width requested before smart anchoring clamps the menu to available space.
    var preferredWidth: CGFloat
    /// The largest width smart anchoring may assign to the menu.
    var maximumWidth: CGFloat
    /// An optional absolute height cap. `nil` uses all available safe-area height.
    var maximumHeight: CGFloat?
    /// The minimum interactive row height. Values are normalized to at least 44 points
    /// both at initialization and whenever the menu consumes a mutated configuration.
    var minimumRowHeight: CGFloat
    /// Insets between the panel edge and its content. The default pads only horizontally.
    var contentInsets: EdgeInsets
    var rowInsets: EdgeInsets
    var itemSpacing: CGFloat
    var sectionSpacing: CGFloat
    var cornerRadius: CGFloat
    /// Insets from the presentation container's safe area used by smart anchoring.
    var screenEdgeInsets: EdgeInsets

    init(
        preferredWidth: CGFloat = 280,
        maximumWidth: CGFloat = 360,
        maximumHeight: CGFloat? = nil,
        minimumRowHeight: CGFloat = 44,
        contentInsets: EdgeInsets = EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8),
        rowInsets: EdgeInsets = EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14),
        itemSpacing: CGFloat = 2,
        sectionSpacing: CGFloat = 8,
        cornerRadius: CGFloat = 24,
        screenEdgeInsets: EdgeInsets = EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
    ) {
        self.preferredWidth = preferredWidth
        self.maximumWidth = maximumWidth
        self.maximumHeight = maximumHeight
        self.minimumRowHeight = minimumRowHeight
        self.contentInsets = contentInsets
        self.rowInsets = rowInsets
        self.itemSpacing = itemSpacing
        self.sectionSpacing = sectionSpacing
        self.cornerRadius = cornerRadius
        self.screenEdgeInsets = screenEdgeInsets
        self = normalized
    }

    /// A finite, HIG-safe copy used after callers mutate properties.
    var normalized: GlassMenuLayout {
        var copy = self
        let normalizedMaximumWidth = maximumWidth.exampleFiniteClamped(
            to: MenuNormalization.minimumInteractiveLength ... MenuNormalization.maximumLayoutDimension,
            fallback: 360
        )
        copy.maximumWidth = normalizedMaximumWidth
        copy.preferredWidth = preferredWidth.exampleFiniteClamped(
            to: MenuNormalization.minimumInteractiveLength ... normalizedMaximumWidth,
            fallback: min(280, normalizedMaximumWidth)
        )
        copy.maximumHeight = maximumHeight.map {
            $0.exampleFiniteClamped(
                to: MenuNormalization.minimumInteractiveLength ... MenuNormalization.maximumLayoutDimension,
                fallback: MenuNormalization.maximumLayoutDimension
            )
        }
        copy.minimumRowHeight = minimumRowHeight.exampleFiniteClamped(
            to: MenuNormalization.minimumInteractiveLength ... MenuNormalization.maximumRowHeight,
            fallback: MenuNormalization.minimumInteractiveLength
        )
        copy.contentInsets = contentInsets.normalized(
            fallback: EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
        )
        copy.rowInsets = rowInsets.normalized(
            fallback: EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        )
        copy.itemSpacing = itemSpacing.exampleFiniteClamped(
            to: 0 ... MenuNormalization.maximumSpacing,
            fallback: 2
        )
        copy.sectionSpacing = sectionSpacing.exampleFiniteClamped(
            to: 0 ... MenuNormalization.maximumSpacing,
            fallback: 8
        )
        copy.cornerRadius = cornerRadius.exampleFiniteClamped(
            to: 0 ... MenuNormalization.maximumCornerRadius,
            fallback: 24
        )
        copy.screenEdgeInsets = screenEdgeInsets.normalized(
            fallback: EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        )
        return copy
    }
}

/// All presentation-wide options for the menu convenience API.
///
/// The defaults use smart anchoring, system glass, a progressive background blur,
/// accessible row sizing, and subtle haptics.
@MainActor
struct GlassMenuConfiguration {
    var placement: PresentationPlacement
    /// The source-relative anchor used by existing menu call sites.
    ///
    /// Reading this value for a centered presentation returns `.center`. Assigning it
    /// changes the placement back to source-relative positioning.
    var anchor: PresentationAnchor {
        get {
            if case let .source(anchor) = placement {
                return anchor
            }
            return .center
        }
        set {
            placement = .source(newValue)
        }
    }

    var surface: PresentationSurface
    var backgroundEffect: PresentationBackgroundEffect
    var haptics: GlassMenuHaptics
    var layout: GlassMenuLayout
    var animation: PresentationAnimationConfiguration
    var dismissesOnTapOutside: Bool

    init(
        anchor: PresentationAnchor = .automatic,
        surface: PresentationSurface? = nil,
        backgroundEffect: PresentationBackgroundEffect = .progressiveBlur(),
        haptics: GlassMenuHaptics = .subtle,
        layout: GlassMenuLayout = GlassMenuLayout(),
        animation: PresentationAnimationConfiguration = PresentationAnimationConfiguration(),
        dismissesOnTapOutside: Bool = true
    ) {
        self.init(
            placement: .source(anchor),
            surface: surface,
            backgroundEffect: backgroundEffect,
            haptics: haptics,
            layout: layout,
            animation: animation,
            dismissesOnTapOutside: dismissesOnTapOutside
        )
    }

    /// Creates a configuration with source-relative or screen-centered placement.
    init(
        placement: PresentationPlacement,
        surface: PresentationSurface? = nil,
        backgroundEffect: PresentationBackgroundEffect = .progressiveBlur(),
        haptics: GlassMenuHaptics = .subtle,
        layout: GlassMenuLayout = GlassMenuLayout(),
        animation: PresentationAnimationConfiguration = PresentationAnimationConfiguration(),
        dismissesOnTapOutside: Bool = true
    ) {
        self.placement = placement
        self.surface = surface ?? .glass
        self.backgroundEffect = backgroundEffect
        self.haptics = haptics.normalized
        self.layout = layout.normalized
        self.animation = animation
        self.dismissesOnTapOutside = dismissesOnTapOutside
    }

    /// A copy whose numeric presentation values are safe to consume after mutation.
    var normalized: GlassMenuConfiguration {
        var copy = self
        copy.haptics = haptics.normalized
        copy.layout = layout.normalized
        return copy
    }
}

// MARK: - Numeric normalization

/// Deliberately generous caps prevent malformed values from reaching layout and
/// animation APIs without constraining ordinary menu customization.
nonisolated enum MenuNormalization {
    static let minimumInteractiveLength: CGFloat = 44
    static let maximumLayoutDimension: CGFloat = 10000
    static let maximumRowHeight: CGFloat = 1000
    static let maximumSpacing: CGFloat = 1000
    static let maximumCornerRadius: CGFloat = 1000
    static let maximumBlurRadius: CGFloat = 24
    static let blurRadiusScaleRange: ClosedRange<CGFloat> = 0.1 ... 8
    static let maximumSourceTravel: CGFloat = 256
    static let maximumAnimationDuration: TimeInterval = 10
}

extension BinaryFloatingPoint {
    /// Clamps finite values and maps NaN to a documented, deterministic fallback.
    nonisolated func exampleFiniteClamped(
        to range: ClosedRange<Self>,
        fallback: Self
    ) -> Self {
        if isNaN {
            return fallback.exampleFiniteClamped(to: range, fallback: range.lowerBound)
        }
        if self < range.lowerBound {
            return range.lowerBound
        }
        if self > range.upperBound {
            return range.upperBound
        }
        return self
    }
}

private extension EdgeInsets {
    nonisolated func normalized(fallback: EdgeInsets) -> EdgeInsets {
        EdgeInsets(
            top: top.exampleFiniteClamped(
                to: 0 ... MenuNormalization.maximumSpacing,
                fallback: fallback.top
            ),
            leading: leading.exampleFiniteClamped(
                to: 0 ... MenuNormalization.maximumSpacing,
                fallback: fallback.leading
            ),
            bottom: bottom.exampleFiniteClamped(
                to: 0 ... MenuNormalization.maximumSpacing,
                fallback: fallback.bottom
            ),
            trailing: trailing.exampleFiniteClamped(
                to: 0 ... MenuNormalization.maximumSpacing,
                fallback: fallback.trailing
            )
        )
    }
}

private extension PresentationHapticFeedback {
    nonisolated var exampleNormalized: PresentationHapticFeedback {
        guard case let .impact(style, intensity) = self else { return self }
        return .impact(style: style, intensity: intensity.exampleFiniteClamped(to: 0 ... 1, fallback: 1))
    }
}
