import SwiftUI
import TopPresentation

private enum ComposerQuickValuesTransitionID {
    static let launcher = "composer.quickValues.control"

    static func value(_ index: Int) -> String {
        "composer.quickValues.value.\(index)"
    }
}

struct ComposerQuickValuesTransitionSource: View {
    let tint: Color

    var body: some View {
        ZStack {
            Color.clear
                .presentationTransition(id: ComposerQuickValuesTransitionID.launcher) {
                    ComposerQuickValuesLauncherSymbol(
                        systemImage: "plus",
                        tint: tint
                    )
                }

            ForEach(ComposerQuickValue.samples.indices, id: \.self) { index in
                Color.clear
                    .presentationTransition(id: ComposerQuickValuesTransitionID.value(index)) {
                        Color.clear
                    }
            }
        }
        .frame(width: 40, height: 40)
        .accessibilityHidden(true)
    }
}

struct ComposerQuickValuesPresentation: View {
    let onSelect: @MainActor (String) -> Void

    @Environment(\.dismissPresentation)
    private var dismissPresentation

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(ComposerQuickValue.samples.enumerated()), id: \.element.id) {
                        index, value in
                        Button {
                            dismissPresentation(afterDismissal: {
                                onSelect(value.value)
                            })
                        } label: {
                            valueCard(value, at: index)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(value.title)
                        .accessibilityValue(value.value)
                        .accessibilityIdentifier("quickValues.value.\(value.id)")
                    }
                }
                .padding(.horizontal, 2)
            }
            .scrollIndicators(.hidden)
            .frame(height: 64)
            .frame(maxHeight: .infinity, alignment: .top)

            Button {
                dismissPresentation()
            } label: {
                ComposerQuickValuesLauncherSymbol(
                    systemImage: "xmark",
                    tint: .primary
                )
                .presentationTransition(id: ComposerQuickValuesTransitionID.launcher) {
                    ComposerQuickValuesLauncherSymbol(
                        systemImage: "xmark",
                        tint: .primary
                    )
                }
                .presentationSourceAlignment(.center)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close quick values")
            .accessibilityIdentifier("quickValues.close")
        }
        .frame(maxWidth: .infinity)
        .frame(height: 112)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick values")
    }

    private func valueCard(_ value: ComposerQuickValue, at index: Int) -> some View {
        ComposerQuickValueCard(value: value)
            .presentationTransition(id: ComposerQuickValuesTransitionID.value(index)) {
                ComposerQuickValueCard(value: value)
            }
    }
}

private struct ComposerQuickValue: Identifiable {
    let id: String
    let title: String
    let value: String
    let systemImage: String
    let colors: [Color]

    static let samples = [
        ComposerQuickValue(
            id: "focus",
            title: "Focus",
            value: "24",
            systemImage: "scope",
            colors: [.indigo, .cyan]
        ),
        ComposerQuickValue(
            id: "balanced",
            title: "Balanced",
            value: "48",
            systemImage: "circle.lefthalf.filled",
            colors: [.orange, .pink]
        ),
        ComposerQuickValue(
            id: "explore",
            title: "Explore",
            value: "72",
            systemImage: "sparkles",
            colors: [.blue, .mint]
        ),
        ComposerQuickValue(
            id: "maximum",
            title: "Maximum",
            value: "96",
            systemImage: "mountain.2.fill",
            colors: [.purple, .red]
        ),
    ]
}

private struct ComposerQuickValueCard: View {
    let value: ComposerQuickValue

    var body: some View {
        ZStack {
            LinearGradient(
                colors: value.colors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Image(systemName: value.systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))

            Text(value.value)
                .font(.caption2.weight(.heavy).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(.black.opacity(0.28), in: Capsule())
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .frame(width: 86, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.white.opacity(0.2), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
    }
}

private struct ComposerQuickValuesLauncherSymbol: View {
    let systemImage: String
    let tint: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.body.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 40, height: 40)
            .background(.regularMaterial, in: Circle())
            .overlay {
                Circle()
                    .stroke(tint.opacity(0.24), lineWidth: 1)
            }
    }
}
