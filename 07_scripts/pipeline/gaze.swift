// Which way is the speaker's face pointing? Used to find moments they look away from the camera
// (e.g. down/sideways at notes on a laptop) so those moments are never shown in the edit.
// Build: swiftc -O 07_scripts/pipeline/gaze.swift -o 07_scripts/pipeline/gaze
// Usage: gaze frame1.jpg frame2.jpg ...   -> one JSON line per frame:
//   {"file":..., "face":true, "yaw":deg, "pitch":deg, "h":face height 0..1}   or {"file":..., "face":false}
import Foundation
import Vision
import ImageIO

for path in CommandLine.arguments.dropFirst() {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        print("{\"file\":\"\(path)\",\"face\":false}"); continue
    }
    let req = VNDetectFaceRectanglesRequest()
    req.revision = VNDetectFaceRectanglesRequestRevision3  // gives yaw + pitch
    try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
    // the speaker = the biggest face
    if let f = (req.results ?? []).filter({ $0.confidence > 0.5 }).max(by: { $0.boundingBox.height < $1.boundingBox.height }) {
        let yaw = (f.yaw?.doubleValue ?? 0) * 180 / .pi
        let pitch = (f.pitch?.doubleValue ?? 0) * 180 / .pi
        print(String(format: "{\"file\":\"%@\",\"face\":true,\"yaw\":%.1f,\"pitch\":%.1f,\"h\":%.3f}",
                     path, yaw, pitch, f.boundingBox.height))
    } else {
        print("{\"file\":\"\(path)\",\"face\":false}")
    }
}
