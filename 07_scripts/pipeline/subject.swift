// Finds where the subject is in each frame so captions never cover it.
// Build: swiftc -O 07_scripts/pipeline/subject.swift -o 07_scripts/pipeline/subject
// Usage: subject frame1.jpg frame2.jpg ...   -> one JSON line per frame:
//   {"file":..., "box":[x0,y0,x1,y1]}  (0..1, top-left origin; union of people + salient objects)
import Foundation
import Vision
import ImageIO

func boxes(_ path: String) -> [CGRect] {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return [] }
    let human = VNDetectHumanRectanglesRequest()
    human.upperBodyOnly = false
    let face = VNDetectFaceRectanglesRequest()
    let obj = VNGenerateObjectnessBasedSaliencyImageRequest()
    let handler = VNImageRequestHandler(cgImage: img, options: [:])
    try? handler.perform([human, face, obj])
    var out: [CGRect] = []
    for o in human.results ?? [] where o.confidence > 0.5 { out.append(o.boundingBox) }
    // a person is more than a face: extend each face down to the bottom of the frame (shoulders, chest, hands)
    for o in face.results ?? [] where o.confidence > 0.5 {
        let f = o.boundingBox
        let w = f.width * 2.6
        out.append(CGRect(x: max(0, f.midX - w / 2), y: 0, width: min(1, w), height: min(1, f.maxY + f.height * 0.35)))
    }
    if out.isEmpty, let s = obj.results?.first as? VNSaliencyImageObservation {
        for o in s.salientObjects ?? [] where o.confidence > 0.3 { out.append(o.boundingBox) }
    }
    // Vision uses bottom-left origin; flip to top-left
    return out.map { CGRect(x: $0.minX, y: 1 - $0.maxY, width: $0.width, height: $0.height) }
}

for path in CommandLine.arguments.dropFirst() {
    let b = boxes(path)
    var line = "{\"file\":\"\(path)\",\"box\":null}"
    if let first = b.first {
        let u = b.dropFirst().reduce(first) { $0.union($1) }
        line = String(format: "{\"file\":\"%@\",\"box\":[%.3f,%.3f,%.3f,%.3f]}", path, u.minX, u.minY, u.maxX, u.maxY)
    }
    print(line)
}
