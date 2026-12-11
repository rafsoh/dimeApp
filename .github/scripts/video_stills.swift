// Saves full-size stills from a simulator recording, at given times: for a moment in a UI test, like a card held
// mid-drag, that a contact sheet's thumbnails are too small to judge.
//
// Usage: xcrun swift video_stills.swift <video> <output prefix> <name>=<seconds> ...
// Writes <output prefix>-<name>.png for each.

import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count >= 4 else {
    print("Usage: video_stills.swift <video> <output prefix> <name>=<seconds> ...")
    exit(1)
}

let asset = AVURLAsset(url: URL(fileURLWithPath: arguments[1]))
let generator = AVAssetImageGenerator(asset: asset)
generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)

for request in arguments[3...] {
    let parts = request.split(separator: "=", maxSplits: 1)
    guard parts.count == 2, let seconds = Double(parts[1]) else {
        print("Skipping \(request): expected name=seconds")
        continue
    }

    let path = "\(arguments[2])-\(parts[0]).png"
    do {
        let image = try generator.copyCGImage(at: CMTime(seconds: max(0, seconds), preferredTimescale: 600), actualTime: nil)
        guard let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            print("Couldn't write \(path)")
            continue
        }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        print("Saved \(path) at \(seconds)s")
    } catch {
        print("No frame at \(seconds)s for \(path): \(error)")
    }
}
