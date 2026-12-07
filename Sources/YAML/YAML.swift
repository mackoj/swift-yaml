/// The namespace of the library: ``Value``, ``Node``, ``Document``, ``Decoder``, ``Encoder``, ``Emitter``,
/// ``Parser`` and the types they use are all nested in it, so the module adds one name to a file that imports it.
///
/// It has no cases; its `Hashable` and `Sendable` conformances only keep it in line with every other public type.
public enum YAML: Hashable, Sendable {}
