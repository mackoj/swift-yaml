// Port of libyaml's tests/test-reader.c (https://github.com/yaml/libyaml/blob/master/tests/test-reader.c), whose
// cases come from Markus Kuhn's UTF-8 decoder stress test.
//
// libyaml calls its reader (`yaml_parser_update_buffer`) directly; swift-yaml's reader (`Input`) is internal, so each
// sequence is checked through `YAML.Document.parse(bytes:)`. Valid sequences are put in a comment (`# …`), where any
// `c-printable` character may appear (YAML 1.2 §5.1, §6.6), so a rejection can only come from the reader.

import Testing
import YAML

@Suite("libyaml: reader")
struct LibYAMLReaderTests {
    struct Sequences: CustomTestStringConvertible, Sendable {
        let title: String
        let sequences: [[UInt8]]
        let isValid: Bool
        var testDescription: String { title }

        init(_ title: String, _ sequences: [[UInt8]], valid: Bool) {
            self.title = title
            self.sequences = sequences
            self.isValid = valid
        }
    }

    // libyaml: utf8_sequences
    static let utf8Sequences: [Sequences] = [
        .init(
            "a simple test",
            [
                Array("'test' is '".utf8) + [
                    0xD0, 0xBF, 0xD1, 0x80, 0xD0, 0xBE, 0xD0, 0xB2, 0xD0, 0xB5, 0xD1, 0x80,
                    0xD0, 0xBA, 0xD0, 0xB0,
                ] + Array("' in Russian".utf8)
            ],
            valid: true),
        .init("an empty line", [[]], valid: true),

        .init("u-0 is a control character", [[0x00]], valid: false),
        .init("u-80 is a control character", [[0xC2, 0x80]], valid: false),
        .init("u-800 is valid", [[0xE0, 0xA0, 0x80]], valid: true),
        .init("u-10000 is valid", [[0xF0, 0x90, 0x80, 0x80]], valid: true),
        .init("5 bytes sequences are not allowed", [[0xF8, 0x88, 0x80, 0x80, 0x80]], valid: false),
        .init("6 bytes sequences are not allowed", [[0xFC, 0x84, 0x80, 0x80, 0x80, 0x80]], valid: false),

        .init("u-7f is a control character", [[0x7F]], valid: false),
        .init("u-7FF is valid", [[0xDF, 0xBF]], valid: true),
        .init("u-FFFF is a control character", [[0xEF, 0xBF, 0xBF]], valid: false),
        .init("u-1FFFFF is too large", [[0xF7, 0xBF, 0xBF, 0xBF]], valid: false),
        .init("u-3FFFFFF is 5 bytes", [[0xFB, 0xBF, 0xBF, 0xBF, 0xBF]], valid: false),
        .init("u-7FFFFFFF is 6 bytes", [[0xFD, 0xBF, 0xBF, 0xBF, 0xBF, 0xBF]], valid: false),

        .init("u-D7FF", [[0xED, 0x9F, 0xBF]], valid: true),
        .init("u-E000", [[0xEE, 0x80, 0x80]], valid: true),
        .init("u-FFFD", [[0xEF, 0xBF, 0xBD]], valid: true),
        .init("u-10FFFF", [[0xF4, 0x8F, 0xBF, 0xBF]], valid: true),
        .init("u-110000", [[0xF4, 0x90, 0x80, 0x80]], valid: false),

        .init("first continuation byte", [[0x80]], valid: false),
        .init("last continuation byte", [[0xBF]], valid: false),

        .init("2 continuation bytes", [[0x80, 0xBF]], valid: false),
        .init("3 continuation bytes", [[0x80, 0xBF, 0x80]], valid: false),
        .init("4 continuation bytes", [[0x80, 0xBF, 0x80, 0xBF]], valid: false),
        .init("5 continuation bytes", [[0x80, 0xBF, 0x80, 0xBF, 0x80]], valid: false),
        .init("6 continuation bytes", [[0x80, 0xBF, 0x80, 0xBF, 0x80, 0xBF]], valid: false),
        .init("7 continuation bytes", [[0x80, 0xBF, 0x80, 0xBF, 0x80, 0xBF, 0x80]], valid: false),

        .init("sequence of all 64 possible continuation bytes", (0x80...0xBF).map { [$0] }, valid: false),
        .init("32 first bytes of 2-byte sequences {0xc0-0xdf}", (0xC0...0xDF).map { [$0, 0x20] }, valid: false),
        .init("16 first bytes of 3-byte sequences {0xe0-0xef}", (0xE0...0xEF).map { [$0, 0x20] }, valid: false),
        .init("8 first bytes of 4-byte sequences {0xf0-0xf7}", (0xF0...0xF7).map { [$0, 0x20] }, valid: false),
        .init("4 first bytes of 5-byte sequences {0xf8-0xfb}", (0xF8...0xFB).map { [$0, 0x20] }, valid: false),
        .init("2 first bytes of 6-byte sequences {0xfc-0xfd}", (0xFC...0xFD).map { [$0, 0x20] }, valid: false),

        .init(
            "sequences with last byte missing {u-0}",
            [[0xC0], [0xE0, 0x80], [0xF0, 0x80, 0x80], [0xF8, 0x80, 0x80, 0x80], [0xFC, 0x80, 0x80, 0x80, 0x80]],
            valid: false),
        .init(
            "sequences with last byte missing {u-...FF}",
            [[0xDF], [0xEF, 0xBF], [0xF7, 0xBF, 0xBF], [0xFB, 0xBF, 0xBF, 0xBF], [0xFD, 0xBF, 0xBF, 0xBF, 0xBF]],
            valid: false),

        .init("impossible bytes", [[0xFE], [0xFF], [0xFE, 0xFE, 0xFF, 0xFF]], valid: false),

        .init(
            "overlong sequences {u-2f}",
            [
                [0xC0, 0xAF], [0xE0, 0x80, 0xAF], [0xF0, 0x80, 0x80, 0xAF], [0xF8, 0x80, 0x80, 0x80, 0xAF],
                [0xFC, 0x80, 0x80, 0x80, 0x80, 0xAF],
            ],
            valid: false),
        .init(
            "maximum overlong sequences",
            [
                [0xC1, 0xBF], [0xE0, 0x9F, 0xBF], [0xF0, 0x8F, 0xBF, 0xBF], [0xF8, 0x87, 0xBF, 0xBF, 0xBF],
                [0xFC, 0x83, 0xBF, 0xBF, 0xBF, 0xBF],
            ],
            valid: false),
        .init(
            "overlong representation of the NUL character",
            [
                [0xC0, 0x80], [0xE0, 0x80, 0x80], [0xF0, 0x80, 0x80, 0x80], [0xF8, 0x80, 0x80, 0x80, 0x80],
                [0xFC, 0x80, 0x80, 0x80, 0x80, 0x80],
            ],
            valid: false),

        .init(
            "single UTF-16 surrogates",
            [
                [0xED, 0xA0, 0x80], [0xED, 0xAD, 0xBF], [0xED, 0xAE, 0x80], [0xED, 0xAF, 0xBF], [0xED, 0xB0, 0x80],
                [0xED, 0xBE, 0x80], [0xED, 0xBF, 0xBF],
            ],
            valid: false),
        .init(
            "paired UTF-16 surrogates",
            [
                [0xED, 0xA0, 0x80, 0xED, 0xB0, 0x80], [0xED, 0xA0, 0x80, 0xED, 0xBF, 0xBF],
                [0xED, 0xAD, 0xBF, 0xED, 0xB0, 0x80], [0xED, 0xAD, 0xBF, 0xED, 0xBF, 0xBF],
                [0xED, 0xAE, 0x80, 0xED, 0xB0, 0x80], [0xED, 0xAE, 0x80, 0xED, 0xBF, 0xBF],
                [0xED, 0xAF, 0xBF, 0xED, 0xB0, 0x80], [0xED, 0xAF, 0xBF, 0xED, 0xBF, 0xBF],
            ],
            valid: false),

        .init("other illegal code positions", [[0xEF, 0xBF, 0xBE], [0xEF, 0xBF, 0xBF]], valid: false),
    ]

    // libyaml: check_utf8_sequences
    @Test(arguments: utf8Sequences)
    func utf8Sequence(_ test: Sequences) {
        for sequence in test.sequences {
            let bytes = Array("# ".utf8) + sequence
            let error = Result { () throws(YAML.Error) in try YAML.Document.parse(bytes: bytes.span) }.failure
            if test.isValid {
                #expect(error == nil, "rejected \(hex(sequence)): \(String(describing: error))")
            } else {
                #expect(error?.kind == .invalidInput, "accepted \(hex(sequence))")
            }
        }
    }

    /// "Hi is Привет", as libyaml's `bom_original`.
    static let bomOriginal = "Hi is \u{41F}\u{440}\u{438}\u{432}\u{435}\u{442}"

    // libyaml: boms
    static let boms: [(String, [UInt8])] = [
        ("no bom (utf-8)", Array(bomOriginal.utf8)),
        ("bom (utf-8)", [0xEF, 0xBB, 0xBF] + Array(bomOriginal.utf8)),
        ("bom (utf-16-le)", [0xFF, 0xFE] + bomOriginal.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }),
        ("bom (utf-16-be)", [0xFE, 0xFF] + bomOriginal.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }),
    ]

    // libyaml: check_boms
    @Test(arguments: boms)
    func bom(_ title: String, _ bytes: [UInt8]) throws {
        #expect(try YAML.Value(parsing: bytes.span) == .string(Self.bomOriginal), "\(title)")
    }

    /// libyaml's `LONG`: the number of characters in the long streams.
    static let long = 100_000

    /// "ЯАЯА…", the long stream's expected content.
    static let longText = String(
        String.UnicodeScalarView((0..<long).map { $0 % 2 == 0 ? "\u{42F}" : "\u{410}" as Unicode.Scalar }))

    // libyaml: check_long_utf8
    @Test func longUTF8() throws {
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array(Self.longText.utf8)
        #expect(try YAML.Value(parsing: bytes.span) == .string(Self.longText))
    }

    // libyaml: check_long_utf16
    @Test func longUTF16() throws {
        let bytes: [UInt8] = [0xFF, 0xFE] + Self.longText.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        #expect(try YAML.Value(parsing: bytes.span) == .string(Self.longText))
    }
}

private func hex(_ bytes: [UInt8]) -> String {
    bytes.map { byte in
        let digits = String(byte, radix: 16, uppercase: true)
        return digits.count == 1 ? "0" + digits : digits
    }.joined(separator: " ")
}

extension Result {
    fileprivate var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
