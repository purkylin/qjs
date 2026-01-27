import SwiftCompilerPlugin
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

public struct LenientCodableMacro: MemberMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let structDecl = declaration.as(StructDeclSyntax.self) else {
            throw CustomError.message("LenientCodable can only be applied to structs")
        }

        let members = structDecl.memberBlock.members
        let variableDecls = members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
        
        let storedProperties = variableDecls.filter { decl in
            guard let binding = decl.bindings.first else { return false }
            return binding.accessorBlock == nil
        }
        
        let propertyNames = storedProperties.compactMap { decl -> String? in
            guard let binding = decl.bindings.first,
                  let identifier = binding.pattern.as(IdentifierPatternSyntax.self) else {
                return nil
            }
            return identifier.identifier.text
        }

        // 2. init(from:)
        let initFrom: DeclSyntax = """
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: DynamicCodingKeys.self)
            
            // Decode known properties
            \(raw: storedProperties.compactMap { decl -> String? in
                guard let binding = decl.bindings.first,
                      let identifier = binding.pattern.as(IdentifierPatternSyntax.self) else {
                    return nil
                }
                let name = identifier.identifier.text
                
                var typeCode = "type(of: self.\(name))"
                var isOptional = false
                var isLenient = false
                
                // Check if the property has @LenientDecodable attribute
                for attribute in decl.attributes {
                    if let attr = attribute.as(AttributeSyntax.self) {
                         if attr.attributeName.trimmedDescription == "LenientDecodable" {
                            isLenient = true
                        }
                    }
                }
                
                if let typeAnnotation = binding.typeAnnotation {
                    let type = typeAnnotation.type
                    if let optionalType = type.as(OptionalTypeSyntax.self) {
                        isOptional = true
                        typeCode = "\(optionalType.wrappedType).self"
                    } else if let idType = type.as(IdentifierTypeSyntax.self), 
                              idType.name.text == "Optional",
                              let args = idType.genericArgumentClause?.arguments.first {
                        isOptional = true
                        typeCode = "\(args.argument).self"
                    } else {
                        typeCode = "\(type).self"
                    }
                }
                
                if isLenient {
                    if isOptional {
                        return "self.\(name) = try container.decodeIfPresentLenient(forKey: DynamicCodingKeys(stringValue: \"\(name)\")!)"
                    } else {
                        return "self.\(name) = try container.decodeLenient(forKey: DynamicCodingKeys(stringValue: \"\(name)\")!)"
                    }
                } else {
                    if isOptional {
                        return "self.\(name) = try container.decodeIfPresent(\(typeCode), forKey: DynamicCodingKeys(stringValue: \"\(name)\")!)"
                    } else {
                        return "self.\(name) = try container.decode(\(typeCode), forKey: DynamicCodingKeys(stringValue: \"\(name)\")!)"
                    }
                }
            }.joined(separator: "\n    "))
        }
        """

        // 3. encode(to:)
        let encodeTo: DeclSyntax = """
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: DynamicCodingKeys.self)
            
            // Encode known properties
            \(raw: propertyNames.map { name in
                "try container.encode(self.\(name), forKey: DynamicCodingKeys(stringValue: \"\(name)\")!)"
            }.joined(separator: "\n    "))
        }
        """

        return [initFrom, encodeTo]
    }
}
