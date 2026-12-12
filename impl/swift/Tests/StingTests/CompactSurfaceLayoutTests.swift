import CoreText
import Foundation
import Testing
import StingRender

@Suite struct CompactSurfaceLayoutTests {
    @Test func voiceStatusControlsFitAndAlignWithFirstLine() throws {
        let states: [VoiceOverlayState] = [
            .message("Ready"), .permission, .permissionPending,
            .permissionDenied, .permissionRestricted, .accessibilityPermission(.accessibilityRequired),
            .accessibilityPermission(.eventPostingBlocked, draftKept: true),
            .accessibilityPermission(.ready),
        ]
        for state in states {
            let list = VoiceOverlayLayout().draw(state)
            let title = try #require(
                list.commands.compactMap { command -> Rect? in
                    if case .text(let rect, _, let size, _, _) = command, size == 13 { return rect }
                    return nil
                }.first)
            let icons = list.commands.compactMap { command -> Rect? in
                if case .icon(let rect, let icon, _) = command,
                    icon == .microphone || icon == .close
                {
                    return rect
                }
                return nil
            }
            #expect(icons.count == 2)
            for icon in icons {
                #expect(abs(icon.y + icon.height / 2 - (title.y + title.height / 2)) < 2)
            }
            for hit in list.hits {
                #expect(hit.rect.x >= 0 && hit.rect.y >= 0)
                #expect(hit.rect.x + hit.rect.width <= list.width)
                #expect(hit.rect.y + hit.rect.height <= list.height)
            }
            let close = try #require(list.hits.first { $0.action == .cancel })
            #expect(title.x + title.width <= close.rect.x)
        }
        let permission = VoiceOverlayLayout().draw(.permission)
        let actions = permission.hits.filter { $0.action != .cancel }.sorted {
            $0.rect.x < $1.rect.x
        }
        #expect(actions.count == 2)
        #expect(actions[0].rect.x >= 20)
        #expect(actions[1].rect.x + actions[1].rect.width == permission.width - 20)
        #expect(actions[0].rect.height == 36)
        #expect(actions[1].rect.x - actions[0].rect.x - actions[0].rect.width == 10)
        #expect(
            permission.commands.filter {
                if case .centerText = $0 { return true }
                return false
            }.count == 2)
    }

    @Test func microphoneFailureNamesTheDeviceAndOffersRetry() {
        let frame = VoiceOverlayLayout().draw(
            .inputProblem(
                "Microphone isn't responding",
                "Choose another microphone in Input settings and try again."),
            inputName: "MacBook Pro Microphone")
        #expect(frame.hits.contains { $0.action == .microphoneRetry })
        #expect(frame.hits.contains { $0.action == .microphoneInput })
        #expect(frame.hits.contains { $0.action == .cancel })
        #expect(frame.hits.allSatisfy { Rect(0, 0, frame.width, frame.height).contains($0.rect) })
        #expect(
            frame.commands.contains {
                if case .text(_, let text, let size, let ink, _) = $0 {
                    return text == "MacBook Pro" && size == 11 && ink == .muted
                }
                return false
            })
    }

    @Test func toastUsesMeasuredTextWidthAndKeepsNarrowSurfacesBounded() throws {
        func textRect(_ text: String, width: Double = 900) throws -> Rect {
            var list = DisplayList(width: width, height: 600)
            ToastPresentation.draw(
                text, outerPadding: 8, rounded: true, glass: false, into: &list)
            return try #require(
                list.commands.compactMap { command -> Rect? in
                    if case .text(let rect, _, _, _, _) = command { return rect }
                    return nil
                }.first)
        }
        let wideText = String(repeating: "W", count: 30)
        let narrowText = String(repeating: "i", count: 30)
        let wide = try textRect(wideText)
        let narrow = try textRect(narrowText)
        #expect(wide.width > narrow.width)
        let font = CTFontCreateUIFontForLanguage(.system, 12, nil)!
        let attributed = NSAttributedString(
            string: wideText,
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        #expect(
            wide.width
                >= CTLineGetTypographicBounds(
                    CTLineCreateWithAttributedString(attributed), nil, nil, nil))
        let constrained = try textRect(wideText, width: 200)
        #expect(constrained.x >= 16 && constrained.x + constrained.width <= 184)
        for (width, height) in [(80.0, 600.0), (900.0, 100.0)] {
            var tiny = DisplayList(width: width, height: height)
            ToastPresentation.draw(
                "Saved", outerPadding: 8, rounded: true, glass: false, into: &tiny)
            #expect(tiny.commands.isEmpty)
        }
    }

    @Test func toastAnchorsAboveTheStatusBarOnTheRight() {
        for (width, height, padding) in [(1040.0, 650.0, 8.0), (360.0, 260.0, 48.0)] {
            var list = DisplayList(width: width, height: height)
            ToastPresentation.draw(
                "Removed 4 items · ⌘Z to undo", outerPadding: padding, rounded: true,
                glass: false, into: &list)
            guard case let .rounded(rect, _, _)? = list.commands.first else {
                Issue.record("Expected a toast panel")
                continue
            }
            let footerTop = height - WorkspaceStyle.footerHeight - padding
            #expect(rect.y + rect.height == footerTop - 8)
            #expect(rect.x >= max(16, padding))
            #expect(rect.x + rect.width == width - max(16, padding))
            #expect(list.hits.isEmpty)
        }
    }
}
