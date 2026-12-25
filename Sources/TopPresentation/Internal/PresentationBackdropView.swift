import QuartzCore
import UIKit

@MainActor
final class PresentationBackdropView: UIView {
    private var blurView: UIVisualEffectView?
    private let dimView = UIView()
    private lazy var progressiveMask: CAGradientLayer = {
        let mask = CAGradientLayer()
        mask.type = .radial
        mask.locations = [0, 0.42, 1]
        return mask
    }()

    private lazy var uniformMask = CALayer()

    private var targetBlurEffect: UIBlurEffect?
    private var targetOverlayColor: UIColor = .clear
    private var progressiveConfiguration: PresentationProgressiveBlurConfiguration?
    private var contentFrame: CGRect = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true

        dimView.isUserInteractionEnabled = false
        dimView.backgroundColor = .clear
        addSubview(dimView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        blurView?.frame = bounds
        dimView.frame = bounds
        updateBlurMask()
    }

    func prepare(
        effect: PresentationBackgroundEffect,
        contentFrame: CGRect
    ) {
        let effect = effect.normalized
        self.contentFrame = contentFrame
        progressiveConfiguration = nil
        blurView?.effect = nil
        blurView?.layer.mask = nil
        dimView.backgroundColor = .clear

        if UIAccessibility.isReduceTransparencyEnabled {
            targetBlurEffect = nil
            switch ReducedTransparencyTreatment.resolve(for: effect) {
            case .clear:
                targetOverlayColor = .clear
            case let .dim(opacity):
                targetOverlayColor = UIColor.black.withAlphaComponent(opacity)
            case .opaque:
                targetOverlayColor = .systemBackground
            }
            return
        }

        switch effect {
        case .none:
            targetBlurEffect = nil
            targetOverlayColor = .clear
        case let .dim(opacity):
            targetBlurEffect = nil
            targetOverlayColor = UIColor.black.withAlphaComponent(opacity)
        case let .blur(configuration):
            targetBlurEffect = UIBlurEffect(style: configuration.style)
            targetOverlayColor = UIColor.black.withAlphaComponent(configuration.dimOpacity)
            uniformMask.backgroundColor = UIColor.black
                .withAlphaComponent(configuration.intensity)
                .cgColor
            ensureBlurView().layer.mask = uniformMask
        case let .progressiveBlur(configuration):
            targetBlurEffect = UIBlurEffect(style: .systemMaterial)
            targetOverlayColor = UIColor.black.withAlphaComponent(configuration.dimOpacity)
            progressiveConfiguration = configuration
            ensureBlurView().layer.mask = progressiveMask
        }
        updateBlurMask()
    }

    func update(contentFrame: CGRect) {
        guard self.contentFrame != contentFrame else { return }
        self.contentFrame = contentFrame
        updateBlurMask()
    }

    /// Applies the prepared backdrop state inside an animation owned by a caller.
    func applyMaterializedEffects() {
        blurView?.effect = targetBlurEffect
        dimView.backgroundColor = targetOverlayColor
    }

    /// Clears visual effects inside an animation owned by a caller.
    func applyDematerializedEffects() {
        blurView?.effect = nil
        dimView.backgroundColor = .clear
    }

    private func ensureBlurView() -> UIVisualEffectView {
        if let blurView { return blurView }
        let blurView = UIVisualEffectView(effect: nil)
        blurView.isUserInteractionEnabled = false
        blurView.frame = bounds
        insertSubview(blurView, belowSubview: dimView)
        self.blurView = blurView
        return blurView
    }

    private func updateBlurMask() {
        guard let blurView, targetBlurEffect != nil else { return }
        if progressiveConfiguration == nil {
            uniformMask.frame = blurView.bounds
            return
        }
        guard let configuration = progressiveConfiguration,
              blurView.bounds.width > 0,
              blurView.bounds.height > 0
        else {
            return
        }

        // UIVisualEffectView supports a direct mask but copies it internally, so its
        // geometry is reset after every layout or presentation-frame change.
        progressiveMask.frame = blurView.bounds
        let center = CGPoint(
            x: contentFrame.midX / blurView.bounds.width,
            y: contentFrame.midY / blurView.bounds.height
        )
        let radius = max(
            max(contentFrame.width, contentFrame.height) * configuration.radiusScale,
            80
        )
        progressiveMask.startPoint = center
        progressiveMask.endPoint = CGPoint(
            x: center.x + radius / blurView.bounds.width,
            y: center.y + radius / blurView.bounds.height
        )
        let peak = (configuration.maximumBlurRadius / 24).clamped(to: 0 ... 1)
        progressiveMask.colors = [
            UIColor.black.withAlphaComponent(peak).cgColor,
            UIColor.black.withAlphaComponent(peak * 0.68).cgColor,
            UIColor.clear.cgColor,
        ]
        blurView.layer.mask = progressiveMask
    }
}

/// A pure representation of the Reduce Transparency substitution, kept separate so the
/// accessibility behavior remains deterministic and testable without changing global state.
enum ReducedTransparencyTreatment: Equatable {
    case clear
    case dim(opacity: CGFloat)
    case opaque

    static func resolve(
        for effect: PresentationBackgroundEffect
    ) -> ReducedTransparencyTreatment {
        switch effect.normalized {
        case .none:
            .clear
        case let .dim(opacity):
            .dim(opacity: opacity)
        case .blur, .progressiveBlur:
            .opaque
        }
    }
}

private extension BinaryFloatingPoint {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
