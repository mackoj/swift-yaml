#if Serialization
internal import Serialization
internal import YAML

struct ReadingContext: Sendable {
    let options: YAML.Options
    let schema: YAML.Schema
}

struct NodeReader: CommonDeserializer {
    typealias StructDeserializer = MappingReader
    typealias DictionaryDeserializer = MappingReader
    typealias ArrayDeserializer = SequenceReader
    typealias FieldDeserializer = KeyReader

    let node: YAML.Node
    let context: ReadingContext
    let structurePath: StructurePath

    func child(_ node: YAML.Node, key: String) -> NodeReader {
        NodeReader(node: node, context: context, structurePath: structurePath.appending(key))
    }

    var location: DeserializationError.SourceLocation? {
        node.range.map { .init(byteOffset: $0.start.offset, line: $0.start.line, column: $0.start.column) }
    }

    func mismatch(_ expected: String) -> DeserializationError {
        let found: String
        switch node.content {
        case .scalar: found = "a scalar"
        case .sequence: found = "a sequence"
        case .mapping: found = "a mapping"
        }
        return .typeMismatch(expected: expected, found: found, at: structurePath, sourceLocation: location)
    }

    func corrupted(_ message: String) -> DeserializationError {
        .dataCorrupted(at: structurePath, sourceLocation: location, message: message)
    }

    consuming func beginStruct() throws(DeserializationError) -> MappingReader {
        guard case .mapping(let pairs) = node.content else { throw mismatch("a mapping") }
        return try MappingReader(pairs, parent: self)
    }

    consuming func beginDictionary() throws(DeserializationError) -> MappingReader {
        try beginStruct()
    }

    consuming func beginArray() throws(DeserializationError) -> SequenceReader {
        guard case .sequence(let elements) = node.content else { throw mismatch("a sequence") }
        return SequenceReader(elements: elements, parent: self)
    }

    consuming func beginEnumCase() throws(DeserializationError) -> MappingReader {
        switch node.content {
        case .scalar(let name) where !ScalarReading.isNull(node):
            return try MappingReader(
                [YAML.Node.Pair(YAML.Node(name), YAML.Node(mapping: []))], parent: self)
        case .mapping(let pairs) where pairs.count == 1:
            let pair = pairs[0]
            if ScalarReading.isNull(pair.value) {
                return try MappingReader([YAML.Node.Pair(pair.key, YAML.Node(mapping: []))], parent: self)
            }
            return try MappingReader(pairs, parent: self)
        default:
            throw mismatch("an enum case")
        }
    }

    private func text(_ expected: String) throws(DeserializationError) -> String {
        guard let text = node.scalar else { throw mismatch(expected) }
        return text
    }

    private func typedBytes(_ expected: String) throws(DeserializationError) -> [UInt8] {
        guard let bytes = ScalarReading.typedBytes(node, text: try text(expected), schema: context.schema) else {
            throw mismatch(expected)
        }
        return bytes
    }

    private func integer<T: FixedWidthInteger>(_ type: T.Type) throws(DeserializationError) -> T {
        let bytes = try typedBytes("\(T.self)")
        switch ScalarReading.integer(bytes, as: type, schema: context.schema, lenient: context.options.lenientIntegers)
        {
        case .success(let value): return value
        case .failure(let overflow): throw corrupted("\(overflow.value) does not fit in \(T.self)")
        case nil: throw mismatch("\(T.self)")
        }
    }

    consuming func deserialize(_: Bool.Type) throws(DeserializationError) -> Bool {
        guard let value = ScalarReading.bool(try typedBytes("Bool"), tag: node.tag, schema: context.schema) else {
            throw mismatch("Bool")
        }
        return value
    }

    consuming func deserialize(_ type: Int.Type) throws(DeserializationError) -> Int { try integer(type) }
    consuming func deserialize(_ type: Int8.Type) throws(DeserializationError) -> Int8 { try integer(type) }
    consuming func deserialize(_ type: Int16.Type) throws(DeserializationError) -> Int16 { try integer(type) }
    consuming func deserialize(_ type: Int32.Type) throws(DeserializationError) -> Int32 { try integer(type) }
    consuming func deserialize(_ type: Int64.Type) throws(DeserializationError) -> Int64 { try integer(type) }
    consuming func deserialize(_ type: Int128.Type) throws(DeserializationError) -> Int128 { try integer(type) }
    consuming func deserialize(_ type: UInt.Type) throws(DeserializationError) -> UInt { try integer(type) }
    consuming func deserialize(_ type: UInt8.Type) throws(DeserializationError) -> UInt8 { try integer(type) }
    consuming func deserialize(_ type: UInt16.Type) throws(DeserializationError) -> UInt16 { try integer(type) }
    consuming func deserialize(_ type: UInt32.Type) throws(DeserializationError) -> UInt32 { try integer(type) }
    consuming func deserialize(_ type: UInt64.Type) throws(DeserializationError) -> UInt64 { try integer(type) }
    consuming func deserialize(_ type: UInt128.Type) throws(DeserializationError) -> UInt128 { try integer(type) }
    consuming func deserialize(_: Float.Type) throws(DeserializationError) -> Float {
        Float(try deserialize(Double.self))
    }

    consuming func deserialize(_: Double.Type) throws(DeserializationError) -> Double {
        guard let value = ScalarReading.double(try typedBytes("Double"), schema: context.schema) else {
            throw mismatch("Double")
        }
        return value
    }

    consuming func deserialize(_: String.Type) throws(DeserializationError) -> String { try text("String") }

    @_lifetime(immortal)
    consuming func deserializeString<V: DeserializationStringVisitor & ~Copyable>(
        _ visitor: borrowing V
    ) throws(DeserializationError) -> V.DeserializedValue {
        try visitor.visitString(try text("a string"))
    }

    mutating func deserializeNil() throws(DeserializationError) -> Bool { ScalarReading.isNull(node) }
    consuming func skip() throws(DeserializationError) {}

    @_lifetime(immortal)
    consuming func deserializeBytes<V: DeserializationBytesVisitor & ~Copyable>(
        _ visitor: borrowing V
    ) throws(DeserializationError) -> V.DeserializedValue {
        guard node.tag == .binary, let text = node.scalar else { throw mismatch("!!binary") }
        guard let bytes = Base64.decode(text) else { throw corrupted("invalid !!binary") }
        return try visitor.visitBytes(bytes.span.bytes)
    }

    var supportsDeserializeAny: Bool { true }

    @_lifetime(immortal)
    consuming func deserializeAny<V: CommonDeserializationVisitor>(
        _ visitor: V
    ) throws(DeserializationError) -> V.DeserializedValue {
        switch node.content {
        case .mapping:
            var reader = try beginDictionary()
            return try visitor.visit(deserializer: &reader)
        case .sequence:
            var reader = try beginArray()
            return try visitor.visit(deserializer: &reader)
        case .scalar(let text):
            switch node.tag {
            case .null where ScalarReading.isNull(node): return try visitor.visitNone()
            case .bool: return try visitor.visit(try deserialize(Bool.self))
            case .int:
                let bytes = Array(text.utf8)
                if case .success(let value) = ScalarReading.integer(bytes, as: Int64.self, schema: context.schema) {
                    return try visitor.visit(value)
                }
                if case .success(let value) = ScalarReading.integer(bytes, as: UInt64.self, schema: context.schema) {
                    return try visitor.visit(value)
                }
                if case .success(let value) = ScalarReading.integer(bytes, as: Int128.self, schema: context.schema) {
                    return try visitor.visit(value)
                }
                if case .success(let value) = ScalarReading.integer(bytes, as: UInt128.self, schema: context.schema) {
                    return try visitor.visit(value)
                }
                return try visitor.visit(try deserialize(Double.self))
            case .float: return try visitor.visit(try deserialize(Double.self))
            case .binary: return try deserializeBytes(visitor)
            default: return try visitor.visitString(text)
            }
        }
    }

    @_disfavoredOverload
    consuming func deserialize<D: Decodable>(_: D.Type) throws(DeserializationError) -> D {
        do {
            var options = context.options
            options.schema = context.schema
            return try YAML.Decoder(options: options).decode(D.self, from: node)
        } catch {
            throw corrupted("\(error)")
        }
    }
}

struct KeyReader: CommonFieldDeserializer {
    let key: String

    func deserialize<T: DeserializationField>(_: T.Type) throws(DeserializationError) -> T {
        try T.field(for: key)
    }

    func matches(_ field: some DeserializationField) -> Bool { field.matches(key.utf8Span) }
}

struct MappingReader: CommonStructDeserializer, CommonDictionaryDeserializer {
    typealias FieldDeserializer = KeyReader
    typealias ValueDeserializer = NodeReader
    typealias KeyDeserializer = NodeReader

    private let pairs: [YAML.Node.Pair]
    private let parent: NodeReader
    private var index = 0

    init(_ pairs: [YAML.Node.Pair], parent: NodeReader) throws(DeserializationError) {
        do {
            self.pairs = try YAML.Node.flattened(pairs, options: parent.context.options)
        } catch {
            throw parent.child(error.node, key: error.key).corrupted(error.message)
        }
        self.parent = parent
    }

    var structurePath: StructurePath { parent.structurePath }
    var capacityHint: Int? { pairs.count }

    mutating func nextField() throws(DeserializationError) -> KeyReader? {
        guard index < pairs.count else { return nil }
        return KeyReader(key: pairs[index].key.scalar ?? "")
    }

    mutating func nextKey() throws(DeserializationError) -> String? {
        guard index < pairs.count else { return nil }
        return pairs[index].key.scalar
    }

    mutating func nextKeyDeserializer() throws(DeserializationError) -> NodeReader? {
        guard index < pairs.count else { return nil }
        let pair = pairs[index]
        return parent.child(pair.key, key: pair.key.scalar ?? "")
    }

    mutating func nextValue() throws(DeserializationError) -> NodeReader {
        guard index < pairs.count else { throw parent.corrupted("missing mapping value") }
        let pair = pairs[index]
        index += 1
        return parent.child(pair.value, key: pair.key.scalar ?? "")
    }

    mutating func expectField(
        required: Bool, matchingClosure: (UTF8Span) -> Bool
    ) throws(DeserializationError) -> NodeReader? {
        guard index < pairs.count, let key = pairs[index].key.scalar, matchingClosure(key.utf8Span) else { return nil }
        return try nextValue()
    }

    consuming func finish() throws(DeserializationError) {}
}

struct SequenceReader: CommonArrayDeserializer {
    typealias ElementDeserializer = NodeReader
    let elements: [YAML.Node]
    let parent: NodeReader
    var index = 0
    var structurePath: StructurePath { parent.structurePath }
    var capacityHint: Int? { elements.count }

    mutating func nextElement() throws(DeserializationError) -> NodeReader? {
        guard index < elements.count else { return nil }
        let reader = NodeReader(
            node: elements[index], context: parent.context, structurePath: structurePath.appending(index: index))
        index += 1
        return reader
    }

    consuming func finish() throws(DeserializationError) {}
}
#endif
