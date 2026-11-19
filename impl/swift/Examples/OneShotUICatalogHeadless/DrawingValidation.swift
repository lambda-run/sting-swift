import OneShotUI

struct DrawingValidationFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

// A structural inspection alone cannot prove finite atoms or balanced clips.
func validateFiniteDrawing<Drawing: ControlDrawing>(_ list: Drawing) throws {
    func finite(_ values: [Double]) -> Bool { values.allSatisfy(\.isFinite) }
    func valid(_ r: Rect) -> Bool {
        finite([r.x, r.y, r.width, r.height]) && r.width >= 0 && r.height >= 0
    }
    func ink(_ c: Ink) -> Bool { finite([c.r, c.g, c.b, c.a]) }
    guard UIDrawingLayer.inspect(list.commands) != nil else {
        throw DrawingValidationFailure("Drawing layer depth/command limit")
    }
    var depth = 0
    for command in list.commands {
        let okay: Bool
        switch command {
        case .clip(let r):
            depth += 1
            okay = valid(r)
        case .clipRounded(let r, let radius):
            depth += 1
            okay = valid(r) && finite([radius])
        case .linearGradient(let r, let start, let end, let stops):
            okay =
                valid(r) && finite([start.x, start.y, end.x, end.y])
                && stops.allSatisfy {
                    finite([$0.location, $0.ink.r, $0.ink.g, $0.ink.b, $0.ink.a])
                }
        case .radialGradient(
            let r, let start, let startRadius, let end, let endRadius, let stops):
            okay =
                valid(r) && finite([start.x, start.y, startRadius, end.x, end.y, endRadius])
                && stops.allSatisfy {
                    finite([$0.location, $0.ink.r, $0.ink.g, $0.ink.b, $0.ink.a])
                }
        case .marks(let marks, _, let c):
            okay = ink(c) && marks.allSatisfy { finite([$0.x, $0.y, $0.size, $0.opacity]) }
        case .layer(let layer):
            var nested = DrawingList<Drawing.Action>(width: layer.width, height: layer.height)
            nested.commands = layer.commands
            try validateFiniteDrawing(nested)
            okay =
                valid(layer.destination)
                && finite([layer.width, layer.height, layer.rotation, layer.opacity])
                && layer.width >= 0 && layer.height >= 0
        case .unclip:
            depth -= 1
            okay = depth >= 0
        case .backdrop(let r, let radius, let alpha):
            okay = valid(r) && finite([radius, alpha])
        case .fill(let r, let c), .ellipse(let r, let c), .wordmark(let r, _, let c),
            .icon(let r, _, let c), .tintedImage(let r, _, let c):
            okay = valid(r) && ink(c)
        case .rounded(let r, let radius, let c): okay = valid(r) && finite([radius]) && ink(c)
        case .roundedStroke(let r, let radius, let line, let c):
            okay = valid(r) && finite([radius, line]) && ink(c)
        case .text(let r, _, let size, let c, _), .rightText(let r, _, let size, let c, _),
            .centerText(let r, _, let size, let c, _):
            okay = valid(r) && finite([size]) && ink(c)
        case .styledText(let r, let runs, let size, _):
            okay = valid(r) && finite([size]) && runs.allSatisfy { ink($0.ink) }
        case .line(let x, let y, let x2, let y2, let line, let c):
            okay = finite([x, y, x2, y2, line]) && ink(c)
        case .arc(let r, let a, let b, let line, let c):
            okay = valid(r) && finite([a, b, line]) && ink(c)
        case .triangle(let x, let y, let x2, let y2, let x3, let y3, let c):
            okay = finite([x, y, x2, y2, x3, y3]) && ink(c)
        case .triangleStrip(let vertices, let c):
            okay = vertices.allSatisfy { finite([$0.x, $0.y]) } && ink(c)
        case .image(let r, _), .mediaPreview(let r, _, _), .imagePreview(let r, _, _):
            okay = valid(r)
        case .preparedImage(let r, _, let alpha): okay = valid(r) && finite([alpha])
        case .imageGlow(let r, _, let radius, let c):
            okay = valid(r) && finite([radius]) && ink(c)
        case .rotatedIcon(let r, _, let c, let angle):
            okay = valid(r) && finite([angle]) && ink(c)
        }
        guard okay else {
            throw DrawingValidationFailure(
                "Nonfinite/negative command geometry or unbalanced clip")
        }
    }
    guard depth == 0 else {
        throw DrawingValidationFailure("Display-list clip stack was not balanced")
    }
    guard list.hits.allSatisfy({ valid($0.rect) }) else {
        throw DrawingValidationFailure("Nonfinite hit geometry")
    }
}
