# Agent notes

`swift-yaml` is a Swift library, not an app: a complete YAML 1.2 implementation (RFC 9512) — scanner, event parser, composer to a node graph, schema resolution, an order-preserving `YAML.Value`, an emitter and a Codable bridge. Pure Swift with no imports at all; the dependency budget is in `Package.swift`, usage in `README.md`.

Read `CONSTRAINTS.md` before writing code. Do not weaken it to make a change pass.

## Project conventions
- Consult `GLOSSARY.md` for domain terms and `CODING_STANDARDS.md` for review rules.
- YAML 1.2.2 as captured by the yaml-test-suite is the source of truth for parsing; RFC 9512 for fragments and interoperability; Yams' tests (ported under `Tests/YAMLTests/Yams/`) for the behaviour users of Yams expect. Cite the spec production, RFC section or test a change follows.

## How to work
- **Plan first.** For a change spanning several files or with more than one reasonable reading, state your assumptions and a short plan (`step → verify: check`), then wait for approval.
- **Test first.** A bug gets a failing test that reproduces it; a feature gets a test that exercises it; a refactor keeps every existing test green before and after.
- **Smallest diff.** Every changed line traces to the request. Match the surrounding file's idioms.

## Layers
`Input` (encoding detection, UTF-16/32 → UTF-8) → `Scanner` (tokens) → `YAML.Parser` (events) → `Composer` (`YAML.Node` graph, anchors, aliases, tags) → `Constructor` in `YAMLValue.swift` (schema resolution, merge keys, duplicate keys) → `YAML.Value`. `YAML.Emitter` writes nodes or values back; `YAMLCoding.swift` bridges Codable over nodes, and `TapeDecoding.swift` decodes text from a flat tape of events without composing nodes; `Fragment.swift` evaluates RFC 9512 fragments.

## Docs travel with code
`README.md` is the user documentation and DocC comments are the API reference (Swift Package Index builds docs for `YAML`, see `.spi.yml`). In the same change as any API or behaviour change, update the doc comment of every public declaration you touch and every README section the change affects (`grep -n "<Symbol>" README.md`). Keep README snippets compiling: `Tests/YAMLTests/ReadmeTests.swift` mirrors them.

## Build and test
- `swift build` and `swift test`; one test with `swift test --filter <Suite>/<test>`. Pipe through `xcsift` (configured in `.xcsift.toml`) for compact errors.
- CI (`.github/workflows/ci.yml`) runs macOS (the runner's Xcode 26, and the oldest macOS a runner has) and Linux on Swift 6.2, 6.3 and 6.4 and builds the `Consumer/` package as a smoke test.
- Format before handing back Swift changes: `swift-format format --in-place --parallel --recursive Sources Tests Package.swift Architecture Benchmarks Consumer` (config in `.swift-format`).
- Architecture rules: `swift test --package-path Architecture` (macOS only) runs the mechanical part of `CODING_STANDARDS.md` and `CONSTRAINTS.md` as [swift-llm-check](https://github.com/mackoj/swift-llm-check) rules, listed in `docs/architecture-rules.md`. Fix the code, never add a baseline. A changed rule needs `LLM_CHECK_RECORD=1 swift test --package-path Architecture` to regenerate the document.
- Benchmarks: `swift package --package-path Benchmarks benchmark` compares swift-yaml with Yams. A change made for speed states its before and after.
- Pull requests also run `.github/workflows/soundness.yml` (format, DocC, API breakage, YAML lint, actionlint, zizmor).
