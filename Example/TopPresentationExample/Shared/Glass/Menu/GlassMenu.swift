import Combine
import SwiftUI
import TopPresentation
import UIKit

/// A SwiftUI control whose label expands into a UIKit-presented glass menu.
///
/// The uncontrolled form owns its presentation state:
///
/// ```swift
/// GlassMenu {
///     GlassMenuItem("Photos", systemImage: "photo") { choosePhotos() }
///     GlassMenuItem("Camera", systemImage: "camera") { openCamera() }
/// } label: {
///     Image(systemName: "plus")
/// }
/// ```
///
/// Use the `isPresented` initializer when presentation also needs to be driven in code.
@MainActor
struct GlassMenu<Label: View>: View {
    private let externalIsPresented: Binding<Bool>?
    private let activation: PresentationActivation
    private let configuration: GlassMenuConfiguration
    private let content: GlassMenuContent
    private let label: Label

    @StateObject
    private var contentIdentityStore = GlassMenuContentIdentityStore()

    /// Creates a menu that owns its presented state and uses the default configuration.
    init(
        @GlassMenuBuilder content: () -> [GlassMenuElement],
        @ViewBuilder label: () -> Label
    ) {
        self.init(
            configuration: GlassMenuConfiguration(),
            content: content,
            label: label
        )
    }

    /// Creates a menu that owns its presented state.
    init(
        configuration: GlassMenuConfiguration,
        @GlassMenuBuilder content: () -> [GlassMenuElement],
        @ViewBuilder label: () -> Label
    ) {
        externalIsPresented = nil
        activation = .tap
        self.configuration = configuration
        self.content = GlassMenuContent(content())
        self.label = label()
    }

    /// Creates a controlled menu using the default configuration.
    init(
        isPresented: Binding<Bool>,
        @GlassMenuBuilder content: () -> [GlassMenuElement],
        @ViewBuilder label: () -> Label
    ) {
        self.init(
            isPresented: isPresented,
            configuration: GlassMenuConfiguration(),
            content: content,
            label: label
        )
    }

    /// Creates a menu whose presented state can also be controlled by a binding.
    init(
        isPresented: Binding<Bool>,
        configuration: GlassMenuConfiguration,
        activation: PresentationActivation = .tap,
        @GlassMenuBuilder content: () -> [GlassMenuElement],
        @ViewBuilder label: () -> Label
    ) {
        externalIsPresented = isPresented
        self.activation = activation
        self.configuration = configuration
        self.content = GlassMenuContent(content())
        self.label = label()
    }

    var body: some View {
        let presented = GlassMenuPresentedContent(
            content: contentIdentityStore.stabilize(content),
            layout: configuration.layout,
            selectionHaptic: configuration.haptics.selection
        )
        presenter(for: presented)
            .preparePresentation {
                GlassMenuPresentedContent(
                    content: presented.content,
                    layout: configuration.layout,
                    selectionHaptic: .none
                )
            }
            .accessibilityHint("Opens a menu of options.")
    }

    private func presenter(for presented: GlassMenuPresentedContent) -> TopPresentation<Label, GlassMenuPresentedContent> {
        if let externalIsPresented {
            TopPresentation(
                isPresented: externalIsPresented,
                configuration: configuration.presentationConfiguration,
                activation: activation
            ) {
                presented
            } source: { label }
        } else {
            TopPresentation(configuration: configuration.presentationConfiguration) {
                presented
            } source: { label }
        }
    }
}

@MainActor
private final class GlassMenuContentIdentityStore: ObservableObject {
    private var previousContent: GlassMenuContent?

    func stabilize(_ content: GlassMenuContent) -> GlassMenuContent {
        let stabilized = previousContent.map {
            content.stabilizingIdentity(from: $0)
        } ?? content
        previousContent = stabilized
        return stabilized
    }
}

@MainActor
private struct GlassMenuPresentedContent: View {
    let content: GlassMenuContent
    let layout: GlassMenuLayout
    let selectionHaptic: PresentationHapticFeedback

    @Environment(\.dismissPresentation)
    private var dismissPresentation
    @State
    private var isPerformingAction = false

    var body: some View {
        GlassMenuContentView(
            content: content,
            layout: layout,
            isInteractionEnabled: !isPerformingAction,
            onSelect: select
        )
    }

    private func select(_ item: GlassMenuItem) {
        guard item.isEnabled, !isPerformingAction else { return }
        GlassMenuSelectionHapticPlayer.play(selectionHaptic)

        if item.role == .cancel || item.dismissalBehavior == .immediately {
            dismissPresentation(afterDismissal: {
                await item.action.perform()
            })
            return
        }

        isPerformingAction = true
        Task { @MainActor in
            await item.action.perform()
            isPerformingAction = false
            if item.dismissalBehavior == .afterAction {
                dismissPresentation()
            }
        }
    }
}

@MainActor
private enum GlassMenuSelectionHapticPlayer {
    static func play(_ feedback: PresentationHapticFeedback) {
        switch feedback {
        case .none:
            break
        case .selection:
            let generator = UISelectionFeedbackGenerator()
            generator.prepare()
            generator.selectionChanged()
        case let .impact(style, intensity):
            let generator = UIImpactFeedbackGenerator(style: style.feedbackStyle)
            generator.prepare()
            generator.impactOccurred(intensity: min(max(intensity, 0), 1))
        }
    }
}

private extension PresentationImpactStyle {
    var feedbackStyle: UIImpactFeedbackGenerator.FeedbackStyle {
        switch self {
        case .light: .light
        case .medium: .medium
        case .heavy: .heavy
        case .soft: .soft
        case .rigid: .rigid
        }
    }
}

@MainActor
private extension GlassMenuConfiguration {
    var presentationConfiguration: PresentationConfiguration {
        PresentationConfiguration(
            placement: placement,
            surface: surface,
            backgroundEffect: backgroundEffect,
            haptics: PresentationHaptics(
                presentation: haptics.expansion,
                dismissal: haptics.collapse
            ),
            layout: PresentationLayout(
                preferredWidth: layout.preferredWidth,
                maximumWidth: layout.maximumWidth,
                maximumHeight: layout.maximumHeight,
                minimumHeight: layout.minimumRowHeight,
                cornerRadius: layout.cornerRadius,
                screenEdgeInsets: layout.screenEdgeInsets
            ),
            animation: animation,
            dismissesOnTapOutside: dismissesOnTapOutside
        )
    }
}
