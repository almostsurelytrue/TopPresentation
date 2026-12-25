import SwiftUI
import TopPresentation

/// Only the destination supplies a visual. Its size and position come from
/// the two real views, including when the keyboard moves the thumbnail.
struct HeroExample: View {
    let caption: String
    let photo: SamplePhoto

    private let configuration = PresentationConfiguration(
        placement: .center,
        backgroundEffect: .dim(opacity: 0.48),
        layout: PresentationLayout(preferredWidth: 432, maximumWidth: 432),
        animation: PresentationAnimationConfiguration(
            presentationDuration: 0.36,
            dismissalDuration: 0.28,
            dampingRatio: 1,
            sourceTransition: .hidden,
            containerTransition: .identity,
            contentTransition: .identity,
            elementTransition: .matched
        )
    )

    var body: some View {
        TopPresentation(configuration: configuration) {
            ExpandedArtwork(photo: photo)
        } source: {
            VStack(spacing: 14) {
                Landscape(photo: photo)
                    .frame(width: 144)
                    .presentationTransition(id: "landscape")
                    .accessibilityLabel("Expand landscape")
                Text(caption)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .accessibilityIdentifier("sample.selectionStatus")
            }
        }
        .preparePresentation { ExpandedArtwork(photo: .sunset) }
        .accessibilityIdentifier("sample.hero")
    }
}

private struct ExpandedArtwork: View {
    let photo: SamplePhoto
    @Environment(\.dismissPresentation)
    private var dismiss

    var body: some View {
        Button { dismiss() } label: {
            Landscape(photo: photo)
                .presentationTransition(id: "landscape") { Landscape(photo: photo) }
        }
        .buttonStyle(ArtworkButtonStyle())
        .accessibilityLabel("Close landscape")
        .accessibilityIdentifier("sample.hero.close")
    }
}

private struct ArtworkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// Local samples for the attachment shortcut. No photo-library access is needed.
enum SamplePhoto: String, CaseIterable {
    case sunset = "Sunset"
    case morning = "Morning"
    case twilight = "Twilight"
    case aurora = "Aurora"

    var sky: [Color] {
        switch self {
        case .sunset:
            [
                Color(red: 0.37, green: 0.30, blue: 0.82),
                Color(red: 1, green: 0.48, blue: 0.56),
                Color(red: 1, green: 0.78, blue: 0.46)
            ]
        case .morning: [.blue, .cyan, .yellow]
        case .twilight: [.indigo, .purple, .pink]
        case .aurora: [.black, .teal, .mint]
        }
    }
}

/// A resolution-independent illustration with the same proportions at every size.
struct Landscape: View {
    let photo: SamplePhoto

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 480, y: size.height / 300)
            let canvas = CGRect(x: 0, y: 0, width: 480, height: 300)
            context.clip(to: Path(roundedRect: canvas, cornerRadius: 32, style: .continuous))
            context.fill(Path(canvas), with: .linearGradient(
                Gradient(colors: photo.sky),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: 196)
            ))
            context.fill(
                Path(ellipseIn: CGRect(x: 269, y: 73, width: 98, height: 98)),
                with: .color(Color(red: 1, green: 0.94, blue: 0.71))
            )

            func ridge(_ points: [CGPoint], color: Color) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: 300))
                for point in points { path.addLine(to: point) }
                path.addLine(to: CGPoint(x: 480, y: 300))
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }

            ridge([
                .init(x: 0, y: 135),
                .init(x: 115, y: 180),
                .init(x: 204, y: 124),
                .init(x: 334, y: 181),
                .init(x: 480, y: 100)
            ], color: Color(red: 0.64, green: 0.28, blue: 0.56))
            ridge([
                .init(x: 0, y: 161),
                .init(x: 156, y: 210),
                .init(x: 274, y: 158),
                .init(x: 374, y: 190),
                .init(x: 480, y: 134)
            ], color: Color(red: 0.34, green: 0.20, blue: 0.52))
            ridge([
                .init(x: 0, y: 108),
                .init(x: 124, y: 184),
                .init(x: 267, y: 223),
                .init(x: 480, y: 187)
            ], color: Color(red: 0.17, green: 0.13, blue: 0.38))
            ridge([
                .init(x: 0, y: 276),
                .init(x: 199, y: 239),
                .init(x: 353, y: 218),
                .init(x: 480, y: 165)
            ], color: Color(red: 0.08, green: 0.08, blue: 0.22))
        }
        .aspectRatio(1.6, contentMode: .fit)
    }
}

#Preview { HeroExample(caption: "Tap to expand", photo: .sunset) }
