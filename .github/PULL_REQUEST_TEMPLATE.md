<!-- What does this change, and why? Link the issue it fixes or the one where the feature was agreed. -->

## Checklist

- [ ] A test reproduces the bug or exercises the feature, citing the spec production, RFC 9512 section or test it follows.
- [ ] `swift test` and `swift build -c release` pass.
- [ ] `swift-format lint --strict` reports nothing.
- [ ] `swift test --package-path Architecture` passes (macOS).
- [ ] DocC comments and `README.md` are updated for any API or behaviour change; any API break is called out here.
