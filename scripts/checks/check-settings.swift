import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingProviders
import StingRender

/// Exercises the actual UI adapter against an isolated settings file and domain.
@main enum SettingsCheck {
    @MainActor static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-settings-check-" + UUID().uuidString)
        let domain = "run.lambda.sting.settings-check." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: domain) else {
            fatalError("No isolated preferences domain")
        }
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.set(false, forKey: .treeGuides)
        let settings = DesktopSettings(defaults: defaults)
        await settings.connect(directory: directory)
        precondition(settings.error == nil && !settings.value.treeGuides, "Legacy migration failed")
        let appearance = DesktopAppearance(settings: settings)
        appearance.update {
            $0.glass = true
            $0.setGlassOpacity(0.45)
        }
        settings.update { $0.showHiddenFiles = true }
        for step in 0..<40 {
            settings.update { $0.appearance.setGlassOpacity(0.3 + Double(step) / 100) }
        }
        await settings.flush()
        precondition(settings.error == nil && !settings.saving)
        let file = directory.appendingPathComponent(UserSettings.filename)
        var disk = try JSONDecoder().decode(UserSettings.self, from: Data(contentsOf: file))
        precondition(disk.showHiddenFiles && abs(disk.appearance.surfaceOpacity - 0.69) < 0.001)
        precondition(appearance.value == disk.appearance)
        appearance.update(persist: false) { $0.setGlassBlurAmount(0.3) }
        precondition(settings.value.appearance.blurAmount == 1, "Preview was persisted early")
        appearance.save()
        await settings.flush()
        precondition(settings.value.appearance.blurAmount == 0.3)

        disk = settings.value
        disk.appearance.theme = .paper
        disk.treeGuides = true
        disk.voiceEnabled = false
        disk.keyboard.bindings[CommandID.sidebar.rawValue] = "ctrl+b"
        try SettingsFile<UserSettings>.encoded(disk).write(to: file, options: .atomic)
        try await waitUntil { settings.value.appearance.theme == .paper }
        precondition(
            appearance.value.theme == .paper && settings.value.treeGuides
                && !settings.value.voiceEnabled)
        precondition(settings.value.keyboard.bindings[CommandID.sidebar.rawValue] == "ctrl+b")
        let invalid = Data("{broken json".utf8)
        try invalid.write(to: file, options: .atomic)
        try await waitUntil { settings.error != nil }
        precondition(
            settings.value.appearance.theme == .paper, "Invalid JSON replaced last good settings")
        let unchanged = try Data(contentsOf: file)
        precondition(unchanged == invalid, "Invalid JSON was overwritten")
        let repair = try settings.apply(disk, base: settings.value, repairing: invalid)
        try await repair.value
        precondition(settings.error == nil)
        let restarted = DesktopSettings(defaults: defaults)
        await restarted.connect(directory: directory)
        precondition(restarted.value.appearance == disk.appearance && restarted.value.treeGuides)

        // Measure the production Metal output, not only the opacity formula.
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        for opacity in [0.08, 0.28, 0.5, 0.95] {
            var value = Appearance()
            value.glass = true
            value.setGlassOpacity(opacity)
            let renderer = try MetalBackend(device: device, appearance: value)
            var frame = DisplayList(width: 32, height: 32)
            frame.fill(Rect(0, 0, 32, 32), .background)
            frame.fill(Rect(0, 0, 32, 32), .panel)
            renderer.frame = frame
            let bitmap = NSBitmapImageRep(
                cgImage: try renderer.image(size: CGSize(width: 32, height: 32), scale: 1))
            let measured = bitmap.colorAt(x: 16, y: 16)!.alphaComponent
            precondition(
                abs(measured - opacity) < 0.008, "Rendered opacity differs from its slider value")
            print("Glass tint: requested \(opacity), rendered \(measured)")
        }
        print(
            "Settings integration passed: migration, 40 ordered edits, preview/save, file → UI, invalid-file recovery, restart, and Metal opacity"
        )
    }
    @MainActor private static func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<30 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        fatalError("Settings file change was not observed within 3 seconds")
    }
}
