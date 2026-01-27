import Foundation

@attached(member, names: named(init(from:)), named(encode(to:)))
public macro LenientCodable() = #externalMacro(module: "UnknownFieldsMacros", type: "LenientCodableMacro")
