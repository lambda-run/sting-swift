import Foundation
import Testing
import StingProtocol
import StingRender
import OneShotUICatalogSupport

struct HexEditorComponentTests {
    @Test(arguments: [82.0, 96, 140, 180, 420, 700])
    func toolbarAndBytesHaveSeparateBoundedTargets(width: Double) throws {
        let owner = PaneControlTarget("pane\n.with.save", "file.done\nwith.save")
        for status in [
            UIEditorStatus.clean, .modified, .saving, .saved,
            .failure("The file changed outside the editor."),
        ] {
            for height in [24.0, 44, 88, 240] {
                let rect = Rect(17.5, 31.25, width, height),
                    body = UIHexEditor.content(in: rect, status: status)
                var list = DisplayList(width: 800, height: 400)
                UIHexEditor.draw(
                    Data(repeating: 42, count: 256), totalBytes: 256, selection: 23,
                    state: UIHexEditorState(
                        status: status, dirty: status != .clean && status != .saved), owner: owner,
                    in: rect, scroll: 22, into: &list)
                for hit in list.hits {
                    #expect(rect.contains(hit.rect))
                    if hit.action == .hexSelect {
                        #expect(body.contains(hit.rect))
                        let target = try #require(HexByteTarget.decode(hit.value))
                        #expect(
                            target.owner == owner
                                && target.offset >= HexRenderer.columns(width: width))
                        #expect(hit.accessibility.label?.hasPrefix("Byte ") == true)
                    } else if hit.action == .editorSave || hit.action == .editorDone {
                        #expect(hit.rect.y + hit.rect.height <= body.y)
                        #expect(UIHexEditor.owner(of: hit) == owner)
                        #expect(list.hit(x: hit.rect.x + 1, y: hit.rect.y + 1)?.value == hit.value)
                    }
                }
                if status == .saving { #expect(!list.hits.contains { $0.action == .editorSave }) }
                if body.height >= 34 { #expect(list.hits.contains { $0.action == .hexSelect }) }
            }
        }
    }

    @Test(arguments: [82.0, 96, 140, 160, 180, 320, 520, 700])
    func selectedLastByteFitsEvenWhenTheGridIsCompact(width: Double) throws {
        let owner = PaneControlTarget("pane", "file"), rect = Rect(10, 20, width, 200)
        let bytes = Data(repeating: 255, count: 1024), columns = HexRenderer.columns(width: width)
        let scroll = Double(1023 / columns) * 22
        var list = DisplayList(width: 800, height: 400)
        UIHexEditor.draw(
            bytes, totalBytes: 1024, selection: 1023, state: .init(status: .modified, dirty: true),
            owner: owner, in: rect, scroll: scroll, into: &list)
        let selected = try #require(
            list.hits.first {
                $0.action == .hexSelect && HexByteTarget.decode($0.value)?.offset == 1023
            })
        #expect(rect.contains(selected.rect) && selected.rect.width >= 18)
        #expect(selected.accessibility.label == "Byte 000003FF, FF, selected")
    }

    @Test func addressesAndToolbarActionsKeepPaneOwnership() {
        let a = PaneControlTarget("one", "same-file"), b = PaneControlTarget("two", "same-file")
        #expect(
            HexByteTarget(owner: a, offset: 5).encoded != HexByteTarget(owner: b, offset: 5).encoded
        )
        #expect(HexByteTarget.decode("5") == nil)
        let save = HitRegion(
            Rect(0, 0, 32, 32), .editorSave, UIHexEditor.controlValue(.editorSave, owner: a))
        #expect(UIHexEditor.owner(of: save) == a)
        #expect(UIHexEditor.owner(of: HitRegion(save.rect, .editorDone, save.value)) == nil)
        #expect(UIHexEditor.owner(of: HitRegion(save.rect, .editorSave, a.encoded)) == nil)
    }

    @Test func resizingOffscreenRemovesInvisibleEditorActions() {
        var list = DisplayList(width: 180, height: 120)
        UIHexEditor.draw(
            Data(repeating: 42, count: 64), totalBytes: 64, selection: 0,
            state: .init(status: .modified, dirty: true),
            owner: PaneControlTarget("pane", "file"), in: Rect(10, 20, 420, 300), into: &list)
        #expect(!list.hits.contains { $0.action == .editorSave || $0.action == .editorDone })
        for hit in list.hits { #expect(Rect(0, 0, 180, 120).contains(hit.rect)) }
    }

    @Test func onlyTheEditingPaneGetsEditorControls() throws {
        let node = ResourceNode(
            id: "bytes", title: "Bytes", content: .artifact(path: "/tmp/bytes.bin"))
        var left = Pane(id: "left"), right = Pane(id: "right")
        left.open(node.id, view: .hex)
        right.open(node.id, view: .hex)
        var state = CanvasState()
        state.panes = .split(.horizontal, 0.5, .leaf(left), .leaf(right))
        state.sidebar = false
        state.binary[node.id] = BinaryDocument(
            resourceID: node.id, path: "/tmp/bytes.bin", bytes: Data([0, 255]), totalBytes: 2,
            digest: "fixture")
        state.hexEditing[left.id] = node.id
        state.hexSelections[node.id] = 1
        state.hexBytes[node.id] = Data([42, 99])
        state.hexEditorChrome[left.id] = UIHexEditorState(status: .modified, dirty: true)
        let list = WorkspaceLayout().draw(
            snapshot: .init(nodes: [node]), state: state, width: 1000, height: 600, frames: [:])
        let buttons = list.hits.filter { $0.action == .editorSave || $0.action == .editorDone }
        #expect(
            buttons.count == 2
                && buttons.allSatisfy { UIHexEditor.owner(of: $0)?.paneID == left.id })
        let bytes = list.hits.filter { $0.action == .hexSelect }
        #expect(bytes.contains { HexByteTarget.decode($0.value)?.owner.paneID == right.id })
        #expect(
            bytes.contains {
                HexByteTarget.decode($0.value)?.owner.paneID == right.id
                    && $0.accessibility.label == "Byte 00000000, 00"
            })
        #expect(
            bytes.contains {
                HexByteTarget.decode($0.value)?.owner.paneID == left.id
                    && $0.accessibility.label == "Byte 00000000, 2A"
            })
        #expect(
            bytes.filter { HexByteTarget.decode($0.value)?.owner.paneID == right.id }.allSatisfy {
                $0.accessibility.label?.contains("selected") == false
            })
    }
    @Test func galleryUsesTheByteEditorAndKeepsSelectionSeparateFromEdits() {
        var state = UILibraryState()
        let initial = state.hexBytes, owner = UILibrary.hexOwner
        let target = HexByteTarget(owner: owner, offset: 2)
        let selected = state.activate(HitRegion(Rect(0, 0, 24, 22), .hexSelect, target.encoded))
        #expect(selected)
        #expect(state.hexSelection == 2 && state.hexBytes == initial && state.hexStatus == .clean)
        let flipped = state.activate(HitRegion(Rect(0, 0, 100, 32), .apply, "hex.flip"))
        #expect(flipped)
        #expect(
            state.hexBytes[2] == initial[2] ^ 255 && state.hexBytes[0] == initial[0]
                && state.hexStatus == .modified)
        let foreign = state.activate(
            HitRegion(
                Rect(0, 0, 24, 22), .hexSelect,
                HexByteTarget(owner: PaneControlTarget("other", "file"), offset: 2).encoded))
        #expect(!foreign)
        state.hexExampleClosed = true
        let closedEdit = state.activate(HitRegion(Rect(0, 0, 100, 32), .apply, "hex.flip"))
        #expect(!closedEdit)
        #expect(UILibrary.componentCount >= 20)
    }

}
