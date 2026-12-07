# Coding standards

Read during review. Each rule is a judgement call; mechanical rules live in `CONSTRAINTS.md`.

## Simplicity

- **Boring code.** The minimum that solves the stated problem: no options, parameters or variants nobody asked for, no protocol or abstraction with a single user. A plain `switch` over a token or event enum beats a pattern.
- **Surgical diffs.** Every changed line traces to the request; adjacent code, comments and formatting stay as they were. Orphans the change creates are removed in the same change.
- **Matches its surroundings.** New code follows the naming, comment density and idioms of the file it lands in (e.g. `Hashable, Sendable` on every public type, `YAML.Value.Mapping` for a value's entries, the internal `OrderedDictionary` for others).

## Standard fidelity

- **The specification decides.** Parsing follows [YAML 1.2.2](https://yaml.org/spec/1.2.2/) as the yaml-test-suite captures it; media type, fragments and interoperability follow [RFC 9512](https://www.rfc-editor.org/rfc/rfc9512). Cite the spec production or RFC section a change follows.
- **Schemas stay separate.** YAML 1.1 resolution (`yes`/`no`, `0` octal, sexagesimal, timestamps) lives in the `yaml11` schema only; it is selected by `%YAML 1.1` or explicitly, never leaked into `core`.
- **Order is preserved.** Mapping entry order survives parsing, composing, construction, emitting and the Codable bridge.
- **Domain language.** Types, docs and messages use the terms in `GLOSSARY.md`, not the words under _Avoid_. A new concept gets a glossary entry in the same change.

## Compile-time safety

- **Make misuse unrepresentable.** Text becomes typed tokens, events and nodes, not strings checked later. The parser is `~Copyable`: a cursor cannot be duplicated by accident.
- **Failures are typed values.** Everything throws `YAML.Error` (typed throws) with a `Kind`, a message and a source location; Codable entry points throw `DecodingError`/`EncodingError` as the protocols require. An optional return is for genuine absence (an empty stream), not to hide why something failed. Errors name the offending construct and line, never echo a whole document.
- **Sendable value types.** Public types are `struct`/`enum`, `Sendable` and `Hashable`, so tests compare whole values. Shared mutable state, if it ever appears, lives in an `actor`; `@unchecked Sendable` needs a comment proving safety.
- **Bounded on hostile input.** Nesting depth and alias expansion are checked against `YAML.Limits` and recursive aliases are rejected; no input may crash, hang or expand without bound (RFC 9512 §4).
- **Pure library.** Callers pass data in; the library performs no I/O, reads no clock or environment, and touches no singletons.
- **Standard library only.** Anything Foundation would provide (number parsing and formatting, base64, dates, Unicode transcoding) is written against the standard library; platform differences go behind `#if os(…)`.

## Performance

- **Bytes, not characters.** The scanner works on UTF-8 bytes and builds `String`s once per scalar; no `Character` iteration on hot paths.
- **Measure.** A change made for speed states its before and after from the `Benchmarks/` package.

## Docs

- **Docs in the same change.** Public API or behaviour changes update the DocC comment, every affected README section or table, and `ReadmeTests` (see `AGENTS.md`). A stale doc is a defect.
- **Doc comments explain why.** Document constraints, spec references and schema differences; skip restating names and signatures.

## Tests

- **Swift Testing only.** `@Suite`, `@Test`, `#expect`, `#require`; no XCTest.
- **Given / When / Then.** Each test asserts one behaviour; related `#expect`s sit together.
- **Isolated.** Each test builds its own values; no shared mutable state, so the default random order always passes.
- **Conformance suites as fixtures.** The yaml-test-suite is copied unmodified with its licence noted in `Fixtures/README.md`. Yams ports stay close to the original test; an adaptation (API, YAML 1.2 defaults) is commented where it happens.
