import AppKit
import CoreGraphics
import ScreenCaptureKit

/// A tiny grayscale thumbnail of a window, used to reuse the last verdict instead of
/// calling the model again when the window hasn't visibly changed.
struct ScreenFingerprint: Equatable {
    static let side = 16

    let windowKey: String
    let luminance: [UInt8]

    func closelyMatches(_ other: ScreenFingerprint) -> Bool {
        guard windowKey == other.windowKey,
              !luminance.isEmpty,
              luminance.count == other.luminance.count else {
            return false
        }

        let difference = zip(luminance, other.luminance).reduce(0) { total, pair in
            total + abs(Int(pair.0) - Int(pair.1))
        }

        return Double(difference) / Double(luminance.count) < 4
    }
}

struct FrontWindowIdentity: Equatable {
    let id: CGWindowID
    let title: String?
}

struct FrontWindowSnapshot {
    let window: FrontWindowIdentity
    let appName: String
    let windowTitle: String?
    let image: CGImage
    let fingerprint: ScreenFingerprint
}

enum FrontWindowCaptureError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        "macOS did not return a screenshot."
    }
}

enum FrontWindowCapture {
    private static let maximumSide: CGFloat = 1280

    static var currentWindow: FrontWindowIdentity? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return nil
        }
        return frontmostWindow(of: app.processIdentifier)
    }

    /// Captures the app's frontmost window, or returns nil when it has no visible window.
    static func capture(of app: NSRunningApplication) async throws -> FrontWindowSnapshot? {
        guard let identity = frontmostWindow(of: app.processIdentifier) else {
            return nil
        }

        let content = try await shareableContent()

        guard let window = content.windows.first(where: { $0.windowID == identity.id }) else {
            return nil
        }

        let image = try await screenshot(of: window)
        let title = window.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let windowTitle = title?.isEmpty == false ? title : nil
        let appIdentifier = app.bundleIdentifier ?? app.localizedName ?? "unknown"

        return FrontWindowSnapshot(
            window: identity,
            appName: app.localizedName ?? appIdentifier,
            windowTitle: windowTitle,
            image: image,
            fingerprint: ScreenFingerprint(
                windowKey: "\(appIdentifier)\u{1F}\(windowTitle ?? "")",
                luminance: luminance(of: image)
            )
        )
    }

    private static func frontmostWindow(of processIdentifier: pid_t) -> FrontWindowIdentity? {
        // On-screen windows are listed from front to back.
        let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] ?? []

        for info in windows {
            guard info[kCGWindowOwnerPID as String] as? pid_t == processIdentifier,
                  info[kCGWindowLayer as String] as? Int == 0,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary),
                  bounds.width >= 200,
                  bounds.height >= 150,
                  let windowID = info[kCGWindowNumber as String] as? CGWindowID else {
                continue
            }

            return FrontWindowIdentity(id: windowID, title: info[kCGWindowName as String] as? String)
        }

        return nil
    }

    private static func screenshot(of window: SCWindow) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        let size = window.frame.size
        let scale = min(1, maximumSide / max(size.width, size.height, 1))

        configuration.width = max(1, Int(size.width * scale))
        configuration.height = max(1, Int(size.height * scale))
        configuration.scalesToFit = true
        configuration.showsCursor = false

        return try await withCheckedThrowingContinuation { continuation in
            SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            ) { image, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let image {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: FrontWindowCaptureError.unavailable)
                }
            }
        }
    }

    private static func shareableContent() async throws -> SCShareableContent {
        try await withCheckedThrowingContinuation { continuation in
            SCShareableContent.getExcludingDesktopWindows(
                true,
                onScreenWindowsOnly: true
            ) { content, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let content {
                    continuation.resume(returning: content)
                } else {
                    continuation.resume(throwing: FrontWindowCaptureError.unavailable)
                }
            }
        }
    }

    private static func luminance(of image: CGImage) -> [UInt8] {
        let side = ScreenFingerprint.side
        var pixels = [UInt8](repeating: 0, count: side * side)

        let didDraw = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else {
                return false
            }

            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }

        return didDraw ? pixels : []
    }
}
