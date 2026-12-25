import SwiftUI
import UIKit

/// Determines whether the presenter or its caller owns source activation.
public nonisolated enum PresentationActivation: Hashable, Sendable {
    /// Wraps the source in a button that presents on an ordinary tap.
    case tap
    /// Leaves activation to the caller and responds only to the presentation binding.
    case external
}

/// Presents an arbitrary SwiftUI view using the source-to-content transition.
///
/// The source can be almost any SwiftUI view. By default it becomes a button that presents
/// on tap; controlled presentations can instead use `.external` activation. Presented
/// content is hosted above the keyboard without changing the key window, measured at the configured
/// preferred width, and clamped to the safe area.
@MainActor
public struct TopPresentation<Source: View, Presented: View>: View {
    private let externalIsPresented: Binding<Bool>?
    private let configuration: PresentationConfiguration
    private let activation: PresentationActivation
    private let presented: Presented
    private let source: Source
    private var preparation: (@MainActor () -> AnyView)?

    @StateObject
    private var coordinator = PresentationCoordinator()
    // Only the endpoints need to observe visibility. Rebuilding the presenter
    // on each handoff would also refresh its hosted content and backdrop.
    private var transitionRegistry: PresentationTransitionRegistry { coordinator.transitionRegistry }
    @AccessibilityFocusState
    private var sourceHasAccessibilityFocus: Bool
    @Environment(\.locale)
    private var locale
    @Environment(\.calendar)
    private var calendar
    @Environment(\.timeZone)
    private var timeZone
    @Environment(\.colorScheme)
    private var colorScheme
    @Environment(\.layoutDirection)
    private var layoutDirection
    @Environment(\.dynamicTypeSize)
    private var dynamicTypeSize
    @Environment(\.legibilityWeight)
    private var legibilityWeight
    @Environment(\.displayScale)
    private var displayScale
    @Environment(\.controlSize)
    private var controlSize
    @Environment(\.openURL)
    private var openURL

    /// Creates a source that presents its content on tap.
    public init(
        configuration: PresentationConfiguration? = nil,
        @ViewBuilder content: () -> Presented,
        @ViewBuilder source: () -> Source
    ) {
        externalIsPresented = nil
        self.configuration = configuration ?? PresentationConfiguration()
        activation = .tap
        presented = content()
        self.source = source()
    }

    /// Creates a presentation controlled by a binding. Use `.external` when the
    /// source already handles its own gestures or contains interactive controls.
    public init(
        isPresented: Binding<Bool>,
        configuration: PresentationConfiguration? = nil,
        activation: PresentationActivation = .tap,
        @ViewBuilder content: () -> Presented,
        @ViewBuilder source: () -> Source
    ) {
        externalIsPresented = isPresented
        self.configuration = configuration ?? PresentationConfiguration()
        self.activation = activation
        presented = content()
        self.source = source()
    }

    /// Prepares the first host using an offscreen layout sample after the source appears.
    /// Supply a lightweight, inert view that uses the same controls as the presentation.
    /// SwiftUI can run the sample's lifecycle callbacks during measurement. The live
    /// presentation gets fresh state and the latest geometry when the source is tapped.
    public func preparePresentation<Sample: View>(
        @ViewBuilder using sample: @escaping @MainActor () -> Sample
    ) -> Self {
        var copy = self
        copy.preparation = { AnyView(sample()) }
        return copy
    }

    public var body: some View {
        let wantsPresentation = externalIsPresented?.wrappedValue ?? coordinator.wantsPresentation
        switch activation {
        case .tap:
            anchoredSource(
                Button {
                    if let externalIsPresented {
                        externalIsPresented.wrappedValue = true
                    } else {
                        coordinator.presentFromTap(
                            content: hostedContent,
                            configuration: resolvedConfiguration,
                            environment: environmentSnapshot
                        )
                    }
                } label: {
                    transitionSource
                }
                .buttonStyle(PresentationSourceButtonStyle())
            )
            .accessibilityValue(wantsPresentation ? "Expanded" : "Collapsed")
            .accessibilityHint("Opens a custom presentation.")
            .accessibilityFocused($sourceHasAccessibilityFocus)
        case .external:
            anchoredSource(transitionSource)
        }
    }

    private var transitionSource: some View {
        source
            .environment(
                \.presentationTransitionContext,
                PresentationTransitionContext(
                    registry: transitionRegistry,
                    role: .source
                )
            )
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    private func anchoredSource(_ content: some View) -> some View {
        content
            .background {
                PresentationAnchorReader { sourceView in
                    guard let sourceView else {
                        coordinator.updateAnchor(nil)
                        return
                    }
                    coordinator.reconcile(
                        wantsPresentation: externalIsPresented?.wrappedValue ?? coordinator.wantsPresentation,
                        content: hostedContent,
                        configuration: resolvedConfiguration,
                        environment: environmentSnapshot
                    ) { [presentation = externalIsPresented] newValue in
                        if let presentation, presentation.wrappedValue != newValue {
                            presentation.wrappedValue = newValue
                        }
                    }
                    coordinator.updateAnchor(sourceView)
                }
            }
            .modifier(SourceVisibilityModifier(visibility: coordinator.visibility))
            .onChange(of: preparation != nil, initial: true) { _, _ in
                if let preparation {
                    coordinator.prepareWhenIdle(
                        sample: preparation, configuration: resolvedConfiguration, environment: environmentSnapshot
                    )
                } else {
                    coordinator.discardPreparation()
                }
            }
            .onChange(of: coordinator.sourceFocusRequest) { _, _ in
                if activation == .tap, UIAccessibility.isVoiceOverRunning {
                    sourceHasAccessibilityFocus = true
                }
            }
            .onDisappear {
                coordinator.invalidate()
            }
    }

    private var hostedContent: HostedPresentationContent {
        HostedPresentationContent(AnyView(presented.environment(
            \.presentationTransitionContext,
            PresentationTransitionContext(registry: transitionRegistry, role: .destination)
        )))
    }

    private var environmentSnapshot: PresentationEnvironmentSnapshot {
        PresentationEnvironmentSnapshot(
            locale: locale,
            calendar: calendar,
            timeZone: timeZone,
            colorScheme: colorScheme,
            layoutDirection: layoutDirection,
            dynamicTypeSize: dynamicTypeSize,
            legibilityWeight: legibilityWeight,
            displayScale: displayScale,
            controlSize: controlSize,
            openURL: openURL
        )
    }

    private var resolvedConfiguration: PresentationConfiguration {
        var resolved = configuration
        resolved.transitionRegistry = transitionRegistry
        return resolved
    }
}

// PlainButtonStyle dims while pressed. The snapshot would inherit that dimming
// and brighten abruptly at the handoff to the live view.
private struct PresentationSourceButtonStyle: ButtonStyle {
    @Environment(\.isEnabled)
    private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(isEnabled ? 1 : 0.5)
    }
}

private struct SourceVisibilityModifier: ViewModifier {
    @ObservedObject
    var visibility: PresentationSourceVisibility

    func body(content: Content) -> some View {
        content
            .opacity(visibility.isHidden ? 0 : 1)
            .animation(nil, value: visibility.isHidden)
            .allowsHitTesting(!visibility.isHidden)
            .accessibilityHidden(visibility.isHidden)
    }
}
