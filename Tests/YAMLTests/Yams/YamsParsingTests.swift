// Ported from Yams (https://github.com/jpsim/Yams): Tests/YamsTests/SpecTests.swift, ConstructorTests.swift,
// ResolverTests.swift and StringTests.swift.
//
// Adaptations common to every test:
// - `Yams.load` / `Yams.load_all` / `Yams.compose_all` become `YAML.Value(parsing:)`, `YAML.Value.parseAll` and
//   `YAML.Document.parseAll`; Yams' `Any` results become `YAML.Value` (mapping equality ignores key order).
// - Yams resolves plain scalars with YAML 1.1 rules; swift-yaml defaults to the YAML 1.2 core schema, so tests that
//   rely on 1.1 resolution pass `yaml11` and say so.
// - `Yams.dump` reproduces libyaml's presentation (canonical floats such as `2.78e-1`, single-quoted multi-line
//   strings). swift-yaml's emitter chooses its own presentation, so dumps are checked by reading them back, and
//   compared textually only where the two presentations coincide.
// - Foundation types: `Date` becomes `YAML.Timestamp`, `Data` becomes `!!binary` bytes, `NSNull` becomes `.null`.

import Testing
import YAML

/// The YAML 1.1 resolution Yams uses by default.
private let yaml11 = YAML.Options(schema: .yaml11)

/// `Yams.dump` sorts mapping keys.
private let sortedEmitter = YAML.Emitter(options: .init(sortKeys: true))

/// Emits `value` and reads it back with `options`.
private func reparsed(_ value: YAML.Value, options: YAML.Options = .default) throws -> YAML.Value {
    try YAML.Value(parsing: sortedEmitter.emit(value), options: options)
}

/// Emits `values` as a stream and reads them back with `options`.
private func reparsed(_ values: [YAML.Value], options: YAML.Options = .default) throws -> [YAML.Value] {
    try YAML.Value.parseAll(sortedEmitter.emit(documents: values), options: options)
}

/// Seconds since 1970 of a UTC-offset date, the counterpart of Yams' `timestamp(_:_:_:_:_:_:_:_:)` test helper.
private func epoch(
    _ timeZoneHour: Int, _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0,
    _ second: Int = 0, _ fraction: Double = 0
) -> Double {
    YAML.Timestamp(
        year: year, month: month, day: day, hour: hour, minute: minute, second: second,
        utcOffset: timeZoneHour * 3600
    ).timeIntervalSince1970 + fraction
}

private func isClose(_ timestamp: YAML.Timestamp?, _ expected: Double) -> Bool {
    guard let timestamp else { return false }
    return abs(timestamp.timeIntervalSince1970 - expected) < 1e-6
}

/// An independent base64 decoder (Foundation's `Data(base64Encoded:options: .ignoreUnknownCharacters)`).
private func base64(_ text: String) -> [UInt8] {
    let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)
    var bytes: [UInt8] = []
    var buffer = 0
    var bits = 0
    for byte in text.utf8 {
        guard let index = alphabet.firstIndex(of: byte) else { continue }
        buffer = (buffer << 6) | index
        bits += 6
        if bits >= 8 {
            bits -= 8
            bytes.append(UInt8((buffer >> bits) & 0xFF))
        }
    }
    return bytes
}

// MARK: - SpecTests

@Suite("Yams SpecTests")
struct YamsSpecTests {
    // Yams: SpecTests.testEmptyString
    @Test func emptyString() throws {
        #expect(try YAML.Document.parse("") == nil)
        #expect(try YAML.Value(parsing: "") == .null)
    }

    // Yams: SpecTests.testMultibyteCharacters
    @Test func multibyteCharacters() throws {
        let example = """
            Bulbasaur: フシギダネ
            Charmander: ヒトカゲ
            Squirtle: ゼニガメ

            """
        let object = try YAML.Value(parsing: example)
        #expect(object == ["Bulbasaur": "フシギダネ", "Charmander": "ヒトカゲ", "Squirtle": "ゼニガメ"])
        // `allowUnicode: true` is swift-yaml's default.
        #expect(sortedEmitter.emit(object) == example)
    }

    // Yams: SpecTests.testSpecExample2_1_SequenceOfScalars
    @Test func specExample2_1_SequenceOfScalars() throws {
        let example = """
            - Mark McGwire
            - Sammy Sosa
            - Ken Griffey

            """
        let object = try YAML.Value(parsing: example)
        #expect(object == ["Mark McGwire", "Sammy Sosa", "Ken Griffey"])
        #expect(sortedEmitter.emit(object) == example)
    }

    // Yams: SpecTests.testSpecExample2_2_MappingScalarsToScalars
    @Test func specExample2_2_MappingScalarsToScalars() throws {
        let example = """
            hr:  65    # Home runs
            avg: 0.278 # Batting average
            rbi: 147   # Runs Batted In
            """
        let object = try YAML.Value(parsing: example)
        #expect(object == ["hr": 65, "avg": 0.278, "rbi": 147])
        // Yams dumps libyaml's canonical `avg: 2.78e-1`; swift-yaml writes the shortest form.
        #expect(sortedEmitter.emit(object) == "avg: 0.278\nhr: 65\nrbi: 147\n")
        #expect(try reparsed(object) == object)
    }

    // Yams: SpecTests.testSpecExample2_3_MappingScalarsToSequences
    @Test func specExample2_3_MappingScalarsToSequences() throws {
        let example = """
            american:
              - Boston Red Sox
              - Detroit Tigers
              - New York Yankees
            national:
              - New York Mets
              - Chicago Cubs
              - Atlanta Braves
            """
        let object = try YAML.Value(parsing: example)
        let expected: YAML.Value = [
            "american": ["Boston Red Sox", "Detroit Tigers", "New York Yankees"],
            "national": ["New York Mets", "Chicago Cubs", "Atlanta Braves"],
        ]
        #expect(object == expected)
        let expectedYaml = """
            american:
            - Boston Red Sox
            - Detroit Tigers
            - New York Yankees
            national:
            - New York Mets
            - Chicago Cubs
            - Atlanta Braves

            """
        #expect(sortedEmitter.emit(object) == expectedYaml)
    }

    // Yams: SpecTests.testSpecExample2_4_SequenceOfMappings
    @Test func specExample2_4_SequenceOfMappings() throws {
        let example = """
            -
              name: Mark McGwire
              hr:   65
              avg:  0.278
            -
              name: Sammy Sosa
              hr:   63
              avg:  0.288
            """
        let object = try YAML.Value(parsing: example)
        let expected: YAML.Value = [
            ["name": "Mark McGwire", "hr": 65, "avg": 0.278],
            ["name": "Sammy Sosa", "hr": 63, "avg": 0.288],
        ]
        #expect(object == expected)
        // Yams' expected dump differs only by libyaml's canonical floats (`2.78e-1`).
        let expectedYaml = """
            - avg: 0.278
              hr: 65
              name: Mark McGwire
            - avg: 0.288
              hr: 63
              name: Sammy Sosa

            """
        #expect(sortedEmitter.emit(object) == expectedYaml)
        #expect(try reparsed(object) == object)
    }

    // Yams: SpecTests.testSpecExample2_5_SequenceOfSequences
    @Test func specExample2_5_SequenceOfSequences() throws {
        let example = """
            - [name        , hr, avg  ]
            - [Mark McGwire, 65, 0.278]
            - [Sammy Sosa  , 63, 0.288]
            """
        let object = try YAML.Value(parsing: example)
        let expected: YAML.Value = [
            ["name", "hr", "avg"],
            ["Mark McGwire", 65, 0.278],
            ["Sammy Sosa", 63, 0.288],
        ]
        #expect(object == expected)
        // Yams writes these flow sequences in block style; swift-yaml keeps value collections in its own style.
        #expect(try reparsed(object) == object)
    }

    // Yams: SpecTests.testSpecExample2_6_MappingOfMappings
    @Test func specExample2_6_MappingOfMappings() throws {
        let example = """
            Mark McGwire: {hr: 65, avg: 0.278}
            Sammy Sosa: {
                hr: 63,
                avg: 0.288
              }
            """
        let object = try YAML.Value(parsing: example)
        let expected: YAML.Value = [
            "Mark McGwire": ["hr": 65, "avg": 0.278],
            "Sammy Sosa": ["hr": 63, "avg": 0.288],
        ]
        #expect(object == expected)
        let expectedYaml = """
            Mark McGwire:
              avg: 0.278
              hr: 65
            Sammy Sosa:
              avg: 0.288
              hr: 63

            """
        #expect(sortedEmitter.emit(object) == expectedYaml)
        #expect(try reparsed(object) == object)
    }

    // Yams: SpecTests.testSpecExample2_7_TwoDocumentsInAStream
    @Test func specExample2_7_TwoDocumentsInAStream() throws {
        let example = """
            # Ranking of 1998 home runs
            ---
            - Mark McGwire
            - Sammy Sosa
            - Ken Griffey

            # Team ranking
            ---
            - Chicago Cubs
            - St Louis Cardinals
            """
        let objects = try YAML.Value.parseAll(example)
        let expected: YAML.Value = [
            ["Mark McGwire", "Sammy Sosa", "Ken Griffey"],
            ["Chicago Cubs", "St Louis Cardinals"],
        ]
        #expect(.sequence(objects) == expected)
        let expectedYaml = """
            - Mark McGwire
            - Sammy Sosa
            - Ken Griffey
            ---
            - Chicago Cubs
            - St Louis Cardinals

            """
        #expect(sortedEmitter.emit(documents: objects) == expectedYaml)
    }

    // Yams: SpecTests.testSpecExample2_8_PlayByPlayFeedFromAGame
    @Test func specExample2_8_PlayByPlayFeedFromAGame() throws {
        let example = """
            ---
            time: 20:03:20
            player: Sammy Sosa
            action: strike (miss)
            ...
            ---
            time: 20:03:47
            player: Sammy Sosa
            action: grand slam
            ...
            """
        // YAML 1.1: `20:03:20` is a sexagesimal integer (a string in the 1.2 core schema).
        let objects = try YAML.Value.parseAll(example, options: yaml11)
        let expected: YAML.Value = [
            ["time": 72200, "player": "Sammy Sosa", "action": "strike (miss)"],
            ["time": 72227, "player": "Sammy Sosa", "action": "grand slam"],
        ]
        #expect(.sequence(objects) == expected)
        let expectedYaml = """
            action: strike (miss)
            player: Sammy Sosa
            time: 72200
            ---
            action: grand slam
            player: Sammy Sosa
            time: 72227

            """
        #expect(sortedEmitter.emit(documents: objects) == expectedYaml)
        // In the core schema the times stay strings.
        #expect(try YAML.Value.parseAll(example)[0]["time"] == "20:03:20")
    }

    // Yams: SpecTests.testSpecExample2_9_SingleDocumentWithTwoComments
    @Test func specExample2_9_SingleDocumentWithTwoComments() throws {
        let example = """
            ---
            hr: # 1998 hr ranking
              - Mark McGwire
              - Sammy Sosa
            rbi:
              # 1998 rbi ranking
              - Sammy Sosa
              - Ken Griffey
            """
        let object = try YAML.Value(parsing: example)
        #expect(object == ["hr": ["Mark McGwire", "Sammy Sosa"], "rbi": ["Sammy Sosa", "Ken Griffey"]])
        let expectedYaml = """
            hr:
            - Mark McGwire
            - Sammy Sosa
            rbi:
            - Sammy Sosa
            - Ken Griffey

            """
        #expect(sortedEmitter.emit(object) == expectedYaml)
    }

    // Yams: SpecTests.testSpecExample2_10_NodeForSammySosaAppearsTwiceInThisDocument
    @Test func specExample2_10_NodeForSammySosaAppearsTwiceInThisDocument() throws {
        let example = """
            ---
            hr:
              - Mark McGwire
              # Following node labeled SS
              - &SS Sammy Sosa
            rbi:
              - *SS # Subsequent occurrence
              - Ken Griffey
            """
        let object = try YAML.Value(parsing: example)
        #expect(object == ["hr": ["Mark McGwire", "Sammy Sosa"], "rbi": ["Sammy Sosa", "Ken Griffey"]])
        let expectedYaml = """
            hr:
            - Mark McGwire
            - Sammy Sosa
            rbi:
            - Sammy Sosa
            - Ken Griffey

            """
        #expect(sortedEmitter.emit(object) == expectedYaml)
    }

    // Yams: SpecTests.testSpecExample2_11_MappingBetweenSequences
    // The Yams test body is commented out ("TODO: YAML supports keys other than string on mapping"); swift-yaml
    // supports collection keys, so the example is checked here.
    @Test func specExample2_11_MappingBetweenSequences() throws {
        let example = """
            ? - Detroit Tigers
              - Chicago cubs
            :
              - 2001-07-23

            ? [ New York Yankees,
                Atlanta Braves ]
            : [ 2001-07-02, 2001-08-12,
                2001-08-14 ]
            """
        let object = try YAML.Value(parsing: example)
        let expected: YAML.Value = [
            ["Detroit Tigers", "Chicago cubs"]: ["2001-07-23"],
            ["New York Yankees", "Atlanta Braves"]: ["2001-07-02", "2001-08-12", "2001-08-14"],
        ]
        #expect(object == expected)
        #expect(try reparsed(object) == object)
    }

    // Yams: SpecTests.testSpecExample2_12_CompactNestedMapping
    @Test func specExample2_12_CompactNestedMapping() throws {
        let example = """
            ---
            # Products purchased
            - item    : Super Hoop
              quantity: 1
            - item    : Basketball
              quantity: 4
            - item    : Big Shoes
              quantity: 1
            """
        let object = try YAML.Value(parsing: example)
        let expected: YAML.Value = [
            ["item": "Super Hoop", "quantity": 1],
            ["item": "Basketball", "quantity": 4],
            ["item": "Big Shoes", "quantity": 1],
        ]
        #expect(object == expected)
        let expectedYaml = """
            - item: Super Hoop
              quantity: 1
            - item: Basketball
              quantity: 4
            - item: Big Shoes
              quantity: 1

            """
        #expect(sortedEmitter.emit(object) == expectedYaml)
    }

    // Yams: SpecTests.testSpecExample2_13_Inliterals_NewlinesArePreserved
    @Test func specExample2_13_InLiterals_NewlinesArePreserved() throws {
        let example = """
            # ASCII Art
            --- |
              \\//||\\/||
              // ||  ||__
            """
        let object = try YAML.Value(parsing: example)
        let expected = """
            \\//||\\/||
            // ||  ||__
            """
        // The document ends without a line break, so clip chomping has no final line break to keep (YAML 1.2
        // b-chomped-last: `b-as-line-feed | <end-of-input>`).
        #expect(object == .string(expected))
        // libyaml picks single quotes for multi-line strings; swift-yaml picks a literal block scalar.
        #expect(try reparsed(object) == object)
    }

    // Yams: SpecTests.testSpecExample2_14_InTheFoldedScalars_NewlinesBecomeSpaces
    @Test func specExample2_14_InTheFoldedScalars_NewlinesBecomeSpaces() throws {
        let example = """
            --- >
              Mark McGwire's
              year was crippled
              by a knee injury.
            """
        let object = try YAML.Value(parsing: example)
        #expect(object == "Mark McGwire's year was crippled by a knee injury.")
        #expect(sortedEmitter.emit(object) == "Mark McGwire's year was crippled by a knee injury.\n")
        #expect(try reparsed(object) == object)
    }

    // Yams: SpecTests.testSpecExample2_15_InTheFoldedScalars_NewlinesBecomeSpaces
    @Test func specExample2_15_InTheFoldedScalars_NewlinesBecomeSpaces() throws {
        let example = """
            >
             Sammy Sosa completed another
             fine season with great stats.

               63 Home Runs
               0.288 Batting Average

             What a year!
            """
        let object = try YAML.Value(parsing: example)
        let expected = """
            Sammy Sosa completed another fine season with great stats.

              63 Home Runs
              0.288 Batting Average

            What a year!
            """
        #expect(object == .string(expected))
        #expect(try reparsed(object) == object)
    }

    // Yams: SpecTests.testSpecExample2_16_IndentationDeterminesScope
    @Test func specExample2_16_IndentationDeterminesScope() throws {
        let example = """
            name: Mark McGwire
            accomplishment: >
              Mark set a major league
              home run record in 1998.
            stats: |
              65 Home Runs
              0.278 Batting Average
            """
        let object = try YAML.Value(parsing: example)
        let expected: YAML.Value = [
            "name": "Mark McGwire",
            "accomplishment": "Mark set a major league home run record in 1998.\n",
            "stats": "65 Home Runs\n0.278 Batting Average",
        ]
        #expect(object == expected)
        #expect(try reparsed(object) == object)
    }

    // Yams: SpecTests.testSpecExample2_17_QuotedScalars
    @Test func specExample2_17_QuotedScalars() throws {
        let example = """
            unicode: \"Sosa did fine.\\u263A\"
            control: \"\\b1998\\t1999\\t2000\\n\"
            hex esc: \"\\x0d\\x0a is \\r\\n\"

            single: '\"Howdy!\" he cried.'
            quoted: ' # Not a ''comment''.'
            tie-fighter: '|\\-*-/|'
            """
        let object = try YAML.Value(parsing: example)
        let expected: YAML.Value = [
            "unicode": "Sosa did fine.\u{263A}",
            "control": "\u{8}1998\t1999\t2000\n",
            "hex esc": "\u{0d}\u{0a} is \r\n",
            "single": "\"Howdy!\" he cried.",
            "quoted": " # Not a 'comment'.",
            "tie-fighter": "|\\-*-/|",
        ]
        #expect(object == expected)
        #expect(try reparsed(object) == object)
    }

    // Yams: SpecTests.testSpecExample2_18_MultiLineFlowScalars
    @Test func specExample2_18_MultiLineFlowScalars() throws {
        // Yams' Swift literal turns the spec's `\n` escape into a real line break, leaving the closing quote alone at
        // column 0. libyaml accepts that, but YAML 1.2 requires continuation lines of a flow scalar inside a block
        // mapping to be indented (s-flow-line-prefix; yaml-test-suite QB6E), so swift-yaml rejects it.
        let yamsExample = """
            plain:
              This unquoted scalar
              spans many lines.

            quoted: \"So does this
              quoted scalar.\n\"

            """
        #expect(throws: YAML.Error.self) { try YAML.Value(parsing: yamsExample) }
        // The same text with the closing line indented reads as Yams reads it.
        let example = """
            plain:
              This unquoted scalar
              spans many lines.

            quoted: \"So does this
              quoted scalar.\n \"

            """
        let object = try YAML.Value(parsing: example)
        let expected: YAML.Value = [
            "plain": "This unquoted scalar spans many lines.",
            "quoted": "So does this quoted scalar. ",
        ]
        // The spec's own example 2.18, with the `\n` escape.
        #expect(
            try YAML.Value(parsing: "quoted: \"So does this\n  quoted scalar.\\n\"\n")
                == ["quoted": "So does this quoted scalar.\n"])
        #expect(object == expected)
        let expectedYaml = """
            plain: This unquoted scalar spans many lines.
            quoted: 'So does this quoted scalar. '

            """
        #expect(sortedEmitter.emit(object) == expectedYaml)
    }

    // Yams: SpecTests.testSpecExample2_19_Integers
    @Test func specExample2_19_Integers() throws {
        let example = """
            canonical: 12345
            decimal: +12345
            octal: 0o14
            hexadecimal: 0xC
            """
        let object = try YAML.Value(parsing: example)
        #expect(object == ["canonical": 12345, "decimal": 12345, "octal": 0o14, "hexadecimal": 0xC])
        let expectedYaml = """
            canonical: 12345
            decimal: 12345
            hexadecimal: 12
            octal: 12

            """
        #expect(sortedEmitter.emit(object) == expectedYaml)
    }

    // Yams: SpecTests.testSpecExample2_20_FloatingPoint
    @Test func specExample2_20_FloatingPoint() throws {
        let example = """
            canonical: 1.23015e+3
            exponential: 12.3015e+02
            fixed: 1230.15
            negative infinity: -.inf
            not a number: .NaN
            """
        let object = try YAML.Value(parsing: example)
        let expected: YAML.Value = [
            "canonical": 1.23015e+3,
            "exponential": 12.3015e+02,
            "fixed": 1230.15,
            "negative infinity": .double(-.infinity),
            "not a number": .double(.nan),
        ]
        #expect(object == expected)
        // Yams dumps `1.23015e+3` for the three numbers; swift-yaml writes `1230.15`.
        let emitted = sortedEmitter.emit(object)
        #expect(emitted.contains("negative infinity: -.inf\n"))
        #expect(emitted.contains("not a number: .nan\n"))
        #expect(try reparsed(object) == object)
    }

    // Yams: SpecTests.testSpecExample2_23_VariousExplicitTags
    @Test func specExample2_23_VariousExplicitTags() throws {
        let example = """
            ---
            not-date: !!str 2002-04-28

            picture: !!binary |
             R0lGODlhDAAMAIQAAP//9/X
             17unp5WZmZgAAAOfn515eXv
             Pz7Y6OjuDg4J+fn5OTk6enp
             56enmleECcgggoBADs=

            application specific tag: !something |
             The semantics of the tag
             above may be different for
             different documents.

            """
        let object = try YAML.Value(parsing: example)
        #expect(object["not-date"] == "2002-04-28")
        let picture = base64(
            "R0lGODlhDAAMAIQAAP//9/X17unp5WZmZgAAAOfn515eXvPz7Y6OjuDg4J+fn5OTk6enp56enmleECcgggoBADs=")
        #expect(object["picture"]?.binaryValue == picture)
        // Yams drops unknown tags; swift-yaml keeps them around the value.
        let specific = "The semantics of the tag\nabove may be different for\ndifferent documents.\n"
        #expect(object["application specific tag"] == .tagged("!something", .string(specific)))
        #expect(object["application specific tag"]?.stringValue == specific)
        #expect(object.mappingValue?.count == 3)

        let roundTripped = try reparsed(object)
        #expect(roundTripped == object)
        #expect(roundTripped["picture"]?.binaryValue == picture)
    }

    // Yams: SpecTests.testSpecExample2_27_Invoice
    @Test func specExample2_27_Invoice() throws {
        let example = """
            --- !<tag:clarkevans.com,2002:invoice>
            invoice: 34843
            date   : 2001-01-23
            bill-to: &id001
                given  : Chris
                family : Dumars
                address:
                    lines: |
                        458 Walkman Dr.
                        Suite #292
                    city    : Royal Oak
                    state   : MI
                    postal  : 48046
            ship-to: *id001
            product:
                - sku         : BL394D
                  quantity    : 4
                  description : Basketball
                  price       : 450.00
                - sku         : BL4438H
                  quantity    : 1
                  description : Super Hoop
                  price       : 2392.00
            tax  : 251.42
            total: 4443.52
            comments:
                Late afternoon is best.
                Backup contact is Nancy
                Billsmer @ 338-4338.
            """
        // YAML 1.1: `2001-01-23` is an implicit timestamp.
        let object = try YAML.Value(parsing: example, options: yaml11)
        // Yams drops the root's global tag; swift-yaml keeps it.
        #expect(object.tag == YAML.Tag(rawValue: "tag:clarkevans.com,2002:invoice"))
        let billTo: YAML.Value = [
            "given": "Chris",
            "family": "Dumars",
            "address": [
                "lines": "458 Walkman Dr.\nSuite #292\n",
                "city": "Royal Oak",
                "state": "MI",
                "postal": 48046,
            ],
        ]
        let expected: YAML.Value = [
            "invoice": 34843,
            "date": .timestamp(YAML.Timestamp(year: 2001, month: 1, day: 23)),
            "bill-to": billTo,
            "ship-to": billTo,
            "product": [
                ["sku": "BL394D", "quantity": 4, "description": "Basketball", "price": 450.0],
                ["sku": "BL4438H", "quantity": 1, "description": "Super Hoop", "price": 2392.0],
            ],
            "tax": 251.42,
            "total": 4443.52,
            "comments": "Late afternoon is best. Backup contact is Nancy Billsmer @ 338-4338.",
        ]
        #expect(object.untagged == expected)
        #expect(object["date"]?.timestampValue == YAML.Timestamp(year: 2001, month: 1, day: 23))
        #expect(isClose(object["date"]?.timestampValue, epoch(0, 2001, 1, 23)))

        #expect(try reparsed(object, options: yaml11) == object)
        #expect(try reparsed(object) == object)
    }

    // Yams: SpecTests.testSpecExample2_28_LogFile
    @Test func specExample2_28_LogFile() throws {
        let example = """
            ---
            Time: 2001-11-23 15:01:42 -5
            User: ed
            Warning:
              This is an error message
              for the log file
            ---
            Time: 2001-11-23 15:02:31 -5
            User: ed
            Warning:
              A slightly different error
              message.
            ---
            Date: 2001-11-23 15:03:17 -5
            User: ed
            Fatal:
              Unknown variable \"bar\"
            Stack:
              - file: TopClass.py
                line: 23
                code: |
                  x = MoreObject(\"345\\n\")
              - file: MoreClass.py
                line: 58
                code: |-
                  foo = bar

            """
        // YAML 1.1: the times are implicit timestamps.
        let objects = try YAML.Value.parseAll(example, options: yaml11)
        try #require(objects.count == 3)
        #expect(isClose(objects[0]["Time"]?.timestampValue, epoch(-5, 2001, 11, 23, 15, 1, 42)))
        #expect(isClose(objects[1]["Time"]?.timestampValue, epoch(-5, 2001, 11, 23, 15, 2, 31)))
        #expect(isClose(objects[2]["Date"]?.timestampValue, epoch(-5, 2001, 11, 23, 15, 3, 17)))

        func withoutTimes(_ value: YAML.Value) -> YAML.Value {
            var mapping = value.mappingValue ?? [:]
            mapping[.string("Time")] = nil
            mapping[.string("Date")] = nil
            return .mapping(mapping)
        }
        #expect(withoutTimes(objects[0]) == ["User": "ed", "Warning": "This is an error message for the log file"])
        #expect(withoutTimes(objects[1]) == ["User": "ed", "Warning": "A slightly different error message."])
        let expected: YAML.Value = [
            "User": "ed",
            "Fatal": "Unknown variable \"bar\"",
            "Stack": [
                ["file": "TopClass.py", "line": 23, "code": "x = MoreObject(\"345\\n\")\n"],
                ["file": "MoreClass.py", "line": 58, "code": "foo = bar"],
            ],
        ]
        #expect(withoutTimes(objects[2]) == expected)

        let roundTripped = try reparsed(objects, options: yaml11)
        #expect(roundTripped == objects)
        #expect(isClose(roundTripped[0]["Time"]?.timestampValue, epoch(-5, 2001, 11, 23, 15, 1, 42)))
    }
}

// MARK: - ConstructorTests

// Skipped (Yams-API only): ConstructorTests.testNSMutableMap and testMutableSeq construct Foundation
// NSMutableDictionary/NSMutableArray through a custom `Constructor`, which swift-yaml has no counterpart for.
@Suite("Yams ConstructorTests")
struct YamsConstructorTests {
    // Samples come from PyYAML.

    private static let mapExample = """
        # Unordered set of key: value pairs.
        Block style: !!map
          Clark : Evans
          Brian : Ingerson
          Oren  : Ben-Kiki
        Flow style: !!map { Clark: Evans, Brian: Ingerson, Oren: Ben-Kiki }

        """
    private static let seqExample = """
        # Ordered sequence of nodes
        Block style: !!seq
        - Mercury   # Rotates - no light/dark sides.
        - Venus     # Deadliest. Aptly named.
        - Earth     # Mostly dirt.
        - Mars      # Seems empty.
        - Jupiter   # The king.
        - Saturn    # Pretty.
        - Uranus    # Where the sun hardly shines.
        - Neptune   # Boring. No rings.
        - Pluto     # You call this a planet?
        Flow style: !!seq [ Mercury, Venus, Earth, Mars,      # Rocks
                            Jupiter, Saturn, Uranus, Neptune, # Gas
                            Pluto ]                           # Overrated

        """

    // Yams: ConstructorTests.testBinary
    @Test func binary() throws {
        let example = """
            canonical: !!binary \"\\
             R0lGODlhDAAMAIQAAP//9/X17unp5WZmZgAAAOfn515eXvPz7Y6OjuDg4J+fn5\\
             OTk6enp56enmlpaWNjY6Ojo4SEhP/++f/++f/++f/++f/++f/++f/++f/++f/+\\
             +f/++f/++f/++f/++f/++SH+Dk1hZGUgd2l0aCBHSU1QACwAAAAADAAMAAAFLC\\
             AgjoEwnuNAFOhpEMTRiggcz4BNJHrv/zCFcLiwMWYNG84BwwEeECcgggoBADs=\"
            generic: !!binary |
             R0lGODlhDAAMAIQAAP//9/X17unp5WZmZgAAAOfn515eXvPz7Y6OjuDg4J+fn5
             OTk6enp56enmlpaWNjY6Ojo4SEhP/++f/++f/++f/++f/++f/++f/++f/++f/+
             +f/++f/++f/++f/++f/++SH+Dk1hZGUgd2l0aCBHSU1QACwAAAAADAAMAAAFLC
             AgjoEwnuNAFOhpEMTRiggcz4BNJHrv/zCFcLiwMWYNG84BwwEeECcgggoBADs=
            description:
             The binary value above is a tiny arrow encoded as a gif image.

            """
        let objects = try YAML.Value(parsing: example)
        let data = base64(
            """
            R0lGODlhDAAMAIQAAP//9/X17unp5WZmZgAAAOfn515eXvPz7Y6OjuDg4J+fn5\
            OTk6enp56enmlpaWNjY6Ojo4SEhP/++f/++f/++f/++f/++f/++f/++f/++f/+\
            +f/++f/++f/++f/++f/++SH+Dk1hZGUgd2l0aCBHSU1QACwAAAAADAAMAAAFLC\
            AgjoEwnuNAFOhpEMTRiggcz4BNJHrv/zCFcLiwMWYNG84BwwEeECcgggoBADs=
            """)
        #expect(data.count == 185)
        #expect(objects["canonical"]?.binaryValue == data)
        #expect(objects["generic"]?.binaryValue == data)
        #expect(objects["description"] == "The binary value above is a tiny arrow encoded as a gif image.")
        #expect(objects.mappingValue?.count == 3)
    }

    // Yams: ConstructorTests.testBool
    @Test func bool() throws {
        let example = """
            canonical: yes
            answer: NO
            logical: True
            option: on
            but:
                y: is a string
                n: is a string

            """
        // YAML 1.1: `yes`/`NO`/`on` are booleans (strings in the 1.2 core schema).
        let objects = try YAML.Value(parsing: example, options: yaml11)
        let expected: YAML.Value = [
            "canonical": true,
            "answer": false,
            "logical": true,
            "option": true,
            "but": ["y": "is a string", "n": "is a string"],
        ]
        #expect(objects == expected)
        let expectedCore: YAML.Value = [
            "canonical": "yes",
            "answer": "NO",
            "logical": true,
            "option": "on",
            "but": ["y": "is a string", "n": "is a string"],
        ]
        #expect(try YAML.Value(parsing: example) == expectedCore)
    }

    // Yams: ConstructorTests.testFloat
    @Test func float() throws {
        let example = """
            canonical: 6.8523015e+5
            exponential: 685.230_15e+03
            fixed: 685_230.15
            sexagesimal: 190:20:30.15
            negative infinity: -.inf
            not a number: .NaN

            """
        // YAML 1.1: `_` separators and sexagesimal floats.
        let objects = try YAML.Value(parsing: example, options: yaml11)
        let expected: YAML.Value = [
            "canonical": 685230.15,
            "exponential": 685230.15,
            "fixed": 685230.15,
            "sexagesimal": 685230.15,
            "negative infinity": .double(-.infinity),
            "not a number": .double(.nan),
        ]
        #expect(objects == expected)
    }

    // Yams: ConstructorTests.testInt
    @Test func int() throws {
        let example = """
            canonical: 685230
            decimal: +685_230
            octal: 02472256
            hexadecimal: 0x_0A_74_AE
            binary: 0b1010_0111_0100_1010_1110
            sexagesimal: 190:20:30
            negativeCanonical: -685230
            negativeDecimal: -685_230
            negativeOctal: -02472256
            negativeHexadecimal: -0x_0A_74_AE
            negativeBinary: -0b1010_0111_0100_1010_1110
            negativeSexagesimal: -190:20:30
            canonicalMin: -9223372036854775808
            canonicalMax: 9223372036854775807

            """
        // YAML 1.1: `_` separators, `0`-prefixed octal, `0b` binary and sexagesimal integers.
        let objects = try YAML.Value(parsing: example, options: yaml11)
        let expected: YAML.Value = [
            "canonical": 685230,
            "decimal": 685230,
            "octal": 685230,
            "hexadecimal": 685230,
            "binary": 685230,
            "sexagesimal": 685230,
            "negativeCanonical": -685230,
            "negativeDecimal": -685230,
            "negativeOctal": -685230,
            "negativeHexadecimal": -685230,
            "negativeBinary": -685230,
            "negativeSexagesimal": -685230,
            "canonicalMin": .int(.min),
            "canonicalMax": .int(.max),
        ]
        #expect(objects == expected)
    }

    // Yams: ConstructorTests.testMap
    @Test func map() throws {
        let objects = try YAML.Value(parsing: Self.mapExample)
        let expected: YAML.Value = [
            "Block style": ["Clark": "Evans", "Brian": "Ingerson", "Oren": "Ben-Kiki"],
            "Flow style": ["Clark": "Evans", "Brian": "Ingerson", "Oren": "Ben-Kiki"],
        ]
        #expect(objects == expected)
    }

    // Yams: ConstructorTests.testMerge
    @Test func merge() throws {
        let example = """
            ---
            - &CENTER { x: 1, 'y': 2 }
            - &LEFT { x: 0, 'y': 2 }
            - &BIG { r: 10 }
            - &SMALL { r: 1 }

            # All the following maps are equal:

            - # Explicit keys
              x: 1
              'y': 2
              r: 10
              label: center/big

            - # Merge one map
              << : *CENTER
              r: 10
              label: center/big

            - # Merge multiple maps
              << : [ *CENTER, *BIG ]
              label: center/big

            - # Override
              << : [ *BIG, *LEFT, *SMALL ]
              x: 1
              label: center/big

            """
        let objects = try YAML.Value(parsing: example)
        let center: YAML.Value = ["x": 1, "y": 2, "r": 10, "label": "center/big"]
        #expect(objects == [["x": 1, "y": 2], ["x": 0, "y": 2], ["r": 10], ["r": 1], center, center, center, center])
    }

    // Yams: ConstructorTests.testNull
    @Test func null() throws {
        let example = """
            # A document may be null.
            ---
            ---
            # This mapping has four keys,
            # one has a value.
            empty:
            canonical: ~
            english: null
            ~: null key
            ---
            # This sequence has seven
            # entries, four have values.
            sparse:
              - ~
              - 2nd entry
              -
              - 4th entry
              - Null
              - 'null'
              - ''

            """
        let objects = try YAML.Value.parseAll(example)
        // Yams reads the `~` key as the string "~" ("null key is not supported yet"); swift-yaml supports null keys.
        let expected: YAML.Value = [
            nil,
            ["empty": nil, "canonical": nil, "english": nil, nil: "null key"],
            ["sparse": [nil, "2nd entry", nil, "4th entry", nil, "null", ""]],
        ]
        #expect(.sequence(objects) == expected)
    }

    // Yams: ConstructorTests.testOmap
    @Test func omap() throws {
        let example = """
            # Explicitly typed ordered map (dictionary).
            Bestiary: !!omap
              - aardvark: African pig-like ant eater. Ugly.
              - anteater: South-American ant eater. Two species.
              - anaconda: South-American constrictor snake. Scaly.
              # Etc.
            # Flow style
            Numbers: !!omap [ one: 1, two: 2, three : 3 ]

            """
        let objects = try YAML.Value(parsing: example)
        // Yams builds `[(Any, Any)]`; swift-yaml keeps the `!!omap` sequence of single-pair mappings.
        let expected: YAML.Value = [
            "Bestiary": .tagged(
                .omap,
                [
                    ["aardvark": "African pig-like ant eater. Ugly."],
                    ["anteater": "South-American ant eater. Two species."],
                    ["anaconda": "South-American constrictor snake. Scaly."],
                ]),
            "Numbers": .tagged(.omap, [["one": 1], ["two": 2], ["three": 3]]),
        ]
        #expect(objects == expected)
    }

    // Yams: ConstructorTests.testPairs
    @Test func pairs() throws {
        let example = """
            # Explicitly typed pairs.
            Block tasks: !!pairs
              - meeting: with team.
              - meeting: with boss.
              - break: lunch.
              - meeting: with client.
            Flow tasks: !!pairs [ meeting: with team, meeting: with boss ]

            """
        let objects = try YAML.Value(parsing: example)
        let expected: YAML.Value = [
            "Block tasks": .tagged(
                .pairs,
                [
                    ["meeting": "with team."],
                    ["meeting": "with boss."],
                    ["break": "lunch."],
                    ["meeting": "with client."],
                ]),
            "Flow tasks": .tagged(.pairs, [["meeting": "with team"], ["meeting": "with boss"]]),
        ]
        #expect(objects == expected)
    }

    // Yams: ConstructorTests.testQuotationMark
    @Test func quotationMark() throws {
        let example = """
            plain: 10.10
            single quote: '10.10'
            double quote: "10.10"
            literal: |
              10.10
            literal single quote: |
              '10.10'
            literal double quote: |
              "10.10"
            folded: >
              10.10
            folded single quote: >
              '10.10'
            folded double quote: >
              "10.10"
            empty:
            single quoted empty: ''
            double quoted empty: ""
            literal empty: |
            literal single quoted empty: |
              ''
            literal double quoted empty: |
              ""
            folded empty: >

            folded single quoted empty: >
              ''
            folded double quoted empty: >
              ""

            """
        let objects = try YAML.Value(parsing: example)
        let expected: YAML.Value = [
            "plain": 10.10,
            "single quote": "10.10",
            "double quote": "10.10",
            "literal": "10.10\n",
            "literal single quote": "'10.10'\n",
            "literal double quote": "\"10.10\"\n",
            "folded": "10.10\n",
            "folded single quote": "'10.10'\n",
            "folded double quote": "\"10.10\"\n",
            "empty": nil,
            "single quoted empty": "",
            "double quoted empty": "",
            "literal empty": "",
            "literal single quoted empty": "''\n",
            "literal double quoted empty": "\"\"\n",
            "folded empty": "",
            "folded single quoted empty": "''\n",
            "folded double quoted empty": "\"\"\n",
        ]
        #expect(objects == expected)
    }

    // Yams: ConstructorTests.testSet
    @Test func set() throws {
        let example = """
            # Explicitly typed set.
            baseball players: !!set
              ? Mark McGwire
              ? Sammy Sosa
              ? Ken Griffey
            # Flow style
            baseball teams: !!set { Boston Red Sox, Detroit Tigers, New York Yankees }

            """
        let objects = try YAML.Value(parsing: example)
        // Yams builds `Set<AnyHashable>`; swift-yaml keeps the `!!set` mapping of keys to null.
        let expected: YAML.Value = [
            "baseball players": .tagged(.set, ["Mark McGwire": nil, "Sammy Sosa": nil, "Ken Griffey": nil]),
            "baseball teams": .tagged(
                .set, ["Boston Red Sox": nil, "Detroit Tigers": nil, "New York Yankees": nil]),
        ]
        #expect(objects == expected)
        #expect(
            Set(objects["baseball players"]?.mappingValue?.keys ?? [])
                == ["Mark McGwire", "Sammy Sosa", "Ken Griffey"])
    }

    // Yams: ConstructorTests.testSeq
    @Test func seq() throws {
        let objects = try YAML.Value(parsing: Self.seqExample)
        let planets: YAML.Value = [
            "Mercury", "Venus", "Earth", "Mars", "Jupiter", "Saturn", "Uranus", "Neptune", "Pluto",
        ]
        #expect(objects == ["Block style": planets, "Flow style": planets])
    }

    // Yams: ConstructorTests.testTimestamp
    @Test func timestamp() throws {
        let example = """
            canonical:        2001-12-15T02:59:43.1Z
            valid iso8601:    2001-12-14t21:59:43.10-05:00
            space separated:  2001-12-14 21:59:43.10 -5
            no time zone (Z): 2001-12-15 2:59:43.10
            date (00:00:00Z): 2002-12-14

            """
        // YAML 1.1: implicit timestamps (strings in the 1.2 core schema).
        let objects = try YAML.Value(parsing: example, options: yaml11)
        #expect(isClose(objects["canonical"]?.timestampValue, epoch(0, 2001, 12, 15, 2, 59, 43, 0.1)))
        #expect(isClose(objects["valid iso8601"]?.timestampValue, epoch(-5, 2001, 12, 14, 21, 59, 43, 0.1)))
        #expect(isClose(objects["space separated"]?.timestampValue, epoch(-5, 2001, 12, 14, 21, 59, 43, 0.1)))
        #expect(isClose(objects["no time zone (Z)"]?.timestampValue, epoch(0, 2001, 12, 15, 2, 59, 43, 0.1)))
        #expect(isClose(objects["date (00:00:00Z)"]?.timestampValue, epoch(0, 2002, 12, 14)))
        #expect(objects.mappingValue?.count == 5)
        #expect(try YAML.Value(parsing: example)["date (00:00:00Z)"] == "2002-12-14")
    }

    // Yams: ConstructorTests.testTimestampWithNanosecond
    @Test func timestampWithNanosecond() throws {
        let example = "nanosecond: 2001-12-15T02:59:43.123456789Z\n"
        // YAML 1.1: implicit timestamps.
        let objects = try YAML.Value(parsing: example, options: yaml11)
        let timestamp = objects["nanosecond"]?.timestampValue
        #expect(timestamp?.nanosecond == 123_456_789)
        #expect(isClose(timestamp, epoch(0, 2001, 12, 15, 2, 59, 43, 0.123456789)))
    }

    // Yams: ConstructorTests.testValue
    @Test func value() throws {
        let example = """
            ---     # Old schema
            link with:
              - library1.dll
              - library2.dll
            ---     # New schema
            link with:
              - = : library1.dll
                version: 1.2
              - = : library2.dll
                version: 2.3

            """
        // YAML 1.1: `=` is the value key type.
        let nodes = try YAML.Document.parseAll(example, options: yaml11).map(\.root)
        try #require(nodes.count == 2)
        #expect(nodes[0]["link with"]?.sequence?.compactMap(\.scalar) == ["library1.dll", "library2.dll"])
        let first = try #require(nodes[1]["link with"]?[0])
        let second = try #require(nodes[1]["link with"]?[1])
        #expect(first.mapping?.first?.key.tag == .value)
        #expect(first["="]?.scalar == "library1.dll")
        #expect(first["version"]?.scalar == "1.2")
        #expect(second["="]?.scalar == "library2.dll")
        #expect(second["version"]?.scalar == "2.3")
        // Skipped: Yams' `Node.string` returning the `=` entry of a mapping is Yams-API only.

        let values = try YAML.Value.parseAll(example, options: yaml11)
        let expected: YAML.Value = [
            ["link with": ["library1.dll", "library2.dll"]],
            ["link with": [["=": "library1.dll", "version": 1.2], ["=": "library2.dll", "version": 2.3]]],
        ]
        #expect(.sequence(values) == expected)
    }

    // Yams: ConstructorTests.testStrictParsingSexagesimal (`Int.construct` / `Double.construct` become YAML 1.1
    // resolution of plain scalars and explicit `!!int` / `!!float` tags).
    @Test func strictParsingSexagesimal() throws {
        #expect(try YAML.Value(parsing: "12:34:56", options: yaml11) == 45296)
        #expect(try YAML.Value(parsing: "12:34:56.789", options: yaml11) == 45296.789)
        #expect(try YAML.Value(parsing: "!!int 12:34:56", options: yaml11) == 45296)
        #expect(try YAML.Value(parsing: "!!float 12:34:56.789", options: yaml11) == 45296.789)
        #expect(try YAML.Value(parsing: "http://example.com", options: yaml11) == "http://example.com")
        #expect(throws: YAML.Error.self) { try YAML.Value(parsing: "!!int http://example.com", options: yaml11) }
        #expect(throws: YAML.Error.self) { try YAML.Value(parsing: "!!float http://example.com", options: yaml11) }
    }
}

// MARK: - ResolverTests

// Skipped (Yams-API only): most of ResolverTests.testCustomize, which appends, replaces and removes regex rules on
// Yams' `Resolver`; swift-yaml's schemas are fixed. Its final check (loading with a resolver that does not know
// booleans) is ported below with the failsafe schema.
@Suite("Yams ResolverTests")
struct YamsResolverTests {
    private static let nulls = ["null", "Null", "NULL", "~", ""]
    private static let bools = ["true", "True", "TRUE", "false", "False", "FALSE"]
    private static let ints = ["0", "+1", "0o7", "0x3A", "-19"]
    private static let floats = [
        "0.", "-0.0", ".5", "+12e03", "-2E+05", ".inf", ".Inf", ".INF", "+.inf", "+.Inf", "+.INF", "-.inf", "-.Inf",
        "-.INF", ".nan", ".NaN", ".NAN",
    ]

    // Yams: ResolverTests.testBasic (`Resolver.basic` is the failsafe schema)
    @Test func basic() {
        for scalar in Self.nulls + Self.bools + Self.ints + Self.floats {
            #expect(YAML.Schema.failsafe.resolve(plain: scalar) == .str, "\(scalar)")
        }
    }

    // Yams: ResolverTests.testDefault (`Resolver.default` corresponds to the core schema for these scalars)
    @Test func `default`() {
        for scalar in Self.nulls { #expect(YAML.Schema.core.resolve(plain: scalar) == .null, "\(scalar)") }
        for scalar in Self.bools { #expect(YAML.Schema.core.resolve(plain: scalar) == .bool, "\(scalar)") }
        for scalar in Self.ints { #expect(YAML.Schema.core.resolve(plain: scalar) == .int, "\(scalar)") }
        for scalar in Self.floats { #expect(YAML.Schema.core.resolve(plain: scalar) == .float, "\(scalar)") }
    }

    // Yams: ResolverTests.testCustomize (last part: `Yams.load(yaml: "true", Resolver.default.removing(.bool))`)
    @Test func customize() throws {
        #expect(try YAML.Value(parsing: "true") == true)
        #expect(try YAML.Value(parsing: "true", options: .init(schema: .failsafe)) == "true")
        // `Resolver.default.resolveTag(of: "はい")` is `.str`.
        #expect(YAML.Schema.core.resolve(plain: "はい") == .str)
    }
}

// MARK: - StringTests

// Skipped: StringTests.testConfirmBehaviorOfStandardLibraryAPI checks Foundation's `String.lineRange(for:)`.
// The other two test Yams' internal helpers for error marks (`lineNumberColumnAndContents(at:)`,
// `substring(at:)`); they are ported as checks of swift-yaml's source locations and error source lines on the same
// multibyte text.
@Suite("Yams StringTests")
struct YamsStringTests {
    // column     1 2 3 4 5 6 7 8 9  10 11
    // line 1     L I N E 1 _ 6 7 あ \n
    // line 2     L I N E 2 _ 7 8 9  0 \n
    // line 3     L I N E 3 _ 8 9 0  1 \n
    private static let string = "LINE1_67あ\nLINE2_7890\nLINE3_8901\n"

    // Yams: StringTests.testLineNumberColumnAndContentsAtOffset
    @Test func lineNumberColumnAndContentsAtOffset() throws {
        let document = try #require(
            try YAML.Document.parse("- " + Self.string.split(separator: "\n").joined(separator: "\n- ")))
        let items = try #require(document.root.sequence)
        try #require(items.count == 3)
        #expect(items.map(\.scalar) == ["LINE1_67あ", "LINE2_7890", "LINE3_8901"])
        // Lines and columns are 1-based (Yams' are 0-based); columns count characters, offsets UTF-8 bytes.
        func position(_ location: YAML.SourceLocation?) -> [Int]? { location.map { [$0.offset, $0.line, $0.column] } }
        #expect(position(items[0].range?.start) == [2, 1, 3])
        #expect(position(items[0].range?.end) == [13, 1, 12])
        #expect(position(items[1].range?.start) == [16, 2, 3])
        #expect(position(items[2].range?.start) == [29, 3, 3])

        let error = try #require(throws: YAML.Error.self) { try YAML.Value(parsing: "LINE1_67あ: [\n") }
        #expect(error.location?.line == 2)
    }

    // Yams: StringTests.testSubstringAtLine
    @Test func substringAtLine() throws {
        let error = try #require(throws: YAML.Error.self) {
            try YAML.Value(parsing: "LINE1_67あ: 1\nLINE2_7890: !!int x\nLINE3_8901: 3\n")
        }
        #expect(error.location?.line == 2)
        #expect(error.sourceLine == "LINE2_7890: !!int x")
    }
}
