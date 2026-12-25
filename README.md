# TopPresentation

Present menus, pickers, and other compact SwiftUI views above the keyboard.

> [!IMPORTANT]
> Avoid full-screen views. By default, presentations close when the device rotates or the app becomes inactive.

<p align="center">
  <img src="Docs/menu-over-keyboard.gif" width="288" alt="The Attachments menu opens over the keyboard and closes with the draft still in place.">
</p>

## Example

```swift
import SwiftUI
import TopPresentation

struct ContentView: View {
    var body: some View {
        TopPresentation(configuration: .init(surface: .material())) {
            Text("All changes saved").padding()
        } source: {
            Label("Sync status", systemImage: "icloud")
        }
    }
}
```

## Configuration

By default, the presentation opens at its source and stays within the safe area. Customize presentation and behavior with `PresentationConfiguration`.

```swift
private let configuration = PresentationConfiguration(
    placement: .source(.bottomLeading),
    surface: .material(.systemThinMaterial),
    backgroundEffect: .progressiveBlur(),
    layout: .init(preferredWidth: 320, cornerRadius: 20)
)
```

TopPresentation respects Reduce Motion and Reduce Transparency. For a custom surface, use `.custom { ... } reducedTransparencyFallback: { ... }` to supply an opaque alternative.

### Match elements

Give a view in each closure the same transition ID to animate between them.

```swift
// Source
Label("Sync status", systemImage: "icloud")
    .presentationTransition(id: "status")

// Presented content
Text("All changes saved")
    .presentationTransition(id: "status")
    .padding()
```

### Prepare the first presentation

To reduce the delay on the first tap, use `.preparePresentation { Text("All changes saved").padding() }`. Use static data and avoid side effects. SwiftUI can run the sample's appearance callbacks before the user opens the presentation.
