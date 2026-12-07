# swift-yaml

[![CI](https://github.com/mackoj/swift-yaml/actions/workflows/ci.yml/badge.svg)](https://github.com/mackoj/swift-yaml/actions/workflows/ci.yml)

**[API reference](https://swiftpackageindex.com/mackoj/swift-yaml/documentation/yaml)**

A complete YAML 1.2 implementation in pure Swift — no Foundation, no dependencies — built to replace
[Yams](https://github.com/jpsim/Yams) without its C core (libyaml).

- **YAML 1.2.2**: every construct of the spec — block and flow collections, all five scalar styles, anchors and
  aliases, tags and `%TAG` handles, directives, multi-document streams, complex keys. Passes **all 402 cases** of the
  official [yaml-test-suite](https://github.com/yaml/yaml-test-suite) (events and errors), all 279 JSON
  comparisons, and round-trips all 308 valid inputs through its own emitter.
- **RFC 9512** ([YAML Media Type](https://www.rfc-editor.org/rfc/rfc9512)): UTF-8/16/32 input with BOM detection,
  fragment identifiers (`#*anchor`, `#/json/pointer`), an error for multi-document streams where one document is
  expected, protection against alias bombs and runaway nesting.
- **Schemas**: failsafe, JSON and core (the YAML 1.2 default), plus YAML 1.1 (`yes`/`no`, `0777` octal,
  sexagesimal, timestamps, merge keys `<<`), selected automatically by a `%YAML 1.1` directive or on request.
- Three levels of API: a streaming **event parser**, a **node graph** with tags, anchors, styles and source
  locations, and `YAMLValue`, an order-preserving JSON-like **value**.
- An **emitter** that picks a style for every scalar so it reads back identically, and a **Codable** bridge
  (`YAMLDecoder` / `YAMLEncoder`) with merge keys and source locations in errors.
- The Yams test suite, ported to swift-testing and this API, as the reference for what Yams users expect.
- Swift 6.4: typed throws, a `~Copyable` parser, strict memory safety, everything `Sendable`. No platform-specific
  code: CI covers Linux and macOS; Apple platforms need OS 26. On Linux it links nothing but the standard library
  and libm.

## Installation

```swift
dependencies: [
    .package(url: "https://github.com/mackoj/swift-yaml.git", from: "0.1.0"),
],
targets: [
    .target(name: "MyTool", dependencies: [.product(name: "YAML", package: "swift-yaml")]),
]
```

## Usage

### Values

```swift
import YAML

let config = try YAMLValue(parsing: """
    name: web
    replicas: 3
    ports: [80, 443]
    debug: no          # a string in YAML 1.2; YAML 1.1 read it as false
    """)

config["name"]?.stringValue     // "web"
config["ports"]?[1]?.intValue   // 443
config == ["name": "web", "replicas": 3, "ports": [80, 443], "debug": "no"]   // true
```

`YAMLValue` is `null`, `bool`, `int`, `double`, `string`, `sequence`, `mapping` (an `OrderedDictionary` that keeps
the document's order) or `tagged` for anything else (`!!timestamp`, `!!binary`, `!custom`). It is
`Hashable`, `Sendable`, `Codable` and expressible by literals; its `description` is YAML.

### Codable

```swift
struct Service: Codable {
    var name: String
    var replicas: Int
    var ports: [Int]
}

let service = try YAMLDecoder().decode(Service.self, from: "name: web\nreplicas: 3\nports: [80, 443]")
let text = try YAMLEncoder().encode(service)
// name: web
// replicas: 3
// ports:
// - 80
// - 443
```

`YAMLValue`, `YAMLNode` and `YAMLTimestamp` properties decode as-is; `[UInt8]` also decodes from `!!binary`.
Strings that would read back as another type (`"true"`, `"1.0"`, `"yes"`) are quoted on encoding.

### swift-serialization (experimental)

[swift-serialization](https://github.com/swiftlang/swift-serialization) is the successor to Codable: conformances
come from macros, errors are typed, and coders are generic rather than existential. The `YAMLSerialization` module
reads and writes its `CommonDecodable` and `CommonEncodable` types as YAML. It is an experiment behind the
`Serialization` trait, off by default: without the trait, swift-yaml still has no dependencies.

swift-serialization needs OS 27 on Apple platforms, and a manifest cannot see which traits are on, so
`SWIFT_SERIALIZATION=1` raises swift-yaml's floor to OS 27 and turns the trait on: `SWIFT_SERIALIZATION=1 swift test`.
From another package, build with `SWIFT_SERIALIZATION=1` too (for the floor), enable the trait and add both
libraries:

```swift
.package(url: "https://github.com/mackoj/swift-yaml.git", from: "0.1.0", traits: ["Serialization"]),
.package(url: "https://github.com/swiftlang/swift-serialization.git", .upToNextMinor(from: "0.0.1")),
// in the target:
.product(name: "YAMLSerialization", package: "swift-yaml"),
.product(name: "NewCodable", package: "swift-serialization"),
```

```swift
import NewCodable
import YAMLSerialization

@CommonCodable
struct Deployment {
    let name: String
    let replicas: Int
    let ports: [Int]
}

let deployment = try CommonYAMLDecoder().decode(Deployment.self, from: "name: web\nreplicas: 3\nports: [80, 443]")
let text = try CommonYAMLEncoder().encode(deployment)  // the same YAML as YAMLEncoder writes
```

`CommonYAMLDecoder` reads a document as `YAMLDecoder` does (schemas, merge keys, duplicate keys); errors are
`CodingError.Decoding`s with the coding path and the source location. An enum case is written `name: {…}`, as with
Codable. On the 1.3 MB catalogue of `Benchmarks/` it decodes 28% faster than `YAMLDecoder` from a composed document
(11% from text) and encodes 5.7× faster to nodes (41% faster to text); `SWIFT_SERIALIZATION=1 swift package
--package-path Benchmarks benchmark` runs the comparison.

### Nodes, anchors and locations

```swift
let document = try YAMLDocument.parse("""
    defaults: &defaults {adapter: postgres, host: localhost}
    development:
      <<: *defaults
      database: dev
    """)!

document.root["development"]?.range?.start.line   // 3
document.root["defaults"]?.anchor                 // "defaults"
try YAMLValue(document.root)["development"]       // ["adapter": "postgres", "host": "localhost", "database": "dev"]
```

A `YAMLNode` keeps what a value drops: tags, anchors, scalar and collection styles and source ranges. Aliases are
resolved while composing; a recursive alias is an error. `YAMLDocument.parseAll` reads every document of a stream.

### Fragments (RFC 9512)

```swift
let document = try YAMLDocument.parse("servers:\n  - &main {url: https://example.com}")!
try document.node(atFragment: "#/servers/0/url").scalar    // "https://example.com"
try document.node(atFragment: "#*main")["url"]?.scalar     // "https://example.com"
```

### Emitting

```swift
var options = YAMLEmitter.Options()
options.sortKeys = true
options.explicitStart = true
YAMLEmitter(options: options).emit(["b": [1, 2], "a": "yes", "c": "multi\nline"])
// ---
// a: 'yes'
// b:
// - 1
// - 2
// c: |-
//   multi
//   line
```

Options cover indentation, line width, Unicode escaping, line breaks, document markers, `%YAML` directives,
sorted keys, flow or block collections and the style of multi-line strings. Emitting a `YAMLNode` keeps its
styles, tags and anchors.

### Events

```swift
var parser = YAMLParser("key: [1, 2]")
while let event = try parser.next() {
    print(event.kind)   // streamStart, documentStart, mappingStart, scalar("key", …), …
}
```

### Schemas

```swift
try YAMLValue(parsing: "[yes, 0o777, 0777]")                                    // ["yes", 511, 777]
try YAMLValue(parsing: "[yes, 0777, 1:30]", options: YAMLOptions(schema: .yaml11))  // [true, 511, 90]
try YAMLValue(parsing: "%YAML 1.1\n---\n[yes, off]")                            // [true, false]
```

`YAMLOptions` also sets `mergeKeys`, `duplicateKeys` (`.error`, `.keepFirst`, `.keepLast`) and `limits`.

### Errors and limits

Every error is a `YAMLError` (typed throws) with a kind, a message, a line and column and the offending line:

```text
2:1: error: scanner: found a line of a flow collection with insufficient indentation:
b: 3
^
```

`YAMLLimits` bounds nesting depth (512) and alias expansion (1,000,000 nodes), so a "billion laughs" document fails
with `.limitExceeded` instead of exhausting memory.

### Concurrency

Every public type is a `Sendable` value, and parsing touches no shared state, so documents parse in parallel:

```swift
let values = try await withThrowingTaskGroup(of: YAMLValue.self) { group in
    for text in texts { group.addTask { try YAMLValue(parsing: text) } }
    return try await group.reduce(into: []) { $0.append($1) }
}
```

## Coming from Yams

| Yams | swift-yaml |
|------|------------|
| `Yams.load(yaml:)` → `Any?` | `YAMLValue(parsing:)` → `YAMLValue` |
| `Yams.compose(yaml:)` → `Node?` | `YAMLDocument.parse(_:)?.root` → `YAMLNode` |
| `Yams.load_all` / `compose_all` | `YAMLValue.parseAll` / `YAMLDocument.parseAll` |
| `Yams.dump(object:)`, `serialize(node:)` | `YAMLEmitter().emit(_:)`, `value.yamlString()` |
| `YAMLDecoder` / `YAMLEncoder` | `YAMLDecoder` / `YAMLEncoder` (same shape) |
| `Parser`, `Emitter` events | `YAMLParser`, `YAMLEvent` |
| `Resolver.default` (YAML 1.1) | `YAMLSchema.core` by default; `.yaml11` for Yams' resolution |
| `YamlError` | `YAMLError` |

The main behavioural difference is the default schema: YAML 1.2 core, where `yes`, `no`, `on` and `off` are strings
and `0777` is decimal. Pass `YAMLOptions(schema: .yaml11)` to read documents written for YAML 1.1 the way Yams does.
Yams' anchor and tag Codable strategies have no equivalent: work with `YAMLNode`s for that.

## Design

`Input` (encoding detection) → `Scanner` (tokens, on UTF-8 bytes) → `YAMLParser` (events) → `Composer` (node graph)
→ constructor (values). The emitter and the Codable bridge work on nodes. Parsing never recurses without a bound,
never crashes on hostile input, and builds each `String` once.

I chose not to depend on [swift-binary-parsing](https://github.com/apple/swift-binary-parsing): it requires the
experimental `Lifetimes` feature, pulls in swift-syntax for its macros and targets binary formats. Its ideas are here:
typed throws and a struct-based error kind.

## Tests

`swift test` runs the yaml-test-suite (events, JSON values, emitter round trips), the Yams ports, unit tests and the
README examples. `swift test --package-path Architecture` checks the rules in `docs/architecture-rules.md`;
`swift package --package-path Benchmarks benchmark` compares swift-yaml with Yams.

## License

MIT. The yaml-test-suite and Yams tests are MIT too; see `Tests/YAMLTests/Fixtures/README.md`.
