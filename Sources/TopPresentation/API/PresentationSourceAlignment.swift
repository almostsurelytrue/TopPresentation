import SwiftUI
import UIKit

public extension View {
    /// Aligns a semantic point in this view with the same point in the presentation source.
    ///
    /// Apply this modifier to one meaningful element inside content hosted by
    /// a compatible presentation. The presentation is offset along the selected axes while
    /// remaining clamped to its safe-area layout bounds. For example, this keeps a
    /// slider track vertically centered on the button that opened it:
    ///
    /// ```swift
    /// Slider(value: $value)
    ///     .presentationSourceAlignment(.center, axes: .vertical)
    /// ```
    ///
    /// Use one source-alignment declaration per presented view. Outside a compatible
    /// presentation, this modifier has no layout effect.
    func presentationSourceAlignment(
        _ alignment: UnitPoint = .center,
        axes: Axis.Set = [.horizontal, .vertical]
    ) -> some View {
        background {
            PresentationSourceAlignmentMarker(
                alignment: alignment,
                axes: axes
            )
        }
    }
}

@MainActor
@_spi(PresentationInternals)
public struct PresentationSourceAlignmentRequest {
    public let frame: CGRect
    public let alignment: UnitPoint
    public let axes: Axis.Set
}

@MainActor
@_spi(PresentationInternals)
public final class PresentationSourceAlignmentRegistry {
    private weak var markerView: PresentationSourceAlignmentMarkerView?

    public init() {}

    func register(_ markerView: PresentationSourceAlignmentMarkerView) {
        self.markerView = markerView
    }

    func unregister(_ markerView: PresentationSourceAlignmentMarkerView) {
        guard self.markerView === markerView else { return }
        self.markerView = nil
    }

    public func request(in coordinateView: UIView) -> PresentationSourceAlignmentRequest? {
        guard let markerView, markerView.superview != nil else { return nil }
        let frame = markerView.convert(markerView.bounds, to: coordinateView)
        guard frame.isFinite, !frame.isEmpty else { return nil }
        return PresentationSourceAlignmentRequest(
            frame: frame,
            alignment: markerView.alignment,
            axes: markerView.axes
        )
    }
}

private struct PresentationSourceAlignmentRegistryKey: EnvironmentKey {
    static let defaultValue: PresentationSourceAlignmentRegistry? = nil
}

@_spi(PresentationInternals)
public extension EnvironmentValues {
    var presentationSourceAlignmentRegistry: PresentationSourceAlignmentRegistry? {
        get { self[PresentationSourceAlignmentRegistryKey.self] }
        set { self[PresentationSourceAlignmentRegistryKey.self] = newValue }
    }
}

private struct PresentationSourceAlignmentMarker: UIViewRepresentable {
    let alignment: UnitPoint
    let axes: Axis.Set

    @Environment(\.presentationSourceAlignmentRegistry)
    private var registry

    func makeUIView(context _: Context) -> PresentationSourceAlignmentMarkerView {
        let view = PresentationSourceAlignmentMarkerView()
        view.update(registry: registry, alignment: alignment, axes: axes)
        return view
    }

    func updateUIView(
        _ uiView: PresentationSourceAlignmentMarkerView,
        context _: Context
    ) {
        uiView.update(registry: registry, alignment: alignment, axes: axes)
    }

    static func dismantleUIView(
        _ uiView: PresentationSourceAlignmentMarkerView,
        coordinator _: Void
    ) {
        uiView.update(registry: nil, alignment: .center, axes: [])
    }
}

@MainActor
final class PresentationSourceAlignmentMarkerView: UIView {
    private weak var registry: PresentationSourceAlignmentRegistry?
    private(set) var alignment: UnitPoint = .center
    private(set) var axes: Axis.Set = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(
        registry: PresentationSourceAlignmentRegistry?,
        alignment: UnitPoint,
        axes: Axis.Set
    ) {
        if self.registry !== registry {
            self.registry?.unregister(self)
            self.registry = registry
        }
        self.alignment = alignment
        self.axes = axes
        registry?.register(self)
    }
}

private extension CGRect {
    var isFinite: Bool {
        minX.isFinite
            && minY.isFinite
            && width.isFinite
            && height.isFinite
    }
}
