import SwiftUI
import Testing
import TopPresentation

/// Compiles the supported client API with one ordinary import and no implementation SPI.
@MainActor
struct PublicAPIUsageTests {
    @Test
    func sourceAndControlledPresentationsAcceptArbitraryContent() {
        _ = TopPresentation {
            DismissibleContent()
        } source: {
            Label("Edit", systemImage: "pencil")
        }
        _ = TopPresentation(
            isPresented: .constant(false),
            configuration: PresentationConfiguration(
                placement: .center,
                surface: .custom { Color.blue } reducedTransparencyFallback: { Color.white },
                layout: PresentationLayout(preferredWidth: 320)
            ),
            activation: .external
        ) {
            DismissibleContent()
                .presentationTransition(id: "title")
                .presentationSourceAlignment(.center, axes: .vertical)
        } source: {
            Text("Edit").presentationTransition(id: "title") { Text("Edit") }
        }
    }
}

private struct DismissibleContent: View {
    @Environment(\.dismissPresentation)
    private var dismiss

    var body: some View {
        Button("Done") { dismiss() }
    }
}
