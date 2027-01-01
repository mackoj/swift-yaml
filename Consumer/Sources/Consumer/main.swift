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
let config = try YAML.Decoder().decode(Config.self, from: text)
let emitted = try YAML.Encoder().encode(config)
let decoded = try YAML.Decoder().decode(Config.self, from: emitted)
let value = try YAML.Value(parsing: text)
let fromBytes = try YAML.Value(parsing: Array(text.utf8))
precondition(decoded == config && value["ports"]?[1] == 443 && fromBytes == value)
print(emitted, terminator: "")
