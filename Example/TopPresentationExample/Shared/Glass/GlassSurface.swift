import SwiftUI
import TopPresentation
import UIKit

extension PresentationSurface {
    static var glass: PresentationSurface {
        tintedGlass(nil)
    }

    static func tintedGlass(_ tint: Color?) -> PresentationSurface {
        let effect = UIGlassEffect(style: .regular)
        effect.isInteractive = true
        effect.tintColor = tint.map { UIColor($0) }
        return .visualEffect(effect)
    }
}
