// Renders the Mac design mockups with the real SF Pro Rounded. Mac only.
// Usage, from the repo root: swift tools/mac-mockups/render.swift OUTDIR
import AppKit
import WebKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "mockups-out")
let page = URL(fileURLWithPath: "tools/mac-mockups/mockups.html")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let shots: [(name: String, query: String, width: Int, height: Int)] = [
    ("insights", "p=insights", 1280, 800), ("insights-open", "p=insightsopen", 1280, 960),
    ("log", "p=log", 1280, 800), ("plan", "p=plan", 1280, 800), ("plan-open", "p=planopen", 1280, 960),
    ("new", "p=new", 1280, 800), ("new-date", "p=newdate", 1280, 800), ("narrow", "p=log&n=1", 720, 800),
    ("controls", "p=controls", 1280, 640),
]

final class Renderer: NSObject, WKNavigationDelegate {
    var queue = shots.flatMap { shot in ["light", "dark"].map { (shot, $0) } }
    var window: NSWindow?

    func next() {
        guard let (shot, theme) = queue.first else { print("done"); exit(0) }
        let frame = NSRect(x: 0, y: 0, width: shot.width, height: shot.height)
        let view = WKWebView(frame: frame)
        view.navigationDelegate = self
        let host = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        host.contentView = view
        window = host
        var parts = URLComponents(url: page, resolvingAgainstBaseURL: true)!
        parts.percentEncodedQuery = "\(shot.query)&t=\(theme)"
        view.loadFileURL(parts.url!, allowingReadAccessTo: page.deletingLastPathComponent())
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        let (shot, theme) = queue.removeFirst()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let config = WKSnapshotConfiguration()
            // Points: a Retina display gives 2x pixels, a 1x display needs twice the width.
            let scale = NSScreen.main?.backingScaleFactor ?? 1
            config.snapshotWidth = NSNumber(value: Double(shot.width) * 2 / Double(scale))
            view.takeSnapshot(with: config) { image, error in
                guard let data = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: data),
                      let png = rep.representation(using: .png, properties: [:]) else {
                    print("failed \(shot.name)-\(theme): \(error?.localizedDescription ?? "no image")"); exit(1)
                }
                try! png.write(to: out.appendingPathComponent("\(shot.name)-\(theme).png"))
                print("\(shot.name)-\(theme) \(rep.pixelsWide)x\(rep.pixelsHigh)")
                self.next()
            }
        }
    }

    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        print("failed to load: \(error.localizedDescription)"); exit(1)
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        print("failed to load: \(error.localizedDescription)"); exit(1)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let renderer = Renderer()
renderer.next()
app.run()
