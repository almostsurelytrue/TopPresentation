import SwiftUI

/// Values that can be faithfully forwarded across the independent UIKit hosting root.
/// Type-based `environmentObject` and app-defined keys cannot be enumerated by SwiftUI;
/// callers can still attach those dependencies directly to an item label or surface.
@MainActor
@_spi(PresentationInternals)
public struct PresentationEnvironmentSnapshot {
    public let locale: Locale
    public let calendar: Calendar
    public let timeZone: TimeZone
    public let colorScheme: ColorScheme
    public let layoutDirection: LayoutDirection
    public let dynamicTypeSize: DynamicTypeSize
    public let legibilityWeight: LegibilityWeight?
    public let displayScale: CGFloat
    public let controlSize: ControlSize
    public let openURL: OpenURLAction

    public init(
        locale: Locale,
        calendar: Calendar,
        timeZone: TimeZone,
        colorScheme: ColorScheme,
        layoutDirection: LayoutDirection,
        dynamicTypeSize: DynamicTypeSize,
        legibilityWeight: LegibilityWeight?,
        displayScale: CGFloat,
        controlSize: ControlSize,
        openURL: OpenURLAction
    ) {
        self.locale = locale
        self.calendar = calendar
        self.timeZone = timeZone
        self.colorScheme = colorScheme
        self.layoutDirection = layoutDirection
        self.dynamicTypeSize = dynamicTypeSize
        self.legibilityWeight = legibilityWeight
        self.displayScale = displayScale
        self.controlSize = controlSize
        self.openURL = openURL
    }

    @_spi(PresentationInternals)
    public func applying<Content: View>(to content: Content) -> AnyView {
        AnyView(content.transformEnvironment(\.self) { environment in
            environment.locale = locale
            environment.calendar = calendar
            environment.timeZone = timeZone
            environment.colorScheme = colorScheme
            environment.layoutDirection = layoutDirection
            environment.dynamicTypeSize = dynamicTypeSize
            environment.legibilityWeight = legibilityWeight
            environment.displayScale = displayScale
            environment.controlSize = controlSize
            environment.openURL = openURL
        })
    }
}
