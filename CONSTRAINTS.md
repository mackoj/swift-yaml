# Constraints

Last reviewed: 2026-11-01

## Floor

- No new checker suppressions, disabled or skipped tests (`.disabled`, `withKnownIssue` without a reason), `fatalError("TODO")`-style stubs, or secrets in source.
- No deleted tests or removed assertions without a reason in the commit message. yaml-test-suite cases and Yams assertions are never dropped to make a change pass.
- Fixtures under `Tests/*/Fixtures/` stay byte-identical to upstream.
- Do not weaken this file to make a change pass.

## Enforced checks

Run these before handing back a code change; each must pass.

| Dimension | Rule | Checked by |
|-----------|------|------------|
| Diff integrity | 0 whitespace errors | `git diff --check main` |
| Compilation | 0 errors or warnings (warnings are errors), debug and release | `swift build --build-tests` and `swift build -c release` |
| Behaviour | 0 failing tests, including every yaml-test-suite case (events, JSON values, emitter round trip), the Yams ports and README examples | `swift test` |
| Formatting | 0 changes from formatting, 0 lint findings | `swift-format lint --strict --parallel --recursive Sources Tests Package.swift Architecture Benchmarks Consumer` |
| Architecture rules | 0 findings from the rules in `docs/architecture-rules.md`, no baseline, and the rules document up to date | `swift test --package-path Architecture` (macOS) |
| Public API | 0 breaking changes against the base branch, unless intended and called out in the pull request | `swift package diagnose-api-breaking-changes main` |
| Documentation | 0 DocC warnings for the `.spi.yml` targets | Soundness workflow's documentation check (CI) |
| Workflows and YAML | 0 findings | `actionlint`, `zizmor .github/workflows` and `yamllint --strict .` |
| Dependency budget | `Sources/` imports nothing: no Foundation, FoundationEssentials or packages | `! grep -rnE '^\s*(@_exported )?import ' Sources` |
| Hostile input | Parsing never crashes or hangs: nesting depth and alias expansion are bounded by `YAMLLimits`, recursive aliases are rejected | `YAMLValueTests`, yaml-test-suite error cases |

Linux is the platform most likely to break (no Objective-C Foundation, `libm` linked explicitly): CI runs Swift 6.2, 6.3 and 6.4 in Linux containers. When a change touches number parsing or formatting, Unicode or platform guards, say whether you checked it on Linux (for example `docker run --rm -v "$PWD":/src -w /src swift:6.4 swift test`) or leave it to CI.

## Exceptions

| ID | Rule | Path | Reason | Owner | Expires |
|----|------|------|--------|-------|---------|
| E2 | Dependency budget | `Sources/YAML/OrderedDictionary.swift` | Experiment comparing swift-collections' `OrderedDictionary` with the library's own storage: the file imports `OrderedCollections` inside `#if Collections`. It builds only with the `Collections` trait, off by default, so without the trait SwiftPM neither fetches nor builds the dependency and the module imports nothing. `sources-import-nothing` checks the narrower rule. Not for merging as is. | mackoj | 2027-06-30 |
