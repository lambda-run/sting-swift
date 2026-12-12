import AppKit
import CoreText

// Build-only, pinned Tengwar Ariador font. The app ships paths, never this font.
guard CommandLine.arguments.count == 3 || CommandLine.arguments.count == 4 else {
    fatalError("Usage: export-inscription font.otf output-directory [line]")
}
let fontURL = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let provider = CGDataProvider(url: fontURL as CFURL)!
let font = CTFontCreateWithGraphicsFont(CGFont(provider)!, 100, nil, nil)
// Sindarin, full Mode of Beleriand. Vowels are letters, not English-mode tehtar.
// Ariador native glyph encoding: vala=w, osse=@, yanta=y, ore=R, telco=`,
// silme-nuquerna=<, noldo=[. Tecco=e marks the long vowel in nín.
// The ae diphthong uses the permitted separate a/e letters.
let clauses = [
    ("Maegnas aen estar nín", "w@ygR@s @yR yst@r R`eR"),
    ("Dagnir in yngyl im", "d@gR`r `R <[<l `w"),
]
let singleLine = CommandLine.arguments.last == "line"
let inscriptions =
    singleLine ? [("Full inscription", clauses.map { $0.1 }.joined(separator: "   "))] : clauses
let suffix = singleLine ? "-line" : ""
let lines = inscriptions.map {
    CTLineCreateWithAttributedString(
        NSAttributedString(
            string: $0.1, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
        ))
}
let widths = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }
let maxWidth = widths.max() ?? 0
let path = CGMutablePath()
for (lineIndex, line) in lines.enumerated() {
    for case let run as CTRun in CTLineGetGlyphRuns(line) as NSArray {
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count),
            positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
        for index in 0..<count {
            guard let glyph = CTFontCreatePathForGlyph(font, glyphs[index], nil) else { continue }
            let transform = CGAffineTransform(
                translationX: positions[index].x + (maxWidth - widths[lineIndex]) / 2,
                y: positions[index].y - Double(lineIndex) * 175)
            path.addPath(glyph, transform: transform)
        }
    }
}
let box = path.boundingBoxOfPath
let width = box.width + 8, height = box.height + 8
var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 4 - box.minX, ty: box.maxY + 4)
let flipped = path.copy(using: &transform)!
var parts: [String] = []
func point(_ p: CGPoint) -> String { String(format: "%.3f %.3f", p.x, p.y) }
flipped.applyWithBlock { entry in
    let e = entry.pointee
    switch e.type {
    case .moveToPoint: parts.append("M" + point(e.points[0]))
    case .addLineToPoint: parts.append("L" + point(e.points[0]))
    case .addQuadCurveToPoint: parts.append("Q" + point(e.points[0]) + " " + point(e.points[1]))
    case .addCurveToPoint:
        parts.append("C" + point(e.points[0]) + " " + point(e.points[1]) + " " + point(e.points[2]))
    case .closeSubpath: parts.append("Z")
    @unknown default: break
    }
}
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let svg =
    "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(width) \(height)\"><title>Maegnas aen estar nín. Dagnir in yngyl im.</title><desc>Sting is my name; I am the spider’s bane. Sindarin in the Mode of Beleriand.</desc><path fill=\"currentColor\" d=\"\(parts.joined(separator:" "))\"/></svg>\n"
try svg.write(
    to: output.appendingPathComponent("sting-inscription\(suffix).svg"), atomically: true,
    encoding: .utf8)
let scale = 4.0
let context = CGContext(
    data: nil, width: Int(ceil(width * scale)), height: Int(ceil(height * scale)),
    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.scaleBy(x: scale, y: scale)
context.translateBy(x: 4 - box.minX, y: 4 - box.minY)
context.setFillColor(CGColor(gray: 1, alpha: 1))
context.addPath(path)
context.fillPath()
let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
try bitmap.representation(using: .png, properties: [:])!.write(
    to: output.appendingPathComponent("sting-inscription\(suffix).png"))
print("Outlined inscription: \(Int(width))×\(Int(height)); no runtime font required")
