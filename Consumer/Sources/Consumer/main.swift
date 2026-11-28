import YAML

struct Config: Codable, Equatable {
    var name: String
    var replicas: Int
    var ports: [Int]
}

let text = """
    name: web
    replicas: 3
    ports: [80, 443]
    """
let config = try YAMLDecoder().decode(Config.self, from: text)
let emitted = try YAMLEncoder().encode(config)
let decoded = try YAMLDecoder().decode(Config.self, from: emitted)
let value = try YAMLValue(parsing: text)
precondition(decoded == config && value["ports"]?[1] == 443)
print(emitted, terminator: "")
