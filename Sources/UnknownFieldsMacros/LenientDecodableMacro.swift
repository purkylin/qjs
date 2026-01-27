import SwiftSyntax
import SwiftSyntaxMacros

public struct LenientDecodableMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        // This macro doesn't generate any new code, it just acts as a marker.
        return []
    }
}
