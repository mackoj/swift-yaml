# Changelog

## 1.1.0

Runs on Apple platforms older than OS 26 (#46). The rest of the API is unchanged, and so is the speed: the README and
site compare 1.1.0 with Yams 6.4.1.

### Added

- Apple platforms down to macOS 13, iOS 16, tvOS 16, watchOS 9 and visionOS 1, instead of OS 26.
- Every byte entry point also takes a `[UInt8]`: `YAML.Value(parsing:)`, `YAML.Value.parseAll(bytes:)`,
  `YAML.Document.parse(bytes:)`, `YAML.Document.parseAll(bytes:)`, `YAML.Parser(bytes:)` and
  `YAML.Decoder.decode(_:from:)`. It is the way in where `Array.span` and `Data.span` don't exist, before OS 26.

## 1.0.2

Fixes a hang on malformed input and reads YAML faster, with the same API. Updating is recommended for anything that
parses YAML it does not control. The README and site compare 1.0.2 with Yams 6.4.1, time and memory.

### Fixed

- An unclosed collection inside a flow mapping, such as `{{` or `{[a`, made the parser loop without end while its
  memory grew. It now throws a `YAML.Error`, like other unclosed collections. Every earlier 1.0 release is affected
  (#43).

### Performance

- The scanner copies scalars in runs of bytes instead of one character at a time, and builds a plain or quoted scalar
  that stays on one line straight from the input. On the 1.3 MB catalogue of `Benchmarks/`, parsing to a value is now
  3.8× faster than Yams, composing nodes 3.5× and decoding with Codable 3.1× (#44).

## 1.0.1

Faster emitting, with the same output and the same API (#37, #40). Emitting a node is now 1.4× faster than Yams'
`serialize`. The README and site compare 1.0.1 with Yams 6.3.0, time and memory.

### Performance

Numbers are p50 on the 1.3 MB catalogue of `Benchmarks/`, before → after; the output is unchanged (#37).

- `YAML.Emitter` works out the text of each tag once per document instead of once per mapping key, tells whether a
  key spans lines without analysing it twice, resolves a plain string against each schema at most once, and writes a
  scalar that ends within the width in one piece. Emitting a value: 48.0 ms / 210k allocations → 34.0 ms / 103k,
  where Yams' `serialize` takes 35.7 ms / 606k. Emitting a node: 38.8 ms / 165k → 25.2 ms / 68k. Encoding the
  catalogue to text: 70.9 ms / 390k → 56.3 ms / 283k.

## 1.0.0

First stable release: the API of 1.0.0-rc.1, unchanged. The migration guide now says that a decoding error's
`underlyingError` is a `YAML.Error` with the node's location, and how to tell it from a syntax error (#31). Tried on
swift-arazzo, PackageGeneratorPlugin and Telaio before release.

## 1.0.0-rc.1

Breaking: the public API is trimmed and renamed for 1.0 (#5, #6, #26). Every public type is nested in the `YAML`
namespace, so the module adds a single name to a file that imports it and no longer clashes with swift-collections,
OpenAPIKit, swift-jsonpath, Swift Testing or Yams. `docs/migrating-from-yams.md` has the full table of names.

### Renamed

- `YAMLValue`, `YAMLNode`, `YAMLDocument`, `YAMLDecoder`, `YAMLEncoder`, `YAMLEmitter`, `YAMLParser`, `YAMLEvent`,
  `YAMLError`, `YAMLTag`, `YAMLSchema`, `YAMLOptions`, `YAMLLimits`, `YAMLVersion` and `YAMLTimestamp` →
  `YAML.Value`, `YAML.Node`, `YAML.Document`, `YAML.Decoder`, `YAML.Encoder`, `YAML.Emitter`, `YAML.Parser`,
  `YAML.Event`, `YAML.Error`, `YAML.Tag`, `YAML.Schema`, `YAML.Options`, `YAML.Limits`, `YAML.Version` and
  `YAML.Timestamp`.
- `SourceLocation`, `SourceRange`, `ScalarStyle`, `CollectionStyle` and `TagDirective` → `YAML.SourceLocation`,
  `YAML.SourceRange`, `YAML.ScalarStyle`, `YAML.CollectionStyle` and `YAML.TagDirective`.
- `OrderedDictionary<YAMLValue, YAMLValue>` → `YAML.Value.Mapping`, no longer generic.
- `YAMLEmitter().represent(value)` → `YAML.Node(value)`.
- `YAMLParser(_:limits:lenientFlowIndentation:)` → `YAML.Parser(_:options:)`, taking `YAML.Options` like every other
  entry point.

### Removed

- The `some Collection<UInt8>` overloads of `YAMLDocument.parse(bytes:)` and `parseAll(bytes:)`,
  `YAMLValue(parsing:)` and `parseAll(bytes:)`, `YAMLDecoder.decode(_:from:)` and `YAMLParser(bytes:)`. Pass
  `array.span` or `data.span` to the `Span<UInt8>` overloads.
- `yamlString(options:)` on `YAMLValue`, `YAMLNode` and `YAMLDocument`: use `YAMLEmitter(options:).emit(_:)`.
- `YAMLParser.events(in:)`: loop over `next()`.
- The `[YAMLNode.Pair]` subscript (`node.mapping?["key"]`): use `node["key"]`.
- `OrderedDictionary`'s `mapValues`, `compactMapValues`, `filter`, `dictionary` and `Codable` conformance.
- Initializers of types that only the library builds: `YAMLEvent`, `SourceLocation`, `SourceRange`,
  `YAMLTag.init(_:)` (`init(rawValue:)` and string literals remain), and `SourceLocation.origin`.
- `YAMLTag.standardPrefix`, `YAMLTag.standard(_:)` and `YAMLParser.documentVersion` (the `documentStart` event
  carries the version).

### Added

- `YAML.Options.checkDuplicateKeysWhileComposing` (#8), off by default: `YAML.Document.parse` throws at a mapping key
  equal to an earlier one, as Yams' `compose` did, instead of keeping both entries.
- `YAML.Node.aliasRange` (#7): where the `*name` a node was composed from is written, so editors, linters and span
  indexes can tell an alias from its anchored node. `range` is still the anchored node's.
- `YAML.Encoder.nilEncoding`, also an `init` parameter: `.omit`, the default and what synthesized conformances do,
  leaves a `nil` optional property out; `.null` writes it as `null`, as swift-serialization's `@CommonCodable` does.
- `YAML.Decoder`'s `DecodingError`s carry a `YAML.Error` as their context's `underlyingError`, with the location of the
  node at fault, so a caller reads it without parsing the debug description. The messages are unchanged.

### Performance

Numbers are p50 on the 1.3 MB catalogue of `Benchmarks/`, before → after.

- `YAML.Value.Mapping` is `@inlinable`, so code in another module, where `YAML.Value` mappings are read and built, is
  specialized instead of running generic code that boxes keys and values. Reading three entries of each book from
  another module: 4.7 ms / 90k allocations → 0.52 ms / 0. Building the book mappings: 48.8 ms / 550k → 6.7 ms / 55k.
- `YAML.Decoder` and `YAML.Encoder` build a coding path only when something reads it, usually an error: a container
  builds its own once and its entries share it. Decoding the catalogue, parsing included: 140.5 ms / 875k
  allocations → 129.0 ms / 785k.
- `YAML.Encoder` builds its nodes in one arena: containers refer to their node by index, an entry or element that
  encodes as a single node is stored in place, mappings and sequences start with room for 8 entries, and keyed and
  unkeyed containers encode scalars directly. It used to allocate an object per value and copy a mapping's entries
  each time it added one. Encoding the catalogue to nodes: 159.3 ms / 615k allocations → 41.7 ms / 205k; to text:
  291.2 ms / 1.47M → 178.8 ms / 1.06M.
- `YAML.Emitter` writes UTF-8 bytes rather than appending to a `String` one Unicode scalar at a time, folds plain,
  single-quoted and block scalars over their bytes, analyses scalars without copying them into an array, and resolves
  a string against the schemas only when its first character could start another type. Same output, byte for byte.
  Emitting the catalogue: 143.8 ms / 880k allocations → 68.0 ms / 210k; encoding it to text: 178.8 ms → 99.2 ms.
- `YAML.Decoder` decodes text and bytes from a flat array of the document's nodes rather than a composed `YAML.Node`
  tree: no array per collection, and a mapping's keys are compared in place rather than copied into a dictionary
  (one is built past 8 keys). A document with an alias, or a merge key, is still composed, and so is one that fails,
  so values and errors are the same. Decoding the catalogue from text: 129.0 ms / 785k allocations → 93.3 ms / 541k.

## 0.1.0

First release: a complete YAML 1.2 implementation in pure Swift, with no Foundation and no dependencies. It builds
with Swift 6.2 or later (Xcode 26), on OS 26 for Apple platforms.

- `YAMLParser`: a streaming event parser for YAML 1.2.2. It accepts UTF-8, UTF-16 and UTF-32 input and passes all
  402 yaml-test-suite cases.
- `YAMLDocument` / `YAMLNode`: a node graph that keeps tags, anchors, styles and source ranges. Aliases are
  resolved within limits, and recursion is rejected.
  `YAMLNode(plain:schema:)` builds a plain scalar tagged as the schema resolves it, and a mapping's entries are
  found by key (`node.mapping?["name"]`).
- `YAMLSchema`: the failsafe, JSON, core and YAML 1.1 schemas. A `%YAML 1.1` directive selects YAML 1.1
  automatically.
- `YAMLValue`: an order-preserving, JSON-like value with merge keys, a duplicate-key policy, timestamps and binary.
- `YAMLEmitter`: emits nodes and values with style analysis, so every scalar reads back identically.
- `YAMLDecoder` / `YAMLEncoder`: a Codable bridge. An integer type doesn't decode from a float (`10.0`, `1e3`), as in Yams;
  `YAMLOptions.lenientIntegers` lets it, as `JSONDecoder` does.
- `YAMLOptions.lenientFlowIndentation`: reads flow lines indented no more than their block parent, as libyaml does
  (off by default: YAML 1.2 makes them an error).
- Every entry point that takes bytes accepts any `Collection<UInt8>` (an array, a slice, Foundation's `Data`) and a
  borrowed `Span<UInt8>`. A UTF-8 byte order mark is dropped in place, without a second copy of the input.
- RFC 9512 fragment identifiers: `YAMLDocument.node(atFragment:)`.
- The Yams test suite, ported to Swift Testing.
