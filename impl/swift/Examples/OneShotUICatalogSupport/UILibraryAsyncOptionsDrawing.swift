import StingRender
import Foundation
import OneShotUI

public extension UILibraryAsyncOptionsState {
    static func id(_ owner: Owner) -> String { "forms.async." + owner.rawValue }
    var focusOrder: [String] {
        func input(_ owner: Owner) -> [String] {
            let model = model(owner), id = Self.id(owner)
            if model.disabled { return [] }
            return [id + ".input"]
                + (model.open && model.status == .error && !model.short ? [id + ".retry"] : [])
        }
        return input(.city) + ["forms.async.city.fail"] + input(.product)
            + (reviewers.locked
                ? [] : reviewers.selection.map { Self.id(.reviewers) + ".remove." + $0 })
            + input(.reviewers) + ["forms.async.reviewers.fail"]
    }
    func inputPresentation(_ owner: Owner, combo: Rect, multiple: Rect) -> UIAsyncOptionsDrawing
        .InputPresentation?
    {
        let field: Rect
        switch owner {
        case .city:
            guard let g = comboGeometry(in: combo) else { return nil }
            field = g.cityField
        case .product:
            guard let g = comboGeometry(in: combo) else { return nil }
            field = g.productField
        case .reviewers:
            guard let g = multipleGeometry(in: multiple) else { return nil }
            field = g.field
        }
        return UIAsyncOptionsDrawing.inputPresentation(
            model(owner), layout: fieldLayout(owner), in: field)
    }
    func inputRect(_ owner: Owner, combo: Rect, multiple: Rect) -> Rect? {
        inputPresentation(owner, combo: combo, multiple: multiple)?.editor
    }
    func popupGeometry(combo: Rect, multiple: Rect, viewport: Rect) -> UIAsyncOptionsDrawing
        .PopupGeometry?
    {
        guard let owner = popupOwner else { return nil }
        return popupGeometry(owner: owner, combo: combo, multiple: multiple, viewport: viewport)
    }
    func popupGeometry(owner: Owner, combo: Rect, multiple: Rect, viewport: Rect)
        -> UIAsyncOptionsDrawing.PopupGeometry?
    {
        let anchor: Rect?
        switch owner {
        case .city: anchor = comboGeometry(in: combo)?.cityField
        case .product: anchor = comboGeometry(in: combo)?.productField
        case .reviewers: anchor = multipleGeometry(in: multiple)?.field
        }
        guard let anchor else { return nil }
        return UIAsyncOptionsDrawing.popupGeometry(model(owner), anchor: anchor, viewport: viewport)
    }
    func drawCombo(
        in card: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<Owner> = [], into list: inout DisplayList
    ) {
        let body = Rect(card.x + 20, card.y, max(0, card.width - 40), card.height)
        guard let g = comboGeometry(in: body) else { return }
        header("Async combobox", description: comboDescription, in: body, into: &list)
        list.text("City", g.cityLabel.x, g.cityLabel.y, g.cityLabel.width, size: 13)
        UIAsyncOptionsDrawing.drawField(
            city, layout: cityLayout, id: Self.id(.city), in: g.cityField, label: "City",
            placeholder: "Search cities", focused: focused, hovered: hovered,
            nativeInput: nativeInputs.contains(.city), into: &list)
        text(cityDescription, in: g.cityHelp, size: 12, pitch: 18, into: &list)
        UIControls.toggle(
            "Fail requests", on: failCity, in: g.fail,
            state: focused == "forms.async.city.fail" ? .focused : .normal,
            position: cityFailPosition, action: .choose, value: "forms.async.city.fail", into: &list
        )
        if let i = list.hits.lastIndex(where: { $0.value == "forms.async.city.fail" }) {
            list.hits[i].accessibility.role = .checkbox
            list.hits[i].accessibility.checked = failCity
        }
        list.text(
            "\(sent) sent · \(aborted) aborted", g.counters.x, g.counters.y, g.counters.width,
            size: 12, ink: .muted)
        list.text("Product", g.productLabel.x, g.productLabel.y, g.productLabel.width, size: 13)
        UIAsyncOptionsDrawing.drawField(
            product, layout: productLayout, id: Self.id(.product), in: g.productField,
            label: "Product", placeholder: "Search 10,000 products", focused: focused,
            hovered: hovered, nativeInput: nativeInputs.contains(.product), into: &list)
        text(productDescription, in: g.productHelp, size: 12, pitch: 18, into: &list)
    }
    func drawMultiple(
        in card: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<Owner> = [], into list: inout DisplayList
    ) {
        let body = Rect(card.x + 20, card.y, max(0, card.width - 40), card.height)
        guard let g = multipleGeometry(in: body) else { return }
        header("Async multi-select", description: multipleDescription, in: body, into: &list)
        list.text("Reviewers", g.label.x, g.label.y, g.label.width, size: 13)
        UIAsyncOptionsDrawing.drawField(
            reviewers, layout: reviewerLayout, id: Self.id(.reviewers), in: g.field,
            label: "Reviewers", placeholder: "Search people", focused: focused, hovered: hovered,
            nativeInput: nativeInputs.contains(.reviewers), into: &list)
        text(reviewerDescription, in: g.help, size: 12, pitch: 18, into: &list)
        UIControls.toggle(
            "Fail requests", on: failReviewers, in: g.fail,
            state: focused == "forms.async.reviewers.fail" ? .focused : .normal,
            position: reviewerFailPosition, action: .choose, value: "forms.async.reviewers.fail",
            into: &list)
        if let i = list.hits.lastIndex(where: { $0.value == "forms.async.reviewers.fail" }) {
            list.hits[i].accessibility.role = .checkbox
            list.hits[i].accessibility.checked = failReviewers
        }
        list.commands.append(.rounded(g.value, 6, .background))
        list.commands.append(.roundedStroke(g.value.inset(0.5), 6, 1, .line))
        list.text(
            "VALUE", g.value.x + 12, g.value.y + 12, max(0, g.value.width - 24), size: 11,
            ink: .muted)
        text(
            valueLines,
            in: Rect(
                g.value.x + 12, g.value.y + 34, max(0, g.value.width - 24),
                max(0, g.value.height - 34)), size: 12, pitch: 18, mono: true, into: &list)
        var status = HitRegion(
            g.value, .choose, "forms.async.reviewers.value",
            accessibility: .init(label: "Value: " + valueJSON, role: .staticText))
        status.accessibility.only = true
        list.hits.append(status)
    }
    /// Draw after gallery rounded clips have ended, so a source floating panel
    /// is not clipped by its containing specimen or covered by later cards.
    func drawPopup(
        combo: Rect, multiple: Rect, viewport: Rect, focused: String? = nil,
        into list: inout DisplayList
    ) {
        let owners =
            Owner.allCases.filter { model($0).mounted && $0 != popupOwner }
            + (popupOwner.map { [$0] } ?? [])
        for owner in owners {
            guard
                let geometry = popupGeometry(
                    owner: owner, combo: combo, multiple: multiple, viewport: viewport)
            else { continue }
            UIAsyncOptionsDrawing.drawPopup(
                model(owner), id: Self.id(owner),
                label: owner == .reviewers ? "Reviewers" : (owner == .city ? "Cities" : "Products"),
                geometry: geometry, viewport: viewport, focused: focused, into: &list)
        }
    }
    private func header(
        _ title: String, description: [String], in rect: Rect, into list: inout DisplayList
    ) {
        list.commands.append(
            .styledText(
                Rect(rect.x, rect.y + 18, rect.width, 23),
                [StyledTextRun(title, .text, style: TextStyle(bold: true))], 14, false))
        text(
            description, in: Rect(rect.x, rect.y + 44, rect.width, Double(description.count) * 16),
            size: 11, pitch: 16, into: &list)
    }
    private func text(
        _ lines: [String], in rect: Rect, size: Double, pitch: Double, mono: Bool = false,
        into list: inout DisplayList
    ) {
        for (i, line) in lines.enumerated() {
            list.text(
                line, rect.x, rect.y + Double(i) * pitch, rect.width, size: size, ink: .muted,
                mono: mono)
        }
    }
}
public extension UILibrary {
    static func asyncComboExample(
        in card: Rect, state: UILibraryState, into list: inout DisplayList
    ) {
        state.asyncOptions.drawCombo(
            in: card, focused: state.focusedValue, hovered: state.hoveredValue, into: &list)
    }
    static func asyncMultipleExample(
        in card: Rect, state: UILibraryState, into list: inout DisplayList
    ) {
        state.asyncOptions.drawMultiple(
            in: card, focused: state.focusedValue, hovered: state.hoveredValue, into: &list)
    }
}
