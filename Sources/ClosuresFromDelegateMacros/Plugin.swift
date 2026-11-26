import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main
struct ClosuresFromDelegatePlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        ClosuresFromDelegateMacro.self,
        DelegateMethodMacro.self,
    ]
}
