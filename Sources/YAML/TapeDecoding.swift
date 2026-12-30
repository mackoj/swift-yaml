/// A document's nodes as one flat array in document order, for ``YAML/Decoder`` to decode from without composing a
/// ``YAML/Node`` tree: no array per collection, and a mapping is searched in place instead of being copied into a
/// dictionary. A collection's entry is followed by its children's and records where its subtree ends, so a decoder
/// skips a value it does not read in one step.
///
/// Only plain documents take this path: one with an alias, or a merge key while ``YAML/Options/mergeKeys`` is on, is
/// composed as before, and so is one that fails to parse, so that the error is the composer's.
final class DecodingTape {
    struct Entry {
        enum Kind { case scalar, sequence, mapping }

        let kind: Kind
        /// The scalar's text; empty for a collection.
        let text: String
        let tag: YAML.Tag
        let anchor: String?
        let scalarStyle: YAML.ScalarStyle
        let collectionStyle: YAML.CollectionStyle
        var range: YAML.SourceRange
        /// The number of children: elements, or keys and values.
        var count = 0
        /// The index just past the entry's subtree.
        var next: Int
    }

    let entries: [Entry]
    let schema: YAML.Schema

    /// The tape of the only document `parser` reads, or `nil` when the document is to be composed instead.
    init?(_ parser: consuming YAML.Parser, options: YAML.Options) {
        var parser = parser
        guard let (entries, schema) = try? Self.read(&parser, options: options) else { return nil }
        self.entries = entries
        self.schema = schema
    }

    private static func read(
        _ parser: inout YAML.Parser, options: YAML.Options
    ) throws(YAML.Error) -> (entries: [Entry], schema: YAML.Schema)? {
        var event = try parser.next()
        if case .streamStart? = event?.kind { event = try parser.next() }
        // A stream without a document decodes as a null, which the composed path already handles.
        guard case .documentStart(_, let version, _)? = event?.kind else { return nil }
        let schema = options.schema ?? ((version.map { $0 < .v1_2 } ?? false) ? .yaml11 : .core)
        var entries: [Entry] = []
        // The collections whose end has not been read: an explicit stack, so nesting never recurses.
        var open: [Int] = []
        repeat {
            guard let event = try parser.next() else { return nil }
            if let parent = open.last, !event.isEnd { entries[parent].count += 1 }
            switch event.kind {
            case .scalar(let text, let style, let anchor, let explicitTag):
                let tag: YAML.Tag
                if let explicitTag, explicitTag != .nonSpecific {
                    tag = explicitTag
                } else if explicitTag == nil, style == .plain {
                    // The JSON schema rejects some plain scalars: the composer reports it.
                    guard let resolved = schema.resolve(plain: text) else { return nil }
                    tag = resolved
                } else {
                    tag = .str
                }
                if tag == .merge && options.mergeKeys { return nil }
                entries.append(
                    Entry(
                        kind: .scalar, text: text, tag: tag, anchor: anchor, scalarStyle: style,
                        collectionStyle: .block, range: event.range, next: entries.count + 1))
            case .sequenceStart(let style, let anchor, let explicitTag),
                .mappingStart(let style, let anchor, let explicitTag):
                var kind = Entry.Kind.mapping
                if case .sequenceStart = event.kind { kind = .sequence }
                let tag = explicitTag.flatMap { $0 == .nonSpecific ? nil : $0 } ?? (kind == .sequence ? .seq : .map)
                open.append(entries.count)
                entries.append(
                    Entry(
                        kind: kind, text: "", tag: tag, anchor: anchor, scalarStyle: .plain, collectionStyle: style,
                        range: event.range, next: 0))
            case .sequenceEnd, .mappingEnd:
                guard let index = open.popLast() else { return nil }
                entries[index].next = entries.count
                entries[index].range = YAML.SourceRange(start: entries[index].range.start, end: event.range.end)
            default:
                // An alias, or anything the composer would reject.
                return nil
            }
        } while !open.isEmpty
        guard case .documentEnd? = try parser.next()?.kind, case .streamEnd? = try parser.next()?.kind else {
            return nil
        }
        return (entries, schema)
    }

    /// The node the composer makes of the subtree at `index`, built with an explicit stack.
    func node(at index: Int) -> YAML.Node {
        let entry = entries[index]
        guard entry.kind != .scalar else { return scalarNode(entry) }
        var stack: [(index: Int, children: [YAML.Node])] = []
        var position = index
        while true {
            while let top = stack.last, position == entries[top.index].next {
                let collection = entries[top.index]
                let children = stack.removeLast().children
                let content: YAML.Node.Content
                if collection.kind == .sequence {
                    content = .sequence(children)
                } else {
                    content = .mapping(
                        stride(from: 0, to: children.count - 1, by: 2).map {
                            YAML.Node.Pair(children[$0], children[$0 + 1])
                        })
                }
                let node = YAML.Node(
                    content, tag: collection.tag, anchor: collection.anchor,
                    collectionStyle: collection.collectionStyle,
                    range: collection.range)
                guard !stack.isEmpty else { return node }
                stack[stack.count - 1].children.append(node)
            }
            let entry = entries[position]
            if entry.kind == .scalar {
                stack[stack.count - 1].children.append(scalarNode(entry))
            } else {
                stack.append((position, []))
                stack[stack.count - 1].children.reserveCapacity(entry.count)
            }
            position += 1
        }
    }

    private func scalarNode(_ entry: Entry) -> YAML.Node {
        YAML.Node(
            .scalar(entry.text), tag: entry.tag, anchor: entry.anchor, scalarStyle: entry.scalarStyle,
            range: entry.range)
    }
}

extension YAML.Event {
    fileprivate var isEnd: Bool {
        switch kind {
        case .sequenceEnd, .mappingEnd: true
        default: false
        }
    }
}

/// Decodes the node at one index of a ``DecodingTape``. Whatever it does not handle itself, an error above all, it
/// hands to a ``NodeDecoder`` over the composed node, so that both paths decode and fail alike.
struct TapeDecoder: Decoder {
    let tape: DecodingTape
    let index: Int
    let path: LazyCodingPath
    let context: DecodingContext

    var codingPath: [any CodingKey] { path.resolved }
    var userInfo: [CodingUserInfoKey: Any] { context.userInfo }
    var kind: DecodingTape.Entry.Kind { tape.entries[index].kind }

    /// The decoder of the composed node, at the same path.
    var composed: NodeDecoder { NodeDecoder(node: tape.node(at: index), path: path, context: context) }

    func child(_ index: Int, in containerPath: [any CodingKey], at last: LazyCodingPath.Last) -> TapeDecoder {
        TapeDecoder(tape: tape, index: index, path: LazyCodingPath(parent: containerPath, last: last), context: context)
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard kind == .mapping else { return try composed.container(keyedBy: type) }
        return KeyedDecodingContainer(try KeyedTapeContainer<Key>(decoder: self, codingPath: codingPath))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard kind == .sequence else { return try composed.unkeyedContainer() }
        return UnkeyedTapeContainer(decoder: self, codingPath: codingPath)
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer { self }

    func decodeValue<T: Decodable>(_ type: T.Type) throws -> T {
        // The types `NodeDecoder` reads from the node itself.
        if T.self == YAML.Node.self || T.self == YAML.Value.self || T.self == YAML.Timestamp.self
            || T.self == [UInt8].self
        {
            return try composed.decodeValue(type)
        }
        // `type`, not `T`: a subclass passed as its superclass's metatype decodes as the subclass.
        return try type.init(from: self)
    }
}

extension TapeDecoder: SingleValueDecodingContainer {
    func decodeNil() -> Bool {
        let entry = tape.entries[index]
        return entry.kind == .scalar && entry.tag == .null && (entry.scalarStyle == .plain || entry.text.isEmpty)
    }

    func decode(_ type: String.Type) throws -> String {
        guard kind == .scalar else { return try composed.decode(type) }
        return tape.entries[index].text
    }

    func decode(_ type: Bool.Type) throws -> Bool { try composed.decode(type) }
    func decode(_ type: Double.Type) throws -> Double { try composed.decode(type) }
    func decode(_ type: Float.Type) throws -> Float { try composed.decode(type) }
    func decode(_ type: Int.Type) throws -> Int { try composed.decode(type) }
    func decode(_ type: Int8.Type) throws -> Int8 { try composed.decode(type) }
    func decode(_ type: Int16.Type) throws -> Int16 { try composed.decode(type) }
    func decode(_ type: Int32.Type) throws -> Int32 { try composed.decode(type) }
    func decode(_ type: Int64.Type) throws -> Int64 { try composed.decode(type) }
    func decode(_ type: UInt.Type) throws -> UInt { try composed.decode(type) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try composed.decode(type) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try composed.decode(type) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try composed.decode(type) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try composed.decode(type) }
    func decode<T: Decodable>(_ type: T.Type) throws -> T { try decodeValue(type) }
}

/// A mapping on the tape. Up to ``linearSearchLimit`` pairs a key is found by comparing the keys in place, which costs
/// less than building an index; past that, an index from key to value is built once.
struct KeyedTapeContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    static var linearSearchLimit: Int { 8 }

    let decoder: TapeDecoder
    let codingPath: [any CodingKey]
    let pairCount: Int
    /// Key text → value index, for a large mapping.
    private let index: [String: Int]?
    /// Some scalar key repeats an earlier one, so the first match is not the one to use with `.keepLast`.
    private let hasDuplicates: Bool
    private var entries: [DecodingTape.Entry] { decoder.tape.entries }

    init(decoder: TapeDecoder, codingPath: [any CodingKey]) throws {
        self.decoder = decoder
        self.codingPath = codingPath
        let entries = decoder.tape.entries
        pairCount = entries[decoder.index].count / 2
        let keepLast = decoder.context.options.duplicateKeys == .keepLast
        var hasDuplicates = false
        let first = decoder.index + 1
        if pairCount > Self.linearSearchLimit {
            var index: [String: Int] = [:]
            index.reserveCapacity(pairCount)
            var key = first
            for _ in 0..<pairCount {
                let value = entries[key].next
                defer { key = entries[value].next }
                guard entries[key].kind == .scalar else { continue }
                if index[entries[key].text] != nil {
                    hasDuplicates = true
                    if !keepLast { continue }
                }
                index[entries[key].text] = value
            }
            self.index = index
        } else {
            // A few comparisons of short strings, cheaper than hashing them into a set.
            var key = first
            for _ in 0..<pairCount where !hasDuplicates {
                if entries[key].kind == .scalar {
                    var earlier = first
                    while earlier != key {
                        if entries[earlier].kind == .scalar && entries[earlier].text == entries[key].text {
                            hasDuplicates = true
                            break
                        }
                        earlier = entries[entries[earlier].next].next
                    }
                }
                key = entries[entries[key].next].next
            }
            index = nil
        }
        self.hasDuplicates = hasDuplicates
        if hasDuplicates && decoder.context.options.duplicateKeys == .error {
            // The composed mapping throws the error, at the same key.
            _ = try decoder.composed.container(keyedBy: Key.self)
        }
    }

    /// The index of the value of `key`, as the composed mapping would pick it.
    private func value(_ key: String) -> Int? {
        if let index { return index[key] }
        let keepLast = hasDuplicates && decoder.context.options.duplicateKeys == .keepLast
        var found: Int?
        var position = decoder.index + 1
        for _ in 0..<pairCount {
            let value = entries[position].next
            if entries[position].kind == .scalar && entries[position].text == key {
                if !keepLast { return value }
                found = value
            }
            position = entries[value].next
        }
        return found
    }

    /// The same container over the composed mapping, which throws what this one cannot answer.
    private func composed() throws -> KeyedDecodingContainer<Key> {
        try decoder.composed.container(keyedBy: Key.self)
    }

    var allKeys: [Key] {
        var keys: [Key] = []
        var seen: Set<String> = []
        var key = decoder.index + 1
        for _ in 0..<pairCount {
            defer { key = entries[entries[key].next].next }
            guard entries[key].kind == .scalar else { continue }
            let text = entries[key].text
            if hasDuplicates && !seen.insert(text).inserted { continue }
            if let codingKey = Key(stringValue: text) { keys.append(codingKey) }
        }
        return keys
    }

    func contains(_ key: Key) -> Bool { value(key.stringValue) != nil }

    private func child(_ value: Int, _ key: any CodingKey) -> TapeDecoder {
        decoder.child(value, in: codingPath, at: .key(key))
    }

    func decodeNil(forKey key: Key) throws -> Bool {
        guard let value = value(key.stringValue) else { return try composed().decodeNil(forKey: key) }
        return child(value, key).decodeNil()
    }

    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        guard let value = value(key.stringValue) else { return try composed().decode(type, forKey: key) }
        return try child(value, key).decodeValue(type)
    }

    func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type, forKey key: Key
    ) throws -> KeyedDecodingContainer<NestedKey> {
        guard let value = value(key.stringValue) else {
            return try composed().nestedContainer(keyedBy: type, forKey: key)
        }
        return try child(value, key).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        guard let value = value(key.stringValue) else { return try composed().nestedUnkeyedContainer(forKey: key) }
        return try child(value, key).unkeyedContainer()
    }

    func superDecoder() throws -> any Decoder {
        guard let value = value("super") else { return try composed().superDecoder() }
        return child(value, AnyCodingKey.superKey)
    }

    func superDecoder(forKey key: Key) throws -> any Decoder {
        guard let value = value(key.stringValue) else { return try composed().superDecoder(forKey: key) }
        return child(value, key)
    }
}

/// A sequence on the tape, read in order.
struct UnkeyedTapeContainer: UnkeyedDecodingContainer {
    let decoder: TapeDecoder
    let codingPath: [any CodingKey]
    let elementCount: Int
    private(set) var currentIndex = 0
    /// The tape index of the element at `currentIndex`.
    private var position: Int

    init(decoder: TapeDecoder, codingPath: [any CodingKey]) {
        self.decoder = decoder
        self.codingPath = codingPath
        elementCount = decoder.tape.entries[decoder.index].count
        position = decoder.index + 1
    }

    var count: Int? { elementCount }
    var isAtEnd: Bool { currentIndex >= elementCount }

    private func current() -> TapeDecoder { decoder.child(position, in: codingPath, at: .index(currentIndex)) }

    private mutating func advance() {
        position = decoder.tape.entries[position].next
        currentIndex += 1
    }

    private mutating func next(_ type: Any.Type) throws -> TapeDecoder {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(
                type,
                DecodingError.Context(
                    codingPath: codingPath + [AnyCodingKey(currentIndex)],
                    debugDescription: "the sequence has only \(elementCount) elements",
                    underlyingError: YAML.Error(
                        .constructor, "the sequence has only \(elementCount) elements",
                        at: decoder.tape.entries[decoder.index].range.start)))
        }
        defer { advance() }
        return current()
    }

    mutating func decodeNil() throws -> Bool {
        guard !isAtEnd, current().decodeNil() else { return false }
        advance()
        return true
    }

    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try next(type).decodeValue(type)
    }

    mutating func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type
    ) throws -> KeyedDecodingContainer<NestedKey> {
        try next(type).container(keyedBy: type)
    }

    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
        try next([Any].self).unkeyedContainer()
    }

    mutating func superDecoder() throws -> any Decoder {
        try next(Any.self)
    }
}
