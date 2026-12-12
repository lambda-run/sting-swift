import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Metal
@testable import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum FormWorkflowPose: String, CaseIterable {
        case submissionDefault = "submission-default"
        case submissionInvalid = "submission-invalid"
        case submissionFilled = "submission-filled"
        case submissionOutput = "submission-output"
        case submissionReset = "submission-reset"
        case submissionPopup = "submission-team-popup"
        case profileDefault = "profile-default"
        case profileDirty = "profile-dirty"
        case profileInvalid = "profile-invalid"
        case profileShake = "profile-shake-mid"
        case profileSaving = "profile-saving"
        case profileSaved = "profile-saved"
        case profileRace = "profile-save-edit-race"
        case profileReset = "profile-reset"
        case gridDefault = "grid-default"
        case gridFilter = "grid-filter-text"
        case gridGroup = "grid-group-status"
        case gridSelection = "grid-selection"
        case gridEdit = "grid-edit-draft"
        var index: Int {
            rawValue.hasPrefix("submission-") ? 162 : rawValue.hasPrefix("profile-") ? 163 : 164
        }
        var glass: Bool { self == .submissionPopup || self == .profileSaving || self == .gridGroup }
    }
    private struct FormWorkflowFailure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
    private static func workflowCheck(_ value: Bool, _ message: String) throws {
        guard value else { throw FormWorkflowFailure(message) }
    }

    /// --form-workflows defaults to dist/component-batch-23/visuals in the CLI.
    /// Actual catalog display lists render into private Metal textures. All
    /// interactions below are pure model inputs; no native focus is asserted.
    @MainActor static func renderFormWorkflows(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var evidence: [[String: Any]] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                for pose in FormWorkflowPose.allCases where theme != .glass || pose.glass {
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    state.navigationSelected = "c\(pose.index)"
                    var time = 0.0, height = 1100.0, scroll = 0.0
                    let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
                    func prepare() {
                        let initialViewport = Rect(
                            0, UILibrary.contentTop - 8, width,
                            max(0, height - UILibrary.contentTop + 8))
                        state.formWorkflows.measure(
                            .init(
                                fullWidth: full,
                                viewport: initialViewport,
                                at: time))
                        if pose.index == 164 {
                            _ = state.dataPorts.gridBasic.measure(width: full, viewportWidth: width)
                        }
                        let targetHeight =
                            pose.index == 164
                            ? state.dataPorts.gridBasic.height
                            : (state.formWorkflows.heights[pose.index] ?? 400)
                        height = max(1100, ceil(targetHeight + UILibrary.contentTop + 64))
                        scroll = UILibrary.withComponentHeights(state: state) {
                            UILibrary.navigationScrollTarget(
                                pose.index, width: width, height: height)
                        }
                        let viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                        let bodies = UILibrary.withComponentHeights(state: state) {
                            UILibrary.formWorkflowBodies(width: width, scroll: scroll)
                        }
                        state.formWorkflows.prepare(
                            .init(
                                bodies: bodies,
                                viewport: viewport,
                                at: time))
                        if pose.index == 164 {
                            let gridBody = UILibrary.withComponentHeights(state: state) {
                                UILibrary.dataPortBodies(width: width, scroll: scroll)[164]!
                            }
                            state.dataPorts.prepare(
                                .init(
                                    bodies: [164: gridBody],
                                    viewport: viewport,
                                    at: time))
                        }
                    }
                    prepare()
                    time = try applyFormWorkflowPose(pose, to: &state)
                    prepare()
                    // Measured wrapped output and filter mode can change height.
                    // A second placement at the same finite clock samples the
                    // final card extent without advancing any animation.
                    prepare()
                    try verifyFormWorkflowPose(pose, state: state)
                    let workflowEffects = state.formWorkflows.takeEffects()
                    let profileToasts = workflowEffects.compactMap { effect -> [String: String]? in
                        if case .profile(.toast(let title, let description)) = effect {
                            return ["title": title, "description": description]
                        }
                        return nil
                    }
                    if pose == .profileSaved || pose == .profileRace {
                        try workflowCheck(
                            profileToasts == [
                                ["title": "Profile saved", "description": "Changes are live"]
                            ], pose.rawValue + ": missing exact source toast effect")
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = time
                    presentation.hintTime = time
                    try UILibrary.withComponentHeights(state: state) {
                        let viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                        let card = UILibrary.card(pose.index, width: width, scroll: scroll)
                        try workflowCheck(
                            viewport.contains(card, tolerance: 0.01),
                            pose.rawValue + ": specimen card clipped")
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            presentation: presentation)
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.sortedKeys]
                        _ = try encoder.encode(list.commands)
                        try workflowCheck(
                            UIDrawingLayer.inspect(list.commands) != nil,
                            pose.rawValue + ": invalid/ nonfinite drawing tree")
                        let prefix =
                            pose.index == 162
                            ? "forms.submit."
                            : pose.index == 163 ? "forms.profile." : "data.gridBasic."
                        try workflowCheck(
                            list.hits.contains { $0.value.hasPrefix(prefix) },
                            pose.rawValue + ": missing actual catalog controls")
                        let panels =
                            pose.index == 162
                            ? state.formWorkflows.submission.overlayPanels(
                                in: state.formWorkflows.bodies[162]!, viewport: viewport)
                            : pose.index == 163
                                ? state.formWorkflows.profile.overlayPanels
                                : state.dataPorts.gridBasic.overlayPanels
                        for panel in panels {
                            try workflowCheck(
                                viewport.contains(panel, tolerance: 0.01),
                                pose.rawValue + ": popup clipped")
                        }
                        if pose == .submissionPopup {
                            try workflowCheck(!panels.isEmpty, pose.rawValue + ": missing menu")
                        }
                        let file = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        try writeFormWorkflowPNG(
                            image, to: output.appendingPathComponent(file), width: Int(width),
                            height: Int(height))
                        let profile = state.formWorkflows.profile.model,
                            submission = state.formWorkflows.submission,
                            grid = state.dataPorts.gridBasic.model
                        var item: [String: Any] = [
                            "file": file, "pose": pose.rawValue, "theme": theme.rawValue,
                            "cardIndex": pose.index,
                            "width": width, "height": height, "time": time, "scroll": scroll,
                            "card": workflowRect(card),
                            "fullyVisible": true, "finiteCommands": true,
                            "commandCount": list.commands.count, "hitCount": list.hits.count,
                            "popupBounds": panels.map(workflowRect),
                            "nativeFocusAcknowledged": false,
                            "nativeInputExecution": false, "reducedMotion": false,
                            "profileDirty": profile.dirty, "profileSaving": profile.saving,
                            "profileInvalid": profile.bad,
                            "profileName": profile.values.name,
                            "profileSavedName": profile.draft.saved.name,
                            "profileBarMounted": profile.bar.mounted, "profileBarY": profile.bar.y,
                            "profileBarShakeX": profile.bar.shakeX,
                            "profileMailShakeX": profile.mailShakeX,
                            "profileMessageOpacity": profile.bar.messageOpacity,
                            "profileToastEffects": profileToasts,
                            "formErrorNames": submission.form.nativeErrors.keys.sorted(),
                            "formEntries": (submission.entries ?? []).map {
                                ["name": $0.name, "value": $0.value]
                            },
                            "formTagDraft": submission.tagDraft, "formTags": submission.tags,
                            "formPendingFocusIntent": submission.form.pendingFocusID ?? "",
                        ]
                        if let grid {
                            item["gridSourceRows"] = grid.rows.count
                            item["gridMatchingRows"] = grid.projection.rows.count
                            item["gridKeys"] = grid.projection.rows.map {
                                String(describing: $0.key)
                            }
                            item["gridSelectedKeys"] = grid.selection.keys.map {
                                String(describing: $0)
                            }.sorted()
                            item["gridGroupBy"] = grid.groupBy
                            item["gridFilterMode"] =
                                state.dataPorts.gridBasic.view?.filterMode.rawValue ?? ""
                            item["gridEditorDraft"] =
                                state.dataPorts.gridBasic.view?.editor?.text ?? ""
                            item["gridPreparedRows"] =
                                state.dataPorts.gridBasic.view?.preparedRowCount ?? 0
                        }
                        evidence.append(item)
                    }
                }
            }
        }
        let expected =
            FormWorkflowPose.allCases.count * 4 + FormWorkflowPose.allCases.filter(\.glass).count
            * 2
        try workflowCheck(
            expected == 82 && evidence.count == expected, "Expected 82 form workflow PNGs")
        let files = try FileManager.default.contentsOfDirectory(
            at: output, includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "png" }
        try workflowCheck(
            Set(files.map(\.lastPathComponent))
                == Set(evidence.compactMap { $0["file"] as? String }), "Unexpected PNG output set")
        let proof: [String: Any] = [
            "status": "passed", "count": expected,
            "sourceCommit": "83a885a0c3893547752ca8f33aea8c3add2ede92",
            "desktopExecution": false, "nativeFocusAcknowledged": false, "hardwareFPSClaim": false,
            "scope":
                "Actual UILibrary.draw output, private Metal textures, finite caller-owned clocks and model-only input. Toast effects are verified separately from pixels. No windows, applications, OS input or cursor APIs.",
            "outputs": evidence,
        ]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("proof.json"), options: .atomic)
        print(
            "Exported \(expected) form workflow PNGs from actual catalog drawing; no desktop APIs used."
        )
    }

    private static func applyFormWorkflowPose(
        _ pose: FormWorkflowPose, to state: inout UILibraryState
    ) throws -> Double {
        if pose.index == 162 {
            if pose == .submissionDefault { return 0 }
            if pose == .submissionInvalid {
                _ = state.formWorkflows.submission.submit(at: 0.1)
                return 1
            }
            if pose == .submissionPopup {
                _ = state.formWorkflows.submission.activate("forms.submit.team.input", at: 0.1)
                return 0.8
            }
            try fillWorkflowSubmission(&state)
            if pose == .submissionOutput { _ = state.formWorkflows.submission.submit(at: 0.9) }
            if pose == .submissionReset { state.formWorkflows.submission.reset(at: 0.9) }
            return 1.5
        }
        if pose.index == 163 {
            if pose == .profileDefault { return 0 }
            let changed = state.formWorkflows.profile.updateField(
                id: "forms.profile.name", text: "Alex Rivera", at: 0.1)
            try workflowCheck(changed, pose.rawValue + ": name update rejected")
            if pose == .profileDirty { return 1 }
            if pose == .profileReset {
                _ = state.formWorkflows.profile.activate("forms.profile.bar.reset", at: 0.2)
                return 1
            }
            if pose == .profileInvalid || pose == .profileShake {
                _ = state.formWorkflows.profile.updateField(
                    id: "forms.profile.email", text: "alex@", at: 0.15)
                _ = state.formWorkflows.profile.activate("forms.profile.bar.save", at: 0.2)
                return pose == .profileShake ? 0.235 : 1
            }
            _ = state.formWorkflows.profile.activate("forms.profile.bar.save", at: 0.2)
            if pose == .profileSaving { return 0.5 }
            if pose == .profileRace {
                _ = state.formWorkflows.profile.updateField(
                    id: "forms.profile.name", text: "Alex Morgan", at: 0.4)
            }
            // First service the 800ms local completion, then sample its 200ms
            // bar exit; jumping directly to1.5 would start exit at that jump.
            if let body = state.formWorkflows.bodies[163] {
                state.formWorkflows.profile.prepare(
                    in: body, viewport: state.formWorkflows.viewport, at: 1)
            }
            return 1.5
        }
        guard let view = state.dataPorts.gridBasic.view else {
            throw FormWorkflowFailure(pose.rawValue + ": basic grid did not mount")
        }
        if pose == .gridFilter {
            let mode = view.id(for: .init(.filterMode, value: "text"))
            try workflowCheck(
                state.dataPorts.gridBasic.activate(mode, at: 0.1), "Grid text filter mode rejected")
            guard
                let field = state.dataPorts.gridBasic.fields.first(where: {
                    $0.kind == .filterQuery
                })
            else { throw FormWorkflowFailure("Missing actual text filter field") }
            try workflowCheck(
                state.dataPorts.gridBasic.updateField(
                    id: field.id, text: "status is Active AND (mrr > 2000 OR country is SE)",
                    at: 0.2, generation: field.generation), "Grid filter input rejected")
        } else if pose == .gridGroup {
            let group = view.id(for: .init(.groupBy))
            try workflowCheck(
                state.dataPorts.gridBasic.activate(group, at: 0.1), "Group trigger rejected")
            guard let current = state.dataPorts.gridBasic.view else {
                throw FormWorkflowFailure("Grid disappeared")
            }
            let choice = current.id(for: .init(.groupBy, value: "status", choice: true))
            try workflowCheck(
                state.dataPorts.gridBasic.activate(choice, at: 0.2),
                "Source status grouping rejected")
        } else if pose == .gridSelection {
            let rows = view.model.projection.rows
            guard rows.count >= 2 else {
                throw FormWorkflowFailure("Source selection rows missing")
            }
            for (i, row) in rows.prefix(2).enumerated() {
                let value = view.id(for: .init(.rowCheckbox, row: row.key))
                try workflowCheck(
                    state.dataPorts.gridBasic.activate(value, at: 0.1 + Double(i) * 0.1),
                    "Row selection rejected")
            }
        } else if pose == .gridEdit {
            guard let row = view.model.projection.rows.first else {
                throw FormWorkflowFailure("No source grid row")
            }
            let cell = view.id(for: .init(.cell, row: row.key, column: "name"))
            try workflowCheck(
                state.dataPorts.gridBasic.key("Enter", focused: cell, at: 0.1),
                "Cell editor rejected")
            guard let field = state.dataPorts.gridBasic.fields.first(where: { $0.kind == .cell })
            else { throw FormWorkflowFailure("Missing actual cell editor field") }
            try workflowCheck(
                state.dataPorts.gridBasic.updateField(
                    id: field.id, text: "Lea Brun · draft", at: 0.2, generation: field.generation),
                "Cell editor draft rejected")
        }
        return 1
    }

    private static func fillWorkflowSubmission(_ state: inout UILibraryState) throws {
        state.formWorkflows.submission.textInput("Alex Lee", id: "forms.submit.name", at: 0.1)
        state.formWorkflows.submission.textInput("Design", id: "forms.submit.team.input", at: 0.2)
        try workflowCheck(
            state.formWorkflows.submission.activate("forms.submit.team.option.0", at: 0.25),
            "Team pick rejected")
        state.formWorkflows.submission.textInput("Zürich", id: "forms.submit.office.input", at: 0.3)
        try workflowCheck(
            state.formWorkflows.submission.activate("forms.submit.office.option.0", at: 0.35),
            "Office pick rejected")
        _ = state.formWorkflows.submission.activate("forms.submit.start", at: 0.4)
        try workflowCheck(
            state.formWorkflows.submission.activate("forms.submit.start.today", at: 0.45),
            "Today selection rejected")
        state.formWorkflows.submission.textInput("Swift", id: "forms.submit.tags.input", at: 0.5)
        try workflowCheck(
            state.formWorkflows.submission.key("Enter", id: "forms.submit.tags.input", at: 0.55),
            "Tag commit rejected")
        state.formWorkflows.submission.setHours(lower: 28, upper: 36, at: 0.6)
        _ = state.formWorkflows.submission.activate("forms.submit.contract.1", at: 0.65)
        _ = state.formWorkflows.submission.activate("forms.submit.rating.4", at: 0.7)
        _ = state.formWorkflows.submission.activate("forms.submit.terms", at: 0.75)
        state.formWorkflows.submission.dismissOverlays(at: 0.8)
        try workflowCheck(
            state.formWorkflows.submission.team.selection == ["design"]
                && state.formWorkflows.submission.office.selection == ["zürich"],
            "Source required choices not selected")
    }

    private static func verifyFormWorkflowPose(_ pose: FormWorkflowPose, state: UILibraryState)
        throws
    {
        let form = state.formWorkflows.submission, profile = state.formWorkflows.profile.model
        switch pose {
        case .submissionDefault, .submissionReset:
            try workflowCheck(
                form.name.isEmpty && form.entries == nil && form.tags.isEmpty
                    && form.skills.selection == ["react"] && !form.terms,
                pose.rawValue + ": defaults/reset diverged")
        case .submissionInvalid:
            try workflowCheck(
                Set(form.form.nativeErrors.keys)
                    == Set(["name", "team", "office", "start", "terms"]) && form.entries == nil
                    && form.form.pendingFocusID == "forms.submit.name",
                "Invalid form did not expose all source errors and first focus intent")
        case .submissionFilled:
            try workflowCheck(
                form.entries == nil && form.form.fields.allSatisfy { $0.validationMessage == nil }
                    && form.tags == ["Swift"], "Filled form is not valid before submit")
        case .submissionOutput:
            guard let entries = form.entries else {
                throw FormWorkflowFailure("Valid source form produced no FormData")
            }
            let expected = [
                UIForm.Entry("name", "Alex Lee"), .init("team", "design"),
                .init("office", "zürich"), .init("start", "2026-11-08"), .init("kickoff", ""),
                .init("kickoff_tz", "Europe/Zurich"), .init("skills", "react"), .init("phone", ""),
                .init("hours", "28"), .init("hours", "36"), .init("contract", "Part time"),
                .init("tags", "Swift"), .init("rating", "4"), .init("terms", "accepted"),
            ]
            try workflowCheck(
                entries == expected, "FormData names/order/defaults/repeated hours mismatch")
        case .submissionPopup:
            try workflowCheck(
                form.team.open && form.team.list.count == 6
                    && form.team.list.first?.group == "Product", "Source grouped Team popup missing"
            )
        case .profileDefault, .profileReset:
            try workflowCheck(
                !profile.dirty && !profile.saving && profile.values == UIProfileDraft.Values()
                    && !profile.bar.mounted, pose.rawValue + ": source snapshot/reset mismatch")
        case .profileDirty:
            try workflowCheck(
                profile.dirty && !profile.saving && profile.bar.open
                    && abs(profile.bar.y) < 0.00001, "Dirty profile bar did not settle")
        case .profileInvalid, .profileShake:
            try workflowCheck(
                profile.bad && profile.dirty && !profile.saving
                    && profile.bar.message == "Check the email address",
                "Invalid profile entered saving")
            if pose == .profileShake {
                try workflowCheck(
                    abs(profile.mailShakeX + 3) < 0.0001 && abs(profile.bar.shakeX) > 0.01,
                    "Source mail/bar shake sample missing")
            }
        case .profileSaving:
            try workflowCheck(
                profile.saving && profile.dirty && profile.nextDeadline != nil
                    && profile.bar.saving, "Source local saving state missing")
        case .profileSaved:
            try workflowCheck(
                !profile.saving && !profile.dirty && profile.draft.saved.name == "Alex Rivera"
                    && !profile.bar.mounted, "Successful save snapshot/bar exit mismatch")
        case .profileRace:
            try workflowCheck(
                !profile.saving && profile.dirty && profile.draft.saved.name == "Alex Rivera"
                    && profile.values.name == "Alex Morgan" && profile.bar.open,
                "Click-time save snapshot lost later edit")
        case .gridDefault:
            try workflowCheck(
                state.dataPorts.gridBasic.model?.rows.count == 36
                    && state.dataPorts.gridBasic.model?.projection.rows.count == 7,
                "Source basic grid default rows/filter mismatch")
        case .gridFilter:
            try workflowCheck(
                state.dataPorts.gridBasic.model?.projection.rows.map(\.key)
                    == [12, 31, 35, 30, 23].map { .number(Int64($0)) },
                "Shared text filter produced wrong source rows")
        case .gridGroup:
            try workflowCheck(
                state.dataPorts.gridBasic.model?.groupBy == "status",
                "Source group choice was not applied")
            let summaries =
                state.dataPorts.gridBasic.model?.projection.displayRows.compactMap {
                    row -> String? in
                    if case .group(let group) = row { return group.summary }
                    return nil
                } ?? []
            try workflowCheck(
                summaries == ["MRR €11,220 · Seats 334 · Avg €1,603"],
                "Source grouping totals mismatch")
        case .gridSelection:
            try workflowCheck(
                state.dataPorts.gridBasic.model?.selectedCount == 2,
                "Source row selection count mismatch")
        case .gridEdit:
            try workflowCheck(
                state.dataPorts.gridBasic.view?.editor?.text == "Lea Brun · draft"
                    && state.dataPorts.gridBasic.fields.contains { $0.kind == .cell },
                "Source live cell editor missing")
        }
    }
    private static func workflowRect(_ rect: Rect) -> [Double] {
        [rect.x, rect.y, rect.width, rect.height]
    }
    private static func writeFormWorkflowPNG(_ image: CGImage, to url: URL, width: Int, height: Int)
        throws
    {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw FormWorkflowFailure("PNG destination") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination),
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let saved = CGImageSourceCreateImageAtIndex(source, 0, nil), saved.width == width,
            saved.height == height
        else { throw FormWorkflowFailure("PNG dimensions") }
    }
}
