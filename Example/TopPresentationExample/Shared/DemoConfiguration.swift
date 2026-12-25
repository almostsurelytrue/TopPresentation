import SwiftUI
import TopPresentation

enum DemoConfiguration {
    // Use the same edges for the composer and its expanded controls.
    static let maximumWidth: CGFloat = 480
    static let cornerRadius: CGFloat = 26
    static let insets = EdgeInsets(top: 12, leading: 12, bottom: 8, trailing: 12)

    static var control: PresentationConfiguration {
        var configuration = PresentationConfiguration.horizontalSlider
        configuration.layout.preferredWidth = maximumWidth
        configuration.layout.maximumWidth = maximumWidth
        configuration.layout.cornerRadius = cornerRadius
        configuration.layout.screenEdgeInsets = insets
        configuration.backgroundEffect = .none
        return configuration
    }

    static var photos: PresentationConfiguration {
        var configuration = control
        configuration.surface = .color(Color(uiColor: .secondarySystemGroupedBackground))
        configuration.animation = PresentationAnimationConfiguration(
            presentationDuration: 0.35,
            dismissalDuration: 0.26,
            dampingRatio: 1,
            sourceTransition: .hidden,
            containerTransition: .fade,
            contentTransition: .offset(CGSize(width: 0, height: 10)),
            elementTransition: .matched
        )
        return configuration
    }

    static var menu: GlassMenuConfiguration {
        GlassMenuConfiguration(
            anchor: .center,
            surface: .material(.systemMaterial),
            backgroundEffect: .dim(opacity: 0.18),
            layout: GlassMenuLayout(
                preferredWidth: maximumWidth,
                maximumWidth: maximumWidth,
                maximumHeight: 500,
                minimumRowHeight: 48,
                contentInsets: EdgeInsets(top: 10, leading: 6, bottom: 8, trailing: 6),
                rowInsets: EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8),
                itemSpacing: 0,
                cornerRadius: cornerRadius,
                screenEdgeInsets: insets
            ),
            animation: PresentationAnimationConfiguration(
                dampingRatio: 1,
                sourceTransition: .hidden,
                containerTransition: .scale(factor: 0.025, anchor: .source),
                contentTransition: .fade,
                elementTransition: .matched
            )
        )
    }
}
