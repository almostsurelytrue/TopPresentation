import Combine
import SwiftUI
import UIKit

@MainActor
@_spi(PresentationInternals)
public final class PresentationTransitionRegistry: ObservableObject {
    public init() {}
    public final class Endpoint {
        public weak var anchorView: UIView?
        public var customSnapshot: AnyView?

        init(anchorView: UIView, customSnapshot: AnyView?) {
            self.anchorView = anchorView
            self.customSnapshot = customSnapshot
        }
    }

    public struct PreparedSource {
        public let frame: CGRect
        public let customSnapshot: AnyView?
        public let automaticSnapshot: UIImage?
    }

    public struct Match {
        public let id: AnyHashable
        public let source: PreparedSource
        let sourceAnchor: UIView?
        public let destinationAnchor: UIView
        public let destinationSnapshot: AnyView?
    }

    private var sources: [AnyHashable: Endpoint] = [:]
    private var destinations: [AnyHashable: Endpoint] = [:]
    private var preparedSources: [AnyHashable: PreparedSource] = [:]
    @Published
    private(set) var hiddenDestinationIDs: Set<AnyHashable> = []

    var hasDestinationSnapshot: Bool {
        destinations.values.contains { $0.anchorView != nil && $0.customSnapshot != nil }
    }

    func register(
        id: AnyHashable,
        role: PresentationTransitionRole,
        anchorView: UIView,
        customSnapshot: AnyView?
    ) {
        let endpoint = (role == .source ? sources[id] : destinations[id])
            ?? Endpoint(anchorView: anchorView, customSnapshot: customSnapshot)
        endpoint.anchorView = anchorView
        endpoint.customSnapshot = customSnapshot
        switch role {
        case .source:
            sources[id] = endpoint
        case .destination:
            destinations[id] = endpoint
        }
    }

    func unregister(id: AnyHashable, role: PresentationTransitionRole, anchorView: UIView) {
        switch role {
        case .source:
            if sources[id]?.anchorView === anchorView { sources[id] = nil }
        case .destination:
            if destinations[id]?.anchorView === anchorView { destinations[id] = nil }
        }
    }

    @_spi(PresentationInternals)
    public func prepareSources(in coordinateView: UIView) {
        prepareSources(in: coordinateView, matchedOnly: false)
    }

    func prepareSources(in coordinateView: UIView, matchedOnly: Bool, sharesDestinationSnapshot: Bool = false) {
        pruneEndpoints()
        preparedSources.removeAll(keepingCapacity: true)
        let coordinateWindow = (coordinateView as? UIWindow) ?? coordinateView.window
        for (id, endpoint) in sources {
            guard let anchorView = endpoint.anchorView,
                  let window = anchorView.window, window === coordinateWindow,
                  !matchedOnly || destinations[id]?.anchorView?.window === window
            else {
                continue
            }
            let frame = anchorView.convert(anchorView.bounds, to: coordinateView)
            guard frame.isRenderableTransitionFrame,
                  coordinateView.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame)
            else { continue }
            let usesDestination = sharesDestinationSnapshot && destinations[id]?.customSnapshot != nil
            let automaticSnapshot = !usesDestination && endpoint.customSnapshot == nil
                ? coordinateView.presentationSnapshot(of: frame)
                : nil
            preparedSources[id] = PreparedSource(
                frame: frame,
                customSnapshot: endpoint.customSnapshot,
                automaticSnapshot: automaticSnapshot
            )
        }
    }

    public func matches() -> [Match] {
        preparedSources.compactMap { id, source in
            guard let endpoint = destinations[id],
                  let destinationAnchor = endpoint.anchorView,
                  destinationAnchor.window != nil
            else {
                return nil
            }
            return Match(
                id: id,
                source: source,
                sourceAnchor: sources[id]?.anchorView,
                destinationAnchor: destinationAnchor,
                destinationSnapshot: endpoint.customSnapshot
            )
        }
        .sorted { String(describing: $0.id) < String(describing: $1.id) }
    }

    public func refreshPreparedSourceFrames(in coordinateView: UIView) {
        for (id, endpoint) in sources {
            guard let prepared = preparedSources[id],
                  let anchorView = endpoint.anchorView,
                  anchorView.window != nil
            else {
                continue
            }
            let frame = anchorView.convert(anchorView.bounds, to: coordinateView)
            guard frame.isRenderableTransitionFrame else { continue }
            preparedSources[id] = PreparedSource(
                frame: frame,
                customSnapshot: endpoint.customSnapshot ?? prepared.customSnapshot,
                automaticSnapshot: prepared.automaticSnapshot
            )
        }
    }

    @_spi(PresentationInternals)
    public func resetPreparedSources() {
        preparedSources.removeAll(keepingCapacity: false)
        if !hiddenDestinationIDs.isEmpty { hiddenDestinationIDs = [] }
    }

    public func setDestinationsHidden<S: Sequence>(_ ids: S, hidden: Bool)
        where S.Element == AnyHashable
    {
        let updated = hidden ? hiddenDestinationIDs.union(ids) : hiddenDestinationIDs.subtracting(ids)
        if updated != hiddenDestinationIDs { hiddenDestinationIDs = updated }
    }

    private func pruneEndpoints() {
        sources = sources.filter { $0.value.anchorView != nil }
        destinations = destinations.filter { $0.value.anchorView != nil }
    }
}

@MainActor
@_spi(PresentationInternals)
public enum PresentationTransitionRole: Equatable {
    case source
    case destination
}

@MainActor
@_spi(PresentationInternals)
public struct PresentationTransitionContext {
    public let registry: PresentationTransitionRegistry
    public let role: PresentationTransitionRole

    public init(
        registry: PresentationTransitionRegistry,
        role: PresentationTransitionRole
    ) {
        self.registry = registry
        self.role = role
    }
}

private struct PresentationTransitionContextKey: EnvironmentKey {
    @MainActor
    static let defaultValue: PresentationTransitionContext? = nil
}

@_spi(PresentationInternals)
public extension EnvironmentValues {
    var presentationTransitionContext: PresentationTransitionContext? {
        get { self[PresentationTransitionContextKey.self] }
        set { self[PresentationTransitionContextKey.self] = newValue }
    }
}

public extension View {
    /// Marks this view as one endpoint of a source-to-presented transition.
    ///
    /// Apply the modifier to one view in the `source` closure and one view in the
    /// presented `content` closure using the same identifier. The presentation infers
    /// which endpoint is the source and morphs both geometry and appearance in both
    /// directions. Outside a compatible presenter, the modifier has no effect.
    func presentationTransition<ID: Hashable>(id: ID) -> some View {
        modifier(
            PresentationTransitionModifier(
                id: AnyHashable(id),
                customSnapshot: nil
            )
        )
    }

    /// Marks a transition endpoint and supplies an isolated visual used during motion.
    ///
    /// The custom snapshot is useful when the endpoint is drawn over a material or other
    /// composited background that should not travel with it. Keep it visually equivalent
    /// to the modified view. Layout still comes from the real endpoint.
    /// For a hidden source with a matched transition, supply only the destination
    /// snapshot to move a single SwiftUI image. Apply `rotationEffect` after
    /// the marker to rotate that image with its endpoint. Supply both for a cross-fade.
    func presentationTransition<ID: Hashable, Snapshot: View>(
        id: ID,
        @ViewBuilder snapshot: () -> Snapshot
    ) -> some View {
        modifier(
            PresentationTransitionModifier(
                id: AnyHashable(id),
                customSnapshot: AnyView(snapshot())
            )
        )
    }
}

private struct PresentationTransitionModifier: ViewModifier {
    let id: AnyHashable
    let customSnapshot: AnyView?

    @Environment(\.presentationTransitionContext)
    private var context

    func body(content: Content) -> some View {
        if let context {
            PresentationTransitionEndpoint(
                content: content,
                id: id,
                customSnapshot: customSnapshot,
                context: context
            )
        } else {
            content
        }
    }
}

private struct PresentationTransitionEndpoint<Content: View>: View {
    let content: Content
    let id: AnyHashable
    let customSnapshot: AnyView?
    let context: PresentationTransitionContext

    @ObservedObject
    private var registry: PresentationTransitionRegistry

    init(
        content: Content,
        id: AnyHashable,
        customSnapshot: AnyView?,
        context: PresentationTransitionContext
    ) {
        self.content = content
        self.id = id
        self.customSnapshot = customSnapshot
        self.context = context
        _registry = ObservedObject(wrappedValue: context.registry)
    }

    var body: some View {
        content
            .opacity(isHidden ? 0 : 1)
            .animation(nil, value: isHidden)
            .background {
                PresentationTransitionAnchorReader(
                    id: id,
                    transition: context,
                    customSnapshot: customSnapshot
                )
            }
    }

    private var isHidden: Bool {
        context.role == .destination
            && registry.hiddenDestinationIDs.contains(id)
    }
}

@MainActor
private struct PresentationTransitionAnchorReader: UIViewRepresentable {
    let id: AnyHashable
    let transition: PresentationTransitionContext
    let customSnapshot: AnyView?

    func makeUIView(context _: Context) -> PresentationTransitionAnchorView {
        PresentationTransitionAnchorView()
    }

    func updateUIView(
        _ uiView: PresentationTransitionAnchorView,
        context _: Context
    ) {
        uiView.register(id: id, context: transition, customSnapshot: customSnapshot)
    }

    static func dismantleUIView(
        _ uiView: PresentationTransitionAnchorView,
        coordinator _: Void
    ) {
        uiView.unregister()
    }
}

@MainActor
private final class PresentationTransitionAnchorView: UIView {
    private weak var registry: PresentationTransitionRegistry?
    private var id: AnyHashable?
    private var role: PresentationTransitionRole = .source

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func register(id: AnyHashable, context: PresentationTransitionContext, customSnapshot: AnyView?) {
        if self.id != id || role != context.role || registry !== context.registry {
            unregister()
            self.id = id
            role = context.role
            registry = context.registry
        }
        registry?.register(id: id, role: role, anchorView: self, customSnapshot: customSnapshot)
    }

    func unregister() {
        if let id { registry?.unregister(id: id, role: role, anchorView: self) }
        id = nil
        registry = nil
    }
}

@_spi(PresentationInternals)
public extension UIView {
    func presentationSnapshot(of frame: CGRect) -> UIImage? {
        presentationSnapshot(of: frame, fromCurrentLayout: false)
    }
}

extension UIView {
    func presentationSnapshot(of frame: CGRect, fromCurrentLayout: Bool) -> UIImage? {
        guard frame.isRenderableTransitionFrame else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, traitCollection.displayScale)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: frame.size, format: format)
        return renderer.image { context in
            // A newly laid out destination has no previous display commit. Draw
            // its model layer without forcing the final panel onto the screen.
            if !fromCurrentLayout, layer.presentation() != nil, drawHierarchy(
                in: bounds.offsetBy(dx: -frame.minX, dy: -frame.minY),
                afterScreenUpdates: false
            ) { return }
            context.cgContext.translateBy(x: -frame.minX, y: -frame.minY)
            layer.render(in: context.cgContext)
        }
    }
}

extension CGRect {
    var isRenderableTransitionFrame: Bool {
        minX.isFinite
            && minY.isFinite
            && width.isFinite
            && height.isFinite
            && size.width > 0
            && size.height > 0
    }
}
