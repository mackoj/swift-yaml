# swift-yaml

YAML 1.2 for Swift. Terms follow [YAML 1.2.2](https://yaml.org/spec/1.2.2/) and [RFC 9512](https://www.rfc-editor.org/rfc/rfc9512); the Swift type is in parentheses.

## Processing stages

**Stream**:
The whole input: zero or more Documents. RFC 9512 §3.2: an application expecting one Document reports an error on more (`YAML.Value(parsing:)`, `YAML.Document.parse`), rather than ignoring them.
_Avoid_: file, text

**Document** (`YAML.Document`):
One root Node with its directives (`%YAML` version, `%TAG` handles) and the Schema used to resolve it.

**Token**:
What the Scanner produces from bytes: indicators, scalars, anchors, tags, indentation-driven block starts and ends. Internal.

**Event** (`YAML.Event`):
One step of the serialization tree, as the yaml-test-suite's `test.event` files list them: stream, document, collection starts and ends, scalars and aliases, each with its source range. Produced by `YAML.Parser`.
_Avoid_: token (that is the Scanner's output)

**Compose**:
Turning Events into a Node graph: anchors are recorded, Aliases replaced by the anchored Node, non-specific tags resolved through the Schema. RFC 9512 §3.5's "representation graph".
_Avoid_: load, deserialize

**Construct**:
Turning Nodes into `YAML.Value`s: Tags become Swift values, Merge keys are applied, duplicate keys checked.
_Avoid_: decode (that is Codable, `YAML.Decoder`)

**Emit**:
Writing Nodes or Values back as YAML text, choosing each Scalar's style so that it reads back to the same Node (`YAML.Emitter`).
_Avoid_: dump, serialize, print

## The model

**Node** (`YAML.Node`):
A Scalar, Sequence or Mapping with its Tag, and presentation details (Anchor, style, source range) that do not take part in equality.

**Scalar / Sequence / Mapping**:
The three node kinds: text, an ordered list of Nodes, an ordered list of key/value Node pairs. Mapping order is kept even though YAML calls it unordered.
_Avoid_: string/array/object, dictionary

**Value** (`YAML.Value`):
The JSON-like view of a Node: null, bool, int, double, string, sequence, mapping (`YAML.Value.Mapping`), or a tagged value for anything else (`!!timestamp`, `!!binary`, `!custom`).

**Tag** (`YAML.Tag`):
A Node's type as a URI, `tag:yaml.org,2002:int` written `!!int`. Explicit when written in the text, resolved from the Schema otherwise.

**Schema** (`YAML.Schema`):
The rules resolving untagged plain Scalars: `failsafe` (all strings), `json`, `core` (the YAML 1.2 default) and `yaml11` (`yes`/`no`, sexagesimal, timestamps, merge). A `%YAML 1.1` Document selects `yaml11` automatically.
_Avoid_: resolver, mode

**Anchor / Alias**:
`&name` marks a Node, `*name` refers back to it. Composing replaces an Alias with its Node; a recursive Alias is an error.
_Avoid_: reference, pointer

**Merge key**:
`<<` in a Mapping, merging another Mapping's entries in (YAML 1.1 `!!merge`). Own keys win, then the first merged source.

**Fragment**:
RFC 9512 §1.2 fragment identifier for a Node: `#*anchor` names the first Node with that Anchor, `#/a/0` is a JSON Pointer.

**Limits** (`YAML.Limits`):
Bounds against hostile input: maximum nesting depth and alias expansion (billion laughs).
