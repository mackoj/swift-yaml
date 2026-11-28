# Migrating from Yams

swift-yaml covers what Yams does, in pure Swift. Most of a migration is renaming. This page lists the renames and
the few places where the behaviour differs, from moving [Telaio](https://github.com/mackoj/telaio),
[swift-arazzo](https://github.com/mackoj/swift-arazzo) and
[PackageGeneratorPlugin](https://github.com/mackoj/PackageGeneratorPlugin) off Yams.

## Package

```swift
.package(url: "https://github.com/mackoj/swift-yaml.git", from: "0.1.0"),
// ...
.product(name: "YAML", package: "swift-yaml"),
```

The module is `YAML` (`import YAML`). Apple platforms need OS 26 (`Span`, `InlineArray`), so a package that declares
an older floor must raise it: SwiftPM refuses a dependency whose platforms are newer than the package's, even behind
a trait.

## API map

| Yams | swift-yaml |
|---|---|
| `Yams.load(yaml:)` → `Any?` | `YAMLValue(parsing:)` → `YAMLValue` (`.null` for an empty stream) |
| `Yams.load_all(yaml:)` | `YAMLValue.parseAll(_:)` |
| `Yams.dump(object:)` | `YAMLEmitter().emit(value)`, with a `YAMLValue` (`JSONDecoder().decode(YAMLValue.self, from: json)` bridges JSON) |
| `Yams.compose(yaml:)` → `Node?` | `YAMLDocument.parse(_:)?.root` → `YAMLNode?` |
| `Yams.serialize(node:)` | `YAMLEmitter().emit(node)` (throws `YAMLError`) |
| `Node` (an enum: `.scalar`, `.mapping`, `.sequence`, `.alias`) | `YAMLNode`, a struct; `switch node.content` over `.scalar(String)`, `.sequence`, `.mapping([Pair])` |
| `node.string`, `node.scalar?.string` | `node.scalar` |
| `node.mapping?["key"]` | `node["key"]` or `node.mapping?["key"]` |
| `for (key, value) in node.mapping!` | `for pair in node.mapping!` (`pair.key`, `pair.value`) |
| `node.scalar?.style` | `node.scalarStyle` (`.plain`, `.singleQuoted`, `.doubleQuoted`, `.literal`, `.folded`) |
| `node.mark` (start only) | `node.range` (`start` and `end`, each with `line`, `column` and a UTF-8 byte `offset`) |
| `Resolver.default.resolveTag(of:)` | `node.tag` is already resolved; `YAMLSchema.core.resolve(plain:)` for text |
| `Int.construct(from:)`, `Bool.construct(from:)` | `YAMLValue(node)` gives `.int`, `.bool`, `.double`, `.null` or `.string` |
| `Node("12", Tag(.implicit))` | `YAMLNode(plain: "12")` (`YAMLNode("12")` is the string `"12"`) |
| `Node(pairs, tag)` | `YAMLNode(mapping: pairs.map { YAMLNode.Pair($0, $1) })` |
| `YAMLDecoder().decode(T.self, from: string, userInfo:)` | `YAMLDecoder(userInfo:).decode(T.self, from: string)` |
| `YAMLDecoder().decode(T.self, from: data)` | `YAMLDecoder().decode(T.self, from: data)` (any `Collection<UInt8>`, or a `Span<UInt8>`) |
| `YAMLDecoder().decode(T.self, from: node)` | the same, with a `YAMLNode` |
| `let encoder = YAMLEncoder(); encoder.options.sortKeys = true` | `var options = YAMLEmitter.Options(); options.sortKeys = true; YAMLEncoder(options: options)` |
| `YamlError` (`.scanner`, `.parser`, `.composer`, …) | `YAMLError` with `kind`, `message`, `context`, `location` |

## Behaviour that differs

- **YAML 1.2 by default.** Plain `yes`, `no`, `on`, `off`, `y` and `n` are strings, and `0777` is the integer 777.
  Yams' default resolver treats them as YAML 1.1 does. A document that starts with `%YAML 1.1`, or
  `YAMLOptions(schema: .yaml11)`, gets the old reading. When you write YAML, keep quoting the 1.1 keywords if older
  tools read your files.
- **Aliases are copies.** `compose` in Yams and `YAMLDocument.parse` here both resolve an alias to its anchored
  node. Here the copy keeps the anchor's `range` (and `anchor`), so it starts *before* the alias. There is no `.alias`
  case.
- **Duplicate keys.** `YAMLDocument.parse` keeps them (a node tree is a faithful picture of the text); `YAMLValue`
  and `YAMLDecoder` reject them (`YAMLOptions.duplicateKeys` chooses). Yams' `compose` threw. Check for duplicates
  yourself if you index nodes by key.
- **Flow indentation.** libyaml accepts a flow collection whose lines sit at their parent's indentation (a closing
  `]` under its key); YAML 1.2 doesn't. `YAMLOptions(lenientFlowIndentation: true)` reads such files as Yams did.
- **Integers from floats.** An `Int` doesn't decode from `10.0` or `1e3` (as in Yams), so a type that tries `Int`
  before `Double` keeps them floats. `YAMLOptions(lenientIntegers: true)` accepts whole-number floats, as
  `JSONDecoder` does.
- **Errors while decoding.** A syntax error is a `YAMLError`. A shape error, or a duplicate key found while decoding,
  is a `DecodingError` whose `codingPath` points at the offending node; look the path up in the node tree to place it.
- **Byte order marks.** UTF-8, UTF-16 and UTF-32 input, with or without a BOM, is read as is; no need to strip a
  BOM first. `SourceLocation.offset` doesn't count it.
- **Merge keys** (`<<`) are applied by `YAMLValue` and `YAMLDecoder` (`YAMLOptions.mergeKeys`), not in the node tree.

## Name clashes

`YAML` exports `OrderedDictionary` and `SourceLocation`, which other modules export too: swift-collections,
OpenAPIKit and swift-jsonpath have an `OrderedDictionary`, and Swift Testing has a `SourceLocation`. In a file that
imports both, qualify the one you mean (`YAML.SourceLocation`), or let type inference pick it (`.object(.init(pairs))`
instead of naming the dictionary).
