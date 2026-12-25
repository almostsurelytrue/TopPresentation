import SwiftUI
import TopPresentation

struct ContentView: View {
    @State
    private var lastAction = ""
    @State
    private var photo = SamplePhoto.sunset
    @FocusState
    private var composerIsFocused: Bool

    var body: some View {
        ViewThatFits(in: .vertical) {
            HeroExample(caption: lastAction.isEmpty ? "Tap to expand" : lastAction, photo: photo)
                .fixedSize(horizontal: false, vertical: true)
            // In compact landscape the keyboard can leave room only for the composer.
            Color.clear
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { composerIsFocused = false }
        }
        .safeAreaInset(edge: .bottom, spacing: 8) {
            Composer(lastAction: $lastAction, photo: $photo, composerIsFocused: $composerIsFocused)
        }
    }
}

private struct Composer: View {
    @Binding
    var lastAction: String
    @Binding
    var photo: SamplePhoto
    @FocusState.Binding
    var composerIsFocused: Bool
    @State
    private var message = ""
    @Environment(\.dynamicTypeSize)
    private var typeSize
    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    var body: some View {
        let canSend = message.contains { !$0.isWhitespace }
        let expanded = composerIsFocused || !message.isEmpty || typeSize.isAccessibilitySize

        // Keep the same field and presentation anchors mounted as the toolbar rearranges.
        ZStack(alignment: .bottom) {
            TextField(
                "Message", text: $message,
                prompt: Text("Ask anything").foregroundColor(Color(uiColor: .secondaryLabel)),
                axis: .vertical
            )
            .focused($composerIsFocused)
            .multilineTextAlignment(expanded ? .leading : .center)
            .lineLimit(1 ... 4)
            .textFieldStyle(.plain)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .onTapGesture { composerIsFocused = true }
            .padding(.leading, expanded ? 14 : 48)
            .padding(.trailing, expanded ? 14 : 92)
            .padding(.bottom, expanded ? 44 : 0)
            .padding(.vertical, 4)
            .accessibilityIdentifier("sample.messageField")
            .onSubmit(sendMessage)

            HStack(spacing: 0) {
                AttachmentMenu(message: $message, lastAction: $lastAction, photo: $photo)
                if !expanded { Spacer(minLength: 0) }
                DetailButton(expanded: expanded)
                if expanded { Spacer(minLength: 0) }
                LevelButton(filled: !canSend)
                if canSend {
                    sendButton.transition(.identity)
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: DemoConfiguration.maximumWidth)
        .background {
            // Size the surface in the same layout pass as the controls during keyboard travel.
            let shape = RoundedRectangle(cornerRadius: DemoConfiguration.cornerRadius)
            shape
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                .shadow(color: .black.opacity(0.09), radius: 12, y: 3)
                .overlay {
                    shape.strokeBorder(Color(uiColor: .separator).opacity(0.45), lineWidth: 0.5)
                }
        }
        // Let the keyboard move the whole bar, even if Send changes its contents mid-flight.
        .geometryGroup()
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: expanded)
        .padding(.horizontal, DemoConfiguration.insets.leading)
        .padding(.bottom, DemoConfiguration.insets.bottom)
    }

    private var sendButton: some View {
        Button(action: sendMessage) {
            Image(systemName: "arrow.up")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color(uiColor: .systemBackground))
                .frame(width: 36, height: 36)
                .background(Color(uiColor: .label), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Send message")
        .accessibilityIdentifier("sample.send")
    }

    private func sendMessage() {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        composerIsFocused = false
        lastAction = "Sent “\(trimmed)”"
        message = ""
    }
}

private struct DetailButton: View {
    let expanded: Bool
    @State
    private var detail = 3.0
    @Environment(\.dynamicTypeSize)
    private var typeSize

    var body: some View {
        PresentedGlassSlider(
            value: $detail,
            title: "Detail",
            configuration: GlassSliderValueConfiguration(
                range: 0 ... 5,
                mode: .discrete(step: 1),
                tickCount: 6,
                changeHaptics: .subtle
            ),
            presentationConfiguration: DemoConfiguration.control,
            transitions: GlassSliderPresentationTransitions(titleID: "composer.detail.title"),
            valueLabel: Self.valueLabel
        ) {
            HStack(spacing: 5) {
                title
                    .presentationTransition(id: "composer.detail.title") { title }
                if showsValue {
                    ValueLabel(value: $detail)
                }
            }
            .padding(.horizontal, showsValue ? 6 : 0)
            // Keep the outgoing text from fading below the shrinking composer.
            .id(showsValue)
            .transition(.identity)
        }
        .accessibilityLabel("Adjust response detail")
        .accessibilityIdentifier("sample.glassSlider")
        .accessibilityHint("Opens a horizontal detail slider.")
    }

    private var showsValue: Bool { expanded && !typeSize.isAccessibilitySize }

    private struct ValueLabel: View {
        @Binding
        var value: Double

        var body: some View {
            Text(DetailButton.valueLabel(value))
                .foregroundStyle(Color(uiColor: .secondaryLabel))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var title: some View {
        if showsValue {
            Text("Detail").font(.body.weight(.medium)).fixedSize()
        } else {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 19, weight: .medium))
        }
    }

    private static func valueLabel(_ value: Double) -> String {
        let labels = ["Minimum", "Low", "Medium", "High", "Very high", "Maximum"]
        return labels[min(max(Int(value.rounded()), 0), labels.count - 1)]
    }
}

private struct LevelButton: View {
    let filled: Bool
    @State
    private var level = 62.0

    var body: some View {
        PresentedGlassSlider(
            value: $level,
            title: "Level",
            configuration: GlassSliderValueConfiguration(
                range: 0 ... 100,
                mode: .continuous,
                tickCount: 0,
                changeHaptics: .valueStep(step: 1)
            ),
            presentationConfiguration: DemoConfiguration.control,
            transitions: GlassSliderPresentationTransitions(thumbID: "composer.continuous.thumb"),
            valueLabel: { ($0 / 100).formatted(.percent.precision(.fractionLength(0))) }
        ) {
            waveform
                // Replace only the glyph. Reusing its old position would animate it through
                // the Detail icon as the keyboard moves the compact bar back down.
                    .id(filled)
                    .transition(.identity)
                    .presentationTransition(id: "composer.continuous.thumb") { waveform }
        }
        .accessibilityLabel("Adjust continuous level")
        .accessibilityIdentifier("sample.continuousGlassSlider")
        .accessibilityHint("Opens a continuous horizontal level slider.")
    }

    private var waveform: some View {
        HStack(spacing: 2.5) {
            Capsule().frame(width: 2.5, height: 9)
            Capsule().frame(width: 2.5, height: 19)
            Capsule().frame(width: 2.5, height: 14)
            Capsule().frame(width: 2.5, height: 7)
        }
        .foregroundStyle(Color(uiColor: filled ? .systemBackground : .label))
        .frame(width: 36, height: 36)
        .background(filled ? Color(uiColor: .label) : Color.clear, in: Circle())
    }
}

#Preview { ContentView() }
