#if Serialization
internal import NewCodable
internal import YAML

/// What every reader of one decoding shares.
final class ReadingContext: Sendable {
    let options: YAMLOptions
    let schema: YAMLSchema

    init(options: YAMLOptions, schema: YAMLSchema) {
        self.options = options
        self.schema = schema
    }
}

/// A `CommonDecoder` over one node of a composed document.
struct NodeReader: CommonDecoder {
    typealias StructDecoder = MappingReader
    typealias DictionaryDecoder = MappingReader
    typealias ArrayDecoder = SequenceReader
    typealias FieldDecoder = KeyReader

    var node: YAMLNode
    let context: ReadingContext
    var codingPath: CodingPath

    func child(_ node: YAMLNode, key: String) -> NodeReader {
        NodeReader(node: node, context: context, codingPath: codingPath.appending(key))
    }

    // MARK: Errors

    var location: CodingError.Decoding.SourceLocation? {
        node.range.map { .init(line: $0.start.line, column: $0.start.column, byteOffset: $0.start.offset) }
    }

    func mismatch(_ expected: String) -> CodingError.Decoding {
        let found: String
        switch node.content {
        case .scalar(let scalar): found = "'\(scalar)'"
        case .sequence: found = "a sequence"
        case .mapping: found = "a mapping"
        }
        return CodingError.typeMismatch(
            expectedTypeDescription: expected, actualValueDescription: found, at: codingPath, sourceLocation: location)
    }

    func corrupted(_ message: String) -> CodingError.Decoding {
        CodingError.dataCorrupted(at: codingPath, debugDescription: message, sourceLocation: location)
    }

    // MARK: Collections

    mutating func decodeStruct<T: ~Copyable>(
        _ closure: (inout MappingReader) throws(CodingError.Decoding) -> T
    ) throws(CodingError.Decoding) -> T {
        guard case .mapping(let pairs) = node.content else { throw mismatch("a mapping") }
        var reader = try MappingReader(pairs, parent: self)
        return try closure(&reader)
    }

    mutating func decodeDictionary<T: ~Copyable>(
        _ closure: (inout MappingReader) throws(CodingError.Decoding) -> T
    ) throws(CodingError.Decoding) -> T {
        try decodeStruct(closure)
    }

    mutating func decodeArray<T: ~Copyable>(
        _ closure: (inout SequenceReader) throws(CodingError.Decoding) -> T
    ) throws(CodingError.Decoding) -> T {
        guard case .sequence(let elements) = node.content else { throw mismatch("a sequence") }
        var reader = SequenceReader(elements: elements, parent: self)
        return try closure(&reader)
    }

    mutating func decodeEnumCase<T: ~Copyable>(
        _ caseDecoder: (inout KeyReader) throws(CodingError.Decoding) -> Void,
        associatedValues valueDecoder: (inout MappingReader) throws(CodingError.Decoding) -> T
    ) throws(CodingError.Decoding) -> T {
        switch node.content {
        case .scalar(let name) where !ScalarReading.isNull(node):
            var field = KeyReader(key: name)
            try caseDecoder(&field)
            var values = try MappingReader([], parent: child(node, key: name))
            return try valueDecoder(&values)
        case .mapping(let pairs) where pairs.count == 1:
            guard let name = pairs[0].key.scalar else { throw mismatch("an enum case name") }
            var field = KeyReader(key: name)
            try caseDecoder(&field)
            let associated = child(pairs[0].value, key: name)
            switch associated.node.content {
            case .mapping(let valuePairs):
                var values = try MappingReader(valuePairs, parent: associated)
                return try valueDecoder(&values)
            case .scalar where ScalarReading.isNull(associated.node):
                var values = try MappingReader([], parent: associated)
                return try valueDecoder(&values)
            default:
                throw associated.mismatch("a mapping of associated values")
            }
        default:
            throw mismatch("an enum case: its name, or a mapping from its name to its associated values")
        }
    }

    // MARK: Scalars

    private func text(_ expected: String) throws(CodingError.Decoding) -> String {
        guard let text = node.scalar else { throw mismatch(expected) }
        return text
    }

    /// The bytes of a scalar to read as a boolean or a number: a string on purpose is not one.
    private func typedBytes(_ expected: String) throws(CodingError.Decoding) -> [UInt8] {
        guard let bytes = ScalarReading.typedBytes(node, text: try text(expected), schema: context.schema) else {
            throw mismatch(expected)
        }
        return bytes
    }

    private func integer<T: FixedWidthInteger>(_ type: T.Type) throws(CodingError.Decoding) -> T {
        let bytes = try typedBytes("\(T.self)")
        switch ScalarReading.integer(bytes, as: type, schema: context.schema) {
        case .success(let value): return value
        case .failure(let overflow): throw corrupted("\(overflow.value) does not fit in \(T.self)")
        case nil: throw mismatch("\(T.self)")
        }
    }

    func decode(_: Bool.Type) throws(CodingError.Decoding) -> Bool {
        guard let value = ScalarReading.bool(try typedBytes("Bool"), tag: node.tag, schema: context.schema) else {
            throw mismatch("Bool")
        }
        return value
    }

    func decode(_ hint: Int.Type) throws(CodingError.Decoding) -> Int { try integer(hint) }
    func decode(_ hint: Int8.Type) throws(CodingError.Decoding) -> Int8 { try integer(hint) }
    func decode(_ hint: Int16.Type) throws(CodingError.Decoding) -> Int16 { try integer(hint) }
    func decode(_ hint: Int32.Type) throws(CodingError.Decoding) -> Int32 { try integer(hint) }
    func decode(_ hint: Int64.Type) throws(CodingError.Decoding) -> Int64 { try integer(hint) }
    func decode(_ hint: Int128.Type) throws(CodingError.Decoding) -> Int128 { try integer(hint) }
    func decode(_ hint: UInt.Type) throws(CodingError.Decoding) -> UInt { try integer(hint) }
    func decode(_ hint: UInt8.Type) throws(CodingError.Decoding) -> UInt8 { try integer(hint) }
    func decode(_ hint: UInt16.Type) throws(CodingError.Decoding) -> UInt16 { try integer(hint) }
    func decode(_ hint: UInt32.Type) throws(CodingError.Decoding) -> UInt32 { try integer(hint) }
    func decode(_ hint: UInt64.Type) throws(CodingError.Decoding) -> UInt64 { try integer(hint) }
    func decode(_ hint: UInt128.Type) throws(CodingError.Decoding) -> UInt128 { try integer(hint) }

    func decode(_ hint: Float.Type) throws(CodingError.Decoding) -> Float { Float(try decode(Double.self)) }

    func decode(_ hint: Double.Type) throws(CodingError.Decoding) -> Double {
        guard let value = ScalarReading.double(try typedBytes("Double"), schema: context.schema) else {
            throw mismatch("Double")
        }
        return value
    }

    func decode(_: String.Type) throws(CodingError.Decoding) -> String {
        try text("String")
    }

    func decodeString<V: DecodingStringVisitor & ~Copyable>(
        _ visitor: borrowing V
    ) throws(CodingError.Decoding) -> V.DecodedValue {
        try visitor.visitString(try text("a string"))
    }

    func decodeNil() throws(CodingError.Decoding) -> Bool {
        ScalarReading.isNull(node)
    }

    mutating func decodeOptional(
        _ closure: (inout NodeReader) throws(CodingError.Decoding) -> Void
    ) throws(CodingError.Decoding) {
        guard !ScalarReading.isNull(node) else { return }
        try closure(&self)
    }

    func decodeBytes<V: DecodingBytesVisitor>(visitor: V) throws(CodingError.Decoding) -> V.DecodedValue {
        guard node.tag == .binary, let text = node.scalar else { throw mismatch("!!binary") }
        guard let bytes = Base64.decode(text) else { throw corrupted("invalid !!binary") }
        return try visitor.visitBytes(bytes)
    }

    var supportsDecodeAny: Bool { true }

    /// Visits the node as what its tag says it is: a mapping, a sequence, `nil`, a boolean, an integer, a float,
    /// bytes or a string.
    mutating func decodeAny<V: CommonDecodingVisitor>(_ visitor: V) throws(CodingError.Decoding) -> V.DecodedValue {
        switch node.content {
        case .mapping:
            return try decodeStruct { reader throws(CodingError.Decoding) in try visitor.visit(decoder: &reader) }
        case .sequence:
            return try decodeArray { reader throws(CodingError.Decoding) in try visitor.visit(decoder: &reader) }
        case .scalar(let text):
            switch node.tag {
            case .null where ScalarReading.isNull(node): return try visitor.visitNone()
            case .bool: return try visitor.visit(try decode(Bool.self))
            case .int:
                let bytes = Array(text.utf8)
                switch ScalarReading.integer(bytes, as: Int64.self, schema: context.schema) {
                case .success(let value): return try visitor.visit(value)
                default: break
                }
                if case .success(let value) = ScalarReading.integer(bytes, as: UInt64.self, schema: context.schema) {
                    return try visitor.visit(value)
                }
                return try visitor.visit(try decode(Double.self))
            case .float: return try visitor.visit(try decode(Double.self))
            case .binary: return try decodeBytes(visitor: visitor)
            default: return try visitor.visitString(text)
            }
        }
    }

    /// A `Decodable` type that is not `CommonDecodable`, through ``YAMLDecoder``.
    @_disfavoredOverload
    func decode<D: Decodable>(_: D.Type) throws(CodingError.Decoding) -> D {
        do {
            return try YAMLDecoder(options: context.options).decode(D.self, from: node)
        } catch {
            throw corrupted("\(error)")
        }
    }
}

/// The name of a field or of an enum case.
struct KeyReader: CommonFieldDecoder {
    let key: String

    func decode<T: DecodingField>(_: T.Type) throws(CodingError.Decoding) -> T {
        try T.field(for: key)
    }

    func matches(_ field: some DecodingField) -> Bool {
        field.matches(key.utf8Span)
    }

    func matches(_ key: StaticString) -> Bool {
        key.description == self.key
    }
}

/// The pairs of a mapping, merge keys applied, read in document order.
struct MappingReader: CommonStructDecoder, CommonDictionaryDecoder {
    typealias FieldDecoder = KeyReader
    typealias ValueDecoder = NodeReader
    typealias KeyDecoder = NodeReader

    private let keys: [String]
    private let pairs: [YAMLNode.Pair]
    private let parent: NodeReader
    private var index = 0

    init(_ pairs: [YAMLNode.Pair], parent: NodeReader) throws(CodingError.Decoding) {
        let entries: OrderedDictionary<String, YAMLNode.Pair>
        do {
            entries = try YAMLNode.flattened(pairs, options: parent.context.options)
        } catch {
            throw parent.child(error.node, key: error.key).corrupted(error.message)
        }
        keys = entries.keys
        self.pairs = entries.values
        self.parent = parent
    }

    var codingPath: CodingPath { parent.codingPath }
    var sizeHint: Int? { pairs.count }

    private func value(_ index: Int) -> NodeReader {
        parent.child(pairs[index].value, key: keys[index])
    }

    mutating func decodeExpectedOrderField(
        required: Bool, matchingClosure: (UTF8Span) -> Bool,
        andValue valueDecoderClosure: (inout NodeReader) throws(CodingError.Decoding) -> Void
    ) throws(CodingError.Decoding) -> Bool {
        guard index < pairs.count else { return !required }
        let key = keys[index]
        guard matchingClosure(key.utf8Span) else { return !required }
        var reader = value(index)
        try valueDecoderClosure(&reader)
        index += 1
        return true
    }

    mutating func decodeEachField(
        _ fieldDecoderClosure: (inout KeyReader) throws(CodingError.Decoding) -> Void,
        andValue valueDecoderClosure: (inout NodeReader) throws(CodingError.Decoding) -> Void
    ) throws(CodingError.Decoding) {
        while index < pairs.count {
            var field = KeyReader(key: keys[index])
            try fieldDecoderClosure(&field)
            var reader = value(index)
            try valueDecoderClosure(&reader)
            index += 1
        }
    }

    mutating func decodeEachKeyAndValue(
        _ closure: (String, inout NodeReader) throws(CodingError.Decoding) -> Bool
    ) throws(CodingError.Decoding) {
        while index < pairs.count {
            var reader = value(index)
            let stop = try closure(keys[index], &reader)
            index += 1
            if stop { return }
        }
    }

    mutating func decodeEachKey(
        _ keyDecodingClosure: (inout NodeReader) throws(CodingError.Decoding) -> Void,
        andValue valueDecoderClosure: (inout NodeReader) throws(CodingError.Decoding) -> Void
    ) throws(CodingError.Decoding) {
        while try decodeKey(keyDecodingClosure, andValue: valueDecoderClosure) {}
    }

    mutating func decodeKey(
        _ keyDecodingClosure: (inout NodeReader) throws(CodingError.Decoding) -> Void,
        andValue valueDecoderClosure: (inout NodeReader) throws(CodingError.Decoding) -> Void
    ) throws(CodingError.Decoding) -> Bool {
        guard index < pairs.count else { return false }
        var key = parent.child(pairs[index].key, key: keys[index])
        try keyDecodingClosure(&key)
        var reader = value(index)
        try valueDecoderClosure(&reader)
        index += 1
        return true
    }
}

/// The elements of a sequence, read in order.
struct SequenceReader: CommonArrayDecoder {
    typealias ElementDecoder = NodeReader

    private let elements: [YAMLNode]
    private let parent: NodeReader
    private var index = 0

    init(elements: [YAMLNode], parent: NodeReader) {
        self.elements = elements
        self.parent = parent
    }

    var codingPath: CodingPath { parent.codingPath }
    var sizeHint: Int? { elements.count }

    mutating func decodeNext<T: ~Copyable>(
        _ closure: (inout NodeReader) throws(CodingError.Decoding) -> T
    ) throws(CodingError.Decoding) -> T? {
        guard index < elements.count else { return nil }
        var reader = NodeReader(
            node: elements[index], context: parent.context, codingPath: parent.codingPath.appending(index: index))
        index += 1
        return try closure(&reader)
    }

    mutating func decodeEachElement(
        _ closure: (inout NodeReader) throws(CodingError.Decoding) -> Void
    ) throws(CodingError.Decoding) {
        while try decodeNext(closure) != nil {}
    }
}
#endif
