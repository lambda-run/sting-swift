import StingRender
import Foundation
import CoreText
@testable import OneShotUI

/// The pinned FormsSection FormSubmissionDemo. All submission values are owned
/// by the same controls that draw and edit; there is no simulated network call.
public struct UILibraryFormSubmissionState: Sendable {
    public enum ChoiceOwner: String, Sendable, CaseIterable { case team, office, skills }
    public enum NativeKind: Sendable { case text, combobox, tags, phone, timeZone }
    public struct NativeField: Sendable {
        public let id: String, kind: NativeKind, frame: Rect, value: String, placeholder: String,
            label: String
        public let enabled, readOnly, invalid, visible: Bool, fontSize: Double, generation: UInt64
        /// frame is the native text content rectangle, excluding shell/chips.
        public var contentFrame: Rect { frame }
    }
    public enum Effect: Sendable {
        case focus(String)
        case reveal(Rect)
        case submitted([UIForm.Entry])
        case segment(UIDateSegments.Effect)
        case timeSegment(UIDateSegments.Effect)
        case nativeValidation(fieldID: String, message: String)
    }
    public struct FieldGeometry: Sendable { public let label, field, help: Rect }
    public struct Geometry: Sendable {
        public let fields: [String: FieldGeometry], submit, reset, output: Rect, height: Double
    }
    public static let prefix = "forms.submit."
    public static let fieldNames = [
        "name", "team", "office", "start", "kickoff", "skills", "phone", "hours", "contract",
        "tags", "rating", "terms",
    ]
    public static let labels = [
        "Full name", "Team", "Office", "Start date", "Kick-off", "Skills", "Mobile", "Hours a week",
        "Contract", "Tags", "How was onboarding?", "",
    ]
    public static let descriptions = [
        "As on your contract", "Grouped by department", "Where you’ll sit most days",
        "Sent as 2026-11-08", "ISO with offset; the zone as kickoff_tz",
        "Each one is its own field", "Sent in E.164", "Low and high, as two fields",
        "Full time unless you say otherwise", "Enter adds a tag", "Optional; sent as 1–5",
        "Required to submit",
    ]
    public static let teams: [UIChoice] = [
        ("Design", "design", "Product"), ("Research", "research", "Product"),
        ("Web platform", "web", "Engineering"), ("Mobile", "mobile", "Engineering"),
        ("Infrastructure", "infra", "Engineering"), ("Support", "support", "Operations"),
    ].map { UIChoice(title: $0.0, value: $0.1, group: $0.2) }
    public static let offices = ["Zürich", "London", "Berlin", "New York", "Melbourne", "Remote"]
        .map {
            UIChoice(title: $0, value: $0.lowercased().replacingOccurrences(of: " ", with: "-"))
        }
    public static let skills = ["React", "TypeScript", "Figma", "SQL", "Motion"].map {
        UIChoice(title: $0, value: $0.lowercased())
    }
    public static let contracts = ["Full time", "Part time", "Contractor"]
    public private(set) var form = UIForm(), name = "", tags: [String] = [], tagDraft = "",
        phone = UIPhoneInputState()
    public private(set) var team = UIAsyncOptions(options: Self.teams, hasLoader: false),
        office = UIAsyncOptions(options: Self.offices, hasLoader: false),
        skills = UIAsyncOptions(
            mode: .multiple, options: Self.skills, value: ["react"], hasLoader: false)
    public private(set) var start: UIDatePicker, kickoff: UIZonedDateTime
    public private(set) var
        hours = UIRangeSliderValue(lower: 24, upper: 40, range: 8...48, step: 4), contract = 0,
        rating = 0, terms = false
    public private(set) var entries: [UIForm.Entry]?, height = 900.0, lastTime = 0.0,
        focusedID: String?, available = false, disposed = false, generation: UInt64 = 0
    public private(set) var descriptionLines: [String] = [], helpLines: [String: [String]] = [:],
        outputLines: [String] = [], metricRevision = 0
    private var teamLayout = UIAsyncOptionsLayout(), officeLayout = UIAsyncOptionsLayout(),
        skillsLayout = UIAsyncOptionsLayout()
    private var relative: Geometry?, tagLayout: UITagFieldLayout?, width = -1.0,
        viewportWidth = -1.0, coarse = false, visible = false, reducedMotion = false
    private var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), effects: [Effect] = [],
        popupOwner: ChoiceOwner?, phoneOpen = false
    private var countryMenu = UIChoiceMenu(
        UIPhoneCountry.examples.map {
            UIChoice(title: $0.name, detail: $0.dial, value: $0.id, leading: $0.flag)
        })
    private var ratingAt: Double?, tagDuplicate: String?, tagDuplicateAt: Double?,
        metricKey: [UInt16] = [], phoneRemainderWidth = 0.0, countryScroll = 0.0,
        countryTitleWidths: [Double] = []
    public init(
        today: UICalendarDate = .init(year: 2026, month: 11, day: 8)!,
        referenceInstant: Date = Date(timeIntervalSince1970: 1794139200)
    ) {
        start = UIDatePicker(today: today)
        kickoff = UIZonedDateTime(
            timeZone: "Europe/Zurich", timeZoneControlled: true, submitTimeZone: true, today: today,
            referenceInstant: referenceInstant)
        for key in Self.fieldNames {
            let required = ["name", "team", "office", "start", "terms"].contains(key)
            form.register(
                .init(
                    id: Self.prefix + key, name: key, values: [], required: required,
                    kind: key == "terms" ? .checkbox : .text))
        }
        synchronize(at: 0, userEdited: false)
        // Registrations capture source uncontrolled defaults after serialization.
        form = UIForm()
        for key in Self.fieldNames {
            let required = ["name", "team", "office", "start", "terms"].contains(key)
            var f = UIForm.Field(
                id: Self.prefix + key, name: key, values: [], required: required,
                kind: key == "terms" ? .checkbox : .text)
            f.entries = serialized(key)
            f.defaultEntries = f.entries
            form.register(f)
        }
    }
    private func accepts(_ now: Double) -> Bool { !disposed && now.isFinite && now >= lastTime }
    public var isAnimating: Bool {
        !disposed && visible
            && (team.isAnimating || office.isAnimating || skills.isAnimating
                || teamLayout.isAnimating || officeLayout.isAnimating || skillsLayout.isAnimating
                || start.isAnimating || kickoff.isAnimating || ratingAt != nil
                || tagDuplicateAt != nil)
    }
    public var nextDeadline: Double? {
        disposed
            ? nil
            : [form.nextDeadline, start.nextDeadline, kickoff.nextDeadline].compactMap { $0 }.min()
    }
    public func choice(_ owner: ChoiceOwner) -> UIAsyncOptions {
        switch owner {
        case .team: team
        case .office: office
        case .skills: skills
        }
    }
    public func choiceLayout(_ owner: ChoiceOwner) -> UIAsyncOptionsLayout {
        switch owner {
        case .team: teamLayout
        case .office: officeLayout
        case .skills: skillsLayout
        }
    }
    private mutating func editChoice<T>(_ owner: ChoiceOwner, _ action: (inout UIAsyncOptions) -> T)
        -> T
    {
        switch owner {
        case .team: action(&team)
        case .office: action(&office)
        case .skills: action(&skills)
        }
    }
    private func serialized(_ key: String) -> [UIForm.Entry] {
        let values: [String]
        switch key {
        case "name": values = [name]
        case "team": values = team.serializedValues
        case "office": values = office.serializedValues
        case "start": values = [start.value?.id ?? ""]
        case "kickoff":
            return [
                .init("kickoff", kickoff.serializedValue ?? ""),
                .init("kickoff_tz", kickoff.serializedTimeZone ?? "Europe/Zurich"),
            ]
        case "skills": values = skills.serializedValues
        // An unfinished international prefix is only a display draft. Source
        // markEdited leaves the last committed number in the hidden field.
        case "phone": values = [phone.digits.isEmpty ? "" : phone.country.dial + phone.digits]
        case "hours": values = [String(Int(hours.lower)), String(Int(hours.upper))]
        case "contract": values = [Self.contracts[contract]]
        case "tags": values = tags
        case "rating": values = [rating == 0 ? "" : String(rating)]
        case "terms": values = terms ? ["accepted"] : []
        default: values = []
        }
        return values.map { .init(key, $0) }
    }
    private mutating func synchronize(at now: Double, userEdited: Bool) {
        for key in Self.fieldNames {
            form.update(
                Self.prefix + key, entries: serialized(key), filled: key == "terms" ? terms : nil,
                validityMessage: key == "kickoff" ? kickoff.validationMessage : nil,
                userEdited: userEdited, at: now)
        }
    }
    private func focusTarget(_ field: String) -> String {
        switch field {
        case "team", "office", "skills", "phone", "tags": return Self.prefix + field + ".input"
        case "kickoff": return Self.prefix + "kickoff.field.day"
        case "hours": return "slider:" + Self.prefix + "hours.lower"
        case "contract": return Self.prefix + "contract.\(contract)"
        case "rating": return Self.prefix + "rating.\(max(1,rating))"
        default: return Self.prefix + field
        }
    }
    private func fieldName(_ id: String) -> String? {
        let id = id.hasPrefix("slider:") ? String(id.dropFirst(7)) : id
        guard id.hasPrefix(Self.prefix) else { return nil }
        return String(id.dropFirst(Self.prefix.count).split(separator: ".").first ?? "")
    }
    private mutating func collect(at now: Double) {
        for owner in ChoiceOwner.allCases {
            for e in editChoice(owner, { $0.takeEffects() }) {
                if case .selectionChanged = e { synchronize(at: now, userEdited: true) }
            }
        }
        for e in start.takeEffects() {
            switch e {
            case .changed: synchronize(at: now, userEdited: true)
            case .focus(let target):
                let id: String
                switch target {
                case .trigger: id = Self.prefix + "start"
                case .calendar(let c):
                    id = start.calendar.id(for: c, id: Self.prefix + "start.calendar")
                case .today: id = Self.prefix + "start.today"
                case .clear: id = Self.prefix + "start.clear"
                }
                effects.append(.focus(id))
            default: break
            }
        }
        for e in kickoff.takeEffects() {
            switch e {
            case .changed, .timeZoneChanged: synchronize(at: now, userEdited: true)
            case .segment(let e): effects.append(.segment(e))
            case .timeSegment(let e): effects.append(.timeSegment(e))
            case .focusTrigger: effects.append(.focus(Self.prefix + "kickoff.trigger"))
            case .calendar(.focus(let c)):
                effects.append(
                    .focus(kickoff.calendar.id(for: c, id: Self.prefix + "kickoff.calendar")))
            case .restoreTriggerIfPopupFocused:
                if focusedID?.hasPrefix(Self.prefix + "kickoff.calendar") == true
                    || focusedID?.hasPrefix(Self.prefix + "kickoff.time") == true
                    || focusedID == Self.prefix + "kickoff.done"
                {
                    effects.append(.focus(Self.prefix + "kickoff.trigger"))
                }
            default: break
            }
        }
        for e in form.takeEffects() {
            switch e {
            case .focus(let id): if let key = fieldName(id) { requestFocus(focusTarget(key)) }
            case .values(let values):
                entries = values
                effects.append(.submitted(values))
            case .nativeValidation(let id, let message):
                effects.append(.nativeValidation(fieldID: id, message: message))
            case .reset: break
            }
        }
    }
    private mutating func requestFocus(_ id: String) {
        if let key = fieldName(id), let r = geometry(in: body)?.fields[key]?.field {
            effects.append(.reveal(r))
        }
        effects.append(.focus(id))
    }
    public mutating func takeEffects() -> [Effect] {
        collect(at: lastTime)
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    public mutating func prepareFocus(_ id: String, at now: Double) {
        guard accepts(now), available else { return }
        lastTime = now
        requestFocus(id)
    }
    /// Host acknowledgement, after the actual responder accepts focus.
    public mutating func focus(_ id: String?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        if focusedID?.hasPrefix(Self.prefix + "tags.") == true,
            id?.hasPrefix(Self.prefix + "tags.") != true
        {
            commitTag(at: now)
        }
        for owner in ChoiceOwner.allCases where id != Self.prefix + owner.rawValue + ".input" {
            editChoice(owner) { $0.blur(at: now) }
        }
        if id != Self.prefix + "kickoff.zone.input" {
            kickoff.zoneAction(at: now) { $0.blur(at: now) }
        } else {
            let instant = kickoff.referenceInstant
            kickoff.zoneAction(at: now) { $0.focus(at: now, instant: instant) }
        }
        focusedID = id
        if let id, let key = fieldName(id) {
            form.acknowledgeFocus(Self.prefix + key, succeeded: true)
            if let owner = ChoiceOwner(rawValue: key), id.hasSuffix(".input") {
                dismiss(except: owner, at: now)
                editChoice(owner) { $0.focus(at: now) }
                popupOwner = owner
            }
        }
        collect(at: now)
    }
    private mutating func dismiss(except owner: ChoiceOwner? = nil, at now: Double) {
        for other in ChoiceOwner.allCases where other != owner {
            editChoice(other) { $0.blur(at: now) }
        }
        if owner == nil { popupOwner = nil }
        start.setOpen(false, at: now)
        kickoff.dismiss(.outside, at: now)
        phoneOpen = false
    }
    public mutating func dismissOverlays(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        dismiss(at: now)
        collect(at: now)
    }
    public mutating func textInput(
        _ text: String, id: String, isComposing: Bool = false,
        generation expectedGeneration: UInt64? = nil, at now: Double
    ) {
        guard accepts(now), (available || expectedGeneration == generation),
            expectedGeneration == nil || expectedGeneration == generation
        else { return }
        lastTime = now
        if id == Self.prefix + "name" {
            name = text
        } else if id == Self.prefix + "tags.input" {
            tagDraft = text
        } else if id == Self.prefix + "kickoff.zone.input" {
            let instant = kickoff.referenceInstant
            kickoff.zoneAction(at: now) {
                $0.input(text, isComposing: isComposing, at: now, instant: instant)
            }
        } else if let key = fieldName(id), let owner = ChoiceOwner(rawValue: key) {
            let isAvailable = available
            if isAvailable { dismiss(except: owner, at: now) }
            editChoice(owner) {
                $0.input(text, isComposing: isComposing, at: now)
                if !isAvailable { $0.blur(at: now) }
            }
            if isAvailable { popupOwner = owner }
        } else {
            return
        }
        synchronize(at: now, userEdited: true)
        collect(at: now)
    }
    public mutating func phoneEdit(
        _ text: String, selection: NSRange, original: String, originalSelection: NSRange,
        generation expectedGeneration: UInt64? = nil, at now: Double
    ) -> UIFormattedEdit {
        guard accepts(now), (available || expectedGeneration == generation),
            expectedGeneration == nil || expectedGeneration == generation
        else { return .init(phone.display, selection: originalSelection, accepted: false) }
        lastTime = now
        var result = phone.edit(
            text, selection: selection, original: original, originalSelection: originalSelection)
        if phone.prefixDraft == nil, phone.digits.count > phone.country.slots {
            phone = UIPhoneInputState(
                country: phone.country, digits: String(phone.digits.prefix(phone.country.slots)))
            result = .init(
                phone.display,
                selection: NSRange(
                    location: min(phone.display.utf16.count, result.selection.location), length: 0))
        }
        synchronize(at: now, userEdited: true)
        return result
    }
    @discardableResult public mutating func editKickoff(
        timeRow: Bool = false, generation expectedGeneration: UInt64? = nil, at now: Double,
        _ action: (inout UIDateSegments) -> UIDateSegments.Event
    ) -> Bool {
        guard accepts(now), (available || expectedGeneration == generation),
            expectedGeneration == nil || expectedGeneration == generation
        else { return false }
        lastTime = now
        let result =
            timeRow ? kickoff.editTime(at: now, action) : kickoff.editField(at: now, action)
        synchronize(at: now, userEdited: true)
        collect(at: now)
        return result
    }
    public func nativeModel(timeRow: Bool = false) -> UIDateSegments {
        timeRow ? kickoff.timeSegments : kickoff.segments
    }
    public mutating func setHours(lower: Double? = nil, upper: Double? = nil, at now: Double) {
        guard accepts(now), available else { return }
        lastTime = now
        hours = hours.changing(lower: lower, upper: upper)
        synchronize(at: now, userEdited: true)
    }
    private mutating func commitTag(at now: Double) {
        let text = UICommandPalette.sourceTrim(tagDraft)
        guard !text.isEmpty else { return }
        if tags.contains(where: { $0.utf16.elementsEqual(text.utf16) }) {
            tagDuplicate = text
            tagDuplicateAt = visible && !reducedMotion ? now : nil
        } else {
            tags.append(text)
        }
        tagDraft = ""
        synchronize(at: now, userEdited: true)
    }
    public mutating func commitTagOnBlur(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        commitTag(at: now)
    }
    public mutating func reset(at now: Double) {
        guard accepts(now), available else { return }
        lastTime = now
        generation &+= 1
        effects = []
        dismiss(at: now)
        name = ""
        tags = []
        tagDraft = ""
        phone = UIPhoneInputState()
        hours = .init(lower: 24, upper: 40, range: 8...48, step: 4)
        contract = 0
        rating = 0
        ratingAt = nil
        terms = false
        entries = nil
        tagDuplicate = nil
        tagDuplicateAt = nil
        countryScroll = 0
        team.reset(at: now)
        office.reset(at: now)
        skills.reset(to: ["react"], at: now)
        start.synchronize(value: nil, at: now)
        kickoff.reset(at: now)
        form.reset(at: now)
        synchronize(at: now, userEdited: false)
        collect(at: now)
    }
    @discardableResult public mutating func submit(at now: Double) -> UIForm.Submission? {
        guard accepts(now), available else { return nil }
        lastTime = now
        synchronize(at: now, userEdited: false)
        let result = form.submit(at: now)
        collect(at: now)
        return result
    }
    @discardableResult public mutating func activate(_ id: String, at now: Double) -> Bool {
        guard accepts(now), available else { return false }
        lastTime = now
        if id == Self.prefix + "submit" {
            _ = submit(at: now)
            return true
        }
        if id == Self.prefix + "reset" {
            reset(at: now)
            return true
        }
        if id == Self.prefix + "terms" {
            terms.toggle()
        } else if id.hasPrefix(Self.prefix + "contract."),
            let n = Int(id.split(separator: ".").last ?? ""), (0..<3).contains(n)
        {
            contract = n
        } else if id.hasPrefix(Self.prefix + "rating."),
            let n = Int(id.split(separator: ".").last ?? ""), (1...5).contains(n)
        {
            rating = n
            ratingAt = visible && !reducedMotion ? now : nil
        } else if id.hasPrefix(Self.prefix + "tags.remove.") {
            let tag = String(id.dropFirst((Self.prefix + "tags.remove.").count))
            tags.removeAll { $0.utf16.elementsEqual(tag.utf16) }
        } else if id == Self.prefix + "phone.country" {
            let wasOpen = phoneOpen
            dismiss(at: now)
            phoneOpen = !wasOpen
            countryMenu.highlight(
                UIPhoneCountry.examples.firstIndex { $0.id == phone.country.id } ?? 0)
            revealCountry()
        } else if id.hasPrefix(Self.prefix + "phone.country."),
            let n = Int(id.split(separator: ".").last ?? ""),
            UIPhoneCountry.examples.indices.contains(n)
        {
            let country = UIPhoneCountry.examples[n]
            phone = UIPhoneInputState(
                country: country, digits: String(phone.digits.prefix(country.slots)))
            phoneOpen = false
            requestFocus(Self.prefix + "phone.input")
        } else if id == Self.prefix + "start" {
            dismiss(at: now)
            start.setOpen(true, at: now)
        } else if id == Self.prefix + "start.today" {
            start.selectToday(at: now)
        } else if id == Self.prefix + "start.clear" {
            start.clear(at: now)
        } else if let c = start.calendar.control(for: id, id: Self.prefix + "start.calendar") {
            _ = start.activate(c, at: now)
        } else if id == Self.prefix + "kickoff.trigger" {
            dismiss(at: now)
            kickoff.setOpen(true, at: now)
        } else if id == Self.prefix + "kickoff.done" {
            kickoff.dismiss(.done, at: now)
        } else if let c = kickoff.calendar.control(for: id, id: Self.prefix + "kickoff.calendar") {
            _ = kickoff.calendarAction(at: now) { $0.activate(c, at: now) }
        } else if id.hasPrefix(Self.prefix + "kickoff.zone.option."),
            let n = Int(id.split(separator: ".").last ?? "")
        {
            kickoff.zoneAction(at: now) { _ = $0.pick(n, at: now) }
        } else if id == Self.prefix + "kickoff.zone.focus"
            || id == Self.prefix + "kickoff.zone.input"
        {
            let instant = kickoff.referenceInstant
            dismiss(at: now)
            kickoff.zoneAction(at: now) { $0.focus(at: now, instant: instant) }
            requestFocus(Self.prefix + "kickoff.zone.input")
        } else if let key = fieldName(id), let owner = ChoiceOwner(rawValue: key) {
            if id.contains(".option."), let n = Int(id.split(separator: ".").last ?? "") {
                _ = editChoice(owner) { $0.pick(n, at: now) }
            } else if let range = id.range(of: ".remove.") {
                let value = String(id[range.upperBound...])
                editChoice(owner) { $0.remove(value, at: now) }
            } else {
                dismiss(except: owner, at: now)
                editChoice(owner) { $0.focus(at: now) }
                popupOwner = owner
                requestFocus(Self.prefix + key + ".input")
            }
        } else if [Self.prefix + "name", Self.prefix + "tags.input", Self.prefix + "phone.input"]
            .contains(id)
        {
            requestFocus(id)
        } else {
            return false
        }
        synchronize(at: now, userEdited: true)
        collect(at: now)
        return true
    }
    @discardableResult public mutating func key(
        _ key: String, id: String?, at now: Double, isComposing: Bool = false
    ) -> Bool {
        guard accepts(now), available, !isComposing, let id else { return false }
        lastTime = now
        let normalized = key.lowercased(), asyncKey: UIAsyncOptions.Key
        switch normalized {
        case "arrowup", "up": asyncKey = .up
        case "arrowdown", "down": asyncKey = .down
        case "enter", "return": asyncKey = .enter
        case "escape": asyncKey = .escape
        case "tab": asyncKey = .tab
        case "backspace", "deletebackward": asyncKey = .backspace
        case "home": asyncKey = .home
        case "end": asyncKey = .end
        case " ", "space": asyncKey = .space
        default: asyncKey = .other
        }
        let calendarKey: UIDateCalendar.Key?
        switch normalized {
        case "arrowleft", "left": calendarKey = .left
        case "arrowright", "right": calendarKey = .right
        case "arrowup", "up": calendarKey = .up
        case "arrowdown", "down": calendarKey = .down
        case "home": calendarKey = .home
        case "end": calendarKey = .end
        case "pageup": calendarKey = .pageUp
        case "pagedown": calendarKey = .pageDown
        case "enter", "return": calendarKey = .enter
        case " ", "space": calendarKey = .space
        case "escape": calendarKey = .escape
        case "tab": calendarKey = .tab
        default: calendarKey = nil
        }
        if let c = start.calendar.control(for: id, id: Self.prefix + "start.calendar"),
            let calendarKey
        {
            let handled = start.key(calendarKey, from: c, at: now)
            collect(at: now)
            return handled
        }
        if let c = kickoff.calendar.control(for: id, id: Self.prefix + "kickoff.calendar"),
            let calendarKey
        {
            let handled = kickoff.calendarAction(at: now) { $0.key(calendarKey, from: c, at: now) }
            collect(at: now)
            return handled
        }
        if id == Self.prefix + "tags.input" {
            if (asyncKey == .enter || key == ","), !UICommandPalette.sourceTrim(tagDraft).isEmpty {
                commitTag(at: now)
                return true
            }
            if asyncKey == .backspace, tagDraft.isEmpty, !tags.isEmpty {
                tags.removeLast()
                synchronize(at: now, userEdited: true)
                return true
            }
        }
        if id.hasPrefix(Self.prefix + "kickoff.zone") {
            var handled = false
            let instant = kickoff.referenceInstant
            kickoff.zoneAction(at: now) {
                handled = $0.key(asyncKey, isComposing: isComposing, at: now, instant: instant)
            }
            collect(at: now)
            return handled
        }
        if let field = fieldName(id), let owner = ChoiceOwner(rawValue: field),
            id.hasSuffix(".input")
        {
            let handled = editChoice(owner) { $0.key(asyncKey, at: now, isComposing: isComposing) }
            collect(at: now)
            return handled
        }
        if phoneOpen, id == Self.prefix + "phone.country" {
            switch asyncKey {
            case .up: countryMenu.move(-1)
            case .down: countryMenu.move(1)
            case .home: countryMenu.jump(toLast: false)
            case .end: countryMenu.jump(toLast: true)
            case .enter, .space:
                if let n = countryMenu.highlighted {
                    return activate(Self.prefix + "phone.country.\(n)", at: now)
                }
            case .escape:
                phoneOpen = false
                requestFocus(id)
            case .tab:
                phoneOpen = false
                return false
            default:
                if key.count == 1,
                    let next = UIPhoneCountry.examples.indices.first(where: {
                        $0 > (countryMenu.highlighted ?? -1)
                            && UIPhoneCountry.examples[$0].name.lowercased().hasPrefix(normalized)
                    })
                        ?? UIPhoneCountry.examples.indices.first(where: {
                            UIPhoneCountry.examples[$0].name.lowercased().hasPrefix(normalized)
                        })
                {
                    countryMenu.highlight(next)
                } else {
                    return false
                }
            }
            revealCountry()
            return true
        }
        if id.hasPrefix(Self.prefix + "contract.") || id.hasPrefix(Self.prefix + "rating.") {
            let isContract = id.contains(".contract."), count = isContract ? 3 : 5,
                current =
                    Int(id.split(separator: ".").last ?? "")
                    ?? (isContract ? contract : max(1, rating)),
                zero = isContract ? current : current - 1, next: Int
            switch normalized {
            case "arrowleft", "left", "arrowup", "up":
                next = isContract ? (zero + count - 1) % count : max(0, zero - 1)
            case "arrowright", "right", "arrowdown", "down":
                next = isContract ? (zero + 1) % count : min(count - 1, zero + 1)
            case "home": next = 0
            case "end": next = count - 1
            default:
                if asyncKey == .space || asyncKey == .enter { return activate(id, at: now) }
                return false
            }
            let target = Self.prefix + (isContract ? "contract.\(next)" : "rating.\(next+1)")
            _ = activate(target, at: now)
            requestFocus(target)
            return true
        }
        if id.hasPrefix("slider:" + Self.prefix + "hours.") {
            let lower = id.hasSuffix(".lower"),
                current = lower ? hours.lowerControl : hours.upperControl, next: Double
            switch normalized {
            case "arrowleft", "left", "arrowdown", "down": next = current.adjusting(by: -1).value
            case "arrowright", "right", "arrowup", "up": next = current.adjusting(by: 1).value
            case "home": next = current.minimum
            case "end": next = current.maximum
            default: return false
            }
            setHours(lower: lower ? next : nil, upper: lower ? nil : next, at: now)
            return true
        }
        if asyncKey == .escape {
            dismissOverlays(at: now)
            return true
        }
        if asyncKey == .enter,
            id == Self.prefix + "name" || id == Self.prefix + "phone.input"
                || id == Self.prefix + "tags.input"
        {
            _ = submit(at: now)
            return true
        }
        if asyncKey == .space || asyncKey == .enter { return activate(id, at: now) }
        return false
    }
    public mutating func hover(_ index: Int, owner: ChoiceOwner) {
        editChoice(owner) { $0.hover(index) }
    }
    @discardableResult public mutating func scroll(by delta: Double, owner: ChoiceOwner) -> Bool {
        editChoice(owner) { $0.scroll(by: delta) }
    }
    public mutating func hoverCountry(_ index: Int) { countryMenu.highlight(index) }
    @discardableResult public mutating func scrollCountry(by delta: Double) -> Bool {
        guard delta.isFinite else { return false }
        let next = min(
            countryScrollMaximum,
            max(0, countryScroll + delta))
        defer { countryScroll = next }
        return next != countryScroll
    }
    private var countryRowHeight: Double { coarse ? 40 : 36.8 }
    private var countryViewportHeight: Double {
        max(0, (phonePanel(in: body, viewport: viewport)?.height ?? 0) - 8)
    }
    private var countryScrollMaximum: Double {
        max(0, Double(UIPhoneCountry.examples.count) * countryRowHeight - countryViewportHeight)
    }
    private mutating func revealCountry() {
        guard let i = countryMenu.highlighted else { return }
        let top = Double(i) * countryRowHeight, bottom = top + countryRowHeight
        if top < countryScroll { countryScroll = top }
        if bottom > countryScroll + countryViewportHeight {
            countryScroll = min(countryScrollMaximum, max(0, bottom - countryViewportHeight))
        }
    }
    public mutating func dispose(at now: Double) {
        guard accepts(now) else { return }
        dismiss(at: now)
        form.dispose()
        generation &+= 1
        disposed = true
        available = false
        visible = false
        effects = []
        ratingAt = nil
        tagDuplicateAt = nil
    }

    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at now: Double, coarse: Bool = false
    ) -> Double {
        guard accepts(now), [width, viewportWidth].allSatisfy(\.isFinite), width >= 0,
            viewportWidth >= 0
        else { return height }
        self.width = width
        self.viewportWidth = viewportWidth
        self.coarse = coarse
        let aside = viewportWidth >= 768,
            outputWidth = aside ? min(width, max(220, (width - 16) * 0.8 / 1.8)) : width,
            formWidth = aside ? max(0, width - outputWidth - 16) : width,
            two = viewportWidth >= 640, column = two ? max(0, (formWidth - 12) / 2) : formWidth
        let popupViewportHeight = max(300, viewport.height)
        for owner in ChoiceOwner.allCases {
            editChoice(owner) {
                $0.prepare(
                    viewportHeight: UIAsyncOptionsDrawing.listViewportHeight(
                        $0, viewportHeight: popupViewportHeight), coarse: coarse, width: column)
            }
        }
        teamLayout.prepare(
            team, width: column, coarse: coarse, at: now, visible: visible,
            reducedMotion: reducedMotion)
        officeLayout.prepare(
            office, width: column, coarse: coarse, at: now, visible: visible,
            reducedMotion: reducedMotion)
        skillsLayout.prepare(
            skills, width: column, coarse: coarse, at: now, visible: visible,
            reducedMotion: reducedMotion)
        // This composite is narrower than the gallery viewport: a fixed250pt
        // zone beside a two-column form can otherwise erase the date editor.
        // Stack its controls in a constrained native column while preserving
        // enough popup viewport width for the calendar's normal month grid.
        let kickoffViewportWidth = column < 640 ? min(viewportWidth, 639) : viewportWidth
        kickoff.prepare(
            width: column, viewportWidth: kickoffViewportWidth,
            viewportHeight: max(300, viewport.height), coarse: coarse, at: now, visible: visible,
            reducedMotion: reducedMotion)
        start.prepare(
            availableWidth: min(coarse ? 304 : 276, max(0, viewportWidth - 16)), coarse: coarse,
            stacked: viewportWidth < 640)
        let messageKey = Self.fieldNames.map { form.message(for: Self.prefix + $0) ?? "" }.joined(
            separator: "|")
        let key = Array(
            "\(width)|\(viewportWidth)|\(coarse)|\(messageKey)|\(tags)|\(entries ?? [])|\(phone.display)"
                .utf16)
        if metricKey != key {
            metricKey = key
            metricRevision += 1
            descriptionLines = lines(
                "A real form: custom controls submit like native fields. Required fields stop the submit and focus the first error; Reset restores the defaults.",
                width: width, size: 11)
            for (i, name) in Self.fieldNames.enumerated() {
                helpLines[name] = lines(
                    form.message(for: Self.prefix + name) ?? Self.descriptions[i],
                    width: name == "terms" ? formWidth : column, size: 12)
            }
            outputLines =
                entries.map {
                    $0.flatMap { entry in
                        lines(
                            entry.name + "  " + (entry.value.isEmpty ? "\"\"" : entry.value),
                            width: max(1, outputWidth - 24), size: 12, mono: true)
                    }
                }
                ?? lines(
                    "Submit with empty fields to see focus jump to the first error, then fill them in.",
                    width: max(1, outputWidth - 24), size: 12)
            phoneRemainderWidth = textWidth(phone.display, size: 13)
            countryTitleWidths = UIPhoneCountry.examples.map { textWidth($0.name, size: 13) }
        }
        tagLayout = UITagFieldLayout(tags, in: Rect(0, 0, column, 0))
        let top = 44 + Double(descriptionLines.count) * 16 + 16, fieldH = coarse ? 40.0 : 36.0
        var y = top, fields: [String: FieldGeometry] = [:]
        var index = 0
        while index < 11 {
            let row = two ? Array(index..<min(11, index + 2)) : [index]
            var rowHeight = 0.0
            for i in row {
                let key = Self.fieldNames[i], x = two && i > index ? column + 12 : 0,
                    controlH: Double
                switch key {
                case "team": controlH = teamLayout.fieldHeight
                case "office": controlH = officeLayout.fieldHeight
                case "skills": controlH = skillsLayout.fieldHeight
                case "kickoff": controlH = kickoff.contentHeight
                case "tags": controlH = tagLayout?.field.height ?? 48
                case "phone": controlH = 36
                case "contract": controlH = coarse ? 40 : 30
                case "rating": controlH = (coarse ? 34.0 : 26.0) + 6 + 18
                default: controlH = fieldH
                }
                let helpH = Double(helpLines[key]?.count ?? 1) * 18
                fields[key] = .init(
                    label: Rect(x, y, column, 18), field: Rect(x, y + 24, column, controlH),
                    help: Rect(x, y + 24 + controlH + 6, column, helpH))
                rowHeight = max(rowHeight, 24 + controlH + 6 + helpH)
            }
            y += rowHeight + 12
            index += row.count
        }
        let termsH = coarse ? 36.0 : 20.0, termsHelp = Double(helpLines["terms"]?.count ?? 1) * 18
        fields["terms"] = .init(
            label: Rect(0, y, formWidth, 0), field: Rect(0, y, formWidth, termsH),
            help: Rect(0, y + termsH + 6, formWidth, termsHelp))
        y += termsH + 6 + termsHelp + 12
        let submit = Rect(0, y, 78, coarse ? 40 : 36), reset = Rect(86, y, 70, coarse ? 40 : 36),
            formBottom = y + submit.height, outputY = aside ? top : formBottom + 16,
            outputH = aside ? max(220, formBottom - top) : 220
        relative = .init(
            fields: fields, submit: submit, reset: reset,
            output: Rect(aside ? formWidth + 16 : 0, outputY, outputWidth, outputH),
            height: max(formBottom, outputY + outputH) + 20)
        height = relative!.height
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite)
        else { return }
        self.body = body
        self.viewport = viewport
        self.available = available
        self.visible =
            available && body.width > 0 && body.height > 0 && viewport.width > 0
            && viewport.height > 0 && body.x + body.width > viewport.x
            && body.x < viewport.x + viewport.width && body.y + body.height > viewport.y
            && body.y < viewport.y + viewport.height
        self.reducedMotion = reducedMotion
        lastTime = now
        if !available {
            dismiss(at: now)
            focusedID = nil
            effects.removeAll()
        }
        form.advance(at: now)
        team.configure(
            required: true, invalid: form.message(for: Self.prefix + "team") != nil, at: now)
        office.configure(
            required: true, invalid: form.message(for: Self.prefix + "office") != nil, at: now)
        skills.configure(invalid: form.message(for: Self.prefix + "skills") != nil, at: now)
        let isVisible = visible
        for owner in ChoiceOwner.allCases {
            editChoice(owner) {
                $0.advance(at: now, visible: isVisible, reducedMotion: reducedMotion)
            }
        }
        start.invalid = form.message(for: Self.prefix + "start") != nil
        start.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        kickoff.configure(invalid: form.message(for: Self.prefix + "kickoff") != nil, at: now)
        if !visible || reducedMotion || ratingAt.map({ now - $0 >= 0.6 }) == true { ratingAt = nil }
        if !visible || reducedMotion || tagDuplicateAt.map({ now - $0 >= 0.3 }) == true {
            tagDuplicateAt = nil
            tagDuplicate = nil
        }
        _ = measure(width: body.width, viewportWidth: viewport.width, at: now, coarse: coarse)
        if phoneOpen { countryScroll = min(countryScrollMaximum, max(0, countryScroll)) }
        // An open popup cannot pull its fully scrolled-away owner back into
        // view. Explicit submit/prepareFocus reveal intents remain independent.
        if visible, let g = geometry(in: body) {
            if let r = g.fields["start"]?.field,
                let p = start.preparePopup(anchor: r, viewport: viewport), p.needsPageReveal
            {
                effects.append(.reveal(p.bounds))
                start.acknowledgePageReveal()
            }
            if let r = g.fields["kickoff"]?.field,
                let p = kickoff.preparePopup(in: r, viewport: viewport), p.requiredPageReveal > 0
            {
                effects.append(.reveal(p.bounds))
            }
            if let owner = popupOwner, let r = g.fields[owner.rawValue]?.field, choice(owner).open {
                let p = UIAsyncOptionsDrawing.popupGeometry(
                    choice(owner), anchor: r, viewport: viewport)
                if p.requiredPageReveal > 0 { effects.append(.reveal(p.panel)) }
            }
        }
        collect(at: now)
    }
    private func lines(_ text: String, width: Double, size: Double, mono: Bool = false) -> [String]
    { TextTypography.chunks(text, width: max(1, width), size: size, mono: mono).map(\.text) }
    private func textWidth(_ text: String, size: Double) -> Double {
        let line = CTLineCreateWithAttributedString(
            TextTypography.attributed([StyledTextRun(text, .text)], size: size))
        return ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
    public func geometry(in rect: Rect) -> Geometry? {
        guard let g = relative, rect.width == width else { return nil }
        func r(_ a: Rect) -> Rect { Rect(rect.x + a.x, rect.y + a.y, a.width, a.height) }
        return .init(
            fields: g.fields.mapValues {
                .init(label: r($0.label), field: r($0.field), help: r($0.help))
            }, submit: r(g.submit), reset: r(g.reset), output: r(g.output), height: g.height)
    }
    public func nativeFields(in rect: Rect) -> [NativeField] {
        guard let g = geometry(in: rect), !disposed else { return [] }
        var fields: [NativeField] = []
        func add(
            _ id: String, _ kind: NativeKind, _ r: Rect, _ value: String, _ placeholder: String,
            _ label: String, _ font: Double = 13
        ) {
            fields.append(
                .init(
                    id: id, kind: kind, frame: r, value: value, placeholder: placeholder,
                    label: label, enabled: available, readOnly: false,
                    invalid: form.message(for: Self.prefix + (fieldName(id) ?? "")) != nil,
                    visible: available && viewport.contains(r), fontSize: font,
                    generation: generation))
        }
        if let r = g.fields["name"]?.field {
            add(
                Self.prefix + "name", .text,
                Rect(r.x + 12, r.y + (r.height - 22) / 2, max(0, r.width - 24), 22), name,
                "Alex Lee", "Full name", coarse ? 16 : 13)
        }
        for owner in ChoiceOwner.allCases {
            guard let r = g.fields[owner.rawValue]?.field else { continue }
            let p = UIAsyncOptionsDrawing.inputPresentation(
                choice(owner), layout: choiceLayout(owner), in: r)
            add(
                Self.prefix + owner.rawValue + ".input", .combobox, p.editor, choice(owner).text,
                owner == .team
                    ? "Search teams" : owner == .office ? "Choose an office" : "Pick skills",
                Self.labels[Self.fieldNames.firstIndex(of: owner.rawValue)!], p.fontSize)
        }
        if let r = g.fields["phone"]?.field {
            add(
                Self.prefix + "phone.input", .phone, phoneEditor(in: r), phone.display,
                phone.placeholder, "Mobile")
        }
        if let r = g.fields["tags"]?.field, let tagLayout {
            let e = tagLayout.editor
            add(
                Self.prefix + "tags.input", .tags, Rect(r.x + e.x, r.y + e.y, e.width, e.height),
                tagDraft, "Add a tag", "Tags")
        }
        if let r = g.fields["kickoff"]?.field, let l = kickoff.layout(in: r),
            let p = kickoff.zonePicker.inputPresentation(in: l.zone)
        {
            add(
                Self.prefix + "kickoff.zone.input", .timeZone, p.editor, kickoff.zonePicker.text,
                "Search time zones", "Time zone", p.fontSize)
        }
        return fields
    }
    public func kickoffEditors(in rect: Rect, timeRow: Bool = false) -> [UIDateSegments
        .EditorPresentation]
    {
        guard available, let r = geometry(in: rect)?.fields["kickoff"]?.field else { return [] }
        if timeRow {
            guard kickoff.open, let p = kickoff.popup(in: r, viewport: viewport) else { return [] }
            return kickoff.timeSegments.nativeEditors(
                id: Self.prefix + "kickoff.time", in: p.timeField)
        }
        guard let l = kickoff.layout(in: r) else { return [] }
        return kickoff.segments.nativeEditors(id: Self.prefix + "kickoff.field", in: l.field)
    }
    public func draw(
        in rect: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], nativeDateEditors: Bool = false,
        into list: inout DisplayList
    ) {
        guard let g = geometry(in: rect), !disposed else { return }
        list.commands.append(
            .styledText(
                Rect(rect.x, rect.y + 18, rect.width, 23),
                [StyledTextRun("Form submission", .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, rect.x, rect.y + 44 + Double(i) * 16, rect.width, size: 11, ink: .muted)
        }
        for (i, key) in Self.fieldNames.enumerated() {
            guard let f = g.fields[key] else { continue }
            let invalid = form.message(for: Self.prefix + key) != nil
            if !Self.labels[i].isEmpty {
                list.text(
                    Self.labels[i]
                        + (["name", "team", "office", "start"].contains(key) ? " *" : ""),
                    f.label.x, f.label.y, f.label.width, size: 13)
            }
            for (j, line) in (helpLines[key] ?? []).enumerated() {
                list.text(
                    line, f.help.x, f.help.y + Double(j) * 18, f.help.width, size: 12,
                    ink: invalid ? .danger : .muted)
            }
        }
        if let r = g.fields["name"]?.field {
            UIControls.field(
                in: r, state: focused == Self.prefix + "name" ? .focused : .normal,
                invalid: form.message(for: Self.prefix + "name") != nil, into: &list)
            if !nativeInputs.contains(Self.prefix + "name") {
                list.text(
                    name.isEmpty ? "Alex Lee" : name, r.x + 12, r.y + (r.height - 20) / 2,
                    max(0, r.width - 24), size: 13, ink: name.isEmpty ? .muted : .text)
            }
            var hit = HitRegion(
                r, .choose, Self.prefix + "name",
                accessibility: .init(
                    label: "Full name",
                    role: .group,
                    hidden: nativeInputs.contains(Self.prefix + "name")))
            hit.keyboardID = hit.value
            list.hits.append(hit)
        }
        for owner in ChoiceOwner.allCases {
            guard let r = g.fields[owner.rawValue]?.field else { continue }
            UIAsyncOptionsDrawing.drawField(
                choice(owner), layout: choiceLayout(owner), id: Self.prefix + owner.rawValue, in: r,
                label: Self.labels[Self.fieldNames.firstIndex(of: owner.rawValue)!],
                placeholder: owner == .team
                    ? "Search teams" : owner == .office ? "Choose an office" : "Pick skills",
                focused: focused, hovered: hovered,
                nativeInput: nativeInputs.contains(Self.prefix + owner.rawValue + ".input"),
                into: &list)
        }
        if let r = g.fields["start"]?.field {
            start.drawTrigger(
                id: Self.prefix + "start", in: r, label: "Start date",
                focused: focused == Self.prefix + "start",
                hovered: hovered == Self.prefix + "start", into: &list)
        }
        if let r = g.fields["kickoff"]?.field {
            kickoff.draw(
                id: Self.prefix + "kickoff", label: "Kick-off", in: r,
                nativeEditors: nativeDateEditors,
                nativeZoneInput: nativeInputs.contains(Self.prefix + "kickoff.zone.input"),
                focused: focused, hovered: hovered, into: &list)
        }
        if let r = g.fields["phone"]?.field {
            drawPhone(
                in: r, focused: focused,
                nativeInput: nativeInputs.contains(Self.prefix + "phone.input"), into: &list)
        }
        if let r = g.fields["hours"]?.field {
            UISlider.drawRange(
                hours, label: "Hours a week", id: Self.prefix + "hours",
                layout: UISliderLayout(in: r), focused: focused,
                action: .adjustSlider, into: &list)
        }
        if let r = g.fields["contract"]?.field {
            let first = list.hits.count
            UIControls.segments(
                Self.contracts, selected: contract, in: r,
                values: (0..<3).map { Self.prefix + "contract.\($0)" },
                focused: focused.flatMap { Int($0.split(separator: ".").last ?? "") }, into: &list)
            for i in first..<list.hits.count {
                list.hits[i].accessibility.role = .radio
                list.hits[i].accessibility.checked =
                    list.hits[i].value == Self.prefix + "contract.\(contract)"
            }
        }
        if let r = g.fields["tags"]?.field {
            drawTags(
                in: r, focused: focused,
                nativeInput: nativeInputs.contains(Self.prefix + "tags.input"), into: &list)
        }
        if let r = g.fields["rating"]?.field {
            let stars = Rect(r.x, r.y, min(r.width, coarse ? 170 : 146), coarse ? 34 : 32),
                shown =
                    hovered.flatMap {
                        $0.hasPrefix(Self.prefix + "rating.")
                            ? Int($0.split(separator: ".").last ?? "") : nil
                    } ?? rating,
                label =
                    (1...5).contains(shown)
                    ? ["Terrible", "Bad", "Okay", "Good", "Excellent"][shown - 1] : "Tap to rate"
            UIRating.draw(
                rating, id: Self.prefix + "rating", in: stars, focusedValue: focused,
                hoveredValue: hovered, chosenAt: ratingAt, at: lastTime,
                reduceMotion: reducedMotion, into: &list)
            let statusRect = Rect(r.x, r.y + (coarse ? 34 : 26) + 6, r.width, 18)
            list.text(label, statusRect.x, statusRect.y, statusRect.width, size: 12, ink: .muted)
            var status = HitRegion(
                statusRect, .feedbackStatus, Self.prefix + "rating.status",
                accessibility: .init(label: label, role: .staticText))
            status.accessibility.only = true
            list.hits.append(status)
        }
        if let r = g.fields["terms"]?.field {
            UIControls.checkbox(
                "I accept the team handbook", checked: terms, in: r,
                state: focused == Self.prefix + "terms" ? .focused : .normal, action: .choose,
                value: Self.prefix + "terms", into: &list)
            if form.message(for: Self.prefix + "terms") != nil, !terms {
                list.commands.append(
                    .roundedStroke(Rect(r.x, r.y + (r.height - 18) / 2, 18, 18), 4, 1.5, .danger))
            }
        }
        UIControls.button(
            "Submit", in: g.submit, variant: .primary,
            state: focused == Self.prefix + "submit" ? .focused : .normal, action: .choose,
            value: Self.prefix + "submit", into: &list)
        UIControls.button(
            "Reset", in: g.reset, state: focused == Self.prefix + "reset" ? .focused : .normal,
            action: .choose, value: Self.prefix + "reset", into: &list)
        list.commands.append(.rounded(g.output, 6, .background))
        list.commands.append(.roundedStroke(g.output.inset(0.5), 6, 1, .line))
        list.text(
            "FORMDATA", g.output.x + 12, g.output.y + 12, max(0, g.output.width - 24), size: 11,
            ink: .muted)
        list.commands.append(
            .clip(
                Rect(
                    g.output.x + 12, g.output.y + 36, max(0, g.output.width - 24),
                    max(0, min(360, g.output.height - 48)))))
        for (i, line) in outputLines.enumerated() {
            list.text(
                line, g.output.x + 12, g.output.y + 36 + Double(i) * 19.5,
                max(0, g.output.width - 24), size: 12, ink: entries == nil ? .muted : .text,
                mono: entries != nil)
        }
        list.commands.append(.unclip)
        var status = HitRegion(
            g.output, .feedbackStatus, Self.prefix + "output",
            accessibility: .init(
                label: entries.map {
                    $0.map { $0.name + ": " + $0.value }.joined(separator: ", ")
                } ?? outputLines.joined(separator: " "), role: .staticText))
        status.accessibility.only = true
        list.hits.append(status)
        for i in list.hits.indices where list.hits[i].value.hasPrefix(Self.prefix) {
            if let key = fieldName(list.hits[i].value),
                let message = form.message(for: Self.prefix + key)
            {
                list.hits[i].accessibility.help = message
            }
        }
    }
    private func drawPhone(
        in r: Rect, focused: String?, nativeInput: Bool, into list: inout DisplayList
    ) {
        let editor = phoneEditor(in: r)
        UIControls.field(
            in: r, state: focused == Self.prefix + "phone.input" ? .focused : .normal, into: &list)
        list.text(phone.country.flag, r.x + 10, r.y + 8, 26, size: 18)
        list.text(phone.country.dial, r.x + 42, r.y + 11, 40, size: 12)
        list.commands.append(.icon(Rect(r.x + 84, r.y + 16, 8, 8), .chevronDown, .muted))
        list.commands.append(.line(r.x + 100, r.y + 1, r.x + 100, r.y + r.height - 1, 1, .line))
        var country = HitRegion(
            Rect(r.x, r.y, min(100, r.width), r.height), .choose, Self.prefix + "phone.country",
            accessibility: .init(
                label: "Country: " + phone.country.name + ", " + phone.country.dial,
                role: .popup))
        country.accessibility.expanded = phoneOpen
        list.hits.append(country)
        if !nativeInput {
            list.text(
                phone.display.isEmpty ? phone.placeholder : phone.display, editor.x, editor.y,
                editor.width, size: 13, ink: phone.display.isEmpty ? .muted : .text)
        } else if !phone.display.isEmpty {
            list.text(
                phone.formatted.remainder, editor.x + phoneRemainderWidth, editor.y,
                max(0, editor.width - phoneRemainderWidth), size: 13, ink: .muted)
        }
        var input = HitRegion(
            editor, .choose, Self.prefix + "phone.input",
            accessibility: .init(
                label: "Mobile",
                role: .group, hidden: nativeInput))
        input.keyboardID = input.value
        list.hits.append(input)
    }
    private func phoneEditor(in r: Rect) -> Rect {
        Rect(r.x + min(112, r.width), r.y + (r.height - 20.8) / 2, max(0, r.width - 124), 20.8)
    }
    private func phonePanel(in rect: Rect, viewport: Rect) -> Rect? {
        guard phoneOpen, let r = geometry(in: rect)?.fields["phone"]?.field else { return nil }
        let h = min(240, max(0, viewport.height - 16)),
            w = min(viewport.width >= 640 ? 260 : r.width, max(0, viewport.width - 16)),
            down = viewport.y + viewport.height - 8 - r.y - r.height, up = r.y - viewport.y - 8,
            above = h + 6 > down && h + 8 <= up
        return Rect(
            max(viewport.x + 8, min(r.x, viewport.x + viewport.width - 8 - w)),
            min(max(viewport.y + 8, above ? r.y - h - 8 : r.y + r.height + 6),
                max(viewport.y + 8, viewport.y + viewport.height - 8 - h)), w, h)
    }
    /// The host uses genuine overlay bounds for outside dismissal and editor
    /// occlusion. Popup drawing and wheel routing sample these same rectangles.
    public func overlayPanels(in rect: Rect, viewport: Rect) -> [Rect] {
        guard available, visible, let g = geometry(in: rect) else { return [] }
        var panels: [Rect] = []
        for owner in ChoiceOwner.allCases where choice(owner).mounted {
            if let r = g.fields[owner.rawValue]?.field {
                panels.append(
                    UIAsyncOptionsDrawing.popupGeometry(
                        choice(owner), anchor: r, viewport: viewport
                    ).panel)
            }
        }
        if let r = g.fields["start"]?.field, let p = start.popup(anchor: r, viewport: viewport) {
            panels.append(p.bounds)
        }
        if let r = g.fields["kickoff"]?.field {
            if let p = kickoff.popup(in: r, viewport: viewport) { panels.append(p.bounds) }
            if let l = kickoff.layout(in: r),
                let p = kickoff.zonePicker.popup(anchor: l.zone, viewport: viewport)
            {
                panels.append(p.panel)
            }
        }
        if let p = phonePanel(in: rect, viewport: viewport) { panels.append(p) }
        return panels
    }
    public mutating func scrollPopup(
        by delta: Double, x: Double, y: Double, in rect: Rect, viewport: Rect, at now: Double
    ) -> (handled: Bool, remainder: Double) {
        guard accepts(now), available, visible, [delta, x, y].allSatisfy(\.isFinite),
            let g = geometry(in: rect)
        else { return (false, delta) }
        lastTime = now
        func contains(_ r: Rect) -> Bool {
            x >= r.x && x < r.x + r.width && y >= r.y && y < r.y + r.height
        }
        if let r = g.fields["kickoff"]?.field, let l = kickoff.layout(in: r),
            let p = kickoff.zonePicker.popup(anchor: l.zone, viewport: viewport), contains(p.panel)
        {
            let before = kickoff.zonePicker.model.scrollOffset
            kickoff.zoneAction(at: now) { _ = $0.scroll(by: delta) }
            return (true, delta - (kickoff.zonePicker.model.scrollOffset - before))
        }
        if let panel = phonePanel(in: rect, viewport: viewport), contains(panel) {
            let before = countryScroll
            _ = scrollCountry(by: delta)
            return (true, delta - (countryScroll - before))
        }
        for owner in ChoiceOwner.allCases where choice(owner).open {
            if let r = g.fields[owner.rawValue]?.field {
                let p = UIAsyncOptionsDrawing.popupGeometry(
                    choice(owner), anchor: r, viewport: viewport)
                if contains(p.panel) {
                    let before = choice(owner).scrollOffset
                    _ = editChoice(owner) { $0.scroll(by: delta) }
                    return (true, delta - (choice(owner).scrollOffset - before))
                }
            }
        }
        for r in overlayPanels(in: rect, viewport: viewport) where contains(r) {
            return (true, delta)
        }
        return (false, delta)
    }
    /// One checked stop per radio group; calendar days and quick pickers retain
    /// their SDK roving navigation. List options belong to their real input.
    public func navigationCandidates(_ hits: [HitRegion]) -> [HitRegion] {
        let calendar = start.navigationCandidates(hits, id: Self.prefix + "start"),
            zoned = kickoff.calendar.navigationCandidates(
                calendar, id: Self.prefix + "kickoff.calendar")
        return zoned.filter { h in
            guard h.value.hasPrefix(Self.prefix) else { return true }
            if h.value.hasSuffix(".padding") || h.value.hasSuffix(".focus")
                || h.accessibility.role == .option || h.accessibility.role == .listbox
            {
                return false
            }
            if h.value.hasPrefix(Self.prefix + "contract.") {
                return h.value == Self.prefix + "contract.\(contract)"
            }
            if h.value.hasPrefix(Self.prefix + "rating."), h.accessibility.role == .radio {
                return h.value == Self.prefix + "rating.\(max(1,rating))"
            }
            return true
        }
    }
    private func drawTags(
        in r: Rect, focused: String?, nativeInput: Bool, into list: inout DisplayList
    ) {
        guard let layout = tagLayout else { return }
        UIControls.field(
            in: r, state: focused == Self.prefix + "tags.input" ? .focused : .normal, into: &list)
        for (i, tag) in tags.enumerated() where layout.chips.indices.contains(i) {
            let c = layout.chips[i],
                shake =
                    tagDuplicate?.utf16.elementsEqual(tag.utf16) == true
                    ? tagDuplicateAt.map {
                        sin((lastTime - $0) / 0.3 * Double.pi * 4) * 4
                            * (1 - min(1, (lastTime - $0) / 0.3))
                    } ?? 0 : 0, chip = Rect(r.x + c.x + shake, r.y + c.y, c.width, c.height)
            list.commands.append(.rounded(chip, 6, .raised))
            list.text(tag, chip.x + 8, chip.y + 6, max(0, chip.width - 32), size: 12)
            list.commands.append(
                .icon(Rect(chip.x + chip.width - 20, chip.y + 10, 12, 12), .close, .muted))
            list.hits.append(
                HitRegion(
                    Rect(chip.x + chip.width - 28, chip.y, 28, chip.height), .choose,
                    Self.prefix + "tags.remove." + tag,
                    accessibility: .init(label: "Remove " + tag)))
        }
        let e = layout.editor, editor = Rect(r.x + e.x, r.y + e.y, e.width, e.height)
        if !nativeInput {
            list.text(
                tagDraft.isEmpty ? "Add a tag" : tagDraft, editor.x, editor.y + 6, editor.width,
                size: 13, ink: tagDraft.isEmpty ? .muted : .text)
        }
        var hit = HitRegion(
            editor, .choose, Self.prefix + "tags.input",
            accessibility: .init(
                label: "Tags",
                role: .group, hidden: nativeInput))
        hit.keyboardID = hit.value
        list.hits.append(hit)
    }
    public func drawOverlays(
        in rect: Rect, viewport: Rect, focused: String? = nil, hovered: String? = nil,
        nativeDateEditors: Bool = false, into list: inout DisplayList
    ) {
        guard available, visible, let g = geometry(in: rect) else { return }
        for owner in ChoiceOwner.allCases where choice(owner).mounted {
            guard let r = g.fields[owner.rawValue]?.field else { continue }
            let p = UIAsyncOptionsDrawing.popupGeometry(
                choice(owner), anchor: r, viewport: viewport)
            UIAsyncOptionsDrawing.drawPopup(
                choice(owner), id: Self.prefix + owner.rawValue,
                label: Self.labels[Self.fieldNames.firstIndex(of: owner.rawValue)!], geometry: p,
                viewport: viewport, focused: focused, into: &list)
        }
        if let r = g.fields["start"]?.field {
            start.drawPopup(
                id: Self.prefix + "start", anchor: r, viewport: viewport, hovered: hovered,
                into: &list)
        }
        if let r = g.fields["kickoff"]?.field {
            kickoff.drawPopup(
                id: Self.prefix + "kickoff", in: r, viewport: viewport,
                nativeTimeEditors: nativeDateEditors,
                calendarFocused: focused.flatMap {
                    kickoff.calendar.control(for: $0, id: Self.prefix + "kickoff.calendar")
                }, focused: focused, hovered: hovered, into: &list)
        }
        if let panel = phonePanel(in: rect, viewport: viewport) {
            let content = panel.inset(4)
            list.commands.append(.backdrop(panel, 8, 1))
            list.commands.append(.rounded(panel, 8, .panel))
            list.commands.append(.roundedStroke(panel.inset(0.5), 8, 1, .line))
            list.commands.append(.clip(content.clipped(to: viewport)))
            var group = HitRegion(
                content, .choose, Self.prefix + "phone.countries",
                accessibility: .init(
                    label: "Country",
                    role: .listbox))
            group.accessibility.only = true
            list.hits.append(group)
            for (i, country) in UIPhoneCountry.examples.enumerated() {
                let row = Rect(
                    content.x, content.y + Double(i) * countryRowHeight - countryScroll,
                    content.width, countryRowHeight)
                guard row.y + row.height > content.y, row.y < content.y + content.height else {
                    continue
                }
                if countryMenu.highlighted == i { list.commands.append(.rounded(row, 4, .raised)) }
                UIChoiceMenu.drawRow(
                    UIChoice(
                        title: country.name, detail: country.dial,
                        selected: country.id == phone.country.id, leading: country.flag), in: row,
                    inlineDetailTitleWidth: countryTitleWidths.indices.contains(i)
                        ? countryTitleWidths[i] : 0, into: &list)
                var hit = HitRegion(
                    row.clipped(to: content), .choose, Self.prefix + "phone.country.\(i)",
                    accessibility: .init(
                        label: country.name + ", " + country.dial,
                        role: .option))
                hit.accessibility.checked = country.id == phone.country.id
                hit.accessibility.parentID = Self.prefix + "phone.countries"
                list.hits.append(hit)
            }
            list.commands.append(.unclip)
        }
    }
}
