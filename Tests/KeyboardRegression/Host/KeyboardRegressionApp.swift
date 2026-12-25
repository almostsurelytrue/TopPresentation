import SwiftUI
import TopPresentation

@main
struct KeyboardRegressionApp: App {
    var body: some Scene {
        WindowGroup { KeyboardRegressionView() }
    }
}

private struct KeyboardRegressionView: View {
    @State
    private var text = ""
    @State
    private var isPresented = false
    @State
    private var actionCount = 0
    @FocusState
    private var isFocused: Bool

    private var configuration: PresentationConfiguration {
        var value = PresentationConfiguration(
            placement: .source(.bottom),
            haptics: .none,
            dismissesOnTapOutside: !ProcessInfo.processInfo.arguments.contains("--retain-on-outside-tap")
        )
        value.layout.preferredWidth = 260
        value.animation.presentationDuration = 0.25
        value.animation.dismissalDuration = 0.25
        return value
    }

    var body: some View {
        VStack(spacing: 20) {
            TextField("Type here", text: $text)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($isFocused)
                .accessibilityIdentifier("source.text")
            Button("Present content") {
                isPresented = true
                if ProcessInfo.processInfo.arguments.contains("--keyboard-after-presentation") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        isFocused = true
                    }
                }
            }
            .accessibilityIdentifier("source.present")
            Button("Hide keyboard") { isFocused = false }
                .accessibilityIdentifier("source.hideKeyboard")
            Spacer()
            TopPresentation(
                isPresented: $isPresented,
                configuration: configuration,
                activation: .external
            ) {
                VStack(spacing: 24) {
                    Text("Presented content")
                    Text("Input: \(text)")
                        .accessibilityIdentifier("overlay.input")
                    Button("Overlay action: \(actionCount)") { actionCount += 1 }
                        .accessibilityIdentifier("overlay.action")
                    Button("Close") { isPresented = false }
                        .accessibilityIdentifier("overlay.close")
                }
                .frame(width: 260, height: 240)
                .background(.orange)
            } source: {
                Text("Presentation anchor")
            }
        }
        .padding(24)
        .ignoresSafeArea(.keyboard)
    }
}
