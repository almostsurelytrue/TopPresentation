@_spi(PresentationInternals) import TopPresentation

/// Compiles SPI client usage without granting access to internal implementation types.
@MainActor
private func configurePresentationControls() {
    PresentationControls.isLoggingEnabled = true
    PresentationControls.dismissesOnRotation = false
    PresentationControls.dismissImmediately()
}
