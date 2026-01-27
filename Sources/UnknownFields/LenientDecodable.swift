import Foundation

@attached(peer)
public macro LenientDecodable() = #externalMacro(module: "UnknownFieldsMacros", type: "LenientDecodableMacro")

extension KeyedDecodingContainer {
    public func decodeLenient(forKey key: Key) throws -> String {
        if let value = try? decode(String.self, forKey: key) {
            return value
        }
        if let value = try? decode(Int.self, forKey: key) {
            return String(value)
        }
        throw DecodingError.typeMismatch(String.self, DecodingError.Context(codingPath: codingPath + [key], debugDescription: "Could not leniently decode string from number (only Int supported)"))
    }
    
    public func decodeIfPresentLenient(forKey key: Key) throws -> String? {
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return value
        }
        if let value = try? decodeIfPresent(Int.self, forKey: key) {
            return String(value)
        }
        return nil
    }
}
