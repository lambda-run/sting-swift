import Foundation
import StingProtocol
import StingProviders
import StingRender

/// One live settings snapshot for every window. The file actor owns disk I/O;
/// this adapter owns presentation notifications and ordered UI edits.
@MainActor
package final class DesktopSettings {
    package static let shared = DesktopSettings()
    private enum Storage {
        static let legacyKeymap = "keymap.json"
        static let pollInterval = Duration.milliseconds(750)
    }
    package private(set) var value: UserSettings
    package private(set) var file: URL?
    package private(set) var error: String?
    package private(set) var saving = false
    private var repository: SettingsFile<UserSettings>?
    // Process registrations take effect only after validation and a successful write.
    package var languageServers: [String: LanguageServerOverride] { saved.languageServers }
    private var saved: UserSettings
    private var revision = 0
    private var pendingWrites = 0
    private var writer: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    private final class Observer {
        weak var owner: AnyObject?
        let action: @MainActor () -> Void
        init(_ owner: AnyObject, _ action: @escaping @MainActor () -> Void) {
            self.owner = owner
            self.action = action
        }
    }
    private var observers: [Observer] = []

    package init(defaults: UserDefaults = .standard) {
        var initial = UserSettings()
        initial.appearance =
            Self.legacy(Appearance.self, key: .appearance, defaults: defaults) ?? initial.appearance
        initial.appearance.migrateLegacyGlass()
        initial.treeGuides = defaults.object(forKey: .treeGuides) as? Bool ?? initial.treeGuides
        initial.showHiddenFiles =
            defaults.object(forKey: .showHiddenFiles) as? Bool ?? initial.showHiddenFiles
        initial.voiceEnabled =
            defaults.object(forKey: .voiceEnabled) as? Bool ?? initial.voiceEnabled
        initial.approval =
            defaults.string(forKey: .approval).flatMap(ApprovalMode.init(rawValue:))
            ?? initial.approval
        initial.metricSlots =
            Self.legacy(MetricSlots.self, key: .slots, defaults: defaults) ?? initial.metricSlots
        initial.inferenceOptions =
            Self.legacy([String: InferenceOptions].self, key: .inferenceOptions, defaults: defaults)
            ?? [:]
        value = initial
        saved = initial
    }

    package func connect(directory: URL) async {
        guard repository == nil else { return }
        let file = directory.appendingPathComponent(UserSettings.filename)
        self.file = file
        let repository = SettingsFile<UserSettings>(file: file) { try $0.validate() }
        self.repository = repository
        do {
            // The old keymap is a migration input only. It is never a second writer.
            let legacyFile = directory.appendingPathComponent(Storage.legacyKeymap)
            let keymap = await Task.detached(priority: .utility) {
                guard let size = try? legacyFile.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                    size <= SettingsFile<UserSettings>.maximumBytes,
                    let data = try? Data(contentsOf: legacyFile)
                else { return KeymapDocument?.none }
                return try? JSONDecoder().decode(KeymapDocument.self, from: data)
            }.value
            if let keymap,
                (try? CommandRegistry(definitions: CommandRegistry.catalog, keymap: keymap)) != nil
            {
                value.keyboard = keymap
            }
            value = try await repository.load(orCreate: value)
            saved = value
        } catch { self.error = error.localizedDescription }
        publish()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: Storage.pollInterval) } catch { return }
                guard let self else { return }
                await self.reload()
            }
        }
    }

    package func observe(_ owner: AnyObject, _ action: @escaping @MainActor () -> Void) {
        observers.append(Observer(owner, action))
    }

    /// Only differences from base are applied, preserving independent file edits.
    @discardableResult
    package func apply(_ edited: UserSettings, base: UserSettings, repairing original: Data? = nil)
        throws
        -> Task<Void, Error>
    {
        try edited.validate()
        guard let repository else { throw WorkspaceError.settingsStorageUnavailable }
        let next = try SettingsFile<UserSettings>.merged(base: base, edited: edited, current: value)
        revision += 1
        let editRevision = revision
        value = next
        error = nil
        pendingWrites += 1
        saving = true
        publish()
        let previous = writer
        let task = Task { [weak self] in
            await previous?.value
            do {
                let result: UserSettings
                if let original {
                    result = try await repository.repair(edited, replacing: original)
                } else {
                    result = try await repository.merge(base: base, edited: edited)
                }
                guard let self else { return }
                self.saved = result
                if self.revision == editRevision {
                    self.value = result
                    self.error = nil
                }
                self.finishedWrite()
            } catch {
                if let self {
                    if self.revision == editRevision { self.value = self.saved }
                    self.error = error.localizedDescription
                    self.finishedWrite()
                }
                throw error
            }
        }
        writer = Task { _ = try? await task.value }
        return task
    }

    package func update(_ change: (inout UserSettings) -> Void) {
        let base = value
        var edited = base
        change(&edited)
        do { try apply(edited, base: base) } catch {
            self.error = error.localizedDescription
            publish()
        }
    }

    package func sourceData() async throws -> Data {
        guard let repository else { throw WorkspaceError.settingsStorageUnavailable }
        return try await repository.readData()
    }

    package func json() throws -> String {
        String(decoding: try SettingsFile<UserSettings>.encoded(value), as: UTF8.self)
    }
    package func flush() async { await writer?.value }

    private func reload() async {
        guard pendingWrites == 0, let repository else { return }
        let readRevision = revision
        do {
            let next = try await repository.read()
            guard revision == readRevision, pendingWrites == 0 else { return }
            let changed =
                try SettingsFile<UserSettings>.encoded(next)
                != SettingsFile<UserSettings>.encoded(saved)
            guard changed || error != nil else { return }
            value = next
            saved = next
            error = nil
            revision += 1
            publish()
        } catch {
            guard revision == readRevision, pendingWrites == 0 else { return }
            let message = error.localizedDescription
            guard self.error != message else { return }
            self.error = message
            publish()
        }
    }
    private func finishedWrite() {
        pendingWrites -= 1
        saving = pendingWrites > 0
        publish()
    }
    private func publish() {
        observers.removeAll { $0.owner == nil }
        for observer in observers { observer.action() }
    }
    private static func legacy<T: Decodable>(
        _ type: T.Type, key: PreferenceKey, defaults: UserDefaults
    ) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
