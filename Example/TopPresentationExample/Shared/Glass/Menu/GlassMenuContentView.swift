import SwiftUI
import TopPresentation

@MainActor
struct GlassMenuContentView: View {
    let content: GlassMenuContent
    let layout: GlassMenuLayout
    let isInteractionEnabled: Bool
    let onSelect: @MainActor (GlassMenuItem) -> Void

    var body: some View {
        GlassMenuElementsView(
            elements: content.elements,
            layout: layout,
            isInteractionEnabled: isInteractionEnabled,
            onSelect: onSelect
        )
        .padding(layout.contentInsets)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }
}

@MainActor
private struct GlassMenuElementsView: View {
    let elements: [GlassMenuElement]
    let layout: GlassMenuLayout
    let isInteractionEnabled: Bool
    let onSelect: @MainActor (GlassMenuItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: layout.itemSpacing) {
            ForEach(elements) { element in
                elementView(element)
            }
        }
    }

    @ViewBuilder
    private func elementView(_ element: GlassMenuElement) -> some View {
        switch element {
        case let .item(item):
            GlassMenuItemButton(
                item: item,
                layout: layout,
                isInteractionEnabled: isInteractionEnabled,
                onSelect: onSelect
            )
        case let .section(section):
            GlassMenuSectionView(
                section: section,
                layout: layout,
                isInteractionEnabled: isInteractionEnabled,
                onSelect: onSelect
            )
            .padding(.vertical, layout.sectionSpacing / 2)
        case let .divider(divider):
            Rectangle()
                .fill(divider.color ?? Color(uiColor: .separator))
                .frame(height: divider.thickness)
                .padding(.horizontal, divider.horizontalInsets)
                .padding(.vertical, max(2, layout.itemSpacing))
                .accessibilityHidden(true)
        }
    }
}

@MainActor
private struct GlassMenuSectionView: View {
    let section: GlassMenuSection
    let layout: GlassMenuLayout
    let isInteractionEnabled: Bool
    let onSelect: @MainActor (GlassMenuItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: max(4, layout.itemSpacing)) {
            if let header = section.header {
                header
                    .padding(.horizontal, layout.rowInsets.leading)
                    .padding(.bottom, 2)
                    .accessibilityAddTraits(.isHeader)
            }

            GlassMenuElementsView(
                elements: section.elements,
                layout: layout,
                isInteractionEnabled: isInteractionEnabled,
                onSelect: onSelect
            )

            if let footer = section.footer {
                footer
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, layout.rowInsets.leading)
                    .padding(.top, 2)
            }
        }
    }
}

@MainActor
private struct GlassMenuItemButton: View {
    let item: GlassMenuItem
    let layout: GlassMenuLayout
    let isInteractionEnabled: Bool
    let onSelect: @MainActor (GlassMenuItem) -> Void

    var body: some View {
        let button = Button {
            onSelect(item)
        } label: {
            item.label
                .font(.body)
                .fontWeight(item.role == .cancel ? .semibold : nil)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(layout.rowInsets)
                .frame(minHeight: layout.minimumRowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(GlassMenuRowButtonStyle())
        .foregroundStyle(foregroundStyle)
        .disabled(!item.isEnabled || !isInteractionEnabled)
        .opacity(item.isEnabled ? 1 : 0.45)
        .accessibilityIdentifier("glassMenu.item.\(item.id.uuidString)")

        if let label = item.accessibilityLabel, let hint = item.accessibilityHint {
            button
                .accessibilityLabel(label)
                .accessibilityHint(hint)
        } else if let label = item.accessibilityLabel {
            button.accessibilityLabel(label)
        } else if let hint = item.accessibilityHint {
            button.accessibilityHint(hint)
        } else {
            button
        }
    }

    private var foregroundStyle: Color {
        if let tint = item.tintColor {
            return tint
        }
        switch item.role {
        case .destructive:
            return Color(uiColor: .systemRed)
        case .normal, .cancel:
            return Color(uiColor: .label)
        }
    }
}

private struct GlassMenuRowButtonStyle: ButtonStyle {
    @Environment(\.colorSchemeContrast)
    private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        Color.primary.opacity(
                            configuration.isPressed
                                ? (contrast == .increased ? 0.18 : 0.11)
                                : 0
                        )
                    )
            }
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
