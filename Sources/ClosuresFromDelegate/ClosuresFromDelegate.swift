/// Adds a method for every optional closure property of a class, which calls the closure.
///
/// Use it to make a delegate whose methods are set as closures. Name the delegate method each
/// property implements with ``DelegateMethod(_:)``:
///
/// ```swift
/// @ClosuresFromDelegate
/// final class FetchDelegate: NSObject, NSFetchedResultsControllerDelegate {
///     @DelegateMethod("controllerDidChangeContent(_:)")
///     var didChangeContent: ((NSFetchedResultsController<NSFetchRequestResult>) -> Void)?
/// }
/// ```
///
/// gets
///
/// ```swift
/// func controllerDidChangeContent(_ arg0: NSFetchedResultsController<NSFetchRequestResult>) {
///     didChangeContent?(arg0)
/// }
///
/// override func responds(to aSelector: Selector!) -> Bool {
///     if aSelector == #selector(controllerDidChangeContent(_:)) {
///         return didChangeContent != nil
///     }
///     return super.responds(to: aSelector)
/// }
/// ```
///
/// Without `@DelegateMethod`, the method has the property's name and unlabeled parameters, which
/// suits delegate methods like `scrollViewDidScroll(_:)`. Each method has the property's access level,
/// the closure's `async` and `throws`, and parameters named after the closure's parameter names, or
/// `arg0`, `arg1`, … for parameters without one.
///
/// When the class inherits `NSObject`, the `responds(to:)` override is `false` for a method whose
/// closure is `nil`, because delegators check it to decide which methods to call and what work to do.
/// Many delegators check only when the delegate is set, so set the closures before setting the delegate.
/// Every method then has to be exposed to Objective-C, which a method that implements a requirement of
/// an Objective-C protocol is; a misspelled method name is an error at its `#selector`.
///
/// Static and non-closure properties are skipped. These closure properties are skipped with a warning:
/// - non-optional ones, because `name(...)` in the method would call the method itself;
/// - ones with a non-optional return type, because there'd be nothing to return when the closure is `nil`;
/// - ones with no parameters and no `@DelegateMethod`, because the method would have the property's name.
@attached(member, names: arbitrary)
public macro ClosuresFromDelegate() = #externalMacro(module: "ClosuresFromDelegateMacros", type: "ClosuresFromDelegateMacro")

/// Names the delegate method that a closure property in a ``ClosuresFromDelegate()`` class implements,
/// e.g. `@DelegateMethod("controller(_:didChange:at:for:newIndexPath:)")`.
///
/// The name needs a label for each of the closure's parameters, `_` for none.
@attached(peer)
public macro DelegateMethod(_ name: String) = #externalMacro(module: "ClosuresFromDelegateMacros", type: "DelegateMethodMacro")
