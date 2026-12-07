#if Collections
public import OrderedCollections
#endif

/// A dictionary that remembers the order in which keys were inserted.
///
/// YAML mappings are unordered (YAML 1.2 §3.2.1.1), but documents are written by people for whom key order carries
/// meaning, so ``YAMLValue/mapping(_:)`` keeps keys in document order and the emitter writes them back that way.
///
/// Equality and hashing are **order-insensitive**, matching YAML mapping semantics.
public struct OrderedDictionary<Key: Hashable, Value> {
    // Everything a lookup, an insertion or an iteration runs is `@inlinable`, so a caller in another module gets code
    // specialized for its `Key` and `Value` instead of generic code that boxes them: this is what every `YAMLValue`
    // mapping is made of. The stored properties are therefore `@usableFromInline` rather than private.

    #if Collections
    // Experiment (CONSTRAINTS.md, E2): the entries live in swift-collections' `OrderedDictionary`, an `OrderedSet` of
    // keys, hashed from the first entry, beside an array of values. The API, order-insensitive equality and Codable
    // shape stay this type's.
    @usableFromInline var storage: OrderedCollections.OrderedDictionary<Key, Value>

    /// The keys, in insertion order.
    @inlinable public var keys: [Key] { storage.keys.elements }
    /// The values, in the order of ``keys``.
    @inlinable public var values: [Value] { storage.values.elements }

    @inlinable public init() { storage = [:] }

    @inlinable public var count: Int { storage.count }
    @inlinable public var isEmpty: Bool { storage.isEmpty }
    @inlinable func position(of key: Key) -> Int? { storage.index(forKey: key) }

    @inlinable public subscript(key: Key) -> Value? {
        get { storage[key] }
        set { storage[key] = newValue }
    }

    @inlinable @discardableResult
    public mutating func removeValue(forKey key: Key) -> Value? { storage.removeValue(forKey: key) }

    /// Reserves room for `count` entries, so adding up to that many does not grow the storage again.
    mutating func reserveCapacity(_ count: Int) { storage.reserveCapacity(count) }

    /// Calls `body` with the value for `key` in place, so a uniquely referenced value is not copied, or returns `nil`
    /// when there is no such key.
    mutating func modifyValue<R>(forKey key: Key, _ body: (inout Value) throws -> R) rethrows -> R? {
        guard let position = position(of: key) else { return nil }
        return try body(&storage.values[position])
    }

    /// The stored key equal to `key` and its value. (Swift `String` equality is canonical-equivalence
    /// based; callers that need code-point equality compare the returned key.)
    func entry(forKey key: Key) -> (key: Key, value: Value)? {
        guard let position = position(of: key) else { return nil }
        return (storage.keys[position], storage.values[position])
    }

    /// An unordered view of the contents.
    @inlinable public var dictionary: [Key: Value] {
        Dictionary(uniqueKeysWithValues: zip(storage.keys, storage.values))
    }
    #else
    /// The keys, in insertion order.
    @inlinable public var keys: [Key] { orderedKeys }
    /// The values, in the order of ``keys``.
    @inlinable public var values: [Value] { orderedValues }

    @usableFromInline var orderedKeys: [Key]
    @usableFromInline var orderedValues: [Value]
    /// The position of each key in ``keys`` and ``values``, once there are more than ``linearSearchLimit``; empty
    /// before that, when a linear search costs no more than hashing the key and saves an allocation per object.
    /// Iterating reads the two arrays and never hashes.
    @usableFromInline var positions: [Key: Int]
    @inlinable static var linearSearchLimit: Int { 8 }

    @inlinable public init() {
        orderedKeys = []
        orderedValues = []
        positions = [:]
    }

    @inlinable public var count: Int { orderedKeys.count }

    @inlinable func position(of key: Key) -> Int? {
        orderedKeys.count > Self.linearSearchLimit ? positions[key] : orderedKeys.firstIndex(of: key)
    }
    @inlinable public var isEmpty: Bool { orderedKeys.isEmpty }

    @inlinable public subscript(key: Key) -> Value? {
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
    public mutating func removeValue(forKey key: Key) -> Value? {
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

    /// An unordered view of the contents.
    @inlinable public var dictionary: [Key: Value] { Dictionary(uniqueKeysWithValues: zip(orderedKeys, orderedValues)) }
    #endif

    /// Creates an ordered dictionary from a sequence of pairs. Later duplicates win
    /// but keep the position of the first occurrence.
    @inlinable public init<S: Sequence>(_ elements: S) where S.Element == (Key, Value) {
        self.init()
        for (key, value) in elements { self[key] = value }
    }

    @inlinable public func contains(key: Key) -> Bool { position(of: key) != nil }

    @inlinable public func mapValues<T>(_ transform: (Value) throws -> T) rethrows -> OrderedDictionary<Key, T> {
        var result = OrderedDictionary<Key, T>()
        for (key, value) in self { result[key] = try transform(value) }
        return result
    }

    @inlinable public func compactMapValues<T>(_ transform: (Value) throws -> T?) rethrows -> OrderedDictionary<Key, T>
    {
        var result = OrderedDictionary<Key, T>()
        for (key, value) in self {
            if let value = try transform(value) { result[key] = value }
        }
        return result
    }

    @inlinable public func filter(_ isIncluded: ((key: Key, value: Value)) throws -> Bool) rethrows -> OrderedDictionary
    {
        var result = OrderedDictionary()
        for element in self where try isIncluded(element) { result[element.key] = element.value }
        return result
    }

}

extension OrderedDictionary: RandomAccessCollection {
    public typealias Element = (key: Key, value: Value)
    public typealias Index = Int

    @inlinable public var startIndex: Int { 0 }
    @inlinable public var endIndex: Int { count }

    @inlinable public subscript(position: Int) -> Element {
        #if Collections
        (storage.keys[position], storage.values[position])
        #else
        (orderedKeys[position], orderedValues[position])
        #endif
    }
}

extension OrderedDictionary: ExpressibleByDictionaryLiteral {
    @inlinable public init(dictionaryLiteral elements: (Key, Value)...) {
        self.init(elements)
    }
}

extension OrderedDictionary: Equatable where Value: Equatable {
    @inlinable public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.count == rhs.count && lhs.allSatisfy { rhs[$0.key] == $0.value }
    }
}

extension OrderedDictionary: Hashable where Value: Hashable {
    /// Order-insensitive, like `Dictionary`'s: the members' hashes are combined with XOR, which ignores order.
    @inlinable public func hash(into hasher: inout Hasher) {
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
    public var description: String {
        "[" + map { "\($0.key): \($0.value)" }.joined(separator: ", ") + "]"
    }
}

extension OrderedDictionary: Decodable where Key == String, Value: Decodable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        self.init()
        for key in container.allKeys {
            self[key.stringValue] = try container.decode(Value.self, forKey: key)
        }
    }
}

extension OrderedDictionary: Encodable where Key == String, Value: Encodable {
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyCodingKey.self)
        for (key, value) in self {
            try container.encode(value, forKey: AnyCodingKey(key))
        }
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
