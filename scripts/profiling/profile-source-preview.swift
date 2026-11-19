import Foundation
import StingRender

// CPU-only source layout and display-list fixture.
@main enum ProfileSourcePreview {
    static func main() {
        for (name, text) in [
            ("short lines", String(repeating: "let item = 1\n", count: 5000)),
            ("long line", String(repeating: "a", count: 65000)),
        ] {
            for width in [300.0, 500, 840] {
                let start = Date()
                let layout = SourcePreviewLayout(text, path: "a.swift", width: width)
                print(
                    "\(name) width=\(width) rows=\(layout.rows.count) cold_ms=\(Date().timeIntervalSince(start)*1000)"
                )
            }
            var frame = DisplayList(width: 500, height: 500)
            UISourcePreview.draw(text, path: "a.swift", in: Rect(0, 0, 500, 500), into: &frame)
            let start = Date()
            for _ in 0..<100 {
                frame = DisplayList(width: 500, height: 500)
                UISourcePreview.draw(text, path: "a.swift", in: Rect(0, 0, 500, 500), into: &frame)
            }
            print("\(name) cached_ms=\(Date().timeIntervalSince(start)*10)")
            let resizing = Date()
            for index in 0..<60 {
                let width = 300.0 + Double(index % 30) * 16
                frame = DisplayList(width: width, height: 500)
                UISourcePreview.draw(
                    text, path: "a.swift", in: Rect(0, 0, width, 500), into: &frame)
            }
            print("\(name) resized_frame_ms=\(Date().timeIntervalSince(resizing)*1000/60)")
        }
    }
}
