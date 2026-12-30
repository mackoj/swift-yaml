import YAML
#if SERIALIZATION
import Serialization
import YAMLSerialization
#endif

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
precondition(decoded == config && value["ports"]?[1] == 443)
print(emitted, terminator: "")

#if SERIALIZATION
@CommonSerializable @CommonDeserializable
struct CommonConfig: Equatable {
    let name: String
    let replicas: Int
    let ports: [Int]
}
let common = try CommonYAMLDecoder().decode(CommonConfig.self, from: text)
let commonText = try CommonYAMLEncoder().encode(common)
let commonDecoded = try CommonYAMLDecoder().decode(CommonConfig.self, from: commonText)
precondition(commonDecoded == common)
#endif
