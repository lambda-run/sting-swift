import Darwin
import Foundation

/// Process-local WindowServer connection and integer blur radius for a window we own.
@MainActor
package struct WindowServerBlur {
    private typealias Connection = @convention(c) () -> Int32
    private typealias SetRadius = @convention(c) (Int32, UInt32, UInt32) -> Int32

    private static let apply: ((UInt32, UInt32) -> Bool)? = {
        guard let library = dlopen(
            "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LOCAL | RTLD_LAZY)
        else { return nil }
        guard let get = dlsym(library, "CGSMainConnectionID"),
            let set = dlsym(library, "CGSSetWindowBackgroundBlurRadius")
        else {
            dlclose(library)
            return nil
        }
        // Keep the framework loaded for the lifetime of the function pointers.
        let connection = unsafeBitCast(get, to: Connection.self)
        let setRadius = unsafeBitCast(set, to: SetRadius.self)
        return { window, radius in setRadius(connection(), window, radius) == 0 }
    }()

    package static var available: Bool { apply != nil }

    private var applied: (window: UInt32, radius: UInt32)?
    private let setRadius: ((UInt32, UInt32) -> Bool)?
    package init() { setRadius = Self.apply }
    package init(setRadius: @escaping (UInt32, UInt32) -> Bool) { self.setRadius = setRadius }

    package var active: Bool { applied != nil }

    package mutating func clear() {
        guard let applied else { return }
        if setRadius?(applied.window, 0) == true { self.applied = nil }
    }

    package mutating func update(windowNumber: Int?, radius: Double?) -> Bool {
        guard let number = windowNumber, let window = UInt32(exactly: number), window > 0,
            let radius, radius.isFinite, radius > 0,
            let quantized = UInt32(exactly: max(1, radius.rounded()))
        else {
            clear()
            return false
        }
        if applied?.window != window { clear() }
        if applied?.window == window, applied?.radius == quantized { return true }
        guard setRadius?(window, quantized) == true else {
            clear()
            return false
        }
        applied = (window, quantized)
        return true
    }
}
