import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// Adds a method for every optional closure property of a class, which calls the closure.
///
/// For example, `@DelegateMethod("controllerDidChangeContent(_:)") var didChangeContent: ((Controller) -> Void)?`
/// gets `func controllerDidChangeContent(_ arg0: Controller) { didChangeContent?(arg0) }`. Without
/// `@DelegateMethod`, the method has the property's name and unlabeled parameters.
///
/// When the class inherits `NSObject`, it also gets a `responds(to:)` override that is `false` for a
/// method whose closure is `nil`, because delegators use it to decide what to call and what work to do.
public struct ClosuresFromDelegateMacro: MemberMacro {

    public static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
            throw DiagnosticsError(diagnostics: [
                Diagnostic(node: node, message: ClosuresFromDelegateDiagnostic.notAClass)
            ])
        }

        var methods: [Method] = []
        for member in classDecl.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  !variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class) }) else {
                continue
            }
            let delegateMethod = variable.attributes.lazy
                .compactMap { $0.as(AttributeSyntax.self) }
                .first { $0.attributeName.trimmedDescription == "DelegateMethod" }
            for binding in variable.bindings {
                if let method = method(for: binding, delegateMethod: delegateMethod, accessLevel: accessLevel(of: variable.modifiers), in: context) {
                    methods.append(method)
                }
            }
        }

        var decls = methods.map(\.decl)
        if inheritsNSObject(classDecl), !methods.isEmpty, !overridesRespondsTo(classDecl) {
            // The override has to be as visible as the class, and `private` in it would be less visible than a `private` class.
            let classAccessLevel = accessLevel(of: classDecl.modifiers)
            decls.append(respondsTo(methods, accessLevel: ["public ", "package "].contains(classAccessLevel) ? classAccessLevel : ""))
        }
        return decls
    }

    /// A generated method, and what `responds(to:)` needs to know about it.
    private struct Method {
        let decl: DeclSyntax
        /// The method's full name, e.g. `controller(_:didChange:at:for:newIndexPath:)`.
        let fullName: String
        let propertyName: String
    }

    /// The method that calls the closure stored in `binding`, or `nil` if it isn't a closure property
    /// or a method can't be made for it.
    private static func method(
        for binding: PatternBindingSyntax,
        delegateMethod: AttributeSyntax?,
        accessLevel: String,
        in context: some MacroExpansionContext
    ) -> Method? {
        guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              let type = binding.typeAnnotation?.type,
              let (functionType, isOptional) = closureType(type) else {
            return nil
        }

        // Inside a method with the same signature as a non-optional closure, `name(...)` calls the method itself;
        // only `name?(...)` is sure to call the closure.
        guard isOptional else {
            context.diagnose(Diagnostic(node: binding, message: ClosuresFromDelegateDiagnostic.notOptional(name)))
            return nil
        }

        let parameterCount = functionType.parameters.count
        let baseName: String
        let labels: [String]
        if let delegateMethod {
            guard let methodName = methodName(of: delegateMethod) else {
                context.diagnose(Diagnostic(node: delegateMethod, message: ClosuresFromDelegateDiagnostic.invalidMethodName))
                return nil
            }
            // A bare base name means unlabeled parameters.
            let methodLabels = methodName.labels ?? Array(repeating: "_", count: parameterCount)
            guard methodLabels.count == parameterCount else {
                context.diagnose(Diagnostic(
                    node: delegateMethod,
                    message: ClosuresFromDelegateDiagnostic.parameterCountMismatch(name, labels: methodLabels.count, parameters: parameterCount)
                ))
                return nil
            }
            (baseName, labels) = (methodName.baseName, methodLabels)
        } else {
            baseName = name
            labels = Array(repeating: "_", count: parameterCount)
        }

        // A method with no parameters and the property's name would clash with the property.
        guard parameterCount > 0 || baseName != name else {
            context.diagnose(Diagnostic(node: binding, message: ClosuresFromDelegateDiagnostic.noParameters(name)))
            return nil
        }

        var parameters: [String] = []
        var arguments: [String] = []
        for (index, (element, label)) in zip(functionType.parameters, labels).enumerated() {
            // Function types can't have argument labels, so a parameter is either `Type` or `_ name: Type`.
            let parameterName = element.secondName?.text
                ?? element.firstName.flatMap { $0.tokenKind == .wildcard ? nil : $0.text }
                ?? "arg\(index)"
            parameters.append("\(label) \(parameterName): \(element.type.trimmedDescription)")
            arguments.append(isInout(element.type) ? "&\(parameterName)" : parameterName)
        }

        let effects = functionType.effectSpecifiers
        let isAsync = effects?.asyncSpecifier != nil
        let isThrowing = effects?.throwsClause != nil
        let effectsText = effects.map { " \($0.trimmedDescription)" } ?? ""

        let returnType = functionType.returnClause.type
        let returnsVoid = ["Void", "()"].contains(returnType.trimmedDescription)

        // Calling an optional closure gives an optional result, which only fits an optional return type.
        if !returnsVoid && !isOptionalType(returnType) {
            context.diagnose(Diagnostic(node: binding, message: ClosuresFromDelegateDiagnostic.nonOptionalReturn(name)))
            return nil
        }

        let returnClause = returnsVoid ? "" : " -> \(returnType.trimmedDescription)"
        let call = (returnsVoid ? "" : "return ")
            + (isThrowing ? "try " : "")
            + (isAsync ? "await " : "")
            + "\(name)?(\(arguments.joined(separator: ", ")))"

        let decl: DeclSyntax = """
            \(raw: accessLevel)func \(raw: baseName)(\(raw: parameters.joined(separator: ", ")))\(raw: effectsText)\(raw: returnClause) {
                \(raw: call)
            }
            """
        let fullName = parameterCount == 0 ? baseName : "\(baseName)(\(labels.map { "\($0):" }.joined()))"
        return Method(decl: decl, fullName: fullName, propertyName: name)
    }

    /// The `responds(to:)` override, which is `false` for a generated method whose closure is `nil`.
    private static func respondsTo(_ methods: [Method], accessLevel: String) -> DeclSyntax {
        let checks = methods.map { method in
            """
                if aSelector == #selector(\(method.fullName)) {
                    return \(method.propertyName) != nil
                }
            """
        }
        return """
            \(raw: accessLevel)override func responds(to aSelector: Selector!) -> Bool {
            \(raw: checks.joined(separator: "\n"))
                return super.responds(to: aSelector)
            }
            """
    }

    /// The base name and argument labels in `@DelegateMethod("baseName(label:_:)")`, with no labels for
    /// `@DelegateMethod("baseName")`, or `nil` if it isn't a method name.
    private static func methodName(of attribute: AttributeSyntax) -> (baseName: String, labels: [String]?)? {
        guard let literal = attribute.arguments?.as(LabeledExprListSyntax.self)?.first?.expression.as(StringLiteralExprSyntax.self),
              literal.segments.count == 1,
              let text = literal.segments.first?.as(StringSegmentSyntax.self)?.content.text else {
            return nil
        }
        let isIdentifier = { (name: Substring) in
            name.first.map { $0 == "_" || $0.isLetter } == true && name.allSatisfy { $0 == "_" || $0.isLetter || $0.isNumber }
        }
        guard let open = text.firstIndex(of: "(") else {
            return isIdentifier(text[...]) ? (text, nil) : nil
        }
        let baseName = text[..<open]
        let inside = text[text.index(after: open)...]
        guard isIdentifier(baseName), inside.hasSuffix(")") else {
            return nil
        }
        let labelList = inside.dropLast()
        guard labelList.isEmpty || labelList.hasSuffix(":") else {
            return nil
        }
        let labels = labelList.split(separator: ":", omittingEmptySubsequences: false).dropLast()
        guard labels.allSatisfy(isIdentifier) else {
            return nil
        }
        return (String(baseName), labels.map(String.init))
    }

    /// The function type of a closure property, looking through `?`, `!`, parentheses and attributes like `@Sendable`.
    private static func closureType(_ type: TypeSyntax) -> (FunctionTypeSyntax, isOptional: Bool)? {
        var type = type
        var isOptional = false
        while true {
            if let functionType = type.as(FunctionTypeSyntax.self) {
                return (functionType, isOptional)
            } else if let optional = type.as(OptionalTypeSyntax.self) {
                isOptional = true
                type = optional.wrappedType
            } else if let optional = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
                isOptional = true
                type = optional.wrappedType
            } else if let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1, let element = tuple.elements.first {
                type = element.type
            } else if let attributed = type.as(AttributedTypeSyntax.self) {
                type = attributed.baseType
            } else {
                return nil
            }
        }
    }

    private static func isOptionalType(_ type: TypeSyntax) -> Bool {
        type.is(OptionalTypeSyntax.self)
            || type.is(ImplicitlyUnwrappedOptionalTypeSyntax.self)
            || type.as(IdentifierTypeSyntax.self)?.name.text == "Optional"
    }

    private static func isInout(_ type: TypeSyntax) -> Bool {
        type.as(AttributedTypeSyntax.self)?.specifiers.contains { $0.trimmedDescription == "inout" } ?? false
    }

    /// Whether the class inherits `NSObject` directly, the usual base class of a delegate.
    private static func inheritsNSObject(_ classDecl: ClassDeclSyntax) -> Bool {
        classDecl.inheritanceClause?.inheritedTypes.contains {
            ["NSObject", "ObjectiveC.NSObject"].contains($0.type.trimmedDescription)
        } ?? false
    }

    private static func overridesRespondsTo(_ classDecl: ClassDeclSyntax) -> Bool {
        classDecl.memberBlock.members.contains {
            $0.decl.as(FunctionDeclSyntax.self)?.name.text == "responds"
        }
    }

    /// The access level in `modifiers` followed by a space, e.g. `"public "`, or `""` for internal.
    private static func accessLevel(of modifiers: DeclModifierListSyntax) -> String {
        for modifier in modifiers where modifier.detail == nil {    // skip `private(set)`
            switch modifier.name.tokenKind {
            case .keyword(.open), .keyword(.public):
                return "public "
            case .keyword(.package), .keyword(.internal), .keyword(.fileprivate), .keyword(.private):
                return "\(modifier.name.text) "
            default:
                continue
            }
        }
        return ""
    }
}

/// Marks the delegate method a closure property implements; `@ClosuresFromDelegate` generates it.
public struct DelegateMethodMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        []
    }
}

enum ClosuresFromDelegateDiagnostic: DiagnosticMessage {
    case notAClass
    case notOptional(String)
    case noParameters(String)
    case nonOptionalReturn(String)
    case invalidMethodName
    case parameterCountMismatch(String, labels: Int, parameters: Int)

    var message: String {
        switch self {
        case .notAClass:
            "'@ClosuresFromDelegate' can only be applied to a class"
        case .notOptional(let name):
            "'\(name)' isn't optional, so a method for it would call itself; make the property optional"
        case .noParameters(let name):
            "'\(name)' has no parameters, so a method for it would have the same name as the property; name the method with '@DelegateMethod'"
        case .nonOptionalReturn(let name):
            "'\(name)' returns a non-optional value, which a method can't return when the closure is nil; make the return type optional or write the method yourself"
        case .invalidMethodName:
            "'@DelegateMethod' needs a method name like \"controller(_:didChange:at:for:newIndexPath:)\""
        case .parameterCountMismatch(let name, let labels, let parameters):
            "'@DelegateMethod' names a method with \(labels) parameter\(labels == 1 ? "" : "s"), but '\(name)' has \(parameters)"
        }
    }

    var diagnosticID: MessageID {
        let id = switch self {
        case .notAClass: "notAClass"
        case .notOptional: "notOptional"
        case .noParameters: "noParameters"
        case .nonOptionalReturn: "nonOptionalReturn"
        case .invalidMethodName: "invalidMethodName"
        case .parameterCountMismatch: "parameterCountMismatch"
        }
        return MessageID(domain: "ClosuresFromDelegate", id: id)
    }

    var severity: DiagnosticSeverity {
        switch self {
        case .notAClass, .invalidMethodName, .parameterCountMismatch: .error
        case .notOptional, .noParameters, .nonOptionalReturn: .warning
        }
    }
}
