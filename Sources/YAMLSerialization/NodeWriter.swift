#if Serialization
internal import NewCodable
internal import YAML

/// A `CommonEncoder` that builds one node; a value that encodes nothing is `null`.
struct NodeWriter: CommonEncoder {
    typealias ArrayEncoder = SequenceWriter
    typealias DictionaryEncoder = MappingWriter
    typealias StructEncoder = MappingWriter

    var node = YAMLNode("null", tag: .null)
    let codingPath: CodingPath
    let options: YAMLEmitter.Options

    init(codingPath: CodingPath, options: YAMLEmitter.Options) {
        self.codingPath = codingPath
        self.options = options
    }

    private mutating func set(_ text: String, _ tag: YAMLTag) { node = YAMLNode(text, tag: tag) }

    mutating func encodeNil() throws(CodingError.Encoding) { set("null", .null) }
    mutating func encode(_ bool: Bool) throws(CodingError.Encoding) { set(bool ? "true" : "false", .bool) }
    mutating func encode(_ value: Int) throws(CodingError.Encoding) { set(String(value), .int) }
    mutating func encode(_ value: Int8) throws(CodingError.Encoding) { set(String(value), .int) }
    mutating func encode(_ value: Int16) throws(CodingError.Encoding) { set(String(value), .int) }
    mutating func encode(_ value: Int32) throws(CodingError.Encoding) { set(String(value), .int) }
    mutating func encode(_ value: Int64) throws(CodingError.Encoding) { set(String(value), .int) }
    mutating func encode(_ value: Int128) throws(CodingError.Encoding) { set(String(value), .int) }
    mutating func encode(_ value: UInt) throws(CodingError.Encoding) { set(String(value), .int) }
    mutating func encode(_ value: UInt8) throws(CodingError.Encoding) { set(String(value), .int) }
    mutating func encode(_ value: UInt16) throws(CodingError.Encoding) { set(String(value), .int) }
    mutating func encode(_ value: UInt32) throws(CodingError.Encoding) { set(String(value), .int) }
    mutating func encode(_ value: UInt64) throws(CodingError.Encoding) { set(String(value), .int) }
    mutating func encode(_ value: UInt128) throws(CodingError.Encoding) { set(String(value), .int) }
    mutating func encode(_ value: Float) throws(CodingError.Encoding) { set(YAMLEmitter.text(of: value), .float) }
    mutating func encode(_ value: Double) throws(CodingError.Encoding) { set(YAMLEmitter.text(of: value), .float) }
    mutating func encodeString(_ string: String) throws(CodingError.Encoding) { set(string, .str) }
    mutating func encodeString(_ span: UTF8Span) throws(CodingError.Encoding) { set(String(copying: span), .str) }

    mutating func encodeBytes(_ bytes: some Sequence<UInt8>, count: Int?) throws(CodingError.Encoding) {
        set(Base64.encode(Array(bytes)), .binary)
    }

    mutating func encodeBytes(_ span: RawSpan) throws(CodingError.Encoding) {
        // Every byte of the span is initialized, and a byte has no alignment to respect.
        set(span.withUnsafeBytes { unsafe Base64.encode($0) }, .binary)
    }

    mutating func encodeStructFields(
        count: Int?, _ closure: (inout MappingWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        var writer = MappingWriter(capacity: count, parent: self)
        try closure(&writer)
        node = YAMLNode(mapping: writer.pairs)
    }

    mutating func encodeDictionary(
        elementCount: Int?, _ closure: (inout MappingWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        try encodeStructFields(count: elementCount, closure)
    }

    mutating func encodeArray(
        elementCount: Int?, _ closure: (inout SequenceWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        var writer = SequenceWriter(capacity: elementCount, parent: self)
        try closure(&writer)
        node = YAMLNode(sequence: writer.elements)
    }

    mutating func encodeEnumCase(_ name: UTF8Span) throws(CodingError.Encoding) {
        node = YAMLNode(mapping: [YAMLNode.Pair(YAMLNode(String(copying: name)), YAMLNode(mapping: []))])
    }

    mutating func encodeEnumCase(
        _ name: UTF8Span, associatedValueCount: Int,
        _ associatedValueClosure: (inout MappingWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        let key = String(copying: name)
        var values = NodeWriter(codingPath: codingPath.appending(key), options: options)
        try values.encodeStructFields(count: associatedValueCount, associatedValueClosure)
        node = YAMLNode(mapping: [YAMLNode.Pair(YAMLNode(key), values.node)])
    }

    /// An `Encodable` type that is not `CommonEncodable`, through ``YAMLEncoder``.
    @_disfavoredOverload
    mutating func encode(_ value: some Encodable) throws(CodingError.Encoding) {
        do {
            node = try YAMLEncoder(options: options).encodeNode(value)
        } catch {
            throw CodingError.invalidEncodedValue(
                valueDescription: "\(value)", at: codingPath, debugDescription: "\(error)")
        }
    }
}

/// The pairs of a mapping, in the order they are encoded.
struct MappingWriter: CommonStructEncoder, CommonDictionaryEncoder {
    typealias KeyEncoder = NodeWriter
    typealias ValueEncoder = NodeWriter

    private(set) var pairs: [YAMLNode.Pair] = []
    private let parent: NodeWriter

    init(capacity: Int?, parent: NodeWriter) {
        self.parent = parent
        pairs.reserveCapacity(capacity ?? 0)
    }

    var codingPath: CodingPath { parent.codingPath }

    mutating func encode(
        key: UTF8Span, valueEncoder: (inout NodeWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        let key = String(copying: key)
        var value = NodeWriter(codingPath: parent.codingPath.appending(key), options: parent.options)
        try valueEncoder(&value)
        pairs.append(YAMLNode.Pair(YAMLNode(key), value.node))
    }

    mutating func encodeKey(
        keyEncoder: (inout NodeWriter) throws(CodingError.Encoding) -> Void,
        valueEncoder: (inout NodeWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        var key = NodeWriter(codingPath: parent.codingPath, options: parent.options)
        try keyEncoder(&key)
        var value = NodeWriter(
            codingPath: parent.codingPath.appending(key.node.scalar ?? "\(key.node)"), options: parent.options)
        try valueEncoder(&value)
        pairs.append(YAMLNode.Pair(key.node, value.node))
    }
}

/// The elements of a sequence, in the order they are encoded.
struct SequenceWriter: CommonArrayEncoder {
    typealias ElementEncoder = NodeWriter

    private(set) var elements: [YAMLNode] = []
    private let parent: NodeWriter

    init(capacity: Int?, parent: NodeWriter) {
        self.parent = parent
        elements.reserveCapacity(capacity ?? 0)
    }

    var codingPath: CodingPath { parent.codingPath }

    mutating func encodeElement(
        _ elementEncoder: (inout NodeWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        var element = NodeWriter(
            codingPath: parent.codingPath.appending(index: elements.count), options: parent.options)
        try elementEncoder(&element)
        elements.append(element.node)
    }
}
#endif
