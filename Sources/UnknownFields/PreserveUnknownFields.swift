import Foundation

@attached(member, names: named(_unknownFields), named(init(from:)), named(encode(to:)))
public macro PreserveUnknownFields() = #externalMacro(module: "UnknownFieldsMacros", type: "PreserveUnknownFieldsMacro")
