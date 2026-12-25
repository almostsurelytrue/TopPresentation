import SwiftUI
import TopPresentation

/// The same symbol travels from the composer into the section header.
private struct AttachmentButtonIcon: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "plus")
            .font(.system(size: size * 0.55, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: size, height: size)
    }
}

/// Ordinary example content with immediate, delayed, and retained actions.
private enum DemoMenuContent {
    static func make(
        retainedSelectionCount: Int,
        onSelect: @escaping @MainActor @Sendable (String) -> Void,
        onSchedule: @escaping @MainActor @Sendable () async -> Void,
        onKeepOpen: @escaping @MainActor @Sendable () -> Void,
        onDelete: @escaping @MainActor @Sendable () -> Void
    ) -> GlassMenuContent {
        GlassMenuContent {
            GlassMenuSection {
                HStack(spacing: 8) {
                    AttachmentButtonIcon(size: 24)
                        .presentationTransition(id: "composer.attachments") { AttachmentButtonIcon(size: 24) }
                        .presentationSourceAlignment(.center, axes: .horizontal)
                        .accessibilityHidden(true)
                    Text("Attachments")
                        .font(.subheadline.weight(.semibold))
                }
            } content: {
                for attachment in Attachment.allCases {
                    GlassMenuItem(action: { onSelect(attachment.rawValue) }) {
                        Label(attachment.rawValue, systemImage: attachment.symbol)
                    }
                }
            }
            GlassMenuDivider()
            GlassMenuItem(
                "Send Later", systemImage: "clock", dismissalBehavior: .afterAction,
                asyncAction: onSchedule
            )
            GlassMenuItem(
                "Keep Open (\(retainedSelectionCount))", systemImage: "pin",
                dismissalBehavior: .never, action: onKeepOpen
            )
            GlassMenuItem("Unavailable Action", systemImage: "lock") {}.disabled()
            GlassMenuItem(
                "Delete Draft", systemImage: "trash", role: .destructive, action: onDelete
            )
            GlassMenuItem("Cancel", role: .cancel) {}
        }
    }

    private enum Attachment: String, CaseIterable {
        case camera = "Camera"
        case photos = "Photos"
        case files = "Files"

        var symbol: String {
            switch self {
            case .camera: "camera"
            case .photos: "photo.on.rectangle"
            case .files: "folder"
            }
        }
    }
}

struct AttachmentMenu: View {
    @Binding
    var message: String
    @Binding
    var lastAction: String
    @Binding
    var photo: SamplePhoto
    @State
    private var isMenuPresented = false
    @State
    private var retainedSelectionCount = 0
    @State
    private var isPickerPresented = false
    @State
    private var pressTrigger = false
    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    private static let holdDuration = 0.35

    var body: some View {
        TopPresentation(
            isPresented: $isPickerPresented,
            configuration: DemoConfiguration.photos,
            activation: .external
        ) {
            SamplePhotoPicker { selection in
                photo = selection
                lastAction = "\(selection.rawValue) selected"
            }
        } source: {
            attachmentButton
                .overlay {
                    Color.clear
                        .frame(width: 28, height: 28)
                        .presentationTransition(id: "composer.photos")
                        .allowsHitTesting(false)
                }
        }
        .preparePresentation { SamplePhotoPicker { _ in } }
        .contentShape(Rectangle())
        .onTapGesture {
            if !isPickerPresented { isMenuPresented = true }
        }
        .simultaneousGesture(
            LongPressGesture(minimumDuration: Self.holdDuration)
                .onChanged { _ in
                    if !reduceMotion { pressTrigger.toggle() }
                }
                .onEnded { _ in isPickerPresented = true }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Attachments")
        .accessibilityIdentifier("sample.glassMenu")
        .accessibilityHint("Tap for attachments or hold for sample photos.")
        .accessibilityAction { isMenuPresented = true }
        .accessibilityAction(named: "Show sample photos") { isPickerPresented = true }
    }

    private var attachmentButton: some View {
        GlassMenu(isPresented: $isMenuPresented, configuration: DemoConfiguration.menu, activation: .external) {
            for element in menuContent.elements {
                element
            }
        } label: {
            AttachmentButtonIcon(size: 40)
                // Return to the marker's exact size before the matched visual takes over.
                    .keyframeAnimator(initialValue: 1.0, trigger: pressTrigger) { icon, scale in
                        icon.scaleEffect(scale)
                    } keyframes: { _ in
                        CubicKeyframe(0.88, duration: Self.holdDuration * 0.4)
                        CubicKeyframe(1, duration: Self.holdDuration * 0.6)
                    }
                    .presentationTransition(id: "composer.attachments")
                    .frame(height: 52)
        }
    }

    private var menuContent: GlassMenuContent {
        DemoMenuContent.make(
            retainedSelectionCount: retainedSelectionCount,
            onSelect: { lastAction = "\($0) selected" },
            onSchedule: {
                lastAction = "Scheduling message…"
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                lastAction = "Message scheduled"
            },
            onKeepOpen: { retainedSelectionCount += 1 },
            onDelete: {
                message = ""
                lastAction = "Draft deleted"
            }
        )
    }
}

private struct SamplePhotoPicker: View {
    let select: (SamplePhoto) -> Void
    @Environment(\.dismissPresentation)
    private var dismiss
    @Environment(\.colorScheme)
    private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(SamplePhoto.allCases, id: \.self) { photo in
                    Button {
                        dismiss(afterDismissal: { select(photo) })
                    } label: {
                        thumbnail(for: photo)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(photo.rawValue)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)

            ZStack(alignment: .leading) {
                Text("Sample photos")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 48)
                Button { dismiss() } label: {
                    closeIcon
                        .presentationTransition(id: "composer.photos") { closeIcon }
                        .rotationEffect(.degrees(45))
                        .frame(width: 44, height: 52)
                        .contentShape(Rectangle())
                        .presentationSourceAlignment(.center)
                }
                .buttonStyle(CloseButtonStyle())
                .accessibilityLabel("Close sample photos")
                .accessibilityIdentifier("sample.photos.close")
            }
            .padding(.horizontal, 4)
        }
    }

    // The inert preparation sample renders the four small previews once. Keep the
    // full-size artwork vector-based so opening the hero never scales a thumbnail.
    private static var previews: [ColorScheme: [SamplePhoto: UIImage]] = [:]

    @ViewBuilder
    private func thumbnail(for photo: SamplePhoto) -> some View {
        if let image = previewImage(for: photo) {
            Image(uiImage: image).resizable().aspectRatio(1.6, contentMode: .fit)
        } else {
            Landscape(photo: photo)
        }
    }

    private func previewImage(for photo: SamplePhoto) -> UIImage? {
        if let image = Self.previews[colorScheme]?[photo] { return image }
        let artwork = Landscape(photo: photo)
            .frame(width: 120, height: 75)
            .environment(\.colorScheme, colorScheme)
        let renderer = ImageRenderer(content: AnyView(artwork))
        renderer.scale = 3
        let image = renderer.uiImage
        Self.previews[colorScheme, default: [:]][photo] = image
        return image
    }

    private var closeIcon: some View {
        AttachmentButtonIcon(size: 40)
            .frame(width: 28, height: 28)
    }

    private struct CloseButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { configuration.label }
    }
}
