import Foundation

/// Exact-width memoization for immutable fixtures, bounded across window resizes.
final class IntrinsicMeasurements<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double: Value] = [:], order: [Double] = []
    private let capacity: Int

    init(capacity: Int = 8) { self.capacity = max(1, capacity) }

    func value(for width: Double, measure: () -> Value) -> Value {
        lock.lock()
        defer { lock.unlock() }
        if let value = values[width] { return value }
        let value = measure()
        if order.count == capacity { values.removeValue(forKey: order.removeFirst()) }
        values[width] = value
        order.append(width)
        return value
    }
}
