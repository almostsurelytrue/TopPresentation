import SwiftUI
import TopPresentation

// MARK: - Actions and menu elements

/// A main-actor menu action that safely erases either synchronous or asynchronous work.
@MainActor
struct GlassMenuAction {
    enum ExecutionKind: Hashable, Sendable {
        case synchronous
        case asynchronous
    }

    let executionKind: ExecutionKind
    private let operation: @MainActor () async -> Void

    /// Wraps a synchronous main-actor action.
    init(_ operation: @escaping @MainActor () -> Void) {
        executionKind = .synchronous
        self.operation = { operation() }
    }

    /// Wraps an asynchronous main-actor action.
    init(asynchronous operation: @escaping @MainActor () async -> Void) {
        executionKind = .asynchronous
        self.operation = operation
    }

    /// Performs the action on the main actor.
    func perform() async {
        await operation()
    }
}

/// The semantic role of an individual menu item.
enum GlassMenuItemRole: Hashable, Sendable {
    case normal
    case destructive
    /// Emphasizes the row and always dismisses before performing its action.
    case cancel
}

/// Determines when selection removes the menu relative to its action.
enum GlassMenuItemDismissalBehavior: Hashable, Sendable {
    /// Dismisses before starting the action, matching the behavior of a native menu.
    case immediately
    /// Keeps the menu visible until the action has completed, including asynchronous work.
    case afterAction
    /// Leaves the menu presented after the action completes.
    case never
}

/// A selectable, type-erased SwiftUI row in a glass menu.
@MainActor
struct GlassMenuItem: Identifiable {
    /// A stable identity retained when the item is copied by its fluent modifiers.
    let id: UUID
    let label: AnyView
    let action: GlassMenuAction
    var role: GlassMenuItemRole
    var isEnabled: Bool
    var tintColor: Color?
    var accessibilityLabel: Text?
    var accessibilityHint: Text?
    var dismissalBehavior: GlassMenuItemDismissalBehavior

    /// Creates an item from an already type-erased action and an arbitrary SwiftUI label.
    init<Label: View>(
        id: UUID = UUID(),
        role: GlassMenuItemRole = .normal,
        isEnabled: Bool = true,
        tint: Color? = nil,
        accessibilityLabel: Text? = nil,
        accessibilityHint: Text? = nil,
        dismissalBehavior: GlassMenuItemDismissalBehavior = .immediately,
        action: GlassMenuAction,
        @ViewBuilder label: () -> Label
    ) {
        self.id = id
        self.label = AnyView(label())
        self.action = action
        self.role = role
        self.isEnabled = isEnabled
        tintColor = tint
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityHint = accessibilityHint
        self.dismissalBehavior = dismissalBehavior
    }

    /// Creates an item with a synchronous main-actor action.
    init<Label: View>(
        id: UUID = UUID(),
        role: GlassMenuItemRole = .normal,
        isEnabled: Bool = true,
        tint: Color? = nil,
        accessibilityLabel: Text? = nil,
        accessibilityHint: Text? = nil,
        dismissalBehavior: GlassMenuItemDismissalBehavior = .immediately,
        action: @escaping @MainActor () -> Void,
        @ViewBuilder label: () -> Label
    ) {
        self.init(
            id: id,
            role: role,
            isEnabled: isEnabled,
            tint: tint,
            accessibilityLabel: accessibilityLabel,
            accessibilityHint: accessibilityHint,
            dismissalBehavior: dismissalBehavior,
            action: GlassMenuAction(action),
            label: label
        )
    }

    /// Creates an item with an asynchronous main-actor action.
    init<Label: View>(
        id: UUID = UUID(),
        role: GlassMenuItemRole = .normal,
        isEnabled: Bool = true,
        tint: Color? = nil,
        accessibilityLabel: Text? = nil,
        accessibilityHint: Text? = nil,
        dismissalBehavior: GlassMenuItemDismissalBehavior = .immediately,
        asyncAction: @escaping @MainActor () async -> Void,
        @ViewBuilder label: () -> Label
    ) {
        self.init(
            id: id,
            role: role,
            isEnabled: isEnabled,
            tint: tint,
            accessibilityLabel: accessibilityLabel,
            accessibilityHint: accessibilityHint,
            dismissalBehavior: dismissalBehavior,
            action: GlassMenuAction(asynchronous: asyncAction),
            label: label
        )
    }

    /// Creates a conventional text or SF Symbol label with a synchronous action.
    init(
        _ title: LocalizedStringKey,
        systemImage: String? = nil,
        id: UUID = UUID(),
        role: GlassMenuItemRole = .normal,
        isEnabled: Bool = true,
        tint: Color? = nil,
        accessibilityLabel: Text? = nil,
        accessibilityHint: Text? = nil,
        dismissalBehavior: GlassMenuItemDismissalBehavior = .immediately,
        action: @escaping @MainActor () -> Void
    ) {
        self.init(
            id: id,
            role: role,
            isEnabled: isEnabled,
            tint: tint,
            accessibilityLabel: accessibilityLabel,
            accessibilityHint: accessibilityHint,
            dismissalBehavior: dismissalBehavior,
            action: action
        ) {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
    }

    /// Creates a conventional text or SF Symbol label with an asynchronous action.
    init(
        _ title: LocalizedStringKey,
        systemImage: String? = nil,
        id: UUID = UUID(),
        role: GlassMenuItemRole = .normal,
        isEnabled: Bool = true,
        tint: Color? = nil,
        accessibilityLabel: Text? = nil,
        accessibilityHint: Text? = nil,
        dismissalBehavior: GlassMenuItemDismissalBehavior = .immediately,
        asyncAction: @escaping @MainActor () async -> Void
    ) {
        self.init(
            id: id,
            role: role,
            isEnabled: isEnabled,
            tint: tint,
            accessibilityLabel: accessibilityLabel,
            accessibilityHint: accessibilityHint,
            dismissalBehavior: dismissalBehavior,
            asyncAction: asyncAction
        ) {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
    }

    /// Returns a copy with its enabled state changed.
    func enabled(_ enabled: Bool) -> GlassMenuItem {
        var copy = self
        copy.isEnabled = enabled
        return copy
    }

    /// Returns a copy with its disabled state changed, mirroring SwiftUI terminology.
    func disabled(_ disabled: Bool = true) -> GlassMenuItem {
        enabled(!disabled)
    }

    /// Returns a copy using the supplied row tint.
    func tint(_ tint: Color?) -> GlassMenuItem {
        var copy = self
        copy.tintColor = tint
        return copy
    }

    /// Returns a copy with explicit VoiceOver text for a custom label.
    func accessibility(label: Text, hint: Text? = nil) -> GlassMenuItem {
        var copy = self
        copy.accessibilityLabel = label
        copy.accessibilityHint = hint
        return copy
    }

    /// Returns a copy with a different dismissal policy.
    func dismissal(_ behavior: GlassMenuItemDismissalBehavior) -> GlassMenuItem {
        var copy = self
        copy.dismissalBehavior = behavior
        return copy
    }

    func replacingID(_ id: UUID) -> GlassMenuItem {
        GlassMenuItem(
            id: id,
            role: role,
            isEnabled: isEnabled,
            tint: tintColor,
            accessibilityLabel: accessibilityLabel,
            accessibilityHint: accessibilityHint,
            dismissalBehavior: dismissalBehavior,
            action: action
        ) {
            label
        }
    }
}

/// A visual separator between menu items or sections.
@MainActor
struct GlassMenuDivider: Identifiable {
    let id: UUID
    let color: Color?
    let thickness: CGFloat
    let horizontalInsets: CGFloat

    init(
        id: UUID = UUID(),
        color: Color? = nil,
        thickness: CGFloat = 0.5,
        horizontalInsets: CGFloat = 8
    ) {
        self.id = id
        self.color = color
        self.thickness = thickness.glassMenuContentClamped(
            to: 0 ... 1000,
            fallback: 0.5
        )
        self.horizontalInsets = horizontalInsets.glassMenuContentClamped(
            to: 0 ... 1000,
            fallback: 8
        )
    }

    func replacingID(_ id: UUID) -> GlassMenuDivider {
        GlassMenuDivider(
            id: id,
            color: color,
            thickness: thickness,
            horizontalInsets: horizontalInsets
        )
    }
}

private extension BinaryFloatingPoint {
    nonisolated func glassMenuContentClamped(
        to range: ClosedRange<Self>,
        fallback: Self
    ) -> Self {
        guard !isNaN else { return fallback }
        return min(max(self, range.lowerBound), range.upperBound)
    }
}

/// A group of menu elements with optional type-erased SwiftUI header and footer views.
@MainActor
struct GlassMenuSection: Identifiable {
    let id: UUID
    let header: AnyView?
    let footer: AnyView?
    let elements: [GlassMenuElement]

    init(
        id: UUID = UUID(),
        header: AnyView? = nil,
        footer: AnyView? = nil,
        @GlassMenuBuilder content: () -> [GlassMenuElement]
    ) {
        self.id = id
        self.header = header
        self.footer = footer
        elements = content()
    }

    /// Creates a section with a localized semantic-text header.
    init(
        _ title: LocalizedStringKey,
        id: UUID = UUID(),
        @GlassMenuBuilder content: () -> [GlassMenuElement]
    ) {
        self.id = id
        header = AnyView(
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        )
        footer = nil
        elements = content()
    }

    /// Creates a section with an arbitrary SwiftUI header.
    init<Header: View>(
        id: UUID = UUID(),
        @ViewBuilder header: () -> Header,
        @GlassMenuBuilder content: () -> [GlassMenuElement]
    ) {
        self.id = id
        self.header = AnyView(header())
        footer = nil
        elements = content()
    }

    /// Creates a section with arbitrary SwiftUI header and footer views.
    init<Header: View, Footer: View>(
        id: UUID = UUID(),
        @ViewBuilder header: () -> Header,
        @ViewBuilder footer: () -> Footer,
        @GlassMenuBuilder content: () -> [GlassMenuElement]
    ) {
        self.id = id
        self.header = AnyView(header())
        self.footer = AnyView(footer())
        elements = content()
    }

    init(
        id: UUID,
        header: AnyView?,
        footer: AnyView?,
        elements: [GlassMenuElement]
    ) {
        self.id = id
        self.header = header
        self.footer = footer
        self.elements = elements
    }
}

/// A type-erased node emitted by ``GlassMenuBuilder``.
@MainActor
enum GlassMenuElement: Identifiable {
    case item(GlassMenuItem)
    case section(GlassMenuSection)
    case divider(GlassMenuDivider)

    var id: UUID {
        switch self {
        case let .item(item):
            item.id
        case let .section(section):
            section.id
        case let .divider(divider):
            divider.id
        }
    }
}

/// A result builder for declaratively composing menu items, sections, and dividers.
@resultBuilder
@MainActor
enum GlassMenuBuilder {
    static func buildBlock(
        _ components: [GlassMenuElement]...
    ) -> [GlassMenuElement] {
        components.flatMap { $0 }
    }

    static func buildExpression(_ expression: GlassMenuElement) -> [GlassMenuElement] {
        [expression]
    }

    static func buildExpression(_ expression: GlassMenuItem) -> [GlassMenuElement] {
        [.item(expression)]
    }

    static func buildExpression(_ expression: GlassMenuSection) -> [GlassMenuElement] {
        [.section(expression)]
    }

    static func buildExpression(_ expression: GlassMenuDivider) -> [GlassMenuElement] {
        [.divider(expression)]
    }

    static func buildOptional(
        _ component: [GlassMenuElement]?
    ) -> [GlassMenuElement] {
        component ?? []
    }

    static func buildEither(
        first component: [GlassMenuElement]
    ) -> [GlassMenuElement] {
        component
    }

    static func buildEither(
        second component: [GlassMenuElement]
    ) -> [GlassMenuElement] {
        component
    }

    static func buildArray(
        _ components: [[GlassMenuElement]]
    ) -> [GlassMenuElement] {
        components.flatMap { $0 }
    }

    static func buildLimitedAvailability(
        _ component: [GlassMenuElement]
    ) -> [GlassMenuElement] {
        component
    }
}

/// A reusable, materialized collection of menu elements.
@MainActor
struct GlassMenuContent {
    let elements: [GlassMenuElement]

    init(_ elements: [GlassMenuElement]) {
        self.elements = elements
    }

    init(@GlassMenuBuilder _ content: () -> [GlassMenuElement]) {
        elements = content()
    }

    /// Keeps positional identities stable across an in-place SwiftUI refresh. Explicit
    /// IDs still win when they match an existing element; callers should provide them
    /// whenever rows can be inserted, removed, or reordered while the menu is open.
    func stabilizingIdentity(from previous: GlassMenuContent) -> GlassMenuContent {
        GlassMenuContent(
            stabilizeElements(elements, from: previous.elements)
        )
    }

    private func stabilizeElements(
        _ current: [GlassMenuElement],
        from previous: [GlassMenuElement]
    ) -> [GlassMenuElement] {
        let previousByID = Dictionary(
            previous.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let previousIndicesByID = Dictionary(
            previous.enumerated().map { ($1.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let hasStructuralChange = current.count != previous.count
            || zip(current, previous).contains { pair in
                !sameElementKind(pair.0, pair.1)
            }
            || current.enumerated().contains { index, element in
                guard let oldIndex = previousIndicesByID[element.id] else { return false }
                return oldIndex != index
            }

        return current.enumerated().map { index, element in
            if let exact = previousByID[element.id] {
                return stabilizeElement(element, from: exact)
            }
            guard !hasStructuralChange, previous.indices.contains(index) else {
                return element
            }
            return stabilizeElement(element, from: previous[index])
        }
    }

    private func sameElementKind(
        _ lhs: GlassMenuElement,
        _ rhs: GlassMenuElement
    ) -> Bool {
        switch (lhs, rhs) {
        case (.item, .item), (.section, .section), (.divider, .divider):
            return true
        default:
            return false
        }
    }

    private func stabilizeElement(
        _ current: GlassMenuElement,
        from previous: GlassMenuElement
    ) -> GlassMenuElement {
        switch (current, previous) {
        case let (.item(item), .item(oldItem)):
            return .item(item.replacingID(oldItem.id))
        case let (.divider(divider), .divider(oldDivider)):
            return .divider(divider.replacingID(oldDivider.id))
        case let (.section(section), .section(oldSection)):
            return .section(
                GlassMenuSection(
                    id: oldSection.id,
                    header: section.header,
                    footer: section.footer,
                    elements: stabilizeElements(
                        section.elements,
                        from: oldSection.elements
                    )
                )
            )
        default:
            return current
        }
    }
}
