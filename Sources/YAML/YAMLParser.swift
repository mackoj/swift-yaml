extension YAML {
    /// A pull parser: reads YAML text and reports the stream as ``YAML/Event``s, one at a time.
    ///
    /// ```swift
    /// var parser = YAML/Parser("key: [1, 2]")
    /// while let event = try parser.next() {
    ///     print(event.kind)
    /// }
    /// ```
    ///
    /// The parser is non-copyable: it is a cursor over the input whose state must not be duplicated by accident. Input
    /// may be UTF-8, UTF-16 or UTF-32 (detected from the byte order mark or the position of null bytes, as RFC 9512
    /// and YAML 1.2 §5.2 require), and must contain only printable characters.
    public struct Parser: ~Copyable, Sendable {
        private var scanner: Scanner
        private var pendingError: YAML.Error?

        private enum State {
            case streamStart
            case implicitDocumentStart
            case documentStart
            case documentContent
            case documentEnd
            case blockNode
            case blockSequenceFirstEntry
            case blockSequenceEntry
            case indentlessSequenceEntry
            case blockMappingFirstKey
            case blockMappingKey
            case blockMappingValue
            case flowSequenceFirstEntry
            case flowSequenceEntry
            case flowSequenceEntryMappingKey
            case flowSequenceEntryMappingValue
            case flowSequenceEntryMappingEnd
            case flowMappingFirstKey
            case flowMappingKey
            case flowMappingValue
            case flowMappingEmptyValue
            case end
        }

        private var state = State.streamStart
        private var states: [State] = []
        private var marks: [Mark] = []
        private var tagDirectives: [YAML.TagDirective] = []
        private var depth = 0
        private let maxDepth: Int

        /// The version declared by the current document's `%YAML` directive.
        private(set) var documentVersion: YAML.Version?

        /// Parses UTF-8 text. Of `options`, the parser reads ``YAML/Options/limits`` (its nesting depth) and
        /// ``YAML/Options/lenientFlowIndentation``; the rest apply to the stages after it.
        public init(_ yaml: String, options: YAML.Options = .default) {
            var bytes = Array(yaml.utf8)
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
            var failure: YAML.Error?
            do throws(YAML.Error) {
                try Input.validate(bytes)
            } catch {
                failure = error.withSourceLine(from: bytes, endIndex: bytes.count)
            }
            self.init(validatedUTF8: bytes, error: failure, options: options)
        }

        /// Parses bytes in any of the encodings YAML allows.
        public init(bytes: [UInt8], options: YAML.Options = .default) {
            do throws(YAML.Error) {
                self.init(validatedUTF8: try Input.utf8(from: bytes), error: nil, options: options)
            } catch {
                self.init(validatedUTF8: [], error: error, options: options)
            }
        }

        /// Parses borrowed bytes (`array.span`, `data.span`, a memory-mapped file's) in any of the encodings YAML allows.
        ///
        /// The parser outlives the call, so it reads a copy: one pass over the bytes, the cost of a `memcpy`.
        public init(bytes: Span<UInt8>, options: YAML.Options = .default) {
            self.init(bytes: Input.copy(bytes), options: options)
        }

        private init(validatedUTF8: [UInt8], error: YAML.Error?, options: YAML.Options) {
            scanner = Scanner(utf8: validatedUTF8, lenientFlowIndentation: options.lenientFlowIndentation)
            pendingError = error
            maxDepth = options.limits.maxDepth
        }

        /// The next event, or `nil` after ``YAML/Event/Kind/streamEnd``.
        public mutating func next() throws(YAML.Error) -> YAML.Event? {
            if let pendingError { throw pendingError }
            if case .end = state { return nil }
            do throws(YAML.Error) {
                return try nextEvent()
            } catch {
                state = .end
                let located = error.withSourceLine(from: scanner.input, endIndex: scanner.endIndex)
                pendingError = located
                throw located
            }
        }

        /// Fills in the source line of an error raised by a later stage (composer, constructor) about this input.
        func annotate(_ error: YAML.Error) -> YAML.Error {
            error.withSourceLine(from: scanner.input, endIndex: scanner.endIndex)
        }

        // MARK: - State machine

        private mutating func nextEvent() throws(YAML.Error) -> YAML.Event {
            switch state {
            case .streamStart: return try parseStreamStart()
            case .implicitDocumentStart: return try parseDocumentStart(implicit: true)
            case .documentStart: return try parseDocumentStart(implicit: false)
            case .documentContent: return try parseDocumentContent()
            case .documentEnd: return try parseDocumentEnd()
            case .blockNode: return try parseNode(block: true, indentlessSequence: false)
            case .blockSequenceFirstEntry: return try parseBlockSequenceEntry(first: true)
            case .blockSequenceEntry: return try parseBlockSequenceEntry(first: false)
            case .indentlessSequenceEntry: return try parseIndentlessSequenceEntry()
            case .blockMappingFirstKey: return try parseBlockMappingKey(first: true)
            case .blockMappingKey: return try parseBlockMappingKey(first: false)
            case .blockMappingValue: return try parseBlockMappingValue()
            case .flowSequenceFirstEntry: return try parseFlowSequenceEntry(first: true)
            case .flowSequenceEntry: return try parseFlowSequenceEntry(first: false)
            case .flowSequenceEntryMappingKey: return try parseFlowSequenceEntryMappingKey()
            case .flowSequenceEntryMappingValue: return try parseFlowSequenceEntryMappingValue()
            case .flowSequenceEntryMappingEnd: return try parseFlowSequenceEntryMappingEnd()
            case .flowMappingFirstKey: return try parseFlowMappingKey(first: true)
            case .flowMappingKey: return try parseFlowMappingKey(first: false)
            case .flowMappingValue: return try parseFlowMappingValue(empty: false)
            case .flowMappingEmptyValue: return try parseFlowMappingValue(empty: true)
            case .end: throw YAML.Error(.parser, "no more events")
            }
        }

        private static func event(_ kind: YAML.Event.Kind, _ start: Mark, _ end: Mark) -> YAML.Event {
            YAML.Event(kind, range: YAML.SourceRange(start: start.location, end: end.location))
        }

        private static func error(
            _ context: String?, _ contextMark: Mark?, _ problem: String, _ mark: Mark
        ) -> YAML.Error {
            YAML.Error(.parser, problem, at: mark.location, context: context, contextLocation: contextMark?.location)
        }

        private mutating func popState() { state = states.removeLast() }

        private func emptyScalar(at mark: Mark) -> YAML.Event {
            Self.event(.scalar("", style: .plain, anchor: nil, tag: nil), mark, mark)
        }

        private mutating func parseStreamStart() throws(YAML.Error) -> YAML.Event {
            let token = try scanner.peekToken()
            guard case .streamStart = token.kind else {
                throw Self.error(nil, nil, "did not find expected <stream-start>", token.start)
            }
            state = .implicitDocumentStart
            scanner.skipToken()
            return Self.event(.streamStart, token.start, token.end)
        }

        private mutating func parseDocumentStart(implicit: Bool) throws(YAML.Error) -> YAML.Event {
            var token = try scanner.peekToken()
            // Extra `...` lines are allowed between documents.
            while case .documentEnd = token.kind {
                scanner.skipToken()
                token = try scanner.peekToken()
            }

            switch token.kind {
            case .streamEnd:
                state = .end
                scanner.skipToken()
                return Self.event(.streamEnd, token.start, token.end)
            case .versionDirective, .tagDirective, .reservedDirective, .documentStart:
                break
            default:
                if implicit {
                    try processDirectives()
                    states.append(.documentEnd)
                    state = .blockNode
                    return Self.event(.documentStart(explicit: false, version: nil, tags: []), token.start, token.start)
                }
            }

            let start = token.start
            let (version, tags) = try processDirectives()
            token = try scanner.peekToken()
            guard case .documentStart = token.kind else {
                throw Self.error(nil, nil, "did not find expected <document start>", token.start)
            }
            states.append(.documentEnd)
            state = .documentContent
            scanner.skipToken()
            return Self.event(.documentStart(explicit: true, version: version, tags: tags), start, token.end)
        }

        /// Reads `%YAML` and `%TAG` directives into the current tag handles.
        @discardableResult
        private mutating func processDirectives() throws(YAML.Error) -> (YAML.Version?, [YAML.TagDirective]) {
            var version: YAML.Version?
            var tags: [YAML.TagDirective] = []
            tagDirectives = []
            loop: while true {
                let token = try scanner.peekToken()
                switch token.kind {
                case .versionDirective(let major, let minor):
                    if version != nil { throw Self.error(nil, nil, "found duplicate %YAML directive", token.start) }
                    if major != 1 { throw Self.error(nil, nil, "found incompatible YAML document", token.start) }
                    version = YAML.Version(major: major, minor: minor)
                case .tagDirective(let handle, let prefix):
                    if tags.contains(where: { $0.handle == handle }) {
                        throw Self.error(nil, nil, "found duplicate %TAG directive", token.start)
                    }
                    tags.append(YAML.TagDirective(handle: handle, prefix: prefix))
                case .reservedDirective:
                    break
                default:
                    break loop
                }
                scanner.skipToken()
            }
            documentVersion = version
            tagDirectives = tags
            return (version, tags)
        }

        private mutating func parseDocumentContent() throws(YAML.Error) -> YAML.Event {
            let token = try scanner.peekToken()
            switch token.kind {
            case .versionDirective, .tagDirective, .reservedDirective, .documentStart, .documentEnd, .streamEnd:
                popState()
                return emptyScalar(at: token.start)
            default:
                return try parseNode(block: true, indentlessSequence: false)
            }
        }

        private mutating func parseDocumentEnd() throws(YAML.Error) -> YAML.Event {
            let token = try scanner.peekToken()
            var end = token.start
            var explicit = false
            if case .documentEnd = token.kind {
                end = token.end
                scanner.skipToken()
                explicit = true
            } else {
                switch token.kind {
                case .documentStart, .streamEnd: break
                case .versionDirective, .tagDirective, .reservedDirective:
                    throw Self.error(
                        nil, nil, "found a directive after a document that was not ended with '...'", token.start)
                default:
                    throw Self.error(nil, nil, "did not find expected <document end>", token.start)
                }
            }
            tagDirectives = []
            documentVersion = nil
            // After `...`, a bare document (without `---`) may follow.
            state = explicit ? .implicitDocumentStart : .documentStart
            return Self.event(.documentEnd(explicit: explicit), token.start, end)
        }

        private func resolve(handle: String, suffix: String, at mark: Mark) throws(YAML.Error) -> YAML.Tag {
            if handle.isEmpty { return YAML.Tag(suffix) }
            if let directive = tagDirectives.first(where: { $0.handle == handle }) {
                return YAML.Tag(directive.prefix + suffix)
            }
            switch handle {
            case "!": return YAML.Tag("!" + suffix)
            case "!!": return YAML.Tag(YAML.Tag.standardPrefix + suffix)
            default: throw Self.error("while parsing a node", mark, "found undefined tag handle", mark)
            }
        }

        private mutating func enterCollection(at mark: Mark) throws(YAML.Error) {
            depth += 1
            if depth > maxDepth {
                throw YAML.Error(.limitExceeded, "nesting exceeds the maximum depth of \(maxDepth)", at: mark.location)
            }
        }

        private mutating func exitCollection() { depth -= 1 }

        private mutating func parseNode(block: Bool, indentlessSequence: Bool) throws(YAML.Error) -> YAML.Event {
            var token = try scanner.peekToken()
            if case .alias(let name) = token.kind {
                popState()
                scanner.skipToken()
                return Self.event(.alias(name), token.start, token.end)
            }

            let start = token.start
            var end = token.start
            var anchor: String?
            var tagToken: (handle: String, suffix: String, mark: Mark)?
            var tagMark = token.start
            for _ in 0..<2 {
                if case .anchor(let name) = token.kind, anchor == nil {
                    anchor = name
                    end = token.end
                    scanner.skipToken()
                    token = try scanner.peekToken()
                } else if case .tag(let handle, let suffix) = token.kind, tagToken == nil {
                    tagToken = (handle, suffix, token.start)
                    tagMark = token.start
                    end = token.end
                    scanner.skipToken()
                    token = try scanner.peekToken()
                }
            }
            var tag: YAML.Tag?
            if let tagToken {
                tag =
                    tagToken.handle == "!" && tagToken.suffix.isEmpty
                    ? .nonSpecific : try resolve(handle: tagToken.handle, suffix: tagToken.suffix, at: tagMark)
            }

            switch token.kind {
            case .blockEntry where indentlessSequence:
                try enterCollection(at: token.start)
                state = .indentlessSequenceEntry
                return Self.event(.sequenceStart(style: .block, anchor: anchor, tag: tag), start, token.end)
            case .scalar(let value, let style):
                popState()
                scanner.skipToken()
                return Self.event(.scalar(value, style: style, anchor: anchor, tag: tag), start, token.end)
            case .flowSequenceStart:
                try enterCollection(at: token.start)
                state = .flowSequenceFirstEntry
                return Self.event(.sequenceStart(style: .flow, anchor: anchor, tag: tag), start, token.end)
            case .flowMappingStart:
                try enterCollection(at: token.start)
                state = .flowMappingFirstKey
                return Self.event(.mappingStart(style: .flow, anchor: anchor, tag: tag), start, token.end)
            case .blockSequenceStart where block:
                try enterCollection(at: token.start)
                state = .blockSequenceFirstEntry
                return Self.event(.sequenceStart(style: .block, anchor: anchor, tag: tag), start, token.end)
            case .blockMappingStart where block:
                try enterCollection(at: token.start)
                state = .blockMappingFirstKey
                return Self.event(.mappingStart(style: .block, anchor: anchor, tag: tag), start, token.end)
            default:
                if anchor != nil || tag != nil {
                    popState()
                    return Self.event(.scalar("", style: .plain, anchor: anchor, tag: tag), start, end)
                }
                throw Self.error(
                    block ? "while parsing a block node" : "while parsing a flow node", start,
                    "did not find expected node content", token.start)
            }
        }

        private mutating func parseBlockSequenceEntry(first: Bool) throws(YAML.Error) -> YAML.Event {
            if first {
                marks.append(try scanner.peekToken().start)
                scanner.skipToken()
            }
            let token = try scanner.peekToken()
            switch token.kind {
            case .blockEntry:
                let mark = token.end
                scanner.skipToken()
                let next = try scanner.peekToken()
                switch next.kind {
                case .blockEntry, .blockEnd:
                    state = .blockSequenceEntry
                    return emptyScalar(at: mark)
                default:
                    states.append(.blockSequenceEntry)
                    return try parseNode(block: true, indentlessSequence: false)
                }
            case .blockEnd:
                popState()
                marks.removeLast()
                exitCollection()
                scanner.skipToken()
                return Self.event(.sequenceEnd, token.start, token.end)
            default:
                throw Self.error(
                    "while parsing a block collection", marks.last, "did not find expected '-' indicator", token.start)
            }
        }

        private mutating func parseIndentlessSequenceEntry() throws(YAML.Error) -> YAML.Event {
            let token = try scanner.peekToken()
            guard case .blockEntry = token.kind else {
                popState()
                exitCollection()
                return Self.event(.sequenceEnd, token.start, token.start)
            }
            let mark = token.end
            scanner.skipToken()
            let next = try scanner.peekToken()
            switch next.kind {
            case .blockEntry, .key, .value, .blockEnd:
                state = .indentlessSequenceEntry
                return emptyScalar(at: mark)
            default:
                states.append(.indentlessSequenceEntry)
                return try parseNode(block: true, indentlessSequence: false)
            }
        }

        private mutating func parseBlockMappingKey(first: Bool) throws(YAML.Error) -> YAML.Event {
            if first {
                marks.append(try scanner.peekToken().start)
                scanner.skipToken()
            }
            let token = try scanner.peekToken()
            switch token.kind {
            case .key:
                let mark = token.end
                scanner.skipToken()
                let next = try scanner.peekToken()
                switch next.kind {
                case .key, .value, .blockEnd:
                    state = .blockMappingValue
                    return emptyScalar(at: mark)
                default:
                    states.append(.blockMappingValue)
                    return try parseNode(block: true, indentlessSequence: true)
                }
            case .value:
                state = .blockMappingValue
                return emptyScalar(at: token.start)
            case .blockEnd:
                popState()
                marks.removeLast()
                exitCollection()
                scanner.skipToken()
                return Self.event(.mappingEnd, token.start, token.end)
            default:
                throw Self.error("while parsing a block mapping", marks.last, "did not find expected key", token.start)
            }
        }

        private mutating func parseBlockMappingValue() throws(YAML.Error) -> YAML.Event {
            let token = try scanner.peekToken()
            guard case .value = token.kind else {
                state = .blockMappingKey
                return emptyScalar(at: token.start)
            }
            let mark = token.end
            scanner.skipToken()
            let next = try scanner.peekToken()
            switch next.kind {
            case .key, .value, .blockEnd:
                state = .blockMappingKey
                return emptyScalar(at: mark)
            default:
                states.append(.blockMappingKey)
                return try parseNode(block: true, indentlessSequence: true)
            }
        }

        private mutating func parseFlowSequenceEntry(first: Bool) throws(YAML.Error) -> YAML.Event {
            if first {
                marks.append(try scanner.peekToken().start)
                scanner.skipToken()
            }
            var token = try scanner.peekToken()
            if case .flowSequenceEnd = token.kind {
            } else {
                if !first {
                    guard case .flowEntry = token.kind else {
                        throw Self.error(
                            "while parsing a flow sequence", marks.last, "did not find expected ',' or ']'", token.start
                        )
                    }
                    scanner.skipToken()
                    token = try scanner.peekToken()
                }
                switch token.kind {
                case .key:
                    state = .flowSequenceEntryMappingKey
                    scanner.skipToken()
                    return Self.event(.mappingStart(style: .flow, anchor: nil, tag: nil), token.start, token.end)
                case .value:
                    state = .flowSequenceEntryMappingKey
                    return Self.event(.mappingStart(style: .flow, anchor: nil, tag: nil), token.start, token.start)
                case .flowSequenceEnd:
                    break
                default:
                    states.append(.flowSequenceEntry)
                    return try parseNode(block: false, indentlessSequence: false)
                }
            }
            popState()
            marks.removeLast()
            exitCollection()
            scanner.skipToken()
            return Self.event(.sequenceEnd, token.start, token.end)
        }

        private mutating func parseFlowSequenceEntryMappingKey() throws(YAML.Error) -> YAML.Event {
            let token = try scanner.peekToken()
            switch token.kind {
            case .value, .flowEntry, .flowSequenceEnd:
                state = .flowSequenceEntryMappingValue
                return emptyScalar(at: token.start)
            default:
                states.append(.flowSequenceEntryMappingValue)
                return try parseNode(block: false, indentlessSequence: false)
            }
        }

        private mutating func parseFlowSequenceEntryMappingValue() throws(YAML.Error) -> YAML.Event {
            var token = try scanner.peekToken()
            if case .value = token.kind {
                scanner.skipToken()
                token = try scanner.peekToken()
                switch token.kind {
                case .flowEntry, .flowSequenceEnd: break
                default:
                    states.append(.flowSequenceEntryMappingEnd)
                    return try parseNode(block: false, indentlessSequence: false)
                }
            }
            state = .flowSequenceEntryMappingEnd
            return emptyScalar(at: token.start)
        }

        private mutating func parseFlowSequenceEntryMappingEnd() throws(YAML.Error) -> YAML.Event {
            state = .flowSequenceEntry
            let token = try scanner.peekToken()
            return Self.event(.mappingEnd, token.start, token.start)
        }

        private mutating func parseFlowMappingKey(first: Bool) throws(YAML.Error) -> YAML.Event {
            if first {
                marks.append(try scanner.peekToken().start)
                scanner.skipToken()
            }
            var token = try scanner.peekToken()
            if case .flowMappingEnd = token.kind {
            } else {
                if !first {
                    guard case .flowEntry = token.kind else {
                        throw Self.error(
                            "while parsing a flow mapping", marks.last, "did not find expected ',' or '}'", token.start)
                    }
                    scanner.skipToken()
                    token = try scanner.peekToken()
                }
                switch token.kind {
                case .key:
                    scanner.skipToken()
                    let next = try scanner.peekToken()
                    switch next.kind {
                    case .value, .flowEntry, .flowMappingEnd:
                        state = .flowMappingValue
                        return emptyScalar(at: next.start)
                    default:
                        states.append(.flowMappingValue)
                        return try parseNode(block: false, indentlessSequence: false)
                    }
                case .value:
                    state = .flowMappingValue
                    return emptyScalar(at: token.start)
                case .flowMappingEnd:
                    break
                default:
                    states.append(.flowMappingEmptyValue)
                    return try parseNode(block: false, indentlessSequence: false)
                }
            }
            popState()
            marks.removeLast()
            exitCollection()
            scanner.skipToken()
            return Self.event(.mappingEnd, token.start, token.end)
        }

        private mutating func parseFlowMappingValue(empty: Bool) throws(YAML.Error) -> YAML.Event {
            var token = try scanner.peekToken()
            if empty {
                state = .flowMappingKey
                return emptyScalar(at: token.start)
            }
            if case .value = token.kind {
                scanner.skipToken()
                token = try scanner.peekToken()
                switch token.kind {
                case .flowEntry, .flowMappingEnd: break
                default:
                    states.append(.flowMappingKey)
                    return try parseNode(block: false, indentlessSequence: false)
                }
            }
            state = .flowMappingKey
            return emptyScalar(at: token.start)
        }
    }
}
