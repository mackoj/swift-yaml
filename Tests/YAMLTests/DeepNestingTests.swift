#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Testing
import YAML

/// Nesting up to `YAML.Limits.maxDepth` must never overflow the stack, whatever the thread: Swift concurrency and
/// Dispatch threads have 512 KiB of stack on Darwin, so every layer is run on a thread of that size.
@Suite("Deep nesting")
struct DeepNestingTests {
    static let depth = YAML.Limits.default.maxDepth

    static let inputs: [(String, String)] = [
        ("flow sequences", String(repeating: "[", count: depth) + String(repeating: "]", count: depth)),
        ("flow mappings", String(repeating: "{a: ", count: depth) + "b" + String(repeating: "}", count: depth)),
        ("mapping keys", String(repeating: "{? ", count: depth) + "a" + String(repeating: "}", count: depth)),
        (
            "block mappings",
            (0..<depth).map { String(repeating: " ", count: $0) + "a:\n" }.joined()
                + String(repeating: " ", count: depth) + "b\n"
        ),
    ]

    @Test(arguments: inputs)
    func document(_ title: String, _ yaml: String) throws {
        let parsed = try onSmallStack { try YAML.Document.parse(yaml) }
        #expect(parsed != nil, "\(title)")
    }

    @Test(arguments: inputs)
    func value(_ title: String, _ yaml: String) throws {
        _ = try onSmallStack { try YAML.Value(parsing: yaml) }
    }

    @Test(arguments: inputs)
    func nodeEqualityAndHashing(_ title: String, _ yaml: String) throws {
        let equal = try onSmallStack {
            let lhs = try YAML.Document.parse(yaml)?.root
            let rhs = try YAML.Document.parse(yaml)?.root
            return lhs == rhs && lhs.hashValue == rhs.hashValue
        }
        #expect(equal, "\(title)")
    }

    @Test(arguments: inputs)
    func valueEqualityAndHashing(_ title: String, _ yaml: String) throws {
        let equal = try onSmallStack {
            let lhs = try YAML.Value(parsing: yaml)
            let rhs = try YAML.Value(parsing: yaml)
            return lhs == rhs && lhs.hashValue == rhs.hashValue
        }
        #expect(equal, "\(title)")
    }

    @Test(arguments: inputs)
    func emitNode(_ title: String, _ yaml: String) throws {
        let roundTrips = try onSmallStack {
            let root = try #require(try YAML.Document.parse(yaml)).root
            return try YAML.Document.parse(YAML.Emitter().emit(root))?.root == root
        }
        #expect(roundTrips, "\(title)")
    }

    @Test(arguments: inputs)
    func emitValue(_ title: String, _ yaml: String) throws {
        let roundTrips = try onSmallStack {
            let value = try YAML.Value(parsing: yaml)
            return try YAML.Value(parsing: YAML.Emitter().emit(value)) == value
        }
        #expect(roundTrips, "\(title)")
    }

    @Test(arguments: inputs)
    func decodeAndEncode(_ title: String, _ yaml: String) throws {
        let roundTrips = try onSmallStack {
            let value = try YAML.Decoder().decode(YAML.Value.self, from: yaml)
            return try YAML.Decoder().decode(YAML.Value.self, from: YAML.Encoder().encode(value)) == value
        }
        #expect(roundTrips, "\(title)")
    }
}

/// Runs `body` on a new thread with `size` bytes of stack and returns its result.
func onSmallStack<T>(size: Int = 512 * 1024, _ body: @escaping () throws -> T) throws -> T {
    var result: Result<T, any Error>?
    let job = Job { result = Result { try body() } }
    var attributes = pthread_attr_t()
    unsafe pthread_attr_init(&attributes)
    unsafe pthread_attr_setstacksize(&attributes, size)
    #if canImport(Darwin)
    var thread: pthread_t?
    #else
    var thread = pthread_t()
    #endif
    let status = unsafe pthread_create(
        &thread, &attributes,
        { context in
            #if canImport(Darwin)
            let pointer = unsafe context
            #else
            let pointer = unsafe context!
            #endif
            unsafe Unmanaged<Job>.fromOpaque(pointer).takeRetainedValue().run()
            return nil
        }, unsafe Unmanaged.passRetained(job).toOpaque())
    precondition(status == 0, "pthread_create failed: \(status)")
    #if canImport(Darwin)
    unsafe pthread_join(thread!, nil)
    #else
    // Glibc and Musl take `pthread_t` by value, so nothing here is unsafe.
    pthread_join(thread, nil)
    #endif
    unsafe pthread_attr_destroy(&attributes)
    return try result!.get()
}

/// The work handed to the thread `onSmallStack` creates.
private final class Job {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
}
