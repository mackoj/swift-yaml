# swift-yaml

[![CI](https://github.com/mackoj/swift-yaml/actions/workflows/ci.yml/badge.svg)](https://github.com/mackoj/swift-yaml/actions/workflows/ci.yml)
[![Swift versions](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fmackoj%2Fswift-yaml%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/mackoj/swift-yaml)
[![Platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fmackoj%2Fswift-yaml%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/mackoj/swift-yaml)

**[Website](https://mackoj.github.io/swift-yaml/)** · **[API reference](https://swiftpackageindex.com/mackoj/swift-yaml/documentation/yaml)**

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
  locations, and `YAML.Value`, an order-preserving JSON-like **value**.
- An **emitter** that picks a style for every scalar so it reads back identically, and a **Codable** bridge
  (`YAML.Decoder` / `YAML.Encoder`) with merge keys and source locations in errors.
- The Yams test suite, ported to swift-testing and this API, as the reference for what Yams users expect.
- Swift 6.2 or later: typed throws, a `~Copyable` parser, strict memory safety, everything `Sendable`. No platform-specific
  code: CI covers Linux and macOS; Apple platforms need OS 26. On Linux it links nothing but the standard library
  and libm.

## Installation

```swift
dependencies: [
    .package(url: "https://github.com/mackoj/swift-yaml.git", from: "1.0.0"),
],
targets: [
    .target(name: "MyTool", dependencies: [.product(name: "YAML", package: "swift-yaml")]),
]
```

Coming from Yams? [Migrating from Yams](docs/migrating-from-yams.md) maps its API to this one.

## Usage

### Values

```swift
import YAML

let config = try YAML.Value(parsing: """
    name: web
    replicas: 3
    ports: [80, 443]
    debug: no          # a string in YAML 1.2; YAML 1.1 read it as false
    """)

config["name"]?.stringValue     // "web"
config["ports"]?[1]?.intValue   // 443
config == ["name": "web", "replicas": 3, "ports": [80, 443], "debug": "no"]   // true
```

`YAML.Value` is `null`, `bool`, `int`, `double`, `string`, `sequence`, `mapping` (a `YAML.Value.Mapping` that keeps
the document's order) or `tagged` for anything else (`!!timestamp`, `!!binary`, `!custom`). It is
`Hashable`, `Sendable`, `Codable` and expressible by literals; its `description` is YAML.

### Codable

```swift
struct Service: Codable {
    var name: String
    var replicas: Int
    var ports: [Int]
}

let service = try YAML.Decoder().decode(Service.self, from: "name: web\nreplicas: 3\nports: [80, 443]")
let text = try YAML.Encoder().encode(service)
// name: web
// replicas: 3
// ports:
// - 80
// - 443
```

`YAML.Value`, `YAML.Node` and `YAML.Timestamp` properties decode as-is; `[UInt8]` also decodes from `!!binary`.
Strings that would read back as another type (`"true"`, `"1.0"`, `"yes"`) are quoted on encoding.
A `nil` optional property is left out; `YAML.Encoder(nilEncoding: .null)` writes it as `null`.

### swift-serialization (experimental)

[swift-serialization](https://github.com/swiftlang/swift-serialization) is the successor to Codable: conformances
come from macros, errors are typed, and coders are generic rather than existential. The `YAMLSerialization` module
reads and writes its `CommonDeserializable` and `CommonSerializable` types as YAML. It is an experiment behind the
`Serialization` trait, off by default: without the trait, swift-yaml still has no dependencies.

swift-serialization 0.1 needs Swift 6.4 and OS 27 on Apple platforms, and a manifest cannot see which traits are on, so
`SWIFT_SERIALIZATION=1` raises swift-yaml's floor to OS 27 and turns the trait on: `SWIFT_SERIALIZATION=1 swift test`.
From another package, build with `SWIFT_SERIALIZATION=1` too (for the floor), enable the trait and add both
libraries. Until this experimental integration is released, point the swift-yaml dependency at a revision containing it:

```swift
.package(url: "https://github.com/mackoj/swift-yaml.git", from: "1.0.0", traits: ["Serialization"]),
.package(url: "https://github.com/swiftlang/swift-serialization.git", .upToNextMinor(from: "0.1.0")),
// in the target:
.product(name: "YAMLSerialization", package: "swift-yaml"),
.product(name: "Serialization", package: "swift-serialization"),
```

```swift
import Serialization
import YAMLSerialization

@CommonSerializable @CommonDeserializable
struct Deployment {
    let name: String
    let replicas: Int
    let ports: [Int]
}

let deployment = try CommonYAMLDecoder().decode(Deployment.self, from: "name: web\nreplicas: 3\nports: [80, 443]")
let text = try CommonYAMLEncoder().encode(deployment)  // the same YAML as YAML.Encoder writes
```

`CommonYAMLDecoder` reads a document as `YAML.Decoder` does (schemas, merge keys, duplicate keys); errors are
`DeserializationError`s with the structure path and the source location. An enum case is written `name: {…}`, as with
Codable. `SWIFT_SERIALIZATION=1 swift package --package-path Benchmarks benchmark` runs the comparison.

### Nodes, anchors and locations

```swift
let document = try YAML.Document.parse("""
    defaults: &defaults {adapter: postgres, host: localhost}
    development:
      <<: *defaults
      database: dev
    """)!

document.root["development"]?.range?.start.line   // 3
document.root["defaults"]?.anchor                 // "defaults"
try YAML.Value(document.root)["development"]       // ["adapter": "postgres", "host": "localhost", "database": "dev"]
```

A `YAML.Node` keeps what a value drops: tags, anchors, scalar and collection styles and source ranges. Aliases are
resolved while composing into a copy of the node they name, whose `aliasRange` is where the `*name` is written; a
recursive alias is an error. `YAML.Document.parseAll` reads every document of a stream.
A node built in code with
`YAML.Node("12")` is the string `"12"`; `YAML.Node(plain: "12")` is tagged as the schema resolves it (`!!int`), as if it
had been parsed, so `YAML.Decoder` reads it as a number.

Every entry point that takes bytes takes a borrowed `Span<UInt8>` in UTF-8, UTF-16 or UTF-32: pass `array.span` or
`data.span`.

### Fragments (RFC 9512)

```swift
let document = try YAML.Document.parse("servers:\n  - &main {url: https://example.com}")!
try document.node(atFragment: "#/servers/0/url").scalar    // "https://example.com"
try document.node(atFragment: "#*main")["url"]?.scalar     // "https://example.com"
```

### Emitting

```swift
var options = YAML.Emitter.Options()
options.sortKeys = true
options.explicitStart = true
YAML.Emitter(options: options).emit(["b": [1, 2], "a": "yes", "c": "multi\nline"])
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
sorted keys, flow or block collections and the style of multi-line strings. Emitting a `YAML.Node` keeps its
styles, tags and anchors.

### Events

```swift
var parser = YAML.Parser("key: [1, 2]")
while let event = try parser.next() {
    print(event.kind)   // streamStart, documentStart, mappingStart, scalar("key", …), …
}
```

### Schemas

```swift
try YAML.Value(parsing: "[yes, 0o777, 0777]")                                    // ["yes", 511, 777]
try YAML.Value(parsing: "[yes, 0777, 1:30]", options: YAML.Options(schema: .yaml11))  // [true, 511, 90]
try YAML.Value(parsing: "%YAML 1.1\n---\n[yes, off]")                            // [true, false]
```

`YAML.Options` also sets `mergeKeys`, `duplicateKeys` (`.error`, `.keepFirst`, `.keepLast`) and `limits`;
`checkDuplicateKeysWhileComposing` makes `YAML.Document.parse` reject duplicate keys too, which it otherwise keeps. Two
leniencies for files written for libyaml and Yams are off by default: `lenientFlowIndentation` reads flow
collections whose lines sit at their parent's indentation (a closing `]` under its key), which YAML 1.2 makes an
error; `lenientIntegers` lets an integer type decode from a whole-number float (`10.0`), as `JSONDecoder` does.

### Errors and limits

Every error is a `YAML.Error` (typed throws) with a kind, a message, a line and column and the offending line:

```text
2:1: error: scanner: found a line of a flow collection with insufficient indentation:
b: 3
^
```

`YAML.Decoder` throws `DecodingError`s; their context's `underlyingError` is a `YAML.Error` whose `location` points at
the node at fault, so an editor can underline it.

`YAML.Limits` bounds nesting depth (512) and alias expansion (1,000,000 nodes), so a "billion laughs" document fails
with `.limitExceeded` instead of exhausting memory. Nesting up to the limit is safe on any thread, including the
512 KiB threads of Swift concurrency and Dispatch: nothing recurses per level of nesting.

### Concurrency

Every public type is a `Sendable` value, and parsing touches no shared state, so documents parse in parallel:

```swift
let values = try await withThrowingTaskGroup(of: YAML.Value.self) { group in
    for text in texts { group.addTask { try YAML.Value(parsing: text) } }
    return try await group.reduce(into: []) { $0.append($1) }
}
```

## Coming from Yams

| Yams | swift-yaml |
|------|------------|
| `Yams.load(yaml:)` → `Any?` | `YAML.Value(parsing:)` → `YAML.Value` |
| `Yams.compose(yaml:)` → `Node?` | `YAML.Document.parse(_:)?.root` → `YAML.Node` |
| `Yams.load_all` / `compose_all` | `YAML.Value.parseAll` / `YAML.Document.parseAll` |
| `Yams.dump(object:)`, `serialize(node:)` | `YAML.Emitter().emit(_:)` |
| `YAMLDecoder` / `YAMLEncoder` | `YAML.Decoder` / `YAML.Encoder` (same shape) |
| `Parser`, `Emitter` events | `YAML.Parser`, `YAML.Event` |
| `Resolver.default` (YAML 1.1) | `YAML.Schema.core` by default; `.yaml11` for Yams' resolution |
| `YamlError` | `YAML.Error` |

The main behavioural difference is the default schema: YAML 1.2 core, where `yes`, `no`, `on` and `off` are strings
and `0777` is decimal. Pass `YAML.Options(schema: .yaml11)` to read documents written for YAML 1.1 the way Yams does.
Yams' anchor and tag Codable strategies have no equivalent: work with `YAML.Node`s for that.

## Design

`Input` (encoding detection) → `Scanner` (tokens, on UTF-8 bytes) → `YAML.Parser` (events) → `Composer` (node graph)
→ constructor (values). The emitter and `YAML.Encoder` work on nodes; `YAML.Decoder` reads text from a flat array of
the document's nodes instead, and composes only documents with aliases or merge keys. Composing, constructing, comparing, hashing
and emitting walk nested collections with explicit stacks rather than recursion, so the nesting depth never depends on
the size of the thread's stack; only your own `Codable` types recurse, through their `init(from:)` and
`encode(to:)`. Parsing never crashes on hostile input and builds each `String` once.

I chose not to depend on [swift-binary-parsing](https://github.com/apple/swift-binary-parsing): it requires the
experimental `Lifetimes` feature, pulls in swift-syntax for its macros and targets binary formats. Its ideas are here:
typed throws and a struct-based error kind.

## Performance

swift-yaml 1.0.1 against Yams 6.3.0 on a generated 1.3 MB catalogue: median (p50) of a release build on an Apple
silicon Mac, measured with package-benchmark. Allocations count the `malloc` calls of one run and bytes add up what
they request: the work the allocator does, not the peak memory in use.

| Task | swift-yaml | Yams | Time | swift-yaml allocations / bytes | Yams allocations / bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Parse to a value (`YAML.Value(parsing:)` / `Yams.load`) | 73.9 ms | 227.7 ms | 3.1× faster | 551k / 70 MB | 2.71M / 931 MB |
| Compose a node graph (`YAML.Document.parse` / `Yams.compose`) | 49.6 ms | 136.2 ms | 2.7× faster | 311k / 53 MB | 1.95M / 571 MB |
| Decode with Codable (`YAML.Decoder` / `YAMLDecoder`) | 60.3 ms | 155.5 ms | 2.6× faster | 541k / 93 MB | 1.81M / 366 MB |
| Encode with Codable (`YAML.Encoder` / `YAMLEncoder`) | 54.3 ms | 587.2 ms | 10.8× faster | 283k / 92 MB | 4.53M / 2.55 GB |
| Emit YAML text from a node (`YAML.Emitter` / `Yams.serialize`) | 24.6 ms | 35.0 ms | 1.4× faster | 68k / 7.6 MB | 606k / 38 MB |

`swift package --package-path Benchmarks benchmark` reproduces them.

## Tests

`swift test` runs the yaml-test-suite (events, JSON values, emitter round trips), the Yams ports, unit tests and the
README examples. `swift test --package-path Architecture` checks the rules in `docs/architecture-rules.md`;
`swift package --package-path Benchmarks benchmark` compares swift-yaml with Yams.

## Contributing

Contributions are welcome from everyone, through the same process and review. Bug fixes and documentation
can go straight to a pull request; new features and API changes start with an issue. [CONTRIBUTING.md](CONTRIBUTING.md)
explains how, [SECURITY.md](SECURITY.md) how to report a vulnerability privately, and everyone taking part follows the
[Code of Conduct](CODE_OF_CONDUCT.md).

## License

MIT. The yaml-test-suite and Yams tests are MIT too; see `Tests/YAMLTests/Fixtures/README.md`.
