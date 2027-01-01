# Migrating from Yams

swift-yaml covers what Yams does, in pure Swift. Most of a migration is renaming. This page lists the renames and
the few places where the behaviour differs, from moving [Telaio](https://github.com/mackoj/telaio),
[swift-arazzo](https://github.com/mackoj/swift-arazzo) and
[PackageGeneratorPlugin](https://github.com/mackoj/PackageGeneratorPlugin) off Yams.

## Package

```swift
.package(url: "https://github.com/mackoj/swift-yaml.git", from: "1.0.0"),
// ...
.product(name: "YAML", package: "swift-yaml"),
```

The module is `YAML` (`import YAML`). Apple platforms need macOS 13, iOS 16, tvOS 16, watchOS 9 or
visionOS 1, so a package that declares an older floor must raise it: SwiftPM refuses a dependency whose platforms are
newer than the package's, even behind a trait.

## API map

| Yams | swift-yaml |
|---|---|
| `Yams.load(yaml:)` → `Any?` | `YAML.Value(parsing:)` → `YAML.Value` (`.null` for an empty stream) |
| `Yams.load_all(yaml:)` | `YAML.Value.parseAll(_:)` |
| `Yams.dump(object:)` | `YAML.Emitter().emit(value)`, with a `YAML.Value` (`JSONDecoder().decode(YAML.Value.self, from: json)` bridges JSON) |
| `Yams.compose(yaml:)` → `Node?` | `YAML.Document.parse(_:)?.root` → `YAML.Node?` |
| `Yams.serialize(node:)` | `YAML.Emitter().emit(node)` (throws `YAML.Error`) |
| `Node` (an enum: `.scalar`, `.mapping`, `.sequence`, `.alias`) | `YAML.Node`, a struct; `switch node.content` over `.scalar(String)`, `.sequence`, `.mapping([Pair])` |
| `node.string`, `node.scalar?.string` | `node.scalar` |
| `node.mapping?["key"]` | `node["key"]` |
| `for (key, value) in node.mapping!` | `for pair in node.mapping!` (`pair.key`, `pair.value`) |
| `node.scalar?.style` | `node.scalarStyle` (`.plain`, `.singleQuoted`, `.doubleQuoted`, `.literal`, `.folded`) |
| `node.mark` (start only) | `node.range` (`start` and `end`, each with `line`, `column` and a UTF-8 byte `offset`) |
| `Resolver.default.resolveTag(of:)` | `node.tag` is already resolved; `YAML.Schema.core.resolve(plain:)` for text |
| `Int.construct(from:)`, `Bool.construct(from:)` | `YAML.Value(node)` gives `.int`, `.bool`, `.double`, `.null` or `.string` |
| `Node("12", Tag(.implicit))` | `YAML.Node(plain: "12")` (`YAML.Node("12")` is the string `"12"`) |
| `Node(pairs, tag)` | `YAML.Node(mapping: pairs.map { YAML.Node.Pair($0, $1) })` |
| `YAMLDecoder().decode(T.self, from: string, userInfo:)` | `YAML.Decoder(userInfo:).decode(T.self, from: string)` |
| `YAMLDecoder().decode(T.self, from: data)` | `YAML.Decoder().decode(T.self, from: data.span)` (a `Span<UInt8>`), or `Array(data)` before OS 26 |
| `YAMLDecoder().decode(T.self, from: node)` | the same, with a `YAML.Node` |
| `let encoder = YAMLEncoder(); encoder.options.sortKeys = true` | `var options = YAML.Emitter.Options(); options.sortKeys = true; YAML.Encoder(options: options)` |
| `YamlError` (`.scanner`, `.parser`, `.composer`, …) | `YAML.Error` with `kind`, `message`, `context`, `location` |

## Behaviour that differs

- **YAML 1.2 by default.** Plain `yes`, `no`, `on`, `off`, `y` and `n` are strings, and `0777` is the integer 777.
  Yams' default resolver treats them as YAML 1.1 does. A document that starts with `%YAML 1.1`, or
  `YAML.Options(schema: .yaml11)`, gets the old reading. When you write YAML, keep quoting the 1.1 keywords if older
  tools read your files.
- **Aliases are copies.** `compose` in Yams and `YAML.Document.parse` here both resolve an alias to its anchored
  node. Here the copy keeps the anchor's `range` (and `anchor`), so it starts *before* the alias; its `aliasRange` is
  where the `*name` is written. There is no `.alias` case.
- **Duplicate keys.** `YAML.Document.parse` keeps them (a node tree is a faithful picture of the text); `YAML.Value`
  and `YAML.Decoder` reject them (`YAML.Options.duplicateKeys` chooses). Yams' `compose` threw: pass
  `YAML.Options(checkDuplicateKeysWhileComposing: true)` to get that back.
- **Flow indentation.** libyaml accepts a flow collection whose lines sit at their parent's indentation (a closing
  `]` under its key); YAML 1.2 doesn't. `YAML.Options(lenientFlowIndentation: true)` reads such files as Yams did.
- **Integers from floats.** An `Int` doesn't decode from `10.0` or `1e3` (as in Yams), so a type that tries `Int`
  before `Double` keeps them floats. `YAML.Options(lenientIntegers: true)` accepts whole-number floats, as
  `JSONDecoder` does.
- **Errors while decoding.** A syntax error is a `YAML.Error`. A shape error, or a duplicate key found while decoding,
  is a `DecodingError` whose `codingPath` points at the offending node, and whose `underlyingError` is a `YAML.Error`
  of kind `.constructor` with that node's `location`: no need to parse the text again to place it. Code that follows
  any `underlyingError` (to unwrap a JSON parse error, say) should check for this kind first, or it reports a shape
  error as a YAML syntax error.
- **Byte order marks.** UTF-8, UTF-16 and UTF-32 input, with or without a BOM, is read as is; no need to strip a
  BOM first. `YAML.SourceLocation.offset` doesn't count it.
- **Merge keys** (`<<`) are applied by `YAML.Value` and `YAML.Decoder` (`YAML.Options.mergeKeys`), not in the node tree.

## Names

Every public type is nested in the `YAML` namespace (`YAML.Value`, `YAML.Node.Pair`), so the module adds a single name,
`YAML`, to a file that imports it: no clash with Yams, swift-collections, OpenAPIKit, swift-jsonpath or Swift Testing,
even when Yams is imported next to it during a migration.

| Yams | swift-yaml 0.1.0 | swift-yaml 1.0 |
|------|------------------|----------------|
| `YAMLDecoder` / `YAMLEncoder` | `YAMLDecoder` / `YAMLEncoder` | `YAML.Decoder` / `YAML.Encoder` |
| `Node` | `YAMLNode` | `YAML.Node` |
| `Node.Mapping` | `OrderedDictionary<YAMLValue, YAMLValue>` | `YAML.Value.Mapping` |
| `Any` from `load` | `YAMLValue` | `YAML.Value` |
| — | `YAMLDocument` | `YAML.Document` |
| `Parser` | `YAMLParser` | `YAML.Parser` |
| — | `YAMLEvent` | `YAML.Event` |
| `Emitter`, `Emitter.Options` | `YAMLEmitter`, `YAMLEmitter.Options` | `YAML.Emitter`, `YAML.Emitter.Options` |
| `YamlError` | `YAMLError` | `YAML.Error` |
| `Tag` | `YAMLTag` | `YAML.Tag` |
| `Resolver` | `YAMLSchema` | `YAML.Schema` |
| `Mark` | `SourceLocation`, `SourceRange` | `YAML.SourceLocation`, `YAML.SourceRange` |
| `Node.Scalar.Style`, `Node.Mapping.Style` | `ScalarStyle`, `CollectionStyle` | `YAML.ScalarStyle`, `YAML.CollectionStyle` |
| — | `TagDirective` | `YAML.TagDirective` |
| `Date` | `YAMLTimestamp` | `YAML.Timestamp` |
| — | `YAMLOptions`, `YAMLLimits`, `YAMLVersion` | `YAML.Options`, `YAML.Limits`, `YAML.Version` |

Code that used the 0.1.0 names, or wants shorter ones, can declare its own aliases in one file:

```swift
import YAML

typealias YAMLValue = YAML.Value
typealias YAMLDecoder = YAML.Decoder
```

Inside a file that imports both Yams and swift-yaml, `YAML.Decoder` is swift-yaml's and `YAMLDecoder` is Yams'.
