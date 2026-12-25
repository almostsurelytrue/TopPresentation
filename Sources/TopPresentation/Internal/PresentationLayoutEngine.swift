import CoreGraphics
import SwiftUI
import UIKit

struct ResolvedPresentationLayout: Equatable {
    let frame: CGRect
    let availableFrame: CGRect
    let horizontalAnchor: PresentationHorizontalAnchor
    let verticalAnchor: PresentationVerticalAnchor
    let sourceUnitPoint: CGPoint
    let isVerticallyScrollable: Bool
}

enum PresentationLayoutEngine {
    static func aligning(
        _ layout: ResolvedPresentationLayout,
        sourceFrame: CGRect,
        presentedSubviewFrame: CGRect,
        alignment: UnitPoint,
        axes: Axis.Set
    ) -> ResolvedPresentationLayout {
        let unitPoint = CGPoint(
            x: alignment.x.finiteClamped(to: 0 ... 1, fallback: 0.5),
            y: alignment.y.finiteClamped(to: 0 ... 1, fallback: 0.5)
        )
        var frame = layout.frame

        if axes.contains(.horizontal) {
            let sourceX = sourceFrame.minX + sourceFrame.width * unitPoint.x
            let subviewX = presentedSubviewFrame.minX
                + presentedSubviewFrame.width * unitPoint.x
            frame.origin.x = sourceX - subviewX
        }
        if axes.contains(.vertical) {
            let sourceY = sourceFrame.minY + sourceFrame.height * unitPoint.y
            let subviewY = presentedSubviewFrame.minY
                + presentedSubviewFrame.height * unitPoint.y
            frame.origin.y = sourceY - subviewY
        }

        frame = frame.clamped(inside: layout.availableFrame)
        let sourceUnitPoint = CGPoint(
            x: ((sourceFrame.midX - frame.minX) / max(1, frame.width)).clamped(to: 0 ... 1),
            y: ((sourceFrame.midY - frame.minY) / max(1, frame.height)).clamped(to: 0 ... 1)
        )
        return ResolvedPresentationLayout(
            frame: frame,
            availableFrame: layout.availableFrame,
            horizontalAnchor: layout.horizontalAnchor,
            verticalAnchor: layout.verticalAnchor,
            sourceUnitPoint: sourceUnitPoint,
            isVerticallyScrollable: layout.isVerticallyScrollable
        )
    }

    static func resolve(
        containerBounds: CGRect,
        safeAreaInsets: UIEdgeInsets,
        sourceFrame: CGRect,
        measuredContentSize: CGSize,
        anchor: PresentationAnchor,
        layout: PresentationLayout,
        layoutDirection: UIUserInterfaceLayoutDirection
    ) -> ResolvedPresentationLayout {
        resolve(
            containerBounds: containerBounds,
            safeAreaInsets: safeAreaInsets,
            sourceFrame: sourceFrame,
            measuredContentSize: measuredContentSize,
            placement: .source(anchor),
            layout: layout,
            layoutDirection: layoutDirection
        )
    }

    static func resolve(
        containerBounds: CGRect,
        safeAreaInsets: UIEdgeInsets,
        sourceFrame: CGRect,
        measuredContentSize: CGSize,
        placement: PresentationPlacement,
        layout: PresentationLayout,
        layoutDirection: UIUserInterfaceLayoutDirection
    ) -> ResolvedPresentationLayout {
        let layout = layout.normalized
        let availableFrame = availableFrame(
            in: containerBounds,
            safeAreaInsets: safeAreaInsets,
            screenEdgeInsets: layout.screenEdgeInsets,
            layoutDirection: layoutDirection
        )
        let positioning: (sourceFrame: CGRect, anchor: PresentationAnchor)
        switch placement {
        case let .source(anchor):
            positioning = (sourceFrame, anchor)
        case .center:
            positioning = (
                CGRect(
                    x: availableFrame.midX,
                    y: availableFrame.midY,
                    width: 0,
                    height: 0
                ),
                .center
            )
        }

        let measuredWidth = measuredContentSize.width.finiteClamped(
            to: 1 ... PresentationNormalization.maximumLayoutDimension,
            fallback: layout.preferredWidth
        )
        let measuredHeight = measuredContentSize.height.finiteClamped(
            to: 1 ... PresentationNormalization.maximumLayoutDimension,
            fallback: layout.minimumHeight
        )
        let contentWidth = min(
            max(1, min(measuredWidth, layout.maximumWidth)),
            availableFrame.width
        )
        let requestedHeight = layout.maximumHeight.map {
            min(measuredHeight, $0)
        } ?? measuredHeight
        let contentHeight = min(max(1, requestedHeight), availableFrame.height)
        let contentSize = CGSize(width: contentWidth, height: contentHeight)

        let horizontalOrder = horizontalCandidates(
            preference: positioning.anchor.horizontal,
            sourceFrame: positioning.sourceFrame,
            availableFrame: availableFrame,
            layoutDirection: layoutDirection
        )
        let verticalOrder = verticalCandidates(
            preference: positioning.anchor.vertical,
            sourceFrame: positioning.sourceFrame,
            availableFrame: availableFrame
        )

        var best: Candidate?
        for (horizontalIndex, horizontal) in horizontalOrder.enumerated() {
            for (verticalIndex, vertical) in verticalOrder.enumerated() {
                let rawFrame = CGRect(
                    origin: CGPoint(
                        x: horizontalOrigin(
                            for: horizontal,
                            sourceFrame: positioning.sourceFrame,
                            contentWidth: contentSize.width,
                            layoutDirection: layoutDirection
                        ),
                        y: verticalOrigin(
                            for: vertical,
                            sourceFrame: positioning.sourceFrame,
                            contentHeight: contentSize.height
                        )
                    ),
                    size: contentSize
                )
                let clampedFrame = rawFrame.clamped(inside: availableFrame)
                let overflow = rawFrame.overflowDistance(outside: availableFrame)
                let clampTravel = hypot(
                    rawFrame.minX - clampedFrame.minX,
                    rawFrame.minY - clampedFrame.minY
                )
                let preferencePenalty = CGFloat(horizontalIndex + verticalIndex) * 0.5
                let candidate = Candidate(
                    frame: clampedFrame,
                    horizontal: horizontal,
                    vertical: vertical,
                    score: overflow * 1000 + clampTravel * 10 + preferencePenalty
                )

                if best == nil || candidate.score < best!.score {
                    best = candidate
                }
            }
        }

        let winner = best ?? Candidate(
            frame: CGRect(origin: availableFrame.origin, size: contentSize),
            horizontal: .center,
            vertical: .center,
            score: 0
        )
        let unitPoint = CGPoint(
            x: ((sourceFrame.midX - winner.frame.minX) / max(1, winner.frame.width))
                .clamped(to: 0 ... 1),
            y: ((sourceFrame.midY - winner.frame.minY) / max(1, winner.frame.height))
                .clamped(to: 0 ... 1)
        )

        return ResolvedPresentationLayout(
            frame: winner.frame,
            availableFrame: availableFrame,
            horizontalAnchor: winner.horizontal,
            verticalAnchor: winner.vertical,
            sourceUnitPoint: unitPoint,
            isVerticallyScrollable: measuredHeight > winner.frame.height + 0.5
        )
    }

    private static func availableFrame(
        in bounds: CGRect,
        safeAreaInsets: UIEdgeInsets,
        screenEdgeInsets: EdgeInsets,
        layoutDirection: UIUserInterfaceLayoutDirection
    ) -> CGRect {
        let physicalLeftEdgeInset = layoutDirection == .rightToLeft
            ? screenEdgeInsets.trailing
            : screenEdgeInsets.leading
        let physicalRightEdgeInset = layoutDirection == .rightToLeft
            ? screenEdgeInsets.leading
            : screenEdgeInsets.trailing
        let insets = UIEdgeInsets(
            top: max(0, safeAreaInsets.top + screenEdgeInsets.top),
            left: max(0, safeAreaInsets.left + physicalLeftEdgeInset),
            bottom: max(0, safeAreaInsets.bottom + screenEdgeInsets.bottom),
            right: max(0, safeAreaInsets.right + physicalRightEdgeInset)
        )
        let frame = bounds.inset(by: insets)
        guard frame.width > 0, frame.height > 0 else {
            let width = min(1, max(0, bounds.width))
            let height = min(1, max(0, bounds.height))
            return CGRect(
                x: bounds.midX - width / 2,
                y: bounds.midY - height / 2,
                width: width,
                height: height
            )
        }
        return frame
    }

    private static func horizontalCandidates(
        preference: PresentationHorizontalAnchor,
        sourceFrame: CGRect,
        availableFrame: CGRect,
        layoutDirection: UIUserInterfaceLayoutDirection
    ) -> [PresentationHorizontalAnchor] {
        let automatic: PresentationHorizontalAnchor
        let sourceIsOnPhysicalLeft = sourceFrame.midX <= availableFrame.midX
        switch layoutDirection {
        case .rightToLeft:
            automatic = sourceIsOnPhysicalLeft ? .trailing : .leading
        default:
            automatic = sourceIsOnPhysicalLeft ? .leading : .trailing
        }

        switch preference {
        case .automatic:
            return unique([automatic, opposite(automatic), .center])
        case .leading:
            return [.leading, .trailing, .center]
        case .center:
            return [.center, .leading, .trailing]
        case .trailing:
            return [.trailing, .leading, .center]
        }
    }

    private static func verticalCandidates(
        preference: PresentationVerticalAnchor,
        sourceFrame: CGRect,
        availableFrame: CGRect
    ) -> [PresentationVerticalAnchor] {
        let automatic: PresentationVerticalAnchor = sourceFrame.midY <= availableFrame.midY
            ? .top
            : .bottom

        switch preference {
        case .automatic:
            return unique([automatic, opposite(automatic), .center])
        case .top:
            return [.top, .bottom, .center]
        case .center:
            return [.center, .top, .bottom]
        case .bottom:
            return [.bottom, .top, .center]
        }
    }

    private static func horizontalOrigin(
        for anchor: PresentationHorizontalAnchor,
        sourceFrame: CGRect,
        contentWidth: CGFloat,
        layoutDirection: UIUserInterfaceLayoutDirection
    ) -> CGFloat {
        switch anchor {
        case .automatic, .center:
            return sourceFrame.midX - contentWidth / 2
        case .leading:
            return layoutDirection == .rightToLeft
                ? sourceFrame.maxX - contentWidth
                : sourceFrame.minX
        case .trailing:
            return layoutDirection == .rightToLeft
                ? sourceFrame.minX
                : sourceFrame.maxX - contentWidth
        }
    }

    private static func verticalOrigin(
        for anchor: PresentationVerticalAnchor,
        sourceFrame: CGRect,
        contentHeight: CGFloat
    ) -> CGFloat {
        switch anchor {
        case .automatic, .center:
            return sourceFrame.midY - contentHeight / 2
        case .top:
            return sourceFrame.minY
        case .bottom:
            return sourceFrame.maxY - contentHeight
        }
    }

    private static func opposite(
        _ anchor: PresentationHorizontalAnchor
    ) -> PresentationHorizontalAnchor {
        switch anchor {
        case .leading: .trailing
        case .trailing: .leading
        case .automatic, .center: .center
        }
    }

    private static func opposite(
        _ anchor: PresentationVerticalAnchor
    ) -> PresentationVerticalAnchor {
        switch anchor {
        case .top: .bottom
        case .bottom: .top
        case .automatic, .center: .center
        }
    }

    private static func unique<T: Hashable>(_ values: [T]) -> [T] {
        var seen = Set<T>()
        return values.filter { seen.insert($0).inserted }
    }

    private struct Candidate {
        let frame: CGRect
        let horizontal: PresentationHorizontalAnchor
        let vertical: PresentationVerticalAnchor
        let score: CGFloat
    }
}

private extension CGRect {
    func clamped(inside bounds: CGRect) -> CGRect {
        CGRect(
            x: min(max(minX, bounds.minX), bounds.maxX - width),
            y: min(max(minY, bounds.minY), bounds.maxY - height),
            width: width,
            height: height
        )
    }

    func overflowDistance(outside bounds: CGRect) -> CGFloat {
        max(0, bounds.minX - minX)
            + max(0, maxX - bounds.maxX)
            + max(0, bounds.minY - minY)
            + max(0, maxY - bounds.maxY)
    }
}

private extension BinaryFloatingPoint {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
