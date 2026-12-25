import SwiftUI
import TopPresentation
import UIKit

/// Determines whether a presented glass slider follows the pointer exactly or snaps.
nonisolated enum GlassSliderValueMode: Hashable, Sendable {
    /// Tracks every value in the configured range without snapping.
    case continuous
    /// Snaps to multiples of `step` from the range's lower bound.
    case discrete(step: Double)
}

/// Haptic behavior for user-driven changes to a presented glass slider.
nonisolated enum GlassSliderChangeHaptics: Hashable, Sendable {
    case none
    /// Emits the system's subtle selection feedback when a discrete stop changes.
    case subtle
    /// Emits a selection tick whenever the value crosses a multiple of `step` from
    /// the configured lower bound. Smooth tracking is otherwise unchanged.
    case valueStep(step: Double)
    /// Emits an impact at each discrete stop. Intensity and impact character progress
    /// from soft at the lower bound to firm at the upper bound.
    case progressive(
        minimumIntensity: CGFloat = 0.18,
        maximumIntensity: CGFloat = 1
    )

    var normalized: GlassSliderChangeHaptics {
        switch self {
        case .none, .subtle:
            return self
        case let .valueStep(step):
            return step.isFinite && step > 0
                ? .valueStep(step: step)
                : .none
        case let .progressive(suppliedMinimum, suppliedMaximum):
            let minimum = suppliedMinimum.isFinite
                ? min(max(suppliedMinimum, 0), 1)
                : 0.18
            let maximum = suppliedMaximum.isFinite
                ? min(max(suppliedMaximum, 0), 1)
                : 1
            return .progressive(
                minimumIntensity: min(minimum, maximum),
                maximumIntensity: max(minimum, maximum)
            )
        }
    }
}

nonisolated enum GlassSliderResolvedHaptic: Equatable {
    case selection
    case impact(style: PresentationImpactStyle, intensity: CGFloat)
}

/// Value, stop, and interaction behavior for ``PresentedGlassSlider``.
nonisolated struct GlassSliderValueConfiguration: Hashable, Sendable {
    var range: ClosedRange<Double>
    var mode: GlassSliderValueMode
    /// The number of visual reference dots. Set this to zero to hide them.
    var tickCount: Int
    /// Feedback emitted as user-driven values cross meaningful boundaries.
    var changeHaptics: GlassSliderChangeHaptics

    init(
        range: ClosedRange<Double> = 0 ... 1,
        mode: GlassSliderValueMode = .continuous,
        tickCount: Int = 6,
        changeHaptics: GlassSliderChangeHaptics = .subtle
    ) {
        self.range = range
        self.mode = mode
        self.tickCount = tickCount
        self.changeHaptics = changeHaptics
        self = normalized
    }

    var normalized: GlassSliderValueConfiguration {
        var copy = self
        let suppliedLowerBound = range.lowerBound
        let lowerBound = suppliedLowerBound.isFinite
            && abs(suppliedLowerBound) < Double.greatestFiniteMagnitude / 2
            ? suppliedLowerBound
            : 0
        let suppliedUpperBound = range.upperBound
        let upperBound = suppliedUpperBound.isFinite && suppliedUpperBound > lowerBound
            ? suppliedUpperBound
            : lowerBound + 1
        let span = upperBound - lowerBound

        copy.range = lowerBound ... upperBound
        copy.tickCount = min(max(tickCount, 0), 24)
        copy.changeHaptics = changeHaptics.normalized

        if case let .valueStep(step) = copy.changeHaptics {
            copy.changeHaptics = .valueStep(
                step: min(max(step, span / 10000), span)
            )
        }

        if case let .discrete(suppliedStep) = mode {
            guard suppliedStep.isFinite, suppliedStep > 0 else {
                copy.mode = .continuous
                return copy
            }

            // Haptic changes remain meaningful and index conversion remains bounded even
            // when callers mutate a configuration with an extremely small step.
            let minimumStep = span / 10000
            copy.mode = .discrete(step: min(max(suppliedStep, minimumStep), span))
        }
        return copy
    }

    var isDiscrete: Bool {
        if case .discrete = normalized.mode {
            return true
        }
        return false
    }

    func clampedValue(_ proposedValue: Double) -> Double {
        let configuration = normalized
        let finiteValue = proposedValue.isFinite
            ? proposedValue
            : configuration.range.lowerBound
        return min(
            max(finiteValue, configuration.range.lowerBound),
            configuration.range.upperBound
        )
    }

    func resolvedValue(_ proposedValue: Double) -> Double {
        let configuration = normalized
        let lowerBound = configuration.range.lowerBound
        let upperBound = configuration.range.upperBound
        let clampedValue = configuration.clampedValue(proposedValue)

        guard case let .discrete(step) = configuration.mode else {
            return clampedValue
        }

        let regularIndex = ((clampedValue - lowerBound) / step).rounded()
        let regularValue = min(lowerBound + regularIndex * step, upperBound)

        // Include the exact upper bound as a stop when the step does not divide the span.
        return abs(upperBound - clampedValue) < abs(regularValue - clampedValue)
            ? upperBound
            : regularValue
    }

    func normalizedProgress(for value: Double) -> Double {
        let configuration = normalized
        let resolvedValue = configuration.resolvedValue(value)
        return (resolvedValue - configuration.range.lowerBound)
            / (configuration.range.upperBound - configuration.range.lowerBound)
    }

    func continuousProgress(for value: Double) -> Double {
        let configuration = normalized
        let clampedValue = configuration.clampedValue(value)
        return (clampedValue - configuration.range.lowerBound)
            / (configuration.range.upperBound - configuration.range.lowerBound)
    }

    func discreteIndex(for value: Double) -> Int? {
        let configuration = normalized
        guard case let .discrete(step) = configuration.mode else { return nil }

        let resolvedValue = configuration.resolvedValue(value)
        if resolvedValue == configuration.range.upperBound {
            return Int(
                ((configuration.range.upperBound - configuration.range.lowerBound) / step)
                    .rounded(.up)
            )
        }
        return Int(((resolvedValue - configuration.range.lowerBound) / step).rounded())
    }

    func haptic(
        from previousValue: Double,
        to proposedValue: Double
    ) -> GlassSliderResolvedHaptic? {
        let configuration = normalized
        let previousValue = configuration.clampedValue(previousValue)
        let proposedValue = configuration.clampedValue(proposedValue)

        switch configuration.changeHaptics {
        case .none:
            return nil
        case .subtle:
            guard let previousIndex = configuration.discreteIndex(for: previousValue),
                  let newIndex = configuration.discreteIndex(for: proposedValue),
                  previousIndex != newIndex
            else {
                return nil
            }
            return .selection
        case let .valueStep(step):
            let lowerBound = configuration.range.lowerBound
            let previousIndex = Int(floor((previousValue - lowerBound) / step))
            let newIndex = Int(floor((proposedValue - lowerBound) / step))
            return previousIndex == newIndex ? nil : .selection
        case let .progressive(minimumIntensity, maximumIntensity):
            guard let previousIndex = configuration.discreteIndex(for: previousValue),
                  let newIndex = configuration.discreteIndex(for: proposedValue),
                  previousIndex != newIndex
            else {
                return nil
            }
            let progress = CGFloat(configuration.normalizedProgress(for: proposedValue))
            let intensity = minimumIntensity
                + (maximumIntensity - minimumIntensity) * progress
            return .impact(
                style: Self.progressiveImpactStyle(for: progress),
                intensity: intensity
            )
        }
    }

    private static func progressiveImpactStyle(
        for progress: CGFloat
    ) -> PresentationImpactStyle {
        switch progress {
        case ..<0.25: .soft
        case ..<0.6: .light
        case ..<0.9: .medium
        default: .rigid
        }
    }
}

@MainActor
private final class GlassSliderHapticPlayer {
    private let selectionGenerator = UISelectionFeedbackGenerator()
    private var impactGenerators: [
        PresentationImpactStyle: UIImpactFeedbackGenerator
    ] = [:]

    func prepare() {
        selectionGenerator.prepare()
        for generator in impactGenerators.values {
            generator.prepare()
        }
    }

    func play(_ haptic: GlassSliderResolvedHaptic) {
        switch haptic {
        case .selection:
            selectionGenerator.selectionChanged()
            selectionGenerator.prepare()
        case let .impact(style, intensity):
            let generator = impactGenerator(for: style)
            generator.impactOccurred(intensity: intensity)
            generator.prepare()
        }
    }

    private func impactGenerator(
        for style: PresentationImpactStyle
    ) -> UIImpactFeedbackGenerator {
        if let generator = impactGenerators[style] {
            return generator
        }
        let generator = UIImpactFeedbackGenerator(style: style.uiFeedbackStyle)
        impactGenerators[style] = generator
        generator.prepare()
        return generator
    }
}

private extension PresentationImpactStyle {
    var uiFeedbackStyle: UIImpactFeedbackGenerator.FeedbackStyle {
        switch self {
        case .light: .light
        case .medium: .medium
        case .heavy: .heavy
        case .soft: .soft
        case .rigid: .rigid
        }
    }
}

nonisolated enum GlassSliderInteractionGeometry {
    // Leave room for the thumb and track to stretch inside the panel's 12-point inset.
    static let maximumRubberBandOffset: CGFloat = 6

    static func rubberBandOffset(
        for position: CGFloat,
        within bounds: ClosedRange<CGFloat>,
        dimension: CGFloat
    ) -> CGFloat {
        guard position.isFinite, dimension.isFinite, dimension > 0 else { return 0 }

        let overshoot: CGFloat
        if position < bounds.lowerBound {
            overshoot = position - bounds.lowerBound
        } else if position > bounds.upperBound {
            overshoot = position - bounds.upperBound
        } else {
            return 0
        }

        let magnitude = abs(overshoot)
        let resistance: CGFloat = 0.46
        let rubberBandedMagnitude =
            (dimension * resistance * magnitude)
            / (dimension + resistance * magnitude)
        let limitedMagnitude = min(rubberBandedMagnitude, maximumRubberBandOffset)
        return overshoot < 0 ? -limitedMagnitude : limitedMagnitude
    }

    static func stretchFraction(for rubberBandOffset: CGFloat) -> CGFloat {
        min(abs(rubberBandOffset) / maximumRubberBandOffset, 1)
    }
}

extension PresentationConfiguration {
    /// A compact presentation that grows from its launcher into a horizontal value control.
    static var horizontalSlider: PresentationConfiguration {
        PresentationConfiguration(
            placement: .center,
            surface: .material(.systemMaterial),
            backgroundEffect: .dim(opacity: 0.18),
            haptics: .subtle,
            layout: PresentationLayout(
                preferredWidth: 350,
                maximumWidth: 400,
                maximumHeight: 220,
                cornerRadius: 26,
                screenEdgeInsets: EdgeInsets(
                    top: 20,
                    leading: 16,
                    bottom: 0,
                    trailing: 16
                )
            ),
            animation: PresentationAnimationConfiguration(
                presentationDuration: 0.28,
                dismissalDuration: 0.2,
                dampingRatio: 1,
                sourceTransition: .hidden,
                containerTransition: .scale(factor: 0.18, anchor: .source),
                contentTransition: .fade,
                elementTransition: .matched
            ),
            dismissesOnTapOutside: true
        )
    }
}

@MainActor
enum GlassSliderPresentationLayoutResolver {
    static let fullWidthCanvasDimension: CGFloat = 10000

    static func resolve(
        _ configuration: PresentationConfiguration,
        showsContainerBackground: Bool
    ) -> (
        configuration: PresentationConfiguration,
        contentMaximumWidth: CGFloat
    ) {
        var resolvedConfiguration = configuration
        let suppliedMaximumWidth = configuration.layout.maximumWidth
        let maximumWidth = suppliedMaximumWidth.isFinite
            ? min(max(suppliedMaximumWidth, 44), fullWidthCanvasDimension)
            : 360
        let suppliedPreferredWidth = configuration.layout.preferredWidth
        let contentMaximumWidth = suppliedPreferredWidth.isFinite
            ? min(max(suppliedPreferredWidth, 44), maximumWidth)
            : min(280, maximumWidth)

        guard !showsContainerBackground else {
            return (resolvedConfiguration, contentMaximumWidth)
        }

        resolvedConfiguration.surface = .none
        resolvedConfiguration.layout.preferredWidth = fullWidthCanvasDimension
        resolvedConfiguration.layout.maximumWidth = fullWidthCanvasDimension

        let insets = resolvedConfiguration.layout.screenEdgeInsets
        resolvedConfiguration.layout.screenEdgeInsets = EdgeInsets(
            top: insets.top,
            leading: 0,
            bottom: insets.bottom,
            trailing: 0
        )
        return (resolvedConfiguration, contentMaximumWidth)
    }
}

/// Optional element matches used by `PresentedGlassSlider`.
nonisolated struct GlassSliderPresentationTransitions: Hashable, Sendable {
    /// Matches the source element with the slider's title.
    var titleID: String?
    /// Matches the source element with the slider's thumb.
    var thumbID: String?

    init(titleID: String? = nil, thumbID: String? = nil) {
        self.titleID = titleID
        self.thumbID = thumbID
    }

    static let none = GlassSliderPresentationTransitions()
}

/// Presents a compact, reference-style horizontal slider from an arbitrary source view.
///
/// Supply `.continuous` for smooth tracking or `.discrete(step:)` for snapped values.
/// Use `.valueStep(step:)` to retain smooth tracking with boundary ticks, or
/// `.progressive()` to ramp discrete impacts from soft to firm across the value range.
@MainActor
struct PresentedGlassSlider<Source: View>: View {
    @Binding
    private var value: Double
    private let externalIsPresented: Binding<Bool>?
    private let title: String
    private let valueConfiguration: GlassSliderValueConfiguration
    private let presentationConfiguration: PresentationConfiguration
    private let contentMaximumWidth: CGFloat
    private let transitions: GlassSliderPresentationTransitions
    private let activeTrackStyle: AnyShapeStyle
    private let valueLabel: @MainActor (Double) -> String
    private let source: Source

    init(
        value: Binding<Double>,
        title: String,
        configuration: GlassSliderValueConfiguration = GlassSliderValueConfiguration(),
        showsContainerBackground: Bool = true,
        presentationConfiguration: PresentationConfiguration? = nil,
        transitions: GlassSliderPresentationTransitions = .none,
        valueLabel: @escaping @MainActor (Double) -> String = { value in
            value.formatted(.number.precision(.fractionLength(0 ... 2)))
        },
        @ViewBuilder source: () -> Source
    ) {
        self.init(
            value: value,
            title: title,
            configuration: configuration,
            showsContainerBackground: showsContainerBackground,
            presentationConfiguration: presentationConfiguration,
            transitions: transitions,
            activeTrackStyle: Color.blue,
            valueLabel: valueLabel,
            source: source
        )
    }

    init<ActiveTrackStyle: ShapeStyle>(
        value: Binding<Double>,
        title: String,
        configuration: GlassSliderValueConfiguration = GlassSliderValueConfiguration(),
        showsContainerBackground: Bool = true,
        presentationConfiguration: PresentationConfiguration? = nil,
        transitions: GlassSliderPresentationTransitions = .none,
        activeTrackStyle: ActiveTrackStyle,
        valueLabel: @escaping @MainActor (Double) -> String = { value in
            value.formatted(.number.precision(.fractionLength(0 ... 2)))
        },
        @ViewBuilder source: () -> Source
    ) {
        _value = value
        externalIsPresented = nil
        self.title = title
        valueConfiguration = configuration.normalized
        let resolvedPresentation = GlassSliderPresentationLayoutResolver.resolve(
            presentationConfiguration ?? .horizontalSlider,
            showsContainerBackground: showsContainerBackground
        )
        self.presentationConfiguration = resolvedPresentation.configuration
        contentMaximumWidth = resolvedPresentation.contentMaximumWidth
        self.transitions = transitions
        self.activeTrackStyle = AnyShapeStyle(activeTrackStyle)
        self.valueLabel = valueLabel
        self.source = source()
    }

    init(
        value: Binding<Double>,
        isPresented: Binding<Bool>,
        title: String,
        configuration: GlassSliderValueConfiguration = GlassSliderValueConfiguration(),
        showsContainerBackground: Bool = true,
        presentationConfiguration: PresentationConfiguration? = nil,
        transitions: GlassSliderPresentationTransitions = .none,
        valueLabel: @escaping @MainActor (Double) -> String = { value in
            value.formatted(.number.precision(.fractionLength(0 ... 2)))
        },
        @ViewBuilder source: () -> Source
    ) {
        self.init(
            value: value,
            isPresented: isPresented,
            title: title,
            configuration: configuration,
            showsContainerBackground: showsContainerBackground,
            presentationConfiguration: presentationConfiguration,
            transitions: transitions,
            activeTrackStyle: Color.blue,
            valueLabel: valueLabel,
            source: source
        )
    }

    init<ActiveTrackStyle: ShapeStyle>(
        value: Binding<Double>,
        isPresented: Binding<Bool>,
        title: String,
        configuration: GlassSliderValueConfiguration = GlassSliderValueConfiguration(),
        showsContainerBackground: Bool = true,
        presentationConfiguration: PresentationConfiguration? = nil,
        transitions: GlassSliderPresentationTransitions = .none,
        activeTrackStyle: ActiveTrackStyle,
        valueLabel: @escaping @MainActor (Double) -> String = { value in
            value.formatted(.number.precision(.fractionLength(0 ... 2)))
        },
        @ViewBuilder source: () -> Source
    ) {
        _value = value
        externalIsPresented = isPresented
        self.title = title
        valueConfiguration = configuration.normalized
        let resolvedPresentation = GlassSliderPresentationLayoutResolver.resolve(
            presentationConfiguration ?? .horizontalSlider,
            showsContainerBackground: showsContainerBackground
        )
        self.presentationConfiguration = resolvedPresentation.configuration
        contentMaximumWidth = resolvedPresentation.contentMaximumWidth
        self.transitions = transitions
        self.activeTrackStyle = AnyShapeStyle(activeTrackStyle)
        self.valueLabel = valueLabel
        self.source = source()
    }

    var body: some View {
        presenter.modifier(SliderSourceValue(value: $value, valueLabel: valueLabel))
    }

    @ViewBuilder
    private var presenter: some View {
        if let externalIsPresented {
            TopPresentation(
                isPresented: externalIsPresented,
                configuration: presentationConfiguration
            ) {
                slider(value: $value)
            } source: {
                source
            }
        } else {
            TopPresentation(configuration: presentationConfiguration) {
                slider(value: $value)
            } source: {
                source
            }
            .preparePresentation {
                slider(value: .constant(valueConfiguration.range.lowerBound))
            }
        }
    }

    private func slider(value: Binding<Double>) -> some View {
        GlassSliderPresentationContent(
            value: value,
            title: title,
            configuration: valueConfiguration,
            contentMaximumWidth: contentMaximumWidth,
            transitions: transitions,
            activeTrackStyle: activeTrackStyle,
            valueLabel: valueLabel
        )
    }
}

// Keep live value updates local to the label and the presented control.
private struct SliderSourceValue: ViewModifier {
    @Binding
    var value: Double
    let valueLabel: @MainActor (Double) -> String

    func body(content: Content) -> some View {
        content.accessibilityValue(valueLabel(value))
    }
}

@MainActor
private struct GlassSliderPresentationContent: View {
    @Binding
    var value: Double
    let title: String
    let configuration: GlassSliderValueConfiguration
    let contentMaximumWidth: CGFloat
    let transitions: GlassSliderPresentationTransitions
    let activeTrackStyle: AnyShapeStyle
    let valueLabel: @MainActor (Double) -> String

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion
    @State
    private var transientValue: Double?

    var body: some View {
        let displayedLabel = valueLabel(displayedValue)
        VStack(spacing: 12) {
            HStack(spacing: 5) {
                titleView
                    .frame(maxWidth: .infinity, alignment: .trailing)

                Text(displayedLabel)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: displayedValue))
                    .animation(
                        reduceMotion ? nil : .snappy(duration: 0.18),
                        value: displayedLabel
                    )
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .monospacedDigit()
            .minimumScaleFactor(0.65)

            GlassSliderTrack(
                value: $value,
                transientValue: $transientValue,
                title: title,
                configuration: configuration,
                thumbTransitionID: transitions.thumbID,
                activeTrackStyle: activeTrackStyle,
                valueLabel: valueLabel
            )
            .presentationSourceAlignment(.center, axes: .vertical)
        }
        .padding(.horizontal, 12)
        .padding(.top, 17)
        .padding(.bottom, 8)
        .frame(maxWidth: contentMaximumWidth)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("glassSlider.presentation")
    }

    private var displayedValue: Double {
        transientValue ?? configuration.resolvedValue(value)
    }

    @ViewBuilder
    private var titleView: some View {
        if let titleID = transitions.titleID {
            titleLabel
                .presentationTransition(id: titleID) {
                    titleLabel
                }
        } else {
            titleLabel
        }
    }

    private var titleLabel: some View {
        Text(title)
            .font(.body.weight(.medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
    }
}

/// The interactive slider control used by ``PresentedGlassSlider``.
///
/// Embed this control in a custom presentation when the surrounding title,
/// actions, or supporting labels are domain-specific. `activeTrackStyle`
/// accepts any SwiftUI `ShapeStyle`, including colors, gradients, and materials.
/// The default matches ``PresentedGlassSlider``.
@MainActor
struct GlassSliderControl: View {
    @Binding
    private var value: Double
    private let title: String
    private let configuration: GlassSliderValueConfiguration
    private let activeTrackStyle: AnyShapeStyle
    private let valueLabel: @MainActor (Double) -> String

    @State
    private var transientValue: Double?

    init(
        value: Binding<Double>,
        title: String,
        configuration: GlassSliderValueConfiguration = GlassSliderValueConfiguration(),
        valueLabel: @escaping @MainActor (Double) -> String = { value in
            value.formatted(.number.precision(.fractionLength(0 ... 2)))
        }
    ) {
        self.init(
            value: value,
            title: title,
            configuration: configuration,
            activeTrackStyle: Color.blue,
            valueLabel: valueLabel
        )
    }

    init<ActiveTrackStyle: ShapeStyle>(
        value: Binding<Double>,
        title: String,
        configuration: GlassSliderValueConfiguration = GlassSliderValueConfiguration(),
        activeTrackStyle: ActiveTrackStyle,
        valueLabel: @escaping @MainActor (Double) -> String = { value in
            value.formatted(.number.precision(.fractionLength(0 ... 2)))
        }
    ) {
        _value = value
        self.title = title
        self.configuration = configuration.normalized
        self.activeTrackStyle = AnyShapeStyle(activeTrackStyle)
        self.valueLabel = valueLabel
    }

    var body: some View {
        GlassSliderTrack(
            value: $value,
            transientValue: $transientValue,
            title: title,
            configuration: configuration,
            thumbTransitionID: nil,
            activeTrackStyle: activeTrackStyle,
            valueLabel: valueLabel
        )
    }
}

@MainActor
private struct GlassSliderTrack: View {
    @Binding
    var value: Double
    @Binding
    var transientValue: Double?
    let title: String
    let configuration: GlassSliderValueConfiguration
    let thumbTransitionID: String?
    let activeTrackStyle: AnyShapeStyle
    let valueLabel: @MainActor (Double) -> String

    @Environment(\.layoutDirection)
    private var layoutDirection
    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion
    @State
    private var isDragging = false
    @State
    private var rubberBandOffset: CGFloat = 0
    @State
    private var hapticPlayer = GlassSliderHapticPlayer()

    private let trackHeight: CGFloat = 44
    private let thumbDiameter: CGFloat = 38

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, trackHeight)
            let logicalProgress = configuration.continuousProgress(for: displayedValue)
            let visualProgress = layoutDirection == .rightToLeft
                ? 1 - logicalProgress
                : logicalProgress
            let thumbInset = trackHeight / 2
            let usableWidth = max(1, width - 2 * thumbInset)
            let thumbCenterX = thumbInset + usableWidth * visualProgress
                + rubberBandOffset
            let activeWidth = min(
                width,
                max(trackHeight, logicalProgress * usableWidth + trackHeight)
            )
            let stretchFraction = GlassSliderInteractionGeometry.stretchFraction(
                for: rubberBandOffset
            )
            let stretchAnchor: UnitPoint = rubberBandOffset < 0 ? .trailing : .leading

            ZStack {
                ZStack {
                    Capsule()
                        .fill(Color(uiColor: .quaternarySystemFill))

                    Capsule()
                        .fill(activeTrackStyle)
                        .frame(width: width)
                        .mask(
                            alignment: layoutDirection == .rightToLeft
                                ? .trailing
                                : .leading
                        ) {
                            Capsule().frame(width: activeWidth)
                        }

                    tickMarks(
                        progress: logicalProgress,
                        thumbInset: thumbInset,
                        usableWidth: usableWidth
                    )
                }
                .clipShape(Capsule())

                thumb
                    .scaleEffect(
                        (isDragging ? 1.03 : 1) + 0.04 * stretchFraction
                    )
                    .position(x: thumbCenterX, y: trackHeight / 2)
            }
            .scaleEffect(
                x: 1 + 0.01 * stretchFraction,
                y: 1 + 0.035 * stretchFraction,
                anchor: stretchAnchor
            )
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if !isDragging {
                            hapticPlayer.prepare()
                        }
                        isDragging = true
                        updateInteraction(
                            for: gesture.location.x,
                            width: width,
                            thumbInset: thumbInset,
                            usableWidth: usableWidth
                        )
                    }
                    .onEnded { _ in
                        finishInteraction()
                    }
            )
            .animation(
                reduceMotion ? nil : .snappy(duration: 0.18),
                value: isDragging
            )
        }
        .frame(height: trackHeight)
        .accessibilityRepresentation {
            accessibilitySlider
        }
        .onDisappear {
            if let transientValue {
                value = configuration.resolvedValue(transientValue)
            }
        }
    }

    private var displayedValue: Double {
        transientValue ?? configuration.resolvedValue(value)
    }

    @ViewBuilder
    private var thumb: some View {
        if let thumbTransitionID {
            thumbVisual
                .presentationTransition(id: thumbTransitionID) {
                    thumbVisual
                }
        } else {
            thumbVisual
        }
    }

    private var thumbVisual: some View {
        Circle()
            .fill(.white)
            .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
            .frame(width: thumbDiameter, height: thumbDiameter)
    }

    @ViewBuilder
    private var accessibilitySlider: some View {
        let range = configuration.range
        if case let .discrete(step) = configuration.mode {
            Slider(value: accessibilityValue, in: range, step: step) {
                Text(title)
            }
            .accessibilityLabel(
                "\(title), \(valueLabel(configuration.resolvedValue(value)))"
            )
            .accessibilityIdentifier("glassSlider.control")
        } else {
            Slider(value: accessibilityValue, in: range) {
                Text(title)
            }
            .accessibilityLabel(
                "\(title), \(valueLabel(configuration.resolvedValue(value)))"
            )
            .accessibilityIdentifier("glassSlider.control")
        }
    }

    private var accessibilityValue: Binding<Double> {
        Binding(
            get: { configuration.resolvedValue(value) },
            set: { setCommittedValue($0) }
        )
    }

    @ViewBuilder
    private func tickMarks(
        progress currentProgress: Double,
        thumbInset: CGFloat,
        usableWidth: CGFloat
    ) -> some View {
        let tickCount = configuration.tickCount
        if tickCount > 0 {
            ForEach(0 ..< tickCount, id: \.self) { index in
                let progress = tickCount == 1
                    ? 0.5
                    : Double(index) / Double(tickCount - 1)
                let visualProgress = layoutDirection == .rightToLeft ? 1 - progress : progress
                let isActive = progress <= currentProgress

                Circle()
                    .fill(
                        isActive
                            ? Color.white.opacity(0.55)
                            : Color(uiColor: .tertiaryLabel)
                    )
                    .frame(width: 6, height: 6)
                    .position(
                        x: thumbInset + usableWidth * visualProgress,
                        y: trackHeight / 2
                    )
                    .accessibilityHidden(true)
            }
        }
    }

    private func updateInteraction(
        for xPosition: CGFloat,
        width: CGFloat,
        thumbInset: CGFloat,
        usableWidth: CGFloat
    ) {
        let horizontalBounds = thumbInset ... (width - thumbInset)
        rubberBandOffset = GlassSliderInteractionGeometry.rubberBandOffset(
            for: xPosition,
            within: horizontalBounds,
            dimension: usableWidth
        )
        let clampedX = min(max(xPosition, thumbInset), width - thumbInset)
        var progress = Double((clampedX - thumbInset) / usableWidth)
        if layoutDirection == .rightToLeft {
            progress = 1 - progress
        }
        let range = configuration.range
        updateTransientValue(
            range.lowerBound + progress * (range.upperBound - range.lowerBound)
        )
    }

    private func updateTransientValue(_ proposedValue: Double) {
        let previousValue = transientValue ?? configuration.resolvedValue(value)
        let clampedValue = configuration.clampedValue(proposedValue)
        let liveValue = configuration.resolvedValue(clampedValue)

        transientValue = clampedValue
        if value != liveValue {
            value = liveValue
        }

        if let haptic = configuration.haptic(
            from: previousValue,
            to: clampedValue
        ) {
            hapticPlayer.play(haptic)
        }
    }

    private func finishInteraction() {
        let finalValue = configuration.resolvedValue(
            transientValue ?? configuration.clampedValue(value)
        )
        let animation: Animation? = reduceMotion
            ? nil
            : .spring(duration: 0.4, bounce: 0.18)

        withAnimation(animation) {
            value = finalValue
            transientValue = nil
            rubberBandOffset = 0
            isDragging = false
        }
    }

    private func setCommittedValue(_ proposedValue: Double) {
        let previousValue = configuration.resolvedValue(value)
        let resolvedValue = configuration.resolvedValue(proposedValue)

        guard resolvedValue != previousValue else { return }
        value = resolvedValue

        if let haptic = configuration.haptic(
            from: previousValue,
            to: resolvedValue
        ) {
            hapticPlayer.play(haptic)
        }
    }
}
