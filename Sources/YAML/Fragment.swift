/// RFC 9512 §1.2 fragment identifiers: `#*anchor` names the first node with that anchor, and an empty fragment or
/// one starting with `/` is a JSON Pointer (RFC 6901) evaluated on the representation graph.
///
/// ```swift
/// let document = try YAML/Document.parse("one: &foo scalar\ntwo: [a, b]")!
/// try document.node(atFragment: "#*foo").scalar        // "scalar"
/// try document.node(atFragment: "#/two/1").scalar      // "b"
/// ```
///
/// Fragments are percent-decoded first, as URI fragments are. JSON Pointers traverse aliases (which composing has
/// already resolved), only match string keys, and see `<<` merge keys applied, as the RFC's examples expect. Cyclic
/// aliases, which the RFC's Figure 8 shows, cannot be composed into a ``YAML/Node`` and are rejected while parsing.
extension YAML.Document {
    /// The node `fragment` identifies.
    ///
    /// - Parameters:
    ///   - fragment: The fragment, with or without its leading `#`.
    ///   - mergeKeys: Whether JSON Pointers see `<<` merge keys applied.
    /// - Throws: ``YAML/Error`` with kind ``YAML/Error/Kind/fragment`` if the fragment is malformed or identifies no
    ///   node.
    public func node(atFragment fragment: String, mergeKeys: Bool = true) throws(YAML.Error) -> YAML.Node {
        try Self.node(atFragment: fragment, in: [self], mergeKeys: mergeKeys)
    }

    /// The node `fragment` identifies in a stream: `*anchor` fragments search every document in order, JSON Pointers
    /// are only defined for single-document streams.
    public static func node(
        atFragment fragment: String, in documents: [YAML.Document], mergeKeys: Bool = true
    )
        throws(YAML.Error) -> YAML.Node
    {
        let decoded = try Fragment.percentDecode(fragment.hasPrefix("#") ? String(fragment.dropFirst()) : fragment)
        if decoded.hasPrefix("*") {
            let anchor = String(decoded.dropFirst())
            for document in documents {
                if let node = Fragment.firstNode(withAnchor: anchor, in: document.root) { return node }
            }
            throw YAML.Error(.fragment, "no node has the anchor '\(anchor)'")
        }
        guard decoded.isEmpty || decoded.hasPrefix("/") else {
            throw YAML.Error(.fragment, "'\(fragment)' is neither an alias (*anchor) nor a JSON Pointer (/a/b)")
        }
        guard documents.count == 1, let root = documents.first?.root else {
            throw YAML.Error(
                .fragment, "JSON Pointer fragments are only defined for single-document streams")
        }
        var node = root
        var path = ""
        for token in decoded.split(separator: "/", omittingEmptySubsequences: false).dropFirst() {
            let name = String(token).replacing("~1", with: "/").replacing("~0", with: "~")
            path += "/" + token
            switch node.content {
            case .mapping(let pairs):
                let entries = mergeKeys ? Fragment.merged(pairs) : pairs
                guard let pair = entries.first(where: { $0.key.tag == .str && $0.key.scalar == name }) else {
                    throw YAML.Error(.fragment, "'\(path)' does not exist", at: node.range?.start)
                }
                node = pair.value
            case .sequence(let elements):
                guard let index = Fragment.arrayIndex(name), elements.indices.contains(index) else {
                    throw YAML.Error(.fragment, "'\(path)' is not an element of the sequence", at: node.range?.start)
                }
                node = elements[index]
            case .scalar:
                throw YAML.Error(.fragment, "'\(path)' goes past a scalar", at: node.range?.start)
            }
        }
        return node
    }
}

enum Fragment {
    static func percentDecode(_ text: String) throws(YAML.Error) -> String {
        guard text.contains("%") else { return text }
        var bytes: [UInt8] = []
        var iterator = text.utf8.makeIterator()
        while let byte = iterator.next() {
            guard byte == UInt8(ascii: "%") else {
                bytes.append(byte)
                continue
            }
            guard let high = iterator.next().flatMap(ScalarSyntax.hexValue),
                let low = iterator.next().flatMap(ScalarSyntax.hexValue)
            else { throw YAML.Error(.fragment, "'\(text)' has an invalid percent-encoding") }
            bytes.append(UInt8(high * 16 + low))
        }
        guard let decoded = String(validating: bytes, as: Unicode.UTF8.self) else {
            throw YAML.Error(.fragment, "'\(text)' does not percent-decode to UTF-8")
        }
        return decoded
    }

    /// RFC 6901 array index: `0` or a number without leading zeros.
    static func arrayIndex(_ token: String) -> Int? {
        guard let first = token.utf8.first, token.utf8.allSatisfy(ScalarSyntax.isDigit),
            first != UInt8(ascii: "0") || token.utf8.count == 1
        else { return nil }
        return Int(token)
    }

    /// The first node in document order (keys before values) defined with `anchor`.
    static func firstNode(withAnchor anchor: String, in node: YAML.Node) -> YAML.Node? {
        if node.anchor == anchor { return node }
        switch node.content {
        case .scalar: return nil
        case .sequence(let elements):
            for element in elements {
                if let found = firstNode(withAnchor: anchor, in: element) { return found }
            }
        case .mapping(let pairs):
            for pair in pairs {
                if let found = firstNode(withAnchor: anchor, in: pair.key) { return found }
                if let found = firstNode(withAnchor: anchor, in: pair.value) { return found }
            }
        }
        return nil
    }

    /// The pairs of a mapping with its `<<` merge keys applied (see ``Constructor``): merged pairs first, the
    /// mapping's own keys overriding them.
    static func merged(_ pairs: [YAML.Node.Pair]) -> [YAML.Node.Pair] {
        guard pairs.contains(where: { $0.key.tag == .merge }) else { return pairs }
        var result: [YAML.Node.Pair] = []
        func add(_ pair: YAML.Node.Pair, override: Bool) {
            if let index = result.firstIndex(where: { $0.key == pair.key }) {
                if override { result[index].value = pair.value }
            } else {
                result.append(pair)
            }
        }
        for pair in pairs where pair.key.tag == .merge {
            let sources: [YAML.Node]
            switch pair.value.content {
            case .mapping: sources = [pair.value]
            case .sequence(let elements): sources = elements
            case .scalar: sources = []
            }
            for source in sources {
                guard case .mapping(let sourcePairs) = source.content else { continue }
                for merged in merged(sourcePairs) { add(merged, override: false) }
            }
        }
        for pair in pairs where pair.key.tag != .merge { add(pair, override: true) }
        return result
    }
}
