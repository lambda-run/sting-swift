import Foundation
import Testing
import StingProtocol
import StingRender

struct ImagePreviewComponentTests {
    @Test(arguments: [Rect(17.5, 31.25, 400, 240), Rect(17.5, 31.25, 120, 68)])
    func decodedImageFitsAndItsActionsStayStableDuringReveal(rect: Rect) throws {
        func draw(_ opacity: Double) -> DisplayList {
            var list = DisplayList(width: 500, height: 400)
            UIImagePreview.draw(
                .ready(key: "pixels", width: 640, height: 360), source: "/tmp/example.png",
                in: rect, opacity: opacity, into: &list)
            return list
        }
        let partial = draw(0.25), complete = draw(1)
        #expect(partial.hits.map(\.rect) == complete.hits.map(\.rect))
        for hit in partial.hits { #expect(rect.contains(hit.rect)) }
        let open = try #require(partial.hits.first { $0.action == .openMedia })
        #expect(abs(open.rect.width / open.rect.height - 640.0 / 360) < 0.0001)
        #expect(open.accessibility.label?.contains("640 by 360 pixels") == true)
        #expect(
            partial.commands.contains {
                if case .preparedImage(_, "pixels", 0.25) = $0 { return true }
                return false
            })
        let reload = partial.hits.first { $0.action == .imageRetry }
        if rect.width >= 180 && rect.height >= 112 {
            let target = try #require(reload).rect
            #expect(target.y == rect.y + 4)
            #expect(target.x + target.width == rect.x + rect.width - 4)
            #expect(open.rect.y >= target.y + target.height)
        } else {
            #expect(reload == nil)
        }
    }
    @Test func loadingAndFailureUseBoundedAccessibleContentFeedback() {
        let rect = Rect(10, 20, 210, 100)
        var list = DisplayList(width: 300, height: 200)
        UIImagePreview.draw(
            .failure("The image is damaged."), source: "/tmp/photo.png", in: rect, into: &list)
        #expect(list.hits.contains { $0.value.contains("The image is damaged.") })
        #expect(list.hits.contains { $0.action == .imageRetry && $0.value == "/tmp/photo.png" })
        for hit in list.hits { #expect(rect.contains(hit.rect)) }
        list = DisplayList(width: 300, height: 200)
        UIImagePreview.draw(
            .loading, source: "/tmp/photo.png", in: Rect(0, 0, 300, 200), at: 0.25,
            reduceMotion: true, into: &list)
        #expect(
            list.commands.contains {
                if case .rotatedIcon(_, .spinner, _, 0) = $0 { return true }
                return false
            })
        #expect(!list.hits.contains { $0.action == .openMedia || $0.action == .imageRetry })
    }
    @Test func missingInlineImagesRetainRecoverablePreviewSpace() throws {
        let source = "/tmp/sting-image-missing-" + UUID().uuidString + ".png"
        let media = try #require(MediaContent(source: source, available: false))
        #expect(!media.available && media.height(width: 400) > 120)
        var list = DisplayList(width: 400, height: 400)
        media.draw(
            in: Rect(0, 0, 400, media.height(width: 400)), viewport: Rect(0, 0, 400, 400),
            into: &list)
        #expect(
            list.commands.contains {
                if case .imagePreview(_, let path, true) = $0 { return path == source }
                return false
            })
        #expect(!list.hits.contains { $0.action == .openMedia })
    }
    @Test func resourceAndInlineMarkersRoundTripWithoutPixelPayloads() throws {
        let node = ResourceNode(
            id: "image", title: "Image", content: .artifact(path: "/tmp/image.png"))
        var list = DisplayList(width: 400, height: 300)
        RendererRegistry().draw(
            node, snapshot: .init(nodes: [node]), in: Rect(0, 0, 400, 300), scroll: 0, into: &list)
        #expect(
            list.commands.contains {
                if case .imagePreview(_, "/tmp/image.png", true) = $0 { return true }
                return false
            })
        list.commands.append(.preparedImage(Rect(0, 0, 100, 50), "pixels", 0.4))
        let restored = try JSONDecoder().decode(DisplayList.self, from: JSONEncoder().encode(list))
        #expect(
            restored.commands.contains {
                if case .preparedImage(_, "pixels", 0.4) = $0 { return true }
                return false
            })
    }
}
