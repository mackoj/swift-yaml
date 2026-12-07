extension YAML {
    /// Budgets that keep untrusted input from exhausting memory or time (RFC 9512 §4).
    ///
    /// The defaults accept any realistic document while defeating "billion laughs" alias bombs and stack exhaustion.
    public struct Limits: Hashable, Sendable {
        /// The deepest nesting of collections.
        ///
        /// Nested collections are composed, constructed, compared, hashed and emitted without recursion, so any depth up
        /// to this one is safe on any thread, whatever the size of its stack.
        public var maxDepth: Int
        /// How many nodes alias expansion may produce when building a ``YAML/Value`` (each alias costs the size of the
        /// node it refers to).
        public var maxAliasExpansion: Int

        public init(maxDepth: Int = 512, maxAliasExpansion: Int = 1_000_000) {
            self.maxDepth = maxDepth
            self.maxAliasExpansion = maxAliasExpansion
        }

        public static let `default` = YAML.Limits()
        /// No budget beyond what memory allows: for trusted input only.
        public static let unlimited = YAML.Limits(maxDepth: .max, maxAliasExpansion: .max)
    }
}
