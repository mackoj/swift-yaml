extension YAML.Value {
    /// The entries of a ``YAML/Value/mapping(_:)``, in document order.
    ///
    /// YAML mappings are unordered (YAML 1.2 §3.2.1.1), but documents are written by people for whom key order carries
    /// meaning, so a mapping keeps its keys in document order and the emitter writes them back that way. Equality and
    /// hashing are **order-insensitive**, matching YAML mapping semantics.
    ///
    /// Setting a key that is already there replaces its value in place; setting a value to `nil` removes the key.
    public struct Mapping: Hashable, Sendable {
        // Every member is `@inlinable`, so a lookup or an iteration from another module runs specialized code rather
        // than a call per entry.
        @usableFromInline var storage: OrderedDictionary<YAML.Value, YAML.Value>

        @inlinable init(storage: OrderedDictionary<YAML.Value, YAML.Value>) { self.storage = storage }

        /// An empty mapping.
        @inlinable public init() { storage = OrderedDictionary() }

        /// A mapping of `entries`, in their order. A later duplicate key replaces the value but keeps the position of
        /// the first occurrence.
        @inlinable public init<S: Sequence>(_ entries: S) where S.Element == (YAML.Value, YAML.Value) {
            storage = OrderedDictionary(entries)
        }

        /// The keys, in document order.
        @inlinable public var keys: [YAML.Value] { storage.keys }
        /// The values, in the order of ``keys``.
        @inlinable public var values: [YAML.Value] { storage.values }

        /// The value for `key`, or `nil` when there is none. Setting `nil` removes the key.
        @inlinable public subscript(key: YAML.Value) -> YAML.Value? {
            get { storage[key] }
            set { storage[key] = newValue }
        }

        @inlinable public func contains(key: YAML.Value) -> Bool { storage.contains(key: key) }

        /// Removes `key` and returns its value, or `nil` when there was none.
        @inlinable @discardableResult
        public mutating func removeValue(forKey key: YAML.Value) -> YAML.Value? { storage.removeValue(forKey: key) }
    }
}

extension YAML.Value.Mapping: RandomAccessCollection {
    public typealias Element = (key: YAML.Value, value: YAML.Value)
    public typealias Index = Int

    @inlinable public var startIndex: Int { 0 }
    @inlinable public var endIndex: Int { storage.count }
    @inlinable public var count: Int { storage.count }
    @inlinable public var isEmpty: Bool { storage.isEmpty }

    @inlinable public subscript(position: Int) -> Element { storage[position] }
}

extension YAML.Value.Mapping: ExpressibleByDictionaryLiteral {
    @inlinable public init(dictionaryLiteral elements: (YAML.Value, YAML.Value)...) {
        self.init(elements)
    }
}

extension YAML.Value.Mapping: CustomStringConvertible {
    public var description: String { storage.description }
}
