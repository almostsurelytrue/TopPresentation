import SwiftUI

/// An action injected into every custom presented view.
///
/// Read it from the environment and call it from buttons or other controls that should
/// close the current presentation.
@MainActor
public struct PresentationDismissAction {
    public typealias Completion = @MainActor () async -> Void

    private let action: @MainActor (Completion?) -> Void

    @_spi(PresentationInternals)
    public init(action: @escaping @MainActor (Completion?) -> Void = { _ in }) {
        self.action = action
    }

    /// Dismisses the presentation containing the calling view.
    public func callAsFunction() {
        action(nil)
    }

    /// Dismisses the presentation, then performs work after the dismissal completes.
    public func callAsFunction(afterDismissal completion: @escaping Completion) {
        action(completion)
    }
}

private struct PresentationDismissActionKey: EnvironmentKey {
    static let defaultValue = PresentationDismissAction()
}

public extension EnvironmentValues {
    /// Dismisses the nearest custom presentation.
    var dismissPresentation: PresentationDismissAction {
        get { self[PresentationDismissActionKey.self] }
        set { self[PresentationDismissActionKey.self] = newValue }
    }
}

@_spi(PresentationInternals)
@MainActor
public struct HostedPresentationContent {
    public let view: AnyView

    public init(_ view: AnyView) {
        self.view = view
    }

    public func stabilizingIdentity(
        from _: HostedPresentationContent
    ) -> HostedPresentationContent {
        self
    }
}
