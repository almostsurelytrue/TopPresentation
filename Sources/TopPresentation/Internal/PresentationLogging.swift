import Foundation
import OSLog
import UIKit

let presentationLog = PresentationLogger()

struct PresentationLogger {
    enum Event: String {
        case action
        case state
        case diagnostic
    }

    enum Category: String {
        case presentation = "Presentation"
        case privateRuntime = "Private Runtime"
        case windowOverlay = "Window Overlay"
    }

    enum Payload {
        case string(String, String?)
        case bool(String, Bool?)
        case int(String, Int?)

        fileprivate var formatted: String {
            switch self {
            case let .string(key, value):
                "\(key)=\(value ?? "nil")"
            case let .bool(key, value):
                "\(key)=\(value.map { String($0) } ?? "nil")"
            case let .int(key, value):
                "\(key)=\(value.map { String($0) } ?? "nil")"
            }
        }
    }

    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.toppresentation.TopPresentation",
        category: "Presentation"
    )

    func log(
        _ level: OSLogType,
        _ event: Event,
        _ message: @autoclosure () -> String,
        category: Category,
        payload: @autoclosure () -> [Payload] = []
    ) {
        guard PresentationControls.isLoggingEnabled else { return }
        let context = payload().map(\.formatted).joined(separator: " ")
        let text = "[\(category.rawValue)] \(event.rawValue): \(message())"
            + (context.isEmpty ? "" : " | \(context)")
        logger.log(level: level, "\(text, privacy: .public)")
    }
}

extension PresentationLogger.Payload {
    static func duration(_ key: String = "duration", seconds: TimeInterval) -> Self {
        .string(key, "\(seconds)s")
    }

    static func requestID(_ requestID: UUID) -> Self {
        .string("requestID", requestID.uuidString)
    }

    static func dismissReason(_ reason: PresentationDismissReason) -> Self {
        .string("dismissReason", reason.diagnosticIdentifier)
    }

    static func objectType(_ key: String, _ object: AnyObject?) -> Self {
        .string(key, object.map { String(describing: type(of: $0)) })
    }

    static func rect(_ key: String, _ rect: CGRect) -> Self {
        .string(key, NSCoder.string(for: rect))
    }

    static func sceneState(_ state: UIScene.ActivationState?) -> Self {
        .string("sceneState", state?.diagnosticIdentifier)
    }
}

extension PresentationDismissReason {
    var diagnosticIdentifier: String {
        switch self {
        case .outsideTap:
            "outsideTap"
        case .content:
            "content"
        case .selection:
            "selection"
        case .binding:
            "binding"
        case .accessibilityEscape:
            "accessibilityEscape"
        case .environment:
            "environment"
        }
    }
}

private extension UIScene.ActivationState {
    var diagnosticIdentifier: String {
        switch self {
        case .unattached:
            "unattached"
        case .foregroundActive:
            "foregroundActive"
        case .foregroundInactive:
            "foregroundInactive"
        case .background:
            "background"
        @unknown default:
            "unknown"
        }
    }
}
