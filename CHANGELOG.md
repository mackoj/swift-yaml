# Changelog

## Unreleased

- `YAMLSerialization` (experimental, behind the `Serialization` trait, off by default): `CommonYAMLDecoder` and
  `CommonYAMLEncoder` read and write swift-serialization's `CommonDecodable` and `CommonEncodable` types as YAML.
  `SWIFT_SERIALIZATION=1` turns the trait on and raises the floor to OS 27, which swift-serialization needs. Without
  the trait, nothing changes: no dependency is fetched or built.

## 0.1.0

First release: a complete YAML 1.2 implementation in pure Swift, with no Foundation and no dependencies.

- `YAMLParser`: a streaming event parser for YAML 1.2.2. It accepts UTF-8, UTF-16 and UTF-32 input and passes all
  402 yaml-test-suite cases.
- `YAMLDocument` / `YAMLNode`: a node graph that keeps tags, anchors, styles and source ranges. Aliases are
  resolved within limits, and recursion is rejected.
- `YAMLSchema`: the failsafe, JSON, core and YAML 1.1 schemas. A `%YAML 1.1` directive selects YAML 1.1
  automatically.
- `YAMLValue`: an order-preserving, JSON-like value with merge keys, a duplicate-key policy, timestamps and binary.
- `YAMLEmitter`: emits nodes and values with style analysis, so every scalar reads back identically.
- `YAMLDecoder` / `YAMLEncoder`: a Codable bridge.
- RFC 9512 fragment identifiers: `YAMLDocument.node(atFragment:)`.
- The Yams test suite, ported to Swift Testing.
