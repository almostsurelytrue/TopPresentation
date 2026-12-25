import SwiftUI

// MARK: - Numeric normalization

/// Deliberately generous caps prevent malformed public values from reaching layout and
/// animation APIs without constraining ordinary presentation customization.
@_spi(PresentationInternals)
public nonisolated enum PresentationNormalization {
    public static let minimumInteractiveLength: CGFloat = 44
    public static let maximumLayoutDimension: CGFloat = 10000
    public static let maximumMinimumHeight: CGFloat = 1000
    public static let maximumSpacing: CGFloat = 1000
    public static let maximumCornerRadius: CGFloat = 1000
    public static let maximumBlurRadius: CGFloat = 24
    public static let blurRadiusScaleRange: ClosedRange<CGFloat> = 0.1 ... 8
    public static let maximumSourceTravel: CGFloat = 256
    public static let maximumAnimationDuration: TimeInterval = 10
}

@_spi(PresentationInternals)
public extension BinaryFloatingPoint {
    /// Clamps finite values and maps NaN to a documented, deterministic fallback.
    nonisolated func finiteClamped(
        to range: ClosedRange<Self>,
        fallback: Self
    ) -> Self {
        if isNaN {
            return fallback.finiteClamped(to: range, fallback: range.lowerBound)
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

extension EdgeInsets {
    nonisolated func normalized(fallback: EdgeInsets) -> EdgeInsets {
        EdgeInsets(
            top: top.finiteClamped(
                to: 0 ... PresentationNormalization.maximumSpacing,
                fallback: fallback.top
            ),
            leading: leading.finiteClamped(
                to: 0 ... PresentationNormalization.maximumSpacing,
                fallback: fallback.leading
            ),
            bottom: bottom.finiteClamped(
                to: 0 ... PresentationNormalization.maximumSpacing,
                fallback: fallback.bottom
            ),
            trailing: trailing.finiteClamped(
                to: 0 ... PresentationNormalization.maximumSpacing,
                fallback: fallback.trailing
            )
        )
    }
}
