import Foundation

/// Process-wide presentation controls for clients importing `PresentationInternals` SPI.
@_spi(PresentationInternals)
@MainActor
public enum PresentationControls {
    /// Enables presentation diagnostics in the unified log. Disabled by default.
    public static var isLoggingEnabled = false

    /// Immediately dismisses presentations on device rotation. Enabled by default.
    /// Changes apply to presentations that are already open as well as future presentations.
    public static var dismissesOnRotation = true

    /// Synchronously dismisses all presentations, including ones opening or closing,
    /// and cancels pending presentation requests. No dismissal animation is performed.
    public static func dismissImmediately() {
        for coordinator in coordinators.allObjects {
            coordinator.dismissImmediately()
        }
    }

    static let coordinators = NSHashTable<PresentationCoordinator>.weakObjects()
}
