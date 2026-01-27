import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main
struct UnknownFieldsPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        PreserveUnknownFieldsMacro.self,
        LenientDecodableMacro.self,
        LenientCodableMacro.self,
    ]
}
