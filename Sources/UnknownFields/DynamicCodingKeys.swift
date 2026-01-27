import Foundation

public struct DynamicCodingKeys: CodingKey {
    public var stringValue: String
    public init?(stringValue: String) {
        self.stringValue = stringValue
    }

    public var intValue: Int?
    public init?(intValue: Int) {
        self.intValue = intValue
        self.stringValue = String(intValue)
    }
}
