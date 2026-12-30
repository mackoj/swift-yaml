import LLMCheck
import SwiftSyntax

/// The detectors, separate from the codebase so `DetectorTests` can run them on snippets.
enum Detect {
    /// Every `import`, in `#if` blocks too: `Sources` imports nothing. The one exception (CONSTRAINTS.md, E1) is
    /// ``serializationBridge``, the `Serialization` trait's module, which imports ``serializationBridgeImports`` and
    /// nothing else.
    static func imports(in scope: Scope) -> [Match<ImportDeclSyntax>] {
        scope.excluding(serializationBridge).imports
            + scope.in(serializationBridge).imports.filter { !serializationBridgeImports.contains($0.node.moduleName) }
    }

    static let serializationBridge = "/Sources/YAMLSerialization"
    static let serializationBridgeImports: Set<String> = ["Serialization", "YAML"]

    /// Free functions that write to standard output or read standard input.
    static let consoleFunctions: Set<String> = ["print", "debugPrint", "dump", "readLine"]

    /// Methods whose result depends on a random number generator.
    static let randomMethods: Set<String> = ["random", "randomElement", "shuffled", "shuffle"]

    /// Types whose every use reads the process's input or a random source.
    static let impureTypes: Set<String> = ["CommandLine", "SystemRandomNumberGenerator"]

    /// `print(x)`, `readLine()`, `Int.random(in:)`, `values.shuffled()`, `CommandLine.arguments`.
    /// `printer.print(x)` and `randomAccess(…)` pass.
    static func impureCode(in scope: Scope) -> [Match<Syntax>] {
        let console = scope.calls(named: consoleFunctions).filter {
            $0.node.calledExpression.is(DeclReferenceExprSyntax.self)
        }
        let random = scope.calls(named: randomMethods).filter {
            $0.node.calledExpression.is(MemberAccessExprSyntax.self)
        }
        return scope.references(to: impureTypes) + (console + random).map(\.erased)
    }

    /// Public or open classes and public actors.
    static func publicReferenceTypes(in scope: Scope) -> [Declaration] {
        (scope.classes + scope.actors).filter { $0.hasModifier("public") || $0.hasModifier("open") }
    }

    /// Public types that cannot be `Hashable`: the coders' `userInfo` holds `any Sendable`, and the parser is a
    /// non-copyable cursor.
    static let notHashable: Set<String> = ["YAML.Decoder", "YAML.Encoder", "YAML.Parser"]

    /// Public structs and enums not declared `Sendable`, or not `Hashable` unless listed in ``notHashable``. A
    /// conformance counts on the type or on an extension of it, where a generic type declares a conditional one.
    static func publicTypesMissingConformances(in scope: Scope) -> [Declaration] {
        let extensions = scope.extensions
        return (scope.structs + scope.enums).withModifier("public").filter { type in
            let declarations = [type] + extensions.filter { $0.name == type.qualifiedName }
            func conforms(to name: String) -> Bool { declarations.contains { $0.inherits(from: name) } }
            return !conforms(to: "Sendable") || !(conforms(to: "Hashable") || notHashable.contains(type.qualifiedName))
        }
    }

    /// `fatalError("TODO …")`, `preconditionFailure("unimplemented")` and the like: a stub that compiles.
    static func todoStubs(in scope: Scope) -> [Match<FunctionCallExprSyntax>] {
        scope.calls(named: "fatalError", "preconditionFailure").filter { call in
            guard let message = call.node.arguments.first?.expression.as(StringLiteralExprSyntax.self) else {
                return false
            }
            let text = message.segments.trimmedDescription.lowercased()
            return ["todo", "fixme", "unimplemented", "not implemented", "not yet implemented"].contains {
                text.hasPrefix($0)
            }
        }
    }
}
