# Roadmap

Ideas beyond 0.1.0, roughly by value. Each needs an issue before work starts.

- **Comments**: keep comments on nodes and emit them back, for tools that edit configuration files.
- **Streaming composer**: compose one document at a time from an `AsyncSequence` of bytes.
- **Encode-side anchors**: emit `&anchor`/`*alias` for repeated values in `YAML.Encoder`, as Yams' aliasing strategies do.
- **Span-based input**: parse from a borrowed `RawSpan` without copying into an array.
- **Website**: a GitHub Pages landing page quoting the README, as swift-jsonpath has.
