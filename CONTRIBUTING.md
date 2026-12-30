# Contributing to swift-yaml

Thank you for helping. swift-yaml is 1.0 and open to contributions from anyone. Every contribution goes through the
same process and the same review, whoever opens it: what counts is the change, its tests and its reasoning.

By taking part you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## What to open

- **Bug fixes, documentation and tests:** open a pull request directly. A bug fix comes with a test that fails without
  it.
- **New features, API changes and behaviour changes:** open an [issue](https://github.com/mackoj/swift-yaml/issues)
  first and describe the use case. 1.x releases add to the API without breaking it, so an API needs agreement on its
  shape before code is written; this saves you work on a pull request that cannot be merged.
- **Security issues:** do not open a public issue. Follow [SECURITY.md](SECURITY.md).
- **Questions:** open an issue.

## Making a change

1. Read [CONSTRAINTS.md](CONSTRAINTS.md): the rules every change keeps, and the checks that enforce them.
   [CODING_STANDARDS.md](CODING_STANDARDS.md) has the review rules and [GLOSSARY.md](GLOSSARY.md) the domain terms.
2. Cite the source a behaviour follows: the YAML 1.2.2 spec production or yaml-test-suite case for parsing, RFC 9512
   for fragments, the ported Yams tests for what users of Yams expect.
3. Keep the pull request small and focused on one thing. Docs travel with code: update the DocC comments and the
   README in the same change when the API or behaviour changes.
4. Run the checks locally before you push:

   ```sh
   swift build --build-tests
   swift test
   swift-format lint --strict --parallel --recursive Sources Tests Package.swift Architecture Benchmarks Consumer
   swift test --package-path Architecture   # macOS
   ```

   A change made for speed states its before and after from `swift package --package-path Benchmarks benchmark`.

[AGENTS.md](AGENTS.md) holds the same workflow in more detail.

## AI-assisted contributions

Using an AI assistant is fine. You are the author: you have read, understood and tested every line you submit, and you
can answer questions about it in review. `AGENTS.md` and `CLAUDE.md` give coding agents the project's rules.

## Review and merge

swift-yaml has a single maintainer, [@mackoj](https://github.com/mackoj), who reviews every pull request, including
their own, against the same checks. CI must pass before a merge. Expect a first answer within a week; if a pull request
waits longer, a comment on it is welcome. A pull request may be closed when it is out of scope for the library or
stays inactive after review; the reason is always given.

Contributions are released under the [MIT License](LICENSE), like the rest of the package.
