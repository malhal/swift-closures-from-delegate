import ClosuresFromDelegate
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacrosGenericTestSupport
import Testing

// Macro implementations build for the host, so the module isn't available when cross-compiling.
#if canImport(ClosuresFromDelegateMacros)
import ClosuresFromDelegateMacros

private let macroSpecs: [String: MacroSpec] = [
    "ClosuresFromDelegate": MacroSpec(type: ClosuresFromDelegateMacro.self),
    "DelegateMethod": MacroSpec(type: DelegateMethodMacro.self),
]

/// `assertMacroExpansion` reporting failures to Swift Testing.
private func assertExpansion(
    _ originalSource: String,
    expandedSource: String,
    diagnostics: [DiagnosticSpec] = [],
    sourceLocation: SourceLocation = #_sourceLocation
) {
    assertMacroExpansion(
        originalSource,
        expandedSource: expandedSource,
        diagnostics: diagnostics,
        macroSpecs: macroSpecs,
        indentationWidth: .spaces(4),
        failureHandler: { failure in
            Issue.record(Comment(rawValue: failure.message), sourceLocation: sourceLocation)
        }
    )
}

@Suite struct ExpansionTests {

    @Test func optionalClosure() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            final class MyProxy: NSObject {
                var didFinishTask: ((Data, _ error: Error?) -> Void)?
            }
            """,
            expandedSource: """
            final class MyProxy: NSObject {
                var didFinishTask: ((Data, _ error: Error?) -> Void)?

                func didFinishTask(_ arg0: Data, _ error: Error?) {
                    didFinishTask?(arg0, error)
                }

                override func responds(to aSelector: Selector!) -> Bool {
                    if aSelector == #selector(didFinishTask(_:_:)) {
                        return didFinishTask != nil
                    }
                    return super.responds(to: aSelector)
                }
            }
            """
        )
    }

    @Test func publicProperty() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            public final class MyProxy {
                public var didSelect: ((_ index: Int) -> Void)?
            }
            """,
            expandedSource: """
            public final class MyProxy {
                public var didSelect: ((_ index: Int) -> Void)?

                public func didSelect(_ index: Int) {
                    didSelect?(index)
                }
            }
            """
        )
    }

    @Test func optionalClosureWithOptionalReturnValue() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            final class MyProxy {
                var title: ((_ index: Int) -> String?)?
            }
            """,
            expandedSource: """
            final class MyProxy {
                var title: ((_ index: Int) -> String?)?

                func title(_ index: Int) -> String? {
                    return title?(index)
                }
            }
            """
        )
    }

    @Test func asyncThrowingSendableClosure() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            final class MyProxy {
                private(set) var load: (@Sendable (_ url: URL) async throws -> Void)?
            }
            """,
            expandedSource: """
            final class MyProxy {
                private(set) var load: (@Sendable (_ url: URL) async throws -> Void)?

                func load(_ url: URL) async throws {
                    try await load?(url)
                }
            }
            """
        )
    }

    @Test func inoutParameter() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            final class MyProxy {
                var adjust: ((_ value: inout Int) -> Void)?
            }
            """,
            expandedSource: """
            final class MyProxy {
                var adjust: ((_ value: inout Int) -> Void)?

                func adjust(_ value: inout Int) {
                    adjust?(&value)
                }
            }
            """
        )
    }

    @Test func skipsPropertiesThatAreNotInstanceClosures() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            final class MyProxy {
                var count: Int = 0
                static var shared: ((Int) -> Void)?
            }
            """,
            expandedSource: """
            final class MyProxy {
                var count: Int = 0
                static var shared: ((Int) -> Void)?
            }
            """
        )
    }

    @Test func delegateMethodNamesTheMethod() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            final class FetchDelegate {
                @DelegateMethod("controller(_:didChange:at:for:newIndexPath:)")
                var didChangeObject: ((Controller, Any, IndexPath?, ChangeType, _ newIndexPath: IndexPath?) -> Void)?
                @DelegateMethod("controllerDidChangeContent(_:)")
                var didChangeContent: ((Controller) -> Void)?
                @DelegateMethod("reset()")
                var onReset: (() -> Void)?
            }
            """,
            expandedSource: """
            final class FetchDelegate {
                var didChangeObject: ((Controller, Any, IndexPath?, ChangeType, _ newIndexPath: IndexPath?) -> Void)?
                var didChangeContent: ((Controller) -> Void)?
                var onReset: (() -> Void)?

                func controller(_ arg0: Controller, didChange arg1: Any, at arg2: IndexPath?, for arg3: ChangeType, newIndexPath newIndexPath: IndexPath?) {
                    didChangeObject?(arg0, arg1, arg2, arg3, newIndexPath)
                }

                func controllerDidChangeContent(_ arg0: Controller) {
                    didChangeContent?(arg0)
                }

                func reset() {
                    onReset?()
                }
            }
            """
        )
    }

    @Test func nsObjectSubclassGetsRespondsTo() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            public final class FetchDelegate: NSObject, NSFetchedResultsControllerDelegate {
                @DelegateMethod("controllerDidChangeContent(_:)")
                public var didChangeContent: ((Controller) -> Void)?
                @DelegateMethod("controllerWillChangeContent")
                var willChangeContent: ((Controller) -> Void)?
            }
            """,
            expandedSource: """
            public final class FetchDelegate: NSObject, NSFetchedResultsControllerDelegate {
                public var didChangeContent: ((Controller) -> Void)?
                var willChangeContent: ((Controller) -> Void)?

                public func controllerDidChangeContent(_ arg0: Controller) {
                    didChangeContent?(arg0)
                }

                func controllerWillChangeContent(_ arg0: Controller) {
                    willChangeContent?(arg0)
                }

                public override func responds(to aSelector: Selector!) -> Bool {
                    if aSelector == #selector(controllerDidChangeContent(_:)) {
                        return didChangeContent != nil
                    }
                    if aSelector == #selector(controllerWillChangeContent(_:)) {
                        return willChangeContent != nil
                    }
                    return super.responds(to: aSelector)
                }
            }
            """
        )
    }

    @Test func errorForInvalidMethodName() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            final class MyProxy {
                @DelegateMethod("controller(_:didChange")
                var didChange: ((Int, Int) -> Void)?
            }
            """,
            expandedSource: """
            final class MyProxy {
                var didChange: ((Int, Int) -> Void)?
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "'@DelegateMethod' needs a method name like \"controller(_:didChange:at:for:newIndexPath:)\"", line: 3, column: 5),
            ]
        )
    }

    @Test func errorForWrongNumberOfLabels() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            final class MyProxy {
                @DelegateMethod("controller(_:didChange:)")
                var didChange: ((Int) -> Void)?
            }
            """,
            expandedSource: """
            final class MyProxy {
                var didChange: ((Int) -> Void)?
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "'@DelegateMethod' names a method with 2 parameters, but 'didChange' has 1", line: 3, column: 5),
            ]
        )
    }

    @Test func warnsForNonOptionalClosure() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            final class MyProxy {
                var didSelect: (Int) -> Void = { _ in }
            }
            """,
            expandedSource: """
            final class MyProxy {
                var didSelect: (Int) -> Void = { _ in }
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "'didSelect' isn't optional, so a method for it would call itself; make the property optional",
                    line: 3,
                    column: 9,
                    severity: .warning
                ),
            ]
        )
    }

    @Test func warnsForClosureWithoutParameters() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            final class MyProxy {
                var ping: (() -> Void)?
            }
            """,
            expandedSource: """
            final class MyProxy {
                var ping: (() -> Void)?
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "'ping' has no parameters, so a method for it would have the same name as the property; name the method with '@DelegateMethod'",
                    line: 3,
                    column: 9,
                    severity: .warning
                ),
            ]
        )
    }

    @Test func warnsForOptionalClosureWithNonOptionalReturnValue() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            final class MyProxy {
                var shouldBegin: ((Int) -> Bool)?
            }
            """,
            expandedSource: """
            final class MyProxy {
                var shouldBegin: ((Int) -> Bool)?
            }
            """,
            diagnostics: [
                DiagnosticSpec(
                    message: "'shouldBegin' returns a non-optional value, which a method can't return when the closure is nil; make the return type optional or write the method yourself",
                    line: 3,
                    column: 9,
                    severity: .warning
                ),
            ]
        )
    }

    @Test func errorForNonClass() {
        assertExpansion(
            """
            @ClosuresFromDelegate
            struct MyProxy {
                var didFinish: ((Int) -> Void)?
            }
            """,
            expandedSource: """
            struct MyProxy {
                var didFinish: ((Int) -> Void)?
            }
            """,
            diagnostics: [
                DiagnosticSpec(message: "'@ClosuresFromDelegate' can only be applied to a class", line: 1, column: 1),
            ]
        )
    }
}
#endif

// MARK: - Using the macro

private protocol CounterDelegate: AnyObject {
    func counter(_ value: Int)
    func shouldCount(_ value: Int) -> Bool?
}

@ClosuresFromDelegate
private final class CounterProxy: CounterDelegate {
    var counter: ((_ value: Int) -> Void)?
    var shouldCount: ((_ value: Int) -> Bool?)?
}

@Suite struct UsageTests {

    @Test func methodsCallClosures() {
        let proxy = CounterProxy()
        var values: [Int] = []
        proxy.counter = { values.append($0) }
        proxy.shouldCount = { $0.isMultiple(of: 2) }

        let delegate: any CounterDelegate = proxy
        for value in 1...4 where delegate.shouldCount(value) ?? true {
            delegate.counter(value)
        }

        #expect(values == [2, 4])
    }

    @Test func methodDoesNothingWhenClosureIsNil() {
        let delegate: any CounterDelegate = CounterProxy()
        delegate.counter(1)
        #expect(delegate.shouldCount(1) == nil)
    }
}

// MARK: - Using the macro with an Objective-C delegator

#if canImport(CoreData)
import CoreData

@ClosuresFromDelegate
private final class FetchDelegate: NSObject, NSFetchedResultsControllerDelegate {
    @DelegateMethod("controllerDidChangeContent(_:)")
    var didChangeContent: ((NSFetchedResultsController<NSFetchRequestResult>) -> Void)?
    @DelegateMethod("controller(_:didChange:at:for:newIndexPath:)")
    var didChangeObject: ((NSFetchedResultsController<NSFetchRequestResult>, Any, IndexPath?, NSFetchedResultsChangeType, IndexPath?) -> Void)?
}

@Suite struct FetchedResultsControllerTests {

    /// An in-memory store with one entity, `Item`, which has a `name`.
    private func makeContext() throws -> NSManagedObjectContext {
        let name = NSAttributeDescription()
        name.name = "name"
        name.attributeType = .stringAttributeType
        let item = NSEntityDescription()
        item.name = "Item"
        item.properties = [name]
        let model = NSManagedObjectModel()
        model.entities = [item]

        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        return context
    }

    @Test func respondsOnlyToMethodsWithClosures() {
        let delegate = FetchDelegate()
        delegate.didChangeContent = { _ in }

        #expect(delegate.responds(to: #selector(NSFetchedResultsControllerDelegate.controllerDidChangeContent(_:))))
        #expect(!delegate.responds(to: #selector(NSFetchedResultsControllerDelegate.controller(_:didChange:at:for:newIndexPath:))))
        #expect(delegate.responds(to: #selector(NSObject.isEqual(_:))))
    }

    @MainActor @Test func controllerCallsClosures() throws {
        let context = try makeContext()
        let request = NSFetchRequest<NSFetchRequestResult>(entityName: "Item")
        request.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]
        let controller = NSFetchedResultsController(fetchRequest: request, managedObjectContext: context, sectionNameKeyPath: nil, cacheName: nil)

        let delegate = FetchDelegate()
        var changes: [(NSFetchedResultsChangeType, IndexPath?)] = []
        var contentChanges = 0
        delegate.didChangeObject = { _, _, _, type, newIndexPath in
            changes.append((type, newIndexPath))
        }
        delegate.didChangeContent = { _ in
            contentChanges += 1
        }
        // The controller checks which methods its delegate responds to when the delegate is set.
        controller.delegate = delegate
        try controller.performFetch()

        let item = NSManagedObject(entity: context.persistentStoreCoordinator!.managedObjectModel.entitiesByName["Item"]!, insertInto: context)
        item.setValue("A", forKey: "name")
        try context.save()

        #expect(changes.count == 1)
        #expect(changes.first?.0 == .insert)
        #expect(changes.first?.1 == IndexPath(indexes: [0, 0]))
        #expect(contentChanges == 1)
    }
}
#endif
