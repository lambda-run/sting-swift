/// Value semantics for large catalog models without inflating every frame copy.
@propertyWrapper
struct CopyOnWrite<Value: Sendable>: Sendable {
    // Storage never escapes this wrapper. Every write first obtains unique ownership.
    private final class Storage: @unchecked Sendable {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private var storage: Storage
    init(wrappedValue: Value) { storage = Storage(wrappedValue) }

    var wrappedValue: Value {
        get { storage.value }
        _modify {
            if !isKnownUniquelyReferenced(&storage) {
                storage = Storage(storage.value)
            }
            yield &storage.value
        }
    }
}
