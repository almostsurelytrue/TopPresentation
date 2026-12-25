import SwiftUI
import UIKit

// MARK: - Anchoring

/// The horizontal relationship between presented content and its source view.
public nonisolated enum PresentationHorizontalAnchor: Hashable, Sendable {
    /// Chooses the alignment that keeps the most presentation content inside the safe area.
    case automatic
    /// Aligns the presentation's leading edge with the source view's leading edge.
    case leading
    /// Aligns the horizontal centers of the presentation and source view.
    case center
    /// Aligns the presentation's trailing edge with the source view's trailing edge.
    case trailing
}

/// The vertical relationship between presented content and its source view.
public nonisolated enum PresentationVerticalAnchor: Hashable, Sendable {
    /// Chooses above, below, or centered according to the available safe-area space.
    case automatic
    /// Aligns the presentation's top edge with the source view's top edge.
    case top
    /// Aligns the vertical centers of the presentation and source view.
    case center
    /// Aligns the presentation's bottom edge with the source view's bottom edge.
    case bottom
}

/// Describes how the expanded presentation is aligned over its source view.
public nonisolated struct PresentationAnchor: Hashable, Sendable {
    public var horizontal: PresentationHorizontalAnchor
    public var vertical: PresentationVerticalAnchor

    /// Creates an anchor with independently configurable horizontal and vertical behavior.
    public init(
        horizontal: PresentationHorizontalAnchor = .automatic,
        vertical: PresentationVerticalAnchor = .automatic
    ) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    /// Lets the presenter choose both axes from the available space.
    public static let automatic = PresentationAnchor()
    public static let topLeading = PresentationAnchor(horizontal: .leading, vertical: .top)
    public static let top = PresentationAnchor(horizontal: .center, vertical: .top)
    public static let topTrailing = PresentationAnchor(horizontal: .trailing, vertical: .top)
    public static let leading = PresentationAnchor(horizontal: .leading, vertical: .center)
    public static let center = PresentationAnchor(horizontal: .center, vertical: .center)
    public static let trailing = PresentationAnchor(horizontal: .trailing, vertical: .center)
    public static let bottomLeading = PresentationAnchor(horizontal: .leading, vertical: .bottom)
    public static let bottom = PresentationAnchor(horizontal: .center, vertical: .bottom)
    public static let bottomTrailing = PresentationAnchor(horizontal: .trailing, vertical: .bottom)
}

/// Chooses whether a presentation is positioned from its source or independently on screen.
public nonisolated enum PresentationPlacement: Hashable, Sendable {
    /// Aligns the presented view to the source using the supplied smart anchor.
    case source(PresentationAnchor)
    /// Centers the presented view in the usable safe-area frame.
    case center

    /// Smart source-relative placement, matching the original presentation behavior.
    public static let automatic = PresentationPlacement.source(.automatic)
}
