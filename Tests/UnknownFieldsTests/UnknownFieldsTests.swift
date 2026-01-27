import SwiftSyntaxMacros
import SwiftSyntaxMacrosTestSupport
import XCTest
import UnknownFieldsMacros
import UnknownFields

let testMacros: [String: Macro.Type] = [
    "PreserveUnknownFields": PreserveUnknownFieldsMacro.self,
]

// Note: Macro expansion tests require the macro implementation to be available at test runtime.
// Ideally we test the expansion logic using assertMacroExpansion, and integration using a client test.
// Since we are in the same package, we can try to test both if possible, or verify generated code.

final class UnknownFieldsTests: XCTestCase {
    func testMacro() throws {
        assertMacroExpansion(
            """
            @PreserveUnknownFields
            struct MyData {
                var name: String
            }
            """,
            expandedSource: """
            struct MyData {
                var name: String

                public var _unknownFields: [String: JSONValue] = [:]

                public init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: DynamicCodingKeys.self)

                    // Decode known properties
                    self.name = try container.decode(String.self, forKey: DynamicCodingKeys(stringValue: "name")!)

                    // Decode unknown fields
                    var unknownFields: [String: JSONValue] = [:]
                    for key in container.allKeys {
                        let keyString = key.stringValue
                        let knownKeys: Set<String> = ["name"]
                        if !knownKeys.contains(keyString) {
                            if let value = try? container.decode(JSONValue.self, forKey: key) {
                                unknownFields[keyString] = value
                            }
                        }
                    }
                    self._unknownFields = unknownFields
                }

                public func encode(to encoder: Encoder) throws {
                    var container = encoder.container(keyedBy: DynamicCodingKeys.self)

                    // Encode known properties
                    try container.encode(self.name, forKey: DynamicCodingKeys(stringValue: "name")!)

                    // Encode unknown fields
                    for (key, value) in _unknownFields {
                        try container.encode(value, forKey: DynamicCodingKeys(stringValue: key)!)
                    }
                }
            }
            """,
            macros: testMacros
        )
    }
    func testMacroWithOptional() throws {
        assertMacroExpansion(
            """
            @PreserveUnknownFields
            struct MyData {
                var title: String?
            }
            """,
            expandedSource: """
            struct MyData {
                var title: String?

                public var _unknownFields: [String: JSONValue] = [:]

                public init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: DynamicCodingKeys.self)

                    // Decode known properties
                    self.title = try container.decodeIfPresent(String.self, forKey: DynamicCodingKeys(stringValue: "title")!)

                    // Decode unknown fields
                    var unknownFields: [String: JSONValue] = [:]
                    for key in container.allKeys {
                        let keyString = key.stringValue
                        let knownKeys: Set<String> = ["title"]
                        if !knownKeys.contains(keyString) {
                            if let value = try? container.decode(JSONValue.self, forKey: key) {
                                unknownFields[keyString] = value
                            }
                        }
                    }
                    self._unknownFields = unknownFields
                }

                public func encode(to encoder: Encoder) throws {
                    var container = encoder.container(keyedBy: DynamicCodingKeys.self)

                    // Encode known properties
                    try container.encode(self.title, forKey: DynamicCodingKeys(stringValue: "title")!)

                    // Encode unknown fields
                    for (key, value) in _unknownFields {
                        try container.encode(value, forKey: DynamicCodingKeys(stringValue: key)!)
                    }
                }
            }
            """,
            macros: testMacros
        )
    }
    func testMacroWithLenient() throws {
        assertMacroExpansion(
            """
            @PreserveUnknownFields
            struct MyData {
                @LenientDecodable
                var id: String
                @LenientDecodable
                var score: String?
            }
            """,
            expandedSource: """
            struct MyData {
                @LenientDecodable
                var id: String
                @LenientDecodable
                var score: String?

                public var _unknownFields: [String: JSONValue] = [:]

                public init(from decoder: Decoder) throws {
                    let container = try decoder.container(keyedBy: DynamicCodingKeys.self)

                    // Decode known properties
                    self.id = try container.decodeLenient(forKey: DynamicCodingKeys(stringValue: "id")!)
                    self.score = try container.decodeIfPresentLenient(forKey: DynamicCodingKeys(stringValue: "score")!)

                    // Decode unknown fields
                    var unknownFields: [String: JSONValue] = [:]
                    for key in container.allKeys {
                        let keyString = key.stringValue
                        let knownKeys: Set<String> = ["id", "score"]
                        if !knownKeys.contains(keyString) {
                            if let value = try? container.decode(JSONValue.self, forKey: key) {
                                unknownFields[keyString] = value
                            }
                        }
                    }
                    self._unknownFields = unknownFields
                }

                public func encode(to encoder: Encoder) throws {
                    var container = encoder.container(keyedBy: DynamicCodingKeys.self)

                    // Encode known properties
                    try container.encode(self.id, forKey: DynamicCodingKeys(stringValue: "id")!)
                    try container.encode(self.score, forKey: DynamicCodingKeys(stringValue: "score")!)

                    // Encode unknown fields
                    for (key, value) in _unknownFields {
                        try container.encode(value, forKey: DynamicCodingKeys(stringValue: key)!)
                    }
                }
            }
            """,
            macros: testMacros
        )
    }
}
