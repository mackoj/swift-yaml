/// A dictionary that remembers the order in which keys were inserted: the storage of ``YAML/Value/Mapping``, and of
/// the entries the Codable bridge keys by string.
///
/// Equality and hashing are **order-insensitive**, matching YAML mapping semantics.
@usableFromInline
struct OrderedDictionary<Key: Hashable, Value> {
    // Everything a lookup, an insertion or an iteration runs is `@inlinable`, so ``YAML/Value/Mapping``, which a caller
    // in another module uses, inlines into that caller. The stored properties are therefore `@usableFromInline`
    // rather than private.

    /// The keys, in insertion order.
    @inlinable var keys: [Key] { orderedKeys }
    /// The values, in the order of ``keys``.
    @inlinable var values: [Value] { orderedValues }

    @usableFromInline var orderedKeys: [Key]
    @usableFromInline var orderedValues: [Value]
    /// The position of each key in ``keys`` and ``values``, once there are more than ``linearSearchLimit``; empty
    /// before that, when a linear search costs no more than hashing the key and saves an allocation per object.
    /// Iterating reads the two arrays and never hashes.
    @usableFromInline var positions: [Key: Int]
    @inlinable static var linearSearchLimit: Int { 8 }

    @inlinable init() {
        orderedKeys = []
        orderedValues = []
        positions = [:]
    }

    /// Creates an ordered dictionary from a sequence of pairs. Later duplicates win
    /// but keep the position of the first occurrence.
    @inlinable init<S: Sequence>(_ elements: S) where S.Element == (Key, Value) {
        self.init()
        for (key, value) in elements { self[key] = value }
    }

    @inlinable var count: Int { orderedKeys.count }

    @inlinable func position(of key: Key) -> Int? {
        orderedKeys.count > Self.linearSearchLimit ? positions[key] : orderedKeys.firstIndex(of: key)
    }
    @inlinable var isEmpty: Bool { orderedKeys.isEmpty }

    @inlinable subscript(key: Key) -> Value? {
        get { position(of: key).map { orderedValues[$0] } }
        set {
            if let newValue {
                if let position = position(of: key) {
                    orderedValues[position] = newValue
                } else {
                    orderedKeys.append(key)
                    orderedValues.append(newValue)
                    if orderedKeys.count == Self.linearSearchLimit + 1 {
                        positions = Dictionary(uniqueKeysWithValues: zip(orderedKeys, orderedKeys.indices))
                    } else if orderedKeys.count > Self.linearSearchLimit + 1 {
                        positions[key] = orderedKeys.count - 1
                    }
                }
            } else {
                removeValue(forKey: key)
            }
        }
    }

    @inlinable @discardableResult
    mutating func removeValue(forKey key: Key) -> Value? {
        guard let position = position(of: key) else { return nil }
        orderedKeys.remove(at: position)
        if orderedKeys.count > Self.linearSearchLimit {
            positions[key] = nil
            for later in orderedKeys[position...] { positions[later]! -= 1 }
        } else {
            positions = [:]
        }
        return orderedValues.remove(at: position)
    }

    @inlinable func contains(key: Key) -> Bool { position(of: key) != nil }

    /// Reserves room for `count` entries, so adding up to that many does not grow the storage again.
    mutating func reserveCapacity(_ count: Int) {
        orderedKeys.reserveCapacity(count)
        orderedValues.reserveCapacity(count)
    }

    /// Calls `body` with the value for `key` in place, so a uniquely referenced value is not copied, or returns `nil`
    /// when there is no such key.
    mutating func modifyValue<R>(forKey key: Key, _ body: (inout Value) throws -> R) rethrows -> R? {
        guard let position = position(of: key) else { return nil }
        return try body(&orderedValues[position])
    }

    /// The stored key equal to `key` and its value. (Swift `String` equality is canonical-equivalence
    /// based; callers that need code-point equality compare the returned key.)
    func entry(forKey key: Key) -> (key: Key, value: Value)? {
        guard let position = position(of: key) else { return nil }
        return (orderedKeys[position], orderedValues[position])
    }

}

extension OrderedDictionary: RandomAccessCollection {
    @usableFromInline typealias Element = (key: Key, value: Value)
    @usableFromInline typealias Index = Int

    @inlinable var startIndex: Int { 0 }
    @inlinable var endIndex: Int { orderedKeys.count }

    @inlinable subscript(position: Int) -> Element {
        (orderedKeys[position], orderedValues[position])
    }
}

extension OrderedDictionary: ExpressibleByDictionaryLiteral {
    @inlinable init(dictionaryLiteral elements: (Key, Value)...) {
        self.init(elements)
    }
}

extension OrderedDictionary: Equatable where Value: Equatable {
    @inlinable static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.count == rhs.count && lhs.allSatisfy { rhs[$0.key] == $0.value }
    }
}

extension OrderedDictionary: Hashable where Value: Hashable {
    /// Order-insensitive, like `Dictionary`'s: the members' hashes are combined with XOR, which ignores order.
    @inlinable func hash(into hasher: inout Hasher) {
        var members = 0
        for (key, value) in self {
            var member = Hasher()
            member.combine(key)
            member.combine(value)
            members ^= member.finalize()
        }
        hasher.combine(count)
        hasher.combine(members)
    }
}

extension OrderedDictionary: Sendable where Key: Sendable, Value: Sendable {}

extension OrderedDictionary: CustomStringConvertible {
    @usableFromInline var description: String {
        "[" + map { "\($0.key): \($0.value)" }.joined(separator: ", ") + "]"
    }
}

/// A coding key for arbitrary string and integer keys.
struct AnyCodingKey: CodingKey, Hashable, Sendable {
    var stringValue: String
    var intValue: Int?

    init(_ string: String) {
        stringValue = string
        intValue = nil
    }

    init(_ int: Int) {
        stringValue = String(int)
        intValue = int
    }

    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { self.init(intValue) }

    static let superKey = AnyCodingKey("super")
}
