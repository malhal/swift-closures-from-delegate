# swift-closures-from-delegate

`@ClosuresFromDelegate` is a Swift macro that adds a method for every optional closure property of a class, which calls the closure. Use it to make a delegate whose methods are set as closures, instead of writing each method by hand.

## Usage

Name the delegate method each closure implements with `@DelegateMethod`:

```swift
import ClosuresFromDelegate
import CoreData

@ClosuresFromDelegate
final class FetchDelegate: NSObject, NSFetchedResultsControllerDelegate {
    @DelegateMethod("controllerWillChangeContent(_:)")
    var willChangeContent: ((NSFetchedResultsController<NSFetchRequestResult>) -> Void)?

    @DelegateMethod("controller(_:didChange:at:for:newIndexPath:)")
    var didChangeObject: ((NSFetchedResultsController<NSFetchRequestResult>, Any, IndexPath?, NSFetchedResultsChangeType, IndexPath?) -> Void)?

    @DelegateMethod("controllerDidChangeContent(_:)")
    var didChangeContent: ((NSFetchedResultsController<NSFetchRequestResult>) -> Void)?
}

let delegate = FetchDelegate()
delegate.didChangeObject = { _, object, indexPath, type, newIndexPath in
    print(type, object)
}
delegate.didChangeContent = { controller in
    print(controller.fetchedObjects?.count ?? 0)
}
// Set the closures first: the controller checks which methods its delegate implements when it's set.
controller.delegate = delegate
```

The macro adds:

```swift
func controllerWillChangeContent(_ arg0: NSFetchedResultsController<NSFetchRequestResult>) {
    willChangeContent?(arg0)
}

func controller(_ arg0: NSFetchedResultsController<NSFetchRequestResult>, didChange arg1: Any, at arg2: IndexPath?, for arg3: NSFetchedResultsChangeType, newIndexPath arg4: IndexPath?) {
    didChangeObject?(arg0, arg1, arg2, arg3, arg4)
}

func controllerDidChangeContent(_ arg0: NSFetchedResultsController<NSFetchRequestResult>) {
    didChangeContent?(arg0)
}

override func responds(to aSelector: Selector!) -> Bool {
    if aSelector == #selector(controllerWillChangeContent(_:)) {
        return willChangeContent != nil
    }
    if aSelector == #selector(controller(_:didChange:at:for:newIndexPath:)) {
        return didChangeObject != nil
    }
    if aSelector == #selector(controllerDidChangeContent(_:)) {
        return didChangeContent != nil
    }
    return super.responds(to: aSelector)
}
```

The `responds(to:)` override means the controller sees only the methods whose closures are set. In the example, `willChangeContent` is `nil`, so the controller treats `controllerWillChangeContent(_:)` as not implemented. This matters because `NSFetchedResultsController` decides what work to do from which methods its delegate implements, and so do many other delegators.

## Rules

- `@DelegateMethod` takes the method's full Swift name, with a label (or `_`) for each closure parameter, e.g. `"controller(_:didChange:at:for:newIndexPath:)"`. A bare name like `"controllerDidChangeContent"` means unlabeled parameters.
- Without `@DelegateMethod`, the method has the property's name and unlabeled parameters, e.g. `var scrollViewDidScroll: ((_ scrollView: UIScrollView) -> Void)?` gets `scrollViewDidScroll(_:)`.
- Parameters are named after the closure's parameter names (`_ scrollView:`), or `arg0`, `arg1`, … for parameters without names. `inout` parameters are passed with `&`.
- Each method gets the property's access level and the closure's `async` and `throws`.
- Closures can be wrapped in `?`, `!`, parentheses, and attributes like `@Sendable`.
- The `responds(to:)` override is added when the class directly inherits `NSObject`, unless the class has its own `responds(to:)`. Its `#selector`s need every method to be exposed to Objective-C. Methods that implement a requirement of an Objective-C protocol are, so a misspelled method name shows up as an error at its `#selector`.
- Static and non-closure properties are skipped.
- These closure properties are skipped with a warning:
  - Non-optional closures, because `name(...)` in the method would call the method itself.
  - Closures with a non-optional return type, because there'd be nothing to return when the closure is `nil`.
  - Closures with no parameters and no `@DelegateMethod`, because the method would have the property's name.

## Installation

Add the package to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/malhal/swift-closures-from-delegate", from: "1.0.0"),
]
```

and add `ClosuresFromDelegate` to your target's dependencies:

```swift
.product(name: "ClosuresFromDelegate", package: "swift-closures-from-delegate")
```

## Requirements

- Swift 6.0 or later
- macOS 10.15, iOS 13, tvOS 13, watchOS 6, Mac Catalyst 13, visionOS 1, or later

## License

MIT. See [LICENSE](LICENSE).
