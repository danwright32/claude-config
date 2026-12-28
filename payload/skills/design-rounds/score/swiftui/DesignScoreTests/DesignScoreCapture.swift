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
// THE VIEW IS PICTURED AT REST. Its animations are switched off, so a view that fades, slides or
// grows in as it appears is drawn as it ends, and the picture is taken once it has stayed the same
// for a tenth of a second, read a frame apart. A view that never comes to rest (a spinner, a clock)
// is pictured as it stands after two seconds. A view that changes only after a longer quiet than
// that tenth of a second is pictured before the change.
//
// A frame longer than the window server pictures in one go (16,384 pixels a side: 8,192 points
// where the Mac draws two pixels a point) is pictured a piece at a time. A shadow is drawn with a
// grain that falls its own way in each piece, so such a picture is the whole frame's to within a
// few levels, not to the last one.
//
// THE COLORS ARE THE DISPLAY'S. The window server holds a window in the colors of the Mac's
// display, eight bits a channel, and no setting of the window changes that. So a color comes back
// as that display shows it: within a level or two of the sRGB color the view set, and further off
// only for a color the display cannot show, which was cut to the nearest it can before any picture
// existed. On a MacBook's own display those are the saturated blues with almost no green: pure
// blue, 0 0 255, comes back 0 22 255. The score counts such a pixel against the build, and the
// same build can score differently on a Mac with another display.
//
// The capture throws where the window server hands back no picture, or where this macOS has no
// call to ask it with. Neither has been seen, so what brings the first about is not measured: a
// test run outside a logged in session is one cause to rule out. It needs no screen recording
// permission: a process may always picture its own window.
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
    case displayScale(String)

    public var description: String {
        switch self {
        case .unreadable(let why): return "design score capture could not be read: \(why)"
        case .render(let why): return "design score capture could not render: \(why)"
        case .displayScale(let why): return "design score capture could not be measured on this display: \(why)"
        }
    }
}

struct DesignScoreDisplay: Sendable {
    let points: CGSize
    let pixels: CGSize
    let scale: Double
    let asleep: Bool

    var words: String {
        String(format: "%.0f by %.0f points in %.0f by %.0f pixels at scale %g%@",
               points.width, points.height, pixels.width, pixels.height, scale, asleep ? ", asleep" : "")
    }

    static func words(_ displays: [DesignScoreDisplay]) -> String {
        "\(displays.count) \(displays.count == 1 ? "display" : "displays")"
            + (displays.isEmpty ? "" : ": " + displays.map(\.words).joined(separator: "; "))
    }

    @MainActor static func attached() -> [DesignScoreDisplay] {
        NSScreen.screens.map { screen in
            let scale = Double(screen.backingScaleFactor)
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            let mode = id.flatMap { CGDisplayCopyDisplayMode($0) }
            let points = mode.map { CGSize(width: $0.width, height: $0.height) } ?? screen.frame.size
            let pixels = mode.map { CGSize(width: $0.pixelWidth, height: $0.pixelHeight) }
                ?? CGSize(width: points.width * scale, height: points.height * scale)
            return DesignScoreDisplay(points: points, pixels: pixels, scale: scale,
                                      asleep: id.map { CGDisplayIsAsleep($0) != 0 } ?? false)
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

    /// How long a view's picture must stay the same to be taken for the view at rest.
    static var settleQuiet: TimeInterval = 0.1

    /// The most pixels a side the window server pictures of one window: it hands back no picture of
    /// a window drawn larger. A longer frame is pictured a piece at a time.
    static var pictureSide = 16_384

    /// How far, in points, a piece is pictured past the part of it that is kept. A shadow or a blur
    /// is drawn from what the window holds, so within its own reach of the window's edge it is not
    /// the one the whole frame would draw.
    static var pieceMargin = 256

    static var handedBack: @MainActor (CGImage) -> CGImage = { $0 }

    static var plainHandedBack: @MainActor (CGImage) -> CGImage = { $0 }

    struct PlainWindow {
        let wide: Int, high: Int, pixelsWide: Int, pixelsHigh: Int

        var isWholeMultiple: Bool {
            pixelsWide >= wide && pixelsWide % wide == 0 && pixelsHigh * wide == pixelsWide * high
        }

        var words: String {
            "a plain window of \(wide) by \(high) points pictured \(pixelsWide) by \(pixelsHigh) pixels"
        }
    }

    static func plainWindow() throws -> PlainWindow {
        let (wide, high) = (100, 60)
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: wide, height: high),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.animationBehavior = .none
        window.hasShadow = false
        window.backgroundColor = .white
        window.orderBack(nil)
        window.displayIfNeeded()
        CATransaction.flush()
        guard let ask = windowServerPicture(),
              let image = ask(.null, CGWindowListOption.optionIncludingWindow.rawValue, CGWindowID(window.windowNumber),
                              CGWindowImageOption([.boundsIgnoreFraming, .bestResolution]).rawValue)?.takeRetainedValue() else {
            throw DesignScoreCaptureError.render("the window server handed back no picture of a plain window")
        }
        let picture = plainHandedBack(image)
        return PlainWindow(wide: wide, high: high, pixelsWide: picture.width, pixelsHigh: picture.height)
    }

    private typealias Picture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    private static func windowServerPicture() -> Picture? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage").map { unsafeBitCast($0, to: Picture.self) }
    }

    /// Pictures `view` in a window `width` by `height` points, one pixel a point, into an sRGB PNG.
    static func render(_ view: AnyView, width: Int, height: Int, to url: URL) throws {
        let name = url.lastPathComponent
        let look = WindowLook()
        let window = FrontWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                                 styleMask: .borderless, backing: .buffered, defer: false)
        // A window made in code releases itself when closed, which under ARC is one release too many.
        window.isReleasedWhenClosed = false
        // A window that zooms open is pictured part grown.
        window.animationBehavior = .none
        // Clear, so the picture holds the view alone and stays transparent where the view draws nothing.
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.appearance = NSAppearance(named: .aqua)
        let hosting = NSHostingView(
            rootView: view.frame(width: CGFloat(width), height: CGFloat(height)).background(LookProbe(look: look))
                // A view that animates in as it appears is at its first frame while the animation
                // runs, and one that eases in or waits first looks at rest long before it is. With
                // no animation the view is drawn as it ends.
                .transaction {
                    $0.animation = nil
                    $0.disablesAnimations = true
                })
        // The frame keeps the size asked for, whatever piece of it the window shows.
        hosting.sizingOptions = []
        let holder = NSView()
        holder.addSubview(hosting)
        window.contentView = holder
        // Outside every display and behind every window, where nobody sees it and it takes nothing
        // from the window in front. A window never ordered in is not drawn at all.
        window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        window.orderBack(nil)
        defer { window.close() }
        // The window shows one piece of the frame at a time: the whole of it unless the frame is
        // longer than one picture holds at the scale the window is drawn at.
        let side = max(1, pictureSide / max(1, Int(window.backingScaleFactor.rounded(.up))))
        let shown = (width: min(width, side), height: min(height, side))
        window.setContentSize(NSSize(width: shown.width, height: shown.height))

        guard let picture = pixels(width, height) else {
            throw DesignScoreCaptureError.render("no sRGB picture \(width) by \(height) for \(name)")
        }
        for down in pieces(of: shown.height, along: height) {
            for across in pieces(of: shown.width, along: width) {
                // The holder counts up from its foot, the frame down from its head.
                hosting.frame = NSRect(x: -across.start, y: shown.height - height + down.start, width: width, height: height)
                holder.layoutSubtreeIfNeeded()
                let drawn = try handedBack(settledPicture(of: window, for: name))
                guard look.isFront else {
                    throw DesignScoreCaptureError.render("the window for \(name) was drawn dimmed, as a window left behind, and not as the app's front window: this macOS no longer asks a window hasKeyAppearance and hasMainAppearance")
                }
                try add(drawn, of: shown, to: picture, across: across, down: down, for: name)
            }
        }
        guard let image = picture.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw DesignScoreCaptureError.render("\(name) could not be written")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw DesignScoreCaptureError.render("\(name) could not be written")
        }
    }

    /// One sitting of the window along a length of the frame: where the window starts, and the part
    /// of the length kept from its picture.
    private typealias Piece = (start: Int, kept: Range<Int>)

    /// The sittings of a window `shown` long that picture all of `length`. Each keeps what it shows
    /// but for a margin at an end the frame runs on past.
    private static func pieces(of shown: Int, along length: Int) -> [Piece] {
        let margin = min(pieceMargin, (shown - 1) / 2)
        var pieces: [Piece] = []
        var from = 0
        while from < length {
            let start = from == 0 ? 0 : min(from - margin, length - shown)
            let end = start + shown >= length ? length : start + shown - margin
            pieces.append((start, from..<end))
            from = end
        }
        return pieces
    }

    /// Eight bit premultiplied RGBA in sRGB, whatever space the window server answers in, so a
    /// channel compares with the browser's.
    private static func pixels(_ wide: Int, _ high: Int) -> CGContext? {
        CGColorSpace(name: CGColorSpace.sRGB).flatMap {
            CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4,
                      space: $0, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
    }

    /// The window server's picture of `window`, at the scale the window is drawn at, once it has
    /// stayed the same for `settleQuiet`, read a frame apart. A view that never stops changing (a
    /// spinner) is pictured as it stands when `settleCeiling` runs out.
    private static func settledPicture(of window: NSWindow, for name: String) throws -> CGImage {
        guard let picture = windowServerPicture() else {
            throw DesignScoreCaptureError.render("this macOS has no CGWindowListCreateImage to picture the window for \(name) with")
        }
        let options = CGWindowImageOption([.boundsIgnoreFraming, .bestResolution]).rawValue
        let frame: TimeInterval = 1.0 / 60
        let started = ProcessInfo.processInfo.systemUptime
        var last: Data?
        var sameSince = started
        while true {
            window.displayIfNeeded()
            CATransaction.flush()
            guard let image = picture(.null, CGWindowListOption.optionIncludingWindow.rawValue,
                                      CGWindowID(window.windowNumber), options)?.takeRetainedValue(),
                  let bytes = image.dataProvider?.data as Data? else {
                throw DesignScoreCaptureError.render("the window server handed back no picture of the window for \(name). Why was not measured: a test run outside a logged in session is one cause to rule out")
            }
            let now = ProcessInfo.processInfo.systemUptime
            if bytes != last {
                last = bytes
                sameSince = now
            }
            if now - sameSince >= settleQuiet || now - started >= settleCeiling { return image }
            // One turn of the run loop ends at the first timer or event it handles, which can be
            // a moment after it began, so turns are run until a whole frame has gone by.
            let next = Date(timeIntervalSinceNow: frame)
            while Date() < next {
                if !RunLoop.current.run(mode: .default, before: next) { Thread.sleep(until: next) }
            }
        }
    }

    /// Writes the part of the frame that `across` and `down` keep into `picture` in sRGB, from
    /// `drawn`, the window's picture of the frame from where those sittings start: each pixel the
    /// mean of the square of pixels the window drew for that point.
    private static func add(_ drawn: CGImage, of shown: (width: Int, height: Int), to picture: CGContext,
                            across: Piece, down: Piece, for name: String) throws {
        let scale = shown.width > 0 ? drawn.width / shown.width : 0
        guard scale >= 1, drawn.width == shown.width * scale, drawn.height == shown.height * scale else {
            let attached = DesignScoreDisplay.attached()
            let refused = "the window for \(name) was pictured \(drawn.width) by \(drawn.height) pixels, no whole multiple of the \(shown.width) by \(shown.height) points it shows, with \(DesignScoreDisplay.words(attached))"
            let plain: PlainWindow
            do {
                plain = try plainWindow()
            } catch {
                throw DesignScoreCaptureError.render("\(refused), and no plain window to compare it with: \(error)")
            }
            let why = "\(refused), and \(plain.words)"
            throw plain.isWholeMultiple ? DesignScoreCaptureError.render(why) : .displayScale(why)
        }
        guard let full = pixels(drawn.width, drawn.height),
              let from = full.data?.assumingMemoryBound(to: UInt32.self),
              let to = picture.data?.assumingMemoryBound(to: UInt32.self) else {
            throw DesignScoreCaptureError.render("no sRGB context for \(name)")
        }
        full.draw(drawn, in: CGRect(x: 0, y: 0, width: drawn.width, height: drawn.height))
        // A pixel is four channels in one word. Two of them are summed in each of two words, sixteen
        // bits apart, which holds the sum of any square of pixels a display is drawn at.
        let fromRow = full.bytesPerRow / 4, toRow = picture.bytesPerRow / 4
        let area = UInt32(scale * scale), half = area / 2
        var y = down.kept.lowerBound
        while y < down.kept.upperBound {
            var x = across.kept.lowerBound
            while x < across.kept.upperBound {
                var even: UInt32 = 0, odd: UInt32 = 0
                var row = 0
                while row < scale {
                    var at = ((y - down.start) * scale + row) * fromRow + (x - across.start) * scale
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
