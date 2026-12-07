// Ports of Yams' AnchorCodingTests, TagCodingTests, AnchorTolerancesTests, TagTolerancesTests,
// AliasingStrategyTests and PerformanceTests (https://github.com/jpsim/Yams, Tests/YamsTests).
//
// Yams lets Codable types carry anchors and tags (`YamlAnchorProviding`, `YamlTagProviding`) and aliases equal values
// on encode (`RedundancyAliasingStrategy`). swift-yaml has none of that Codable magic: anchors and tags live on
// `YAML.Node`, the composer expands aliases, and the emitter writes `*anchor` again for a node equal to the one
// already written under that anchor. These ports exercise the same documents through those node-level mechanisms.

import Testing
import YAML

// MARK: - Helpers (adapted from Yams' TestHelper.swift)

/// Encodes `value`, lets `adjust` put anchors and tags on the node, emits it, compares the text with `expectedYAML`,
/// then checks the text reads back to an equal node and decodes back to `value`.
private func roundTrip<T: Codable & Equatable>(
    of value: T, expectedYAML: String, sourceLocation: Testing.SourceLocation = #_sourceLocation,
    adjust: (inout YAML.Node) -> Void = { _ in }
) throws {
    var node = try YAML.Encoder().encodeNode(value)
    adjust(&node)
    let yaml = try YAML.Emitter().emit(node)
    #expect(yaml == expectedYAML, "Produced YAML not identical to expected YAML.", sourceLocation: sourceLocation)
    let reparsed = try #require(try YAML.Document.parse(yaml), sourceLocation: sourceLocation)
    #expect(reparsed.root == node, "Emitted YAML did not read back to an equal node.", sourceLocation: sourceLocation)
    let decoded = try YAML.Decoder().decode(T.self, from: yaml)
    #expect(decoded == value, "\(T.self) did not round-trip to an equal value.", sourceLocation: sourceLocation)
}

/// Sets the anchor and/or tag of the value of `key` in a mapping node.
private func modify(_ node: inout YAML.Node, key: String, _ change: (inout YAML.Node) -> Void) {
    guard case .mapping(var pairs) = node.content,
        let index = pairs.firstIndex(where: { $0.key.scalar == key })
    else {
        Issue.record("no key \(key)")
        return
    }
    change(&pairs[index].value)
    node.content = .mapping(pairs)
}

private func modify(_ node: inout YAML.Node, index: Int, _ change: (inout YAML.Node) -> Void) {
    guard case .sequence(var elements) = node.content, elements.indices.contains(index) else {
        Issue.record("no element \(index)")
        return
    }
    change(&elements[index])
    node.content = .sequence(elements)
}

private func modify(_ node: inout YAML.Node, path: [String], _ change: (inout YAML.Node) -> Void) {
    guard let first = path.first else { return change(&node) }
    modify(&node, key: first) { modify(&$0, path: Array(path.dropFirst()), change) }
}

// MARK: - Types used for anchor and tag tests

private struct NestedStruct: Codable, Hashable {
    let stringValue: String
}

private struct Simple: Codable, Hashable {
    let nested: NestedStruct
    let intValue: Int
}

private struct SimplePair<First: Codable & Hashable, Second: Codable & Hashable>: Codable, Hashable {
    let first: First
    let second: Second
}

private struct SimpleWithStringTypeAnchorName: Codable, Hashable {
    let nested: NestedStruct
    let intValue: Int
    var yamlAnchor: String? = "StringTypeAnchor"
}

private struct SimpleWithStringTypeTagName: Codable, Hashable {
    let nested: NestedStruct
    let intValue: Int
    var yamlTag: String? = "StringTypeTag"
}

private let simple = Simple(nested: NestedStruct(stringValue: "it's a value"), intValue: 52)

// MARK: - AnchorCodingTests

@Suite struct YamsAnchorCodingTests {
    // Yams: AnchorCodingTests.testYamlAnchorProviding_valuePresent
    // `YamlAnchorProviding` becomes an anchor set on the encoded node.
    @Test func yamlAnchorProvidingValuePresent() throws {
        try roundTrip(
            of: simple,
            expectedYAML: """
                &simple
                nested:
                  stringValue: it's a value
                intValue: 52

                """
        ) { $0.anchor = "simple" }

        let node = try YAML.Decoder().decode(
            YAML.Node.self, from: "&simple\nnested:\n  stringValue: it's a value\nintValue: 52\n")
        #expect(node.anchor == "simple")
    }

    // Yams: AnchorCodingTests.testStringTypeAnchorName_valuePresent
    @Test func stringTypeAnchorNameValuePresent() throws {
        let value = SimpleWithStringTypeAnchorName(
            nested: .init(stringValue: "it's a value"), intValue: 52, yamlAnchor: "but typed as a string")
        try roundTrip(
            of: value,
            expectedYAML: """
                nested:
                  stringValue: it's a value
                intValue: 52
                yamlAnchor: but typed as a string

                """)
    }

    // Yams: AnchorCodingTests.testStringTypeAnchorName_valueNotPresent
    @Test func stringTypeAnchorNameValueNotPresent() throws {
        let value = SimpleWithStringTypeAnchorName(
            nested: .init(stringValue: "it's a value"), intValue: 52, yamlAnchor: nil)
        try roundTrip(
            of: value,
            expectedYAML: """
                nested:
                  stringValue: it's a value
                intValue: 52

                """)
    }

    // Yams: AnchorCodingTests.testStringTypeAnchorName_withAnchorPresent_valueNil
    // Yams documents an undesirable behaviour here (the document's anchor is injected into a `yamlAnchor` key). Our
    // decoder has no special keys, so we assert the behaviour Yams wishes it had.
    @Test func stringTypeAnchorNameWithAnchorPresentValueNil() throws {
        let expected = SimpleWithStringTypeAnchorName(
            nested: .init(stringValue: "it's a value"), intValue: 52, yamlAnchor: nil)
        let yaml = """
            &AnActualAnchor
            nested:
              stringValue: it's a value
            intValue: 52

            """
        let decoded = try YAML.Decoder().decode(SimpleWithStringTypeAnchorName.self, from: yaml)
        #expect(decoded == expected)
        #expect(decoded.yamlAnchor == nil)
        #expect(try YAML.Decoder().decode(YAML.Node.self, from: yaml).anchor == "AnActualAnchor")
    }
}

// MARK: - AnchorAliasingTests

@Suite struct YamsAnchorAliasingTests {
    // Yams: AnchorAliasingTests.testCyamlDoesNotAutoAlias_noAnchor
    @Test func doesNotAutoAliasNoAnchor() throws {
        try roundTrip(
            of: SimplePair(first: simple, second: simple),
            expectedYAML: """
                first:
                  nested:
                    stringValue: it's a value
                  intValue: 52
                second:
                  nested:
                    stringValue: it's a value
                  intValue: 52

                """)
    }

    // Yams: AnchorAliasingTests.testCyamlDoesNotAutoAlias_uniqueAnchor
    @Test func doesNotAutoAliasUniqueAnchor() throws {
        try roundTrip(
            of: SimplePair(first: simple, second: simple),
            expectedYAML: """
                first: &simple
                  nested:
                    stringValue: it's a value
                  intValue: 52
                second:
                  nested:
                    stringValue: it's a value
                  intValue: 52

                """
        ) { modify(&$0, key: "first") { $0.anchor = "simple" } }
    }

    // Yams: AnchorAliasingTests.testCyamlDoesNotAutoAlias_duplicateAnchor
    // Deliberate difference: Yams' encoder writes `&simple` twice. Our emitter writes an alias for a node equal to the
    // one its anchor already names (how composed aliases are written back), which reads back to the same data.
    // A *different* node reusing the anchor shadows it, as the spec requires, and is written with `&simple` again.
    @Test func doesNotAutoAliasDuplicateAnchor() throws {
        try roundTrip(
            of: SimplePair(first: simple, second: simple),
            expectedYAML: """
                first: &simple
                  nested:
                    stringValue: it's a value
                  intValue: 52
                second: *simple

                """
        ) { node in
            modify(&node, key: "first") { $0.anchor = "simple" }
            modify(&node, key: "second") { $0.anchor = "simple" }
        }

        let other = Simple(nested: .init(stringValue: "another value"), intValue: 53)
        try roundTrip(
            of: SimplePair(first: simple, second: other),
            expectedYAML: """
                first: &simple
                  nested:
                    stringValue: it's a value
                  intValue: 52
                second: &simple
                  nested:
                    stringValue: another value
                  intValue: 53

                """
        ) { node in
            modify(&node, key: "first") { $0.anchor = "simple" }
            modify(&node, key: "second") { $0.anchor = "simple" }
        }
    }

    // Yams: AnchorAliasingTests.testEncoderAutoAlias_Hashable_duplicateAnchor
    @Test func autoAliasHashableDuplicateAnchor() throws {
        try roundTrip(
            of: [simple, simple],
            expectedYAML: """
                - &simple
                  nested:
                    stringValue: it's a value
                  intValue: 52
                - *simple

                """
        ) { node in
            modify(&node, index: 0) { $0.anchor = "simple" }
            modify(&node, index: 1) { $0.anchor = "simple" }
        }
    }

    // Yams: AnchorAliasingTests.testEncoderAutoAlias_Hashable_noAnchors
    // The anchor name Yams' strategy generates (`2`) is set by hand.
    @Test func autoAliasHashableNoAnchors() throws {
        try roundTrip(
            of: [simple, simple],
            expectedYAML: """
                - &2
                  nested:
                    stringValue: it's a value
                  intValue: 52
                - *2

                """
        ) { node in
            modify(&node, index: 0) { $0.anchor = "2" }
            modify(&node, index: 1) { $0.anchor = "2" }
        }
    }

    // Yams: AnchorAliasingTests.testEncoderAutoAlias_Hashable_uniqueAnchor
    @Test func autoAliasHashableUniqueAnchor() throws {
        try roundTrip(
            of: SimplePair(first: simple, second: simple),
            expectedYAML: """
                first: &simple
                  nested: &2
                    stringValue: it's a value
                  intValue: &4 52
                second:
                  nested: *2
                  intValue: *4

                """
        ) { node in
            modify(&node, key: "first") { $0.anchor = "simple" }
            for key in ["first", "second"] {
                modify(&node, path: [key, "nested"]) { $0.anchor = "2" }
                modify(&node, path: [key, "intValue"]) { $0.anchor = "4" }
            }
        }
    }

    // Yams: AnchorAliasingTests.testEncoderAutoAlias_Hashable_NoAnchor
    // Yams: AnchorAliasingTests.testEncoderAutoAlias_Hashable_NoAnchor_ReverseOrder
    // (Both orders encode to the same node here: the distinct Swift types are what Yams' strategy distinguishes.)
    @Test func autoAliasHashableNoAnchor() throws {
        try roundTrip(
            of: SimplePair(first: simple, second: simple),
            expectedYAML: """
                first:
                  nested: &3
                    stringValue: it's a value
                  intValue: 52
                second:
                  nested: *3
                  intValue: 52

                """
        ) { node in
            for key in ["first", "second"] { modify(&node, path: [key, "nested"]) { $0.anchor = "3" } }
        }
    }

    // Yams: AnchorAliasingTests.testEncoderAutoAlias_StrictEncodable_NoAnchors
    // Yams: AnchorAliasingTests.testEncoderAutoAlias_StrictEncodable_NoAnchors_ReverseOrder
    @Test func autoAliasStrictEncodableNoAnchors() throws {
        try roundTrip(
            of: SimplePair(first: simple, second: simple),
            expectedYAML: """
                first: &2
                  nested:
                    stringValue: it's a value
                  intValue: 52
                second: *2

                """
        ) { node in
            for key in ["first", "second"] { modify(&node, key: key) { $0.anchor = "2" } }
        }
    }

    // Yams: AnchorAliasingTests.testMetaPropertyKeyExposure_anchors
    @Test func metaPropertyKeyExposureAnchors() throws {
        try metaPropertyKeyExposure(
            source: """
                &foo
                someInt: 120
                someString: beep

                """)
    }

    // Yams: AnchorAliasingTests.testMetaPropertyKeyExposure_tags
    @Test func metaPropertyKeyExposureTags() throws {
        try metaPropertyKeyExposure(
            source: """
                !<simple>
                someInt: 120
                someString: beep

                """)
    }

    // Yams: AnchorAliasingTests.testMetaPropertyKeyExposure_tags_and_anchors
    @Test func metaPropertyKeyExposureTagsAndAnchors() throws {
        try metaPropertyKeyExposure(
            source: """
                !<simple>
                &foo
                someInt: 120
                someString: beep

                """)
    }

    // Yams: AnchorAliasingTests.testDecoder_anchorPreserving_RawRepresentable_mapping
    @Test func anchorPreservingMapping() throws {
        try roundTrip(of: ["key": 52], expectedYAML: "key: &fifty_two 52\n") { node in
            modify(&node, key: "key") { $0.anchor = "fifty_two" }
        }
        let decoded = try YAML.Decoder().decode([String: YAML.Node].self, from: "key: &fifty_two 52\n")
        #expect(decoded["key"]?.anchor == "fifty_two")
        #expect(decoded["key"]?.scalar == "52")
    }

    // Yams: AnchorAliasingTests.testDecoder_anchorPreserving_RawRepresentable_sequence
    @Test func anchorPreservingSequence() throws {
        try roundTrip(of: [52], expectedYAML: "- &fifty_two 52\n") { node in
            modify(&node, index: 0) { $0.anchor = "fifty_two" }
        }
        let decoded = try YAML.Decoder().decode([YAML.Node].self, from: "- &fifty_two 52\n")
        #expect(decoded.first?.anchor == "fifty_two")
    }

    // Yams: AnchorAliasingTests.testDecoder_anchorPreserving_RawRepresentable_scalar
    @Test func anchorPreservingScalar() throws {
        try roundTrip(of: 52, expectedYAML: "&fifty_two 52\n") { $0.anchor = "fifty_two" }
        let decoded = try YAML.Decoder().decode(YAML.Node.self, from: "&fifty_two 52\n")
        #expect(decoded.anchor == "fifty_two")
        #expect(decoded.tag == .int)
    }

    private struct KeyCountAssertingStruct: Codable {
        var someInt: Int
        var someString: String

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.someInt = try container.decode(Int.self, forKey: .someInt)
            self.someString = try container.decode(String.self, forKey: .someString)
            #expect(container.allKeys.count == 2)
        }
    }

    private func metaPropertyKeyExposure(source: String) throws {
        let decoded = try YAML.Decoder().decode(KeyCountAssertingStruct.self, from: source)
        #expect(decoded.someInt == 120)
        #expect(decoded.someString == "beep")

        let dict = try YAML.Decoder().decode([String: String].self, from: source)
        #expect(dict["someInt"] == "120")
        #expect(dict["someString"] == "beep")
        #expect(dict.keys.count == 2)
    }
}

// MARK: - TagCodingTests

@Suite struct YamsTagCodingTests {
    // Yams: TagCodingTests.testYamlTagProviding_valuePresent
    @Test func yamlTagProvidingValuePresent() throws {
        let yaml = """
            !<simple>
            nested:
              stringValue: it's a value
            intValue: 52

            """
        try roundTrip(of: simple, expectedYAML: yaml) { $0.tag = "simple" }
        let node = try YAML.Decoder().decode(YAML.Node.self, from: yaml)
        #expect(node.tag == YAML.Tag(rawValue: "simple"))
        #expect(try YAML.Value(parsing: yaml).tag == YAML.Tag(rawValue: "simple"))
    }

    // Yams: TagCodingTests.testStringTypeTagName_valuePresent
    @Test func stringTypeTagNameValuePresent() throws {
        let value = SimpleWithStringTypeTagName(
            nested: .init(stringValue: "it's a value"), intValue: 52, yamlTag: "but typed as a string")
        try roundTrip(
            of: value,
            expectedYAML: """
                nested:
                  stringValue: it's a value
                intValue: 52
                yamlTag: but typed as a string

                """)
    }

    // Yams: TagCodingTests.testStringTypeTagName_valueNotPresent
    @Test func stringTypeTagNameValueNotPresent() throws {
        let value = SimpleWithStringTypeTagName(nested: .init(stringValue: "it's a value"), intValue: 52, yamlTag: nil)
        try roundTrip(
            of: value,
            expectedYAML: """
                nested:
                  stringValue: it's a value
                intValue: 52

                """)
    }

    // Yams: TagCodingTests.testStringTypeTagName_withTagPresent_valueNil
    // Yams documents an undesirable behaviour (the tag is injected into a `yamlTag` key); we assert the desired one.
    @Test func stringTypeTagNameWithTagPresentValueNil() throws {
        let expected = SimpleWithStringTypeTagName(
            nested: .init(stringValue: "it's a value"), intValue: 52, yamlTag: nil)
        let yaml = """
            !<An:Actual:Tag>
            nested:
              stringValue: it's a value
            intValue: 52

            """
        let decoded = try YAML.Decoder().decode(SimpleWithStringTypeTagName.self, from: yaml)
        #expect(decoded == expected)
        #expect(decoded.yamlTag == nil)
        #expect(try YAML.Decoder().decode(YAML.Node.self, from: yaml).tag == YAML.Tag(rawValue: "An:Actual:Tag"))
    }
}

// MARK: - TagWithAnchorCodingTests

@Suite struct YamsTagWithAnchorCodingTests {
    // Yams: TagWithAnchorCodingTests.testEncoderAutoAlias_Hashable_duplicateValue_commonTag
    @Test func autoAliasHashableDuplicateValueCommonTag() throws {
        try roundTrip(
            of: [simple, simple],
            expectedYAML: """
                - &2 !<simple>
                  nested:
                    stringValue: it's a value
                  intValue: 52
                - *2

                """
        ) { node in
            for index in 0..<2 {
                modify(&node, index: index) {
                    $0.anchor = "2"
                    $0.tag = "simple"
                }
            }
        }
    }

    // Yams: TagWithAnchorCodingTests.testEncoderAutoAlias_Hashable_uniqueTag
    @Test func autoAliasHashableUniqueTag() throws {
        try roundTrip(
            of: SimplePair(first: simple, second: simple),
            expectedYAML: """
                first: !<simple>
                  nested: &3
                    stringValue: it's a value
                  intValue: &5 52
                second:
                  nested: *3
                  intValue: *5

                """
        ) { node in
            modify(&node, key: "first") { $0.tag = "simple" }
            for key in ["first", "second"] {
                modify(&node, path: [key, "nested"]) { $0.anchor = "3" }
                modify(&node, path: [key, "intValue"]) { $0.anchor = "5" }
            }
        }
    }

    // Yams: TagWithAnchorCodingTests.testEncoderAutoAlias_Hashable_distinctValues_commonTag
    @Test func autoAliasHashableDistinctValuesCommonTag() throws {
        try roundTrip(
            of: SimplePair(first: simple, second: simple),
            expectedYAML: """
                first: !<simple>
                  nested: &3
                    stringValue: it's a value
                  intValue: &5 52
                second: !<simple>
                  nested: *3
                  intValue: *5

                """
        ) { node in
            for key in ["first", "second"] {
                modify(&node, key: key) { $0.tag = "simple" }
                modify(&node, path: [key, "nested"]) { $0.anchor = "3" }
                modify(&node, path: [key, "intValue"]) { $0.anchor = "5" }
            }
        }
    }

    // Yams: TagWithAnchorCodingTests.testEncoderAutoAlias_StrictEncodable_distinctValues_commonTag
    @Test func autoAliasStrictEncodableDistinctValuesCommonTag() throws {
        try roundTrip(
            of: SimplePair(first: simple, second: simple),
            expectedYAML: """
                first: &2 !<simple>
                  nested:
                    stringValue: it's a value
                  intValue: 52
                second: *2

                """
        ) { node in
            for key in ["first", "second"] {
                modify(&node, key: key) {
                    $0.anchor = "2"
                    $0.tag = "simple"
                }
            }
        }
    }

    // Yams: TagWithAnchorCodingTests.testEncoderAutoAlias_Hashable_commonTagAndAnchor
    @Test func autoAliasHashableCommonTagAndAnchor() throws {
        try roundTrip(
            of: [simple, simple],
            expectedYAML: """
                - &simple-Anchor !<simple:Tag>
                  nested:
                    stringValue: it's a value
                  intValue: 52
                - *simple-Anchor

                """
        ) { node in
            for index in 0..<2 {
                modify(&node, index: index) {
                    $0.anchor = "simple-Anchor"
                    $0.tag = "simple:Tag"
                }
            }
        }
    }

    // Aliases in a document read with anchors and tags (the decode side of the tests above).
    @Test func decodesAliasesOfTaggedAnchoredNodes() throws {
        let yaml = """
            - &simple-Anchor !<simple:Tag>
              nested:
                stringValue: it's a value
              intValue: 52
            - *simple-Anchor

            """
        #expect(try YAML.Decoder().decode([Simple].self, from: yaml) == [simple, simple])
        let nodes = try YAML.Decoder().decode([YAML.Node].self, from: yaml)
        #expect(nodes.count == 2)
        for node in nodes {
            #expect(node.anchor == "simple-Anchor")
            #expect(node.tag == YAML.Tag(rawValue: "simple:Tag"))
        }
        #expect(try YAML.Emitter().emit(YAML.Node(sequence: nodes)) == yaml)
    }
}

// MARK: - AnchorTolerancesTests

@Suite struct YamsAnchorTolerancesTests {
    struct Example: Codable, Hashable {
        var myCustomAnchorDeclaration: String
        var extraneousValue: Int
    }

    // Yams: AnchorTolerancesTests.testAnchorEncoding_undeclaredBehavior
    @Test func anchorEncodingUndeclaredBehavior() throws {
        let value = Example(myCustomAnchorDeclaration: "I-did-it-myyyyy-way", extraneousValue: 3)
        #expect(
            try YAML.Encoder().encode(value) == """
                myCustomAnchorDeclaration: I-did-it-myyyyy-way
                extraneousValue: 3

                """)
    }

    // Yams: AnchorTolerancesTests.testAnchorEncoding_undeclaredBehavior_7
    // Yams turns a `yamlAnchor` key into an anchor; our encoder has no magic keys, so it stays a key. The anchored
    // output Yams expects is produced at the node level.
    @Test func anchorEncodingUndeclaredBehavior7() throws {
        struct Example: Codable, Hashable {
            var yamlAnchor: String
            var extraneousValue: Int
        }
        let value = Example(yamlAnchor: "I-did-it-myyyyy-way", extraneousValue: 3)
        #expect(
            try YAML.Encoder().encode(value) == """
                yamlAnchor: I-did-it-myyyyy-way
                extraneousValue: 3

                """)

        var node = try YAML.Encoder().encodeNode(["extraneousValue": 3])
        node.anchor = "I-did-it-myyyyy-way"
        #expect(
            try YAML.Emitter().emit(node) == """
                &I-did-it-myyyyy-way
                extraneousValue: 3

                """)
    }

    // Anchors that cannot be written are rejected instead of producing broken YAML.
    @Test func invalidAnchorNameIsRejected() throws {
        var node = YAML.Node("value")
        node.anchor = "deliver us from |()evil"
        #expect(throws: YAML.Error.self) { try YAML.Emitter().emit(node) }
    }

    // Yams: AnchorTolerancesTests.testAnchorDecoding_undeclaredBehavior_1
    @Test func anchorDecodingUndeclaredBehavior1() {
        #expect(throws: DecodingError.self) {
            try YAML.Decoder().decode(
                Example.self,
                from: """
                    &a-different-tag
                    extraneousValue: 3
                    """)
        }
    }

    // Yams: AnchorTolerancesTests.testAnchorDecoding_undeclaredBehavior_6
    @Test func anchorDecodingUndeclaredBehavior6() throws {
        struct Example: Codable, Hashable {
            var myCustomAnchorDeclaration: String?
            var extraneousValue: Int
        }
        let decoded = try YAML.Decoder().decode(
            Example.self,
            from: """
                &a-different-tag
                extraneousValue: 3

                """)
        #expect(decoded == Example(myCustomAnchorDeclaration: nil, extraneousValue: 3))
    }

    // Yams: AnchorTolerancesTests.testAnchorDecoding_undeclaredBehavior_8
    // Yams decodes the document's anchor into a `yamlAnchor` key; we have no magic keys: the key is nil and the anchor
    // is on the node.
    @Test func anchorDecodingUndeclaredBehavior8() throws {
        struct Example: Codable, Hashable {
            var yamlAnchor: String?
            var extraneousValue: Int
        }
        let yaml = """
            &a-different-tag
            extraneousValue: 3

            """
        #expect(try YAML.Decoder().decode(Example.self, from: yaml) == Example(yamlAnchor: nil, extraneousValue: 3))
        #expect(try YAML.Decoder().decode(YAML.Node.self, from: yaml).anchor == "a-different-tag")
    }

    // Yams: AnchorTolerancesTests.testAnchorDecoding_undeclaredBehavior_3
    @Test func anchorDecodingUndeclaredBehavior3() throws {
        let decoded = try YAML.Decoder().decode(
            Example.self,
            from: """
                &a-different-tag
                extraneousValue: 3
                myCustomAnchorDeclaration: deliver-us-from-evil

                """)
        #expect(decoded == Example(myCustomAnchorDeclaration: "deliver-us-from-evil", extraneousValue: 3))
    }

    // Yams: AnchorTolerancesTests.testAnchorDecoding_undeclaredBehavior_2
    @Test func anchorDecodingUndeclaredBehavior2() throws {
        let decoded = try YAML.Decoder().decode(
            Example.self,
            from: """
                &a-different-tag
                extraneousValue: 3
                myCustomAnchorDeclaration: "deliver us from |()evil"

                """)
        #expect(decoded == Example(myCustomAnchorDeclaration: "deliver us from |()evil", extraneousValue: 3))
    }
}

// MARK: - TagTolerancesTests

@Suite struct YamsTagTolerancesTests {
    struct Example: Codable, Hashable {
        var myCustomTagDeclaration: String
        var extraneousValue: Int
    }

    // Yams: TagTolerancesTests.testTagEncoding_undeclaredBehavior
    @Test func tagEncodingUndeclaredBehavior() throws {
        let value = Example(myCustomTagDeclaration: "I-did-it-myyyyy-way", extraneousValue: 3)
        #expect(
            try YAML.Encoder().encode(value) == """
                myCustomTagDeclaration: I-did-it-myyyyy-way
                extraneousValue: 3

                """)
    }

    // Yams: TagTolerancesTests.testTagEncoding_undeclaredBehavior_7
    // Yams turns a `yamlTag` key into a tag; ours stays a key. The tagged output Yams expects is produced at the node
    // level.
    @Test func tagEncodingUndeclaredBehavior7() throws {
        struct Example: Codable, Hashable {
            var yamlTag: String
            var extraneousValue: Int
        }
        let value = Example(yamlTag: "I-did-it-myyyyy-way", extraneousValue: 3)
        #expect(
            try YAML.Encoder().encode(value) == """
                yamlTag: I-did-it-myyyyy-way
                extraneousValue: 3

                """)

        var node = try YAML.Encoder().encodeNode(["extraneousValue": 3])
        node.tag = "I-did-it-myyyyy-way"
        #expect(
            try YAML.Emitter().emit(node) == """
                !<I-did-it-myyyyy-way>
                extraneousValue: 3

                """)
    }

    // Yams: TagTolerancesTests.testTagEncoding_undeclaredBehavior_4
    // libyaml percent-escapes `|` and `!` in verbatim tags. `!` is a valid URI character in a verbatim tag
    // (YAML 1.2 ns-uri-char), so our emitter leaves it; `|` is escaped as in Yams.
    @Test func tagEncodingUndeclaredBehavior4() throws {
        var node = try YAML.Encoder().encodeNode(["extraneousValue": 3])
        node.tag = "I-did-it-[]-*-|-!-()way"
        let yaml = try YAML.Emitter().emit(node)
        #expect(
            yaml == """
                !<I-did-it-[]-*-%7C-!-()way>
                extraneousValue: 3

                """)
        let reparsed = try #require(try YAML.Document.parse(yaml))
        #expect(reparsed.root.mapping?.count == 1)
        #expect(reparsed.root.tag == YAML.Tag(rawValue: "I-did-it-[]-*-|-!-()way"))
    }

    // Yams: TagTolerancesTests.testTagDecoding_undeclaredBehavior_1
    @Test func tagDecodingUndeclaredBehavior1() {
        #expect(throws: DecodingError.self) {
            try YAML.Decoder().decode(
                Example.self,
                from: """
                    !<a-different-tag>
                    extraneousValue: 3

                    """)
        }
    }

    // Yams: TagTolerancesTests.testTagDecoding_undeclaredBehavior_6
    @Test func tagDecodingUndeclaredBehavior6() throws {
        struct Example: Codable, Hashable {
            var myCustomTagDeclaration: String?
            var extraneousValue: Int
        }
        let decoded = try YAML.Decoder().decode(
            Example.self,
            from: """
                !<a-different-tag>
                extraneousValue: 3

                """)
        #expect(decoded == Example(myCustomTagDeclaration: nil, extraneousValue: 3))
    }

    // Yams: TagTolerancesTests.testTagDecoding_undeclaredBehavior_8
    // Yams decodes the tag into a `yamlTag` key; we have no magic keys: the key is nil, the tag is on the node and
    // on the value.
    @Test func tagDecodingUndeclaredBehavior8() throws {
        struct Example: Codable, Hashable {
            var yamlTag: String?
            var extraneousValue: Int
        }
        let yaml = """
            !<a-different-tag>
            extraneousValue: 3

            """
        #expect(try YAML.Decoder().decode(Example.self, from: yaml) == Example(yamlTag: nil, extraneousValue: 3))
        #expect(try YAML.Decoder().decode(YAML.Node.self, from: yaml).tag == YAML.Tag(rawValue: "a-different-tag"))
        #expect(try YAML.Value(parsing: yaml) == .tagged("a-different-tag", ["extraneousValue": 3]))
    }

    // Yams: TagTolerancesTests.testTagDecoding_undeclaredBehavior_3
    @Test func tagDecodingUndeclaredBehavior3() throws {
        let decoded = try YAML.Decoder().decode(
            Example.self,
            from: """
                !<a-different-tag>
                extraneousValue: 3
                myCustomTagDeclaration: deliver-us-from-evil

                """)
        #expect(decoded == Example(myCustomTagDeclaration: "deliver-us-from-evil", extraneousValue: 3))
    }

    // Yams: TagTolerancesTests.testTagDecoding_undeclaredBehavior_2
    @Test func tagDecodingUndeclaredBehavior2() throws {
        let decoded = try YAML.Decoder().decode(
            Example.self,
            from: """
                !<a-different-tag>
                extraneousValue: 3
                myCustomTagDeclaration: "deliver us from |()evil"

                """)
        #expect(decoded == Example(myCustomTagDeclaration: "deliver us from |()evil", extraneousValue: 3))
    }
}

// MARK: - AliasingStrategyTests
//
// Skipped: AliasingStrategyTests.testRemitAnchor_HashableAliasingStrategy and
// AliasingStrategyTests.testRemitAnchor_StrictCodableAliasingStrategy test the `RedundancyAliasingStrategy` protocol
// (`alias(for:)`/`remit(anchor:)`), an encoder API swift-yaml does not have; aliasing is decided per node by the
// emitter (covered above).

// MARK: - PerformanceTests
//
// Yams measures loading `SourceKitten#289/debug.yaml` (an llbuild manifest) through `load`, `compose` and
// `YAML.Decoder`, in UTF-8 and UTF-16. Ported as correctness tests on a generated manifest of the same shape (no
// Foundation to read the fixture, no timing assertions).

private enum Manifest289 {
    static let spmName = "SourceKittenFramework"
    static let expectedImports = ["/SourceKitten/.build/debug"]
    static let expectedOtherArguments = [
        "-j8", "-D", "SWIFT_PACKAGE", "-Onone", "-g", "-enable-testing",
        "-Xcc", "-fmodule-map-file=/SourceKitten/Packages/Clang_C-1.0.1/module.modulemap",
        "-Xcc", "-fmodule-map-file=/SourceKitten/Packages/SourceKit-1.0.1/module.modulemap",
        "-module-cache-path", "/SourceKitten/.build/debug/ModuleCache",
    ]
    static let expectedSources = (0..<33).map { "/SourceKitten/Source/SourceKittenFramework/File\($0).swift" }
    static let moduleCount = 300

    static func list(_ items: [String]) -> String {
        "[" + items.map { "\"\($0)\"" }.joined(separator: ",") + "]"
    }

    static func command(_ name: String, sources: [String], otherArgs: [String]) -> String {
        """
          "<\(name).module>":
            tool: swift-compiler
            executable: "/usr/bin/swiftc"
            module-name: "\(name)"
            module-output-path: "/SourceKitten/.build/debug/\(name).swiftmodule"
            inputs: []
            outputs: \(list(["<\(name).module>"] + sources.map { $0 + ".o" }))
            import-paths: \(list(expectedImports))
            temps-path: "/SourceKitten/.build/debug/\(name).build"
            objects: \(list(sources.map { $0 + ".o" }))
            other-args: \(list(otherArgs))
            sources: \(list(sources))
            is-library: true
            enable-whole-module-optimization: false

        """
    }

    static let yaml: String = {
        var text = """
            client:
              name: swift-build
            tools: {}
            targets:
              "main": \(list((0..<moduleCount).map { "<Module\($0).module>" }))
            commands:\u{20}

            """
        for index in 0..<moduleCount {
            let name = index == moduleCount / 2 ? spmName : "Module\(index)"
            let sources =
                name == spmName ? expectedSources : (0..<8).map { "/SourceKitten/Packages/\(name)/File\($0).swift" }
            let otherArgs = name == spmName ? expectedOtherArguments : Array(expectedOtherArguments.prefix(6))
            text += command(name, sources: sources, otherArgs: otherArgs)
        }
        return text
    }()

    /// The manifest as UTF-16LE with a byte order mark.
    static let utf16: [UInt8] = {
        var bytes: [UInt8] = [0xFF, 0xFE]
        for unit in yaml.utf16 { bytes += [UInt8(truncatingIfNeeded: unit), UInt8(truncatingIfNeeded: unit >> 8)] }
        return bytes
    }()

    struct Manifest: Decodable {
        let commands: [String: Command]
    }

    struct Command: Decodable {
        let moduleName: String?
        let importPaths: [String]?
        let otherArguments: [String]?
        let sources: [String]?
        enum CodingKeys: String, CodingKey {
            case moduleName = "module-name"
            case importPaths = "import-paths"
            case otherArguments = "other-args"
            case sources
        }
    }
}

@Suite struct YamsPerformanceTests {
    private func checkLoad(_ value: YAML.Value) throws {
        let commands = try #require(value["commands"]?.mappingValue)
        #expect(commands.count == Manifest289.moduleCount)
        let module = try #require(commands.values.first { $0["module-name"]?.stringValue == Manifest289.spmName })
        #expect(module["import-paths"]?.sequenceValue?.compactMap(\.stringValue) == Manifest289.expectedImports)
        #expect(module["other-args"]?.sequenceValue?.compactMap(\.stringValue) == Manifest289.expectedOtherArguments)
        #expect(module["sources"]?.sequenceValue?.compactMap(\.stringValue) == Manifest289.expectedSources)
        #expect(module["is-library"] == true)
    }

    private func checkCompose(_ document: YAML.Document?) throws {
        let commands = try #require(document?.root["commands"]?.mapping)
        #expect(commands.count == Manifest289.moduleCount)
        let module = try #require(commands.first { $0.value["module-name"]?.scalar == Manifest289.spmName }?.value)
        #expect(module["import-paths"]?.sequence?.compactMap(\.scalar) == Manifest289.expectedImports)
        #expect(module["other-args"]?.sequence?.compactMap(\.scalar) == Manifest289.expectedOtherArguments)
        #expect(module["sources"]?.sequence?.compactMap(\.scalar) == Manifest289.expectedSources)
    }

    private func checkDecodable(_ manifest: Manifest289.Manifest) throws {
        #expect(manifest.commands.count == Manifest289.moduleCount)
        let command = try #require(manifest.commands.values.first { $0.moduleName == Manifest289.spmName })
        #expect(command.importPaths == Manifest289.expectedImports)
        #expect(command.otherArguments == Manifest289.expectedOtherArguments)
        #expect(command.sources == Manifest289.expectedSources)
    }

    // Yams: PerformanceTests.testUsingLoadWithUTF8
    @Test func usingLoadWithUTF8() throws {
        try checkLoad(try YAML.Value(parsing: Manifest289.yaml))
    }

    // Yams: PerformanceTests.testUsingLoadWithUTF16
    @Test func usingLoadWithUTF16() throws {
        try checkLoad(try YAML.Value(parsing: Manifest289.utf16.span))
    }

    // Yams: PerformanceTests.testUsingComposeWithUTF8
    @Test func usingComposeWithUTF8() throws {
        try checkCompose(try YAML.Document.parse(Manifest289.yaml))
    }

    // Yams: PerformanceTests.testUsingComposeWithUTF16
    @Test func usingComposeWithUTF16() throws {
        try checkCompose(try YAML.Document.parse(bytes: Manifest289.utf16.span))
    }

    // Yams: PerformanceTests.testUsingSwiftDecodableWithUTF8
    @Test func usingSwiftDecodableWithUTF8() throws {
        try checkDecodable(try YAML.Decoder().decode(Manifest289.Manifest.self, from: Manifest289.yaml))
    }

    // Yams: PerformanceTests.testUsingSwiftDecodableWithUTF16
    @Test func usingSwiftDecodableWithUTF16() throws {
        try checkDecodable(try YAML.Decoder().decode(Manifest289.Manifest.self, from: Manifest289.utf16.span))
    }

    // Emitting the large document and reading it back gives the same value.
    @Test func emitsLargeDocument() throws {
        let value = try YAML.Value(parsing: Manifest289.yaml)
        let emitted = YAML.Emitter().emit(value)
        #expect(try YAML.Value(parsing: emitted) == value)
        let document = try #require(try YAML.Document.parse(Manifest289.yaml))
        #expect(try YAML.Document.parse(try YAML.Emitter().emit(document.root))?.root == document.root)
    }

    // Many aliases of a large anchored node stay within the default alias budget and expand correctly.
    @Test func manyAliases() throws {
        var yaml = "base: &base\n" + (0..<100).map { "  k\($0): v\($0)\n" }.joined() + "copies:\n"
        yaml += (0..<1000).map { _ in "- *base\n" }.joined()
        let value = try YAML.Value(parsing: yaml)
        let copies = try #require(value["copies"]?.sequenceValue)
        #expect(copies.count == 1000)
        #expect(copies.allSatisfy { $0 == value["base"] })
        #expect(value["base"]?.mappingValue?.count == 100)
        // Writing the node back keeps the aliases.
        let node = try #require(try YAML.Document.parse(yaml)).root
        let emitted = try YAML.Emitter().emit(node)
        #expect(emitted == yaml)
    }
}
