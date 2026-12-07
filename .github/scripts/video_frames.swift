// Turns a simulator recording into contact sheets: one image per burst of change on screen, with the frames
// of that burst side by side and how long after its start each was drawn. For seeing an animation or a flicker
// that a screenshot misses.
//
// Usage: xcrun swift video_frames.swift <video> <output prefix> [bursts]
// Writes <output prefix>-burst<n>.png for the last `bursts` bursts (default 2).

import AVFoundation
import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("Usage: video_frames.swift <video> <output prefix> [bursts]")
    exit(1)
}

let videoURL = URL(fileURLWithPath: arguments[1])
let prefix = arguments[2]
let burstsWanted = arguments.count > 3 ? Int(arguments[3]) ?? 2 : 2

let thumbWidth = 180
let thumbHeight = 390
let ciContext = CIContext()

func makeReader() -> (AVAssetReader, AVAssetReaderTrackOutput)? {
    let asset = AVURLAsset(url: videoURL)
    guard let track = asset.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else {
        return nil
    }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    reader.startReading()
    return (reader, output)
}

func image(of sample: CMSampleBuffer) -> CGImage? {
    guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return nil }
    let ci = CIImage(cvPixelBuffer: buffer)
    return ciContext.createCGImage(ci, from: ci.extent)
}

func thumbnail(_ image: CGImage) -> [UInt8] {
    var pixels = [UInt8](repeating: 0, count: thumbWidth * thumbHeight)
    pixels.withUnsafeMutableBytes { raw in
        guard let context = CGContext(data: raw.baseAddress, width: thumbWidth, height: thumbHeight, bitsPerComponent: 8, bytesPerRow: thumbWidth, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: thumbWidth, height: thumbHeight))
    }
    return pixels
}

/// How many thumbnail pixels differ clearly between two frames.
func changedPixels(_ a: [UInt8], _ b: [UInt8]) -> Int {
    var count = 0
    for index in 0 ..< min(a.count, b.count) where abs(Int(a[index]) - Int(b[index])) > 16 {
        count += 1
    }
    return count
}

// Pass 1: when each frame was drawn, and how much it changed from the one before.
guard let firstPass = makeReader() else {
    print("Couldn't read \(videoURL.path)")
    exit(1)
}
let (firstReader, firstOutput) = firstPass

var times: [Double] = []
var changes: [Int] = []
var previous: [UInt8]?

while let sample = firstOutput.copyNextSampleBuffer() {
    autoreleasepool {
        guard let frame = image(of: sample) else { return }
        let thumb = thumbnail(frame)
        times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
        changes.append(previous.map { changedPixels($0, thumb) } ?? 0)
        previous = thumb
    }
}
firstReader.cancelReading()
print("Read \(times.count) frames over \(String(format: "%.1f", (times.last ?? 0) - (times.first ?? 0))) s")

// Bursts: frames that changed, with gaps under 0.4 s joined.
var bursts: [(start: Int, end: Int)] = []
for index in changes.indices where changes[index] > 3 {
    if let last = bursts.last, times[index] - times[last.end] < 0.4 {
        bursts[bursts.count - 1].end = index
    } else {
        bursts.append((index, index))
    }
}
print("Bursts at: " + bursts.map { String(format: "%.2f s (%ld frames)", times[$0.start] - (times.first ?? 0), $0.end - $0.start + 1) }.joined(separator: ", "))

let chosen = Array(bursts.suffix(burstsWanted))
// Each sheet: the frame before the burst, then up to 23 of its frames.
let perSheet = 24
var wanted: [Int: (sheet: Int, slot: Int)] = [:]
for (sheet, burst) in chosen.enumerated() {
    let first = max(0, burst.start - 1)
    let last = min(times.count - 1, max(burst.end, first + perSheet - 1))
    for (slot, index) in (first ... last).prefix(perSheet).enumerated() {
        wanted[index] = (sheet, slot)
    }
}

// Pass 2: the chosen frames, cropped to the top of the screen and scaled down.
let cropShare = 0.62
let scale = 0.3
var tiles: [Int: [(slot: Int, image: CGImage, time: Double)]] = [:]

guard let secondPass = makeReader() else { exit(1) }
let (secondReader, secondOutput) = secondPass
var frameIndex = 0
while let sample = secondOutput.copyNextSampleBuffer() {
    autoreleasepool {
        defer { frameIndex += 1 }
        guard let place = wanted[frameIndex], let frame = image(of: sample) else { return }
        let cropHeight = Int(Double(frame.height) * cropShare)
        // CGImage crops from the top-left.
        guard let cropped = frame.cropping(to: CGRect(x: 0, y: 0, width: frame.width, height: cropHeight)) else { return }
        let width = Int(Double(cropped.width) * scale)
        let height = Int(Double(cropped.height) * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
        if let small = context.makeImage() {
            tiles[place.sheet, default: []].append((place.slot, small, times[frameIndex]))
        }
    }
}
secondReader.cancelReading()

func label(_ text: String, in context: CGContext, at point: CGPoint) {
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 20, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1)
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    context.textPosition = point
    CTLineDraw(line, context)
}

for sheet in tiles.keys.sorted() {
    let frames = tiles[sheet, default: []].sorted { $0.slot < $1.slot }
    guard let first = frames.first else { continue }

    let columns = 6
    let rows = (frames.count + columns - 1) / columns
    let cellWidth = first.image.width + 8
    let cellHeight = first.image.height + 32
    guard let context = CGContext(data: nil, width: columns * cellWidth, height: rows * cellHeight, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: columns * cellWidth, height: rows * cellHeight))

    for (position, frame) in frames.enumerated() {
        let column = position % columns
        let row = position / columns
        // CoreGraphics counts up from the bottom.
        let x = column * cellWidth + 4
        let y = (rows - row - 1) * cellHeight
        context.draw(frame.image, in: CGRect(x: x, y: y, width: frame.image.width, height: frame.image.height))
        let milliseconds = Int(((frame.time - first.time) * 1000).rounded())
        label("#\(position)  +\(milliseconds) ms", in: context, at: CGPoint(x: x + 4, y: y + frame.image.height + 8))
    }

    guard let sheetImage = context.makeImage() else { continue }
    let url = URL(fileURLWithPath: "\(prefix)-burst\(sheet + 1).png") as CFURL
    if let destination = CGImageDestinationCreateWithURL(url, "public.png" as CFString, 1, nil) {
        CGImageDestinationAddImage(destination, sheetImage, nil)
        if CGImageDestinationFinalize(destination) {
            print("Wrote \(prefix)-burst\(sheet + 1).png with \(frames.count) frames")
        }
    }
}
