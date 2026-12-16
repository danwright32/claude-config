// DesignScoreCapture.swift: the SwiftUI adapter of the design match score (claude-config#1364).
//
// Copy this file into the app's UI snapshot test target (it is test code: it renders real views to
// pictures). A test then draws the BUILT side of every frame of the settled design:
//
//     @MainActor func testMatchesTheSettledDesign() throws {
//         let fixture = try DesignFixture.load()                 // the committed fixture
//         try DesignScoreCapture.capture(
//             folder: URL(fileURLWithPath: ProcessInfo.processInfo.environment["DESIGN_SCORE_CAPTURE"]!),
//             build: "InvoiceListView",
//             view: { frame in AnyView(InvoiceListView(model: fixture.model(for: frame))) },
//             checks: { frame in
//                 let model = fixture.model(for: frame)
//                 return [DesignScoreCheck("D1", ok: model.title == "Invoices", detail: model.title)]
//             })
//     }
//
// The DESIGN side is drawn first by the web adapter, which renders the settled HTML file's frames in a
// browser: `node capture-web.mjs --design <settled.html> --out <folder> --design-only`. That leaves
// capture.json and <id>-design.png per frame; this fills in <id>-built.png and each frame's checks,
// pictures each view at the size its design picture was drawn (the frame's own width), one pixel a
// point, in sRGB, and marks the capture swiftui. `design_score.py score <folder>` then scores it, the
// same score and the same format as on web.
//
// A PICTURE IS THE WINDOW SERVER'S OWN PICTURE OF THE VIEW IN A WINDOW, so it holds what the app
// draws and nothing else: every control AppKit draws for SwiftUI (a field, a switch, a slider, a
// picker) and a shadow where it falls. The window itself is clear, so the picture is transparent
// wherever the view leaves its frame bare. The window is on no screen and never comes to the
// front, and its controls are drawn as the front window of the app in use draws them, not dimmed
// as in a window left behind. It is light unless the view asks for dark with preferredColorScheme.
// Where the Mac draws two pixels a point, each pixel of the picture is the mean of the four the
// window drew for that point.
//
// The window server holds a window in the colors of the Mac's display, so a color comes back as
// that display shows it: within a level or two of the sRGB color the view set, and further off only
// for a color the display cannot show (on a MacBook's own display, a saturated blue with almost no
// green).
//
// The window server pictures a window only inside a logged in session, and the capture throws
// where it hands back none. It needs no screen recording permission: a process may always picture
// its own window.
//
// The decision checks are Swift here, since a SwiftUI view has no DOM: each frame's closure returns
// one DesignScoreCheck per decision the map verifies by a check on that frame. They cannot run on the
// HTML design, so the capture carries no positive control for them, and the score says so.
//
// Every fault throws (a missing capture, a frame with no design picture, a window the window server
// would not picture or that did not take the front window's look), so the test fails rather than
// writing a capture that scores as unmeasured silently.
import AppKit
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

public struct DesignScoreCheck: Sendable {
    public let id: String
    public let ok: Bool
    public let detail: String
    public init(_ id: String, ok: Bool, detail: String = "") {
        self.id = id
        self.ok = ok
        self.detail = detail
    }
}

public enum DesignScoreCaptureError: Error, CustomStringConvertible {
    case unreadable(String)
    case render(String)

    public var description: String {
        switch self {
        case .unreadable(let why): return "design score capture could not be read: \(why)"
        case .render(let why): return "design score capture could not render: \(why)"
        }
    }
}

@MainActor
public enum DesignScoreCapture {
    /// Draws the built side of every frame in `folder`'s capture and writes the capture back.
    public static func capture(
        folder: URL,
        build: String,
        commit: String? = ProcessInfo.processInfo.environment["DESIGN_SCORE_COMMIT"],
        dirty: Bool? = ProcessInfo.processInfo.environment["DESIGN_SCORE_DIRTY"].map { $0 == "1" },
        view: (String) -> AnyView,
        checks: (String) -> [DesignScoreCheck]
    ) throws {
        let captureURL = folder.appendingPathComponent("capture.json")
        guard let data = try? Data(contentsOf: captureURL),
              var capture = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              capture["format"] as? String == "design-capture",
              var frames = capture["frames"] as? [[String: Any]], !frames.isEmpty else {
            throw DesignScoreCaptureError.unreadable("\(captureURL.path) holds no design capture with frames; run capture-web.mjs --design-only first")
        }
        for index in frames.indices {
            guard let id = frames[index]["id"] as? String,
                  let designName = frames[index]["designImage"] as? String else {
                throw DesignScoreCaptureError.unreadable("frame \(index + 1) has no id or design picture")
            }
            let size = try pictureSize(folder.appendingPathComponent(designName))
            let builtName = "\(id)-built.png"
            try render(view(id), width: size.width, height: size.height,
                       to: folder.appendingPathComponent(builtName))
            frames[index]["builtImage"] = builtName
            frames[index]["checks"] = checks(id).map { ["id": $0.id, "ok": $0.ok, "detail": $0.detail] }
            // The checks above are Swift; the design's own checks are JavaScript and test other code,
            // so they are no positive control for these.
            frames[index].removeValue(forKey: "designChecks")
            frames[index].removeValue(forKey: "builtError")
        }
        capture["frames"] = frames
        capture["platform"] = "swiftui"
        capture["build"] = build
        capture["commit"] = commit ?? NSNull()
        capture["dirty"] = dirty ?? NSNull()
        capture["capturedAt"] = ISO8601DateFormatter().string(from: Date())
        let out = try JSONSerialization.data(withJSONObject: capture, options: [.prettyPrinted, .sortedKeys])
        try out.write(to: captureURL, options: .atomic)
    }

    /// The pixel size of a PNG, read from the file rather than trusted from a caller.
    static func pictureSize(_ url: URL) throws -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else {
            throw DesignScoreCaptureError.unreadable("the design picture \(url.path) could not be read")
        }
        return (width, height)
    }

    /// How long a view may go on changing before it is pictured as it stands.
    static var settleCeiling: TimeInterval = 2

    /// Pictures `view` in a window `width` by `height` points, one pixel a point, into an sRGB PNG.
    static func render(_ view: AnyView, width: Int, height: Int, to url: URL) throws {
        let name = url.lastPathComponent
        let size = CGSize(width: width, height: height)
        let look = WindowLook()
        let window = FrontWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                                 backing: .buffered, defer: false)
        // A window made in code releases itself when closed, which under ARC is one release too many.
        window.isReleasedWhenClosed = false
        // A window that zooms open is pictured part grown.
        window.animationBehavior = .none
        // Clear, so the picture holds the view alone and stays transparent where the view draws nothing.
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(
            rootView: view.frame(width: size.width, height: size.height).background(LookProbe(look: look)))
        // Outside every display and behind every window, where nobody sees it and it takes nothing
        // from the window in front. A window never ordered in is not drawn at all.
        window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        window.orderBack(nil)
        defer { window.close() }
        window.layoutIfNeeded()

        let drawn = try settledPicture(of: window, for: name)
        guard look.isFront else {
            throw DesignScoreCaptureError.render("the window for \(name) was drawn dimmed, as a window left behind, and not as the app's front window: this macOS no longer asks a window hasKeyAppearance and hasMainAppearance")
        }
        let image = try atOnePixelAPoint(drawn, width: width, height: height, for: name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw DesignScoreCaptureError.render("\(name) could not be written")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw DesignScoreCaptureError.render("\(name) could not be written")
        }
    }

    /// The window server's picture of `window`, at the scale the window is drawn at, once two
    /// readings a frame apart are the same. A view that never stops changing (a spinner) is pictured
    /// as it stands when `settleCeiling` runs out.
    private static func settledPicture(of window: NSWindow, for name: String) throws -> CGImage {
        // Found by name. The SDK refuses a direct call from code built for macOS 15 or later, and
        // ScreenCaptureKit, which it names in its place, pictures nothing until a person grants
        // screen recording, which a test run cannot ask for.
        typealias Picture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else {
            throw DesignScoreCaptureError.render("this macOS has no CGWindowListCreateImage to picture the window for \(name) with")
        }
        let picture = unsafeBitCast(symbol, to: Picture.self)
        let options = CGWindowImageOption([.boundsIgnoreFraming, .bestResolution]).rawValue
        let started = ProcessInfo.processInfo.systemUptime
        var last: Data?
        while true {
            window.displayIfNeeded()
            CATransaction.flush()
            guard let image = picture(.null, CGWindowListOption.optionIncludingWindow.rawValue,
                                      CGWindowID(window.windowNumber), options)?.takeRetainedValue(),
                  let bytes = image.dataProvider?.data as Data? else {
                throw DesignScoreCaptureError.render("the window server handed back no picture of the window for \(name); it pictures a window only inside a logged in session")
            }
            if bytes == last || ProcessInfo.processInfo.systemUptime - started >= settleCeiling { return image }
            last = bytes
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(1.0 / 60))
        }
    }

    /// `drawn` in sRGB at `width` by `height` pixels: each pixel the mean of the square of pixels the
    /// window drew for that point.
    private static func atOnePixelAPoint(_ drawn: CGImage, width: Int, height: Int, for name: String) throws -> CGImage {
        let scale = width > 0 ? drawn.width / width : 0
        guard scale >= 1, drawn.width == width * scale, drawn.height == height * scale else {
            throw DesignScoreCaptureError.render("the window for \(name) was pictured \(drawn.width) by \(drawn.height) pixels, no whole multiple of the \(width) by \(height) asked for")
        }
        // Into sRGB, whatever space the window server answered in, so a channel compares with the browser's.
        func pixels(_ wide: Int, _ high: Int) -> CGContext? {
            CGColorSpace(name: CGColorSpace.sRGB).flatMap {
                CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4,
                          space: $0, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            }
        }
        guard let full = pixels(drawn.width, drawn.height), let small = pixels(width, height),
              let from = full.data?.assumingMemoryBound(to: UInt32.self),
              let to = small.data?.assumingMemoryBound(to: UInt32.self) else {
            throw DesignScoreCaptureError.render("no sRGB context for \(name)")
        }
        full.draw(drawn, in: CGRect(x: 0, y: 0, width: drawn.width, height: drawn.height))
        // A pixel is four channels in one word. Two of them are summed in each of two words, sixteen
        // bits apart, which holds the sum of any square of pixels a display is drawn at.
        let fromRow = full.bytesPerRow / 4, toRow = small.bytesPerRow / 4
        let area = UInt32(scale * scale), half = area / 2
        var y = 0
        while y < height {
            var x = 0
            while x < width {
                var even: UInt32 = 0, odd: UInt32 = 0
                var row = 0
                while row < scale {
                    var at = (y * scale + row) * fromRow + x * scale
                    let end = at + scale
                    while at < end {
                        even += from[at] & 0x00FF_00FF
                        odd += (from[at] >> 8) & 0x00FF_00FF
                        at += 1
                    }
                    row += 1
                }
                let evenMeans = (((even & 0xFFFF) + half) / area) | ((((even >> 16) + half) / area) << 16)
                let oddMeans = (((odd & 0xFFFF) + half) / area) | ((((odd >> 16) + half) / area) << 16)
                to[y * toRow + x] = evenMeans | (oddMeans << 8)
                x += 1
            }
            y += 1
        }
        guard let image = small.makeImage() else {
            throw DesignScoreCaptureError.render("no sRGB picture for \(name)")
        }
        return image
    }
}

/// A window drawn as the front window of the app in use, without being it.
private final class FrontWindow: NSWindow {
    // AppKit asks a window these two, which no header declares, before it draws the window's
    // controls as in use or dimmed, and SwiftUI follows the same answer. A window that is not the
    // front window of the active app answers no, and making it that would take the front from
    // whatever the person at the Mac is doing.
    @objc(hasKeyAppearance) private func looksKey() -> Bool { true }
    @objc(hasMainAppearance) private func looksMain() -> Bool { true }
}

@MainActor
private final class WindowLook {
    var isFront = false
}

/// Draws nothing, and notes whether SwiftUI takes the window it is in for the front one.
private struct LookProbe: View {
    @Environment(\.controlActiveState) private var state
    let look: WindowLook

    var body: some View {
        look.isFront = state == .key
        return Color.clear
    }
}
