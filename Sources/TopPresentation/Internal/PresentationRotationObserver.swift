import UIKit

/// Tracks physical orientation only while a presentation is active.
@MainActor
final class PresentationRotationObserver: NSObject {
    private var orientation: UIDeviceOrientation
    private let onRotation: @MainActor () -> Void

    init(
        initialOrientation: UIDeviceOrientation? = nil,
        interfaceOrientation: UIInterfaceOrientation = .unknown,
        onRotation: @escaping @MainActor () -> Void
    ) {
        self.onRotation = onRotation
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        orientation = initialOrientation ?? UIDevice.current.orientation
        // The first sensor reading can be unknown even after notifications start.
        // Seed from the source scene so its very first rotation is not missed.
        if !orientation.isPortrait, !orientation.isLandscape {
            orientation = switch interfaceOrientation {
            case .portrait: .portrait
            case .portraitUpsideDown: .portraitUpsideDown
            case .landscapeLeft: .landscapeRight
            case .landscapeRight: .landscapeLeft
            default: .unknown
            }
        }
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(deviceOrientationDidChange),
            name: UIDevice.orientationDidChangeNotification,
            object: UIDevice.current
        )
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
    }

    func orientationDidChange(to newOrientation: UIDeviceOrientation) {
        guard newOrientation.isPortrait || newOrientation.isLandscape else { return }
        let previousOrientation = orientation
        orientation = newOrientation
        guard previousOrientation.isPortrait || previousOrientation.isLandscape,
              previousOrientation != newOrientation,
              PresentationControls.dismissesOnRotation
        else { return }
        onRotation()
    }

    @objc
    private func deviceOrientationDidChange() {
        orientationDidChange(to: UIDevice.current.orientation)
    }
}
