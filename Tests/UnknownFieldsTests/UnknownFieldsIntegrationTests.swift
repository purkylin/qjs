import XCTest
import UnknownFields

@PreserveUnknownFields
struct User: Codable, Equatable {
    var name: String
    var age: Int
    var platform: String?
    var url: URL?
    
    init(name: String, age: Int) {
        self.name = name
        self.age = age
        self._unknownFields = [:]
    }
}

@LenientCodable
struct LenientUser: Codable, Equatable {
    @LenientDecodable
    var id: String
    @LenientDecodable
    var score: String?
    var name: String
}

final class UnknownFieldsIntegrationTests: XCTestCase {
    func testDecodingWithUnknownFields() throws {
        let json = """
        {
            "id": 123,
            "scroe": 12,
            "name": "Alice",
            "age": 30,
            "extra": "data",
            "metadata": {
                "id": 123
            }
        }
        """
        let data = json.data(using: .utf8)!
        let decoder = JSONDecoder()
        let user = try decoder.decode(User.self, from: data)

        XCTAssertEqual(user.name, "Alice")
        XCTAssertEqual(user.age, 30)
        
        XCTAssertEqual(user._unknownFields["extra"], .string("data"))
        if case .object(let metadata) = user._unknownFields["metadata"] {
            XCTAssertEqual(metadata["id"], .int(123))
        } else {
            XCTFail("metadata should be an object")
        }
    }

    func testEncodingWithUnknownFields() throws {
        var user = User(name: "Bob", age: 25)
        user._unknownFields["location"] = .string("Unknown City")
        
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(user)
        let jsonString = String(data: data, encoding: .utf8)!
        
        XCTAssertTrue(jsonString.contains("\"name\":\"Bob\""))
        XCTAssertTrue(jsonString.contains("\"age\":25"))
        XCTAssertTrue(jsonString.contains("\"location\":\"Unknown City\""))
    }
    
    func testLenientDecoding() throws {
        let json = """
        {
            "id": 12345,
            "score": "99.9",
            "name": "Alice"
        }
        """
        let data = json.data(using: .utf8)!
        let decoder = JSONDecoder()
        let user = try decoder.decode(LenientUser.self, from: data)
        
        XCTAssertEqual(user.id, "12345")
        XCTAssertEqual(user.score, "99.9")
        XCTAssertEqual(user.name, "Alice")
    }
}
