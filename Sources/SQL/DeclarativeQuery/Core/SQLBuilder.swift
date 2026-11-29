import Foundation

private struct SQLBuilderStoredFragment: SQLable, _SQLPreparationSQLBuilderFragmentProviding {
    let _sqlBuilderSemanticFragment: _SQLPreparationSQLBuilderFragment

    var parts: [SQLPart] { _sqlBuilderSemanticFragment.parts }
}

extension SQLContent: _SQLPreparationSQLBuilderFragmentProviding {
    var _sqlBuilderSemanticFragment: _SQLPreparationSQLBuilderFragment {
        let parts = self.parts
        guard let snapshot = _SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: parts) else {
            return _SQLPreparationSQLBuilderFragment(parts: parts, kind: .untrusted)
        }
        return _SQLPreparationSQLBuilderFragment(
            parts: parts,
            kind: .statement,
            semanticSnapshot: snapshot
        )
    }
}

/// Fragment-first composition root.
///
/// Each expression is snapshotted as an ordinary SQL fragment. The builder
/// preserves source order and leaves whole-statement validation to the database.
@resultBuilder
public enum SQLBuilder {
    public protocol FinalizableItem {
        func finalize() -> SQLable
    }

    public struct NeutralItem: FinalizableItem {
        private let fragment: _SQLPreparationSQLBuilderFragment

        init(fragment: _SQLPreparationSQLBuilderFragment) {
            self.fragment = fragment
        }

        init(snapshotting parts: [SQLPart]) {
            self.fragment = _SQLPreparationSQLBuilderFragment(parts: parts, kind: .untrusted)
        }

        public func finalize() -> SQLable {
            SQLBuilderStoredFragment(_sqlBuilderSemanticFragment: fragment)
        }
    }

    public struct Partial<Current: FinalizableItem> {
        var completed: [SQLable]
        var current: Current

        init(completed: [SQLable], current: Current) {
            self.completed = completed
            self.current = current
        }
    }

    public struct FinalizedGroup<Source: FinalizableItem> {
        let fragments: [SQLable]

        init(fragments: [SQLable]) {
            self.fragments = fragments
        }
    }

    public struct ClosedRoot {
        let fragments: [SQLable]

        init(fragments: [SQLable]) {
            self.fragments = fragments
        }
    }

    public typealias Root = SQLContent

    public static func buildExpression(_ expression: any SQLable) -> NeutralItem {
        NeutralItem(fragment: captureExpression(expression))
    }

    public static func buildBlock() -> ClosedRoot {
        ClosedRoot(fragments: [])
    }

    public static func buildPartialBlock(first item: NeutralItem) -> Partial<NeutralItem> {
        Partial(completed: [], current: item)
    }

    public static func buildPartialBlock<C: FinalizableItem>(
        accumulated: Partial<C>,
        next item: NeutralItem
    ) -> Partial<NeutralItem> {
        Partial(
            completed: accumulated.completed + [accumulated.current.finalize()],
            current: item
        )
    }

    public static func buildPartialBlock<Source: FinalizableItem>(
        first group: FinalizedGroup<Source>
    ) -> ClosedRoot {
        ClosedRoot(fragments: group.fragments)
    }

    public static func buildPartialBlock<Source: FinalizableItem>(
        first group: FinalizedGroup<Source>?
    ) -> ClosedRoot {
        ClosedRoot(fragments: group?.fragments ?? [])
    }

    public static func buildPartialBlock<C: FinalizableItem, Source: FinalizableItem>(
        accumulated: Partial<C>,
        next group: FinalizedGroup<Source>
    ) -> ClosedRoot {
        ClosedRoot(
            fragments: accumulated.completed
                + [accumulated.current.finalize()]
                + group.fragments
        )
    }

    public static func buildPartialBlock<C: FinalizableItem, Source: FinalizableItem>(
        accumulated: Partial<C>,
        next group: FinalizedGroup<Source>?
    ) -> ClosedRoot {
        ClosedRoot(
            fragments: accumulated.completed
                + [accumulated.current.finalize()]
                + (group?.fragments ?? [])
        )
    }

    public static func buildPartialBlock<Source: FinalizableItem>(
        accumulated: ClosedRoot,
        next group: FinalizedGroup<Source>
    ) -> ClosedRoot {
        ClosedRoot(fragments: accumulated.fragments + group.fragments)
    }

    public static func buildPartialBlock<Source: FinalizableItem>(
        accumulated: ClosedRoot,
        next group: FinalizedGroup<Source>?
    ) -> ClosedRoot {
        ClosedRoot(fragments: accumulated.fragments + (group?.fragments ?? []))
    }

    public static func buildPartialBlock(
        accumulated: ClosedRoot,
        next item: NeutralItem
    ) -> Partial<NeutralItem> {
        Partial(completed: accumulated.fragments, current: item)
    }

    public static func buildOptional<C: FinalizableItem>(
        _ component: Partial<C>?
    ) -> FinalizedGroup<C>? {
        component.map {
            FinalizedGroup(fragments: $0.completed + [$0.current.finalize()])
        }
    }

    public static func buildEither<C: FinalizableItem>(
        first component: Partial<C>
    ) -> FinalizedGroup<C> {
        FinalizedGroup(fragments: component.completed + [component.current.finalize()])
    }

    public static func buildEither<C: FinalizableItem>(
        second component: Partial<C>
    ) -> FinalizedGroup<C> {
        FinalizedGroup(fragments: component.completed + [component.current.finalize()])
    }

    public static func buildArray<C: FinalizableItem>(
        _ components: [Partial<C>]
    ) -> FinalizedGroup<C> {
        FinalizedGroup(
            fragments: components.flatMap { $0.completed + [$0.current.finalize()] }
        )
    }

    public static func buildFinalResult(_ component: ClosedRoot) -> Root {
        lowerRoot(component.fragments)
    }

    public static func buildFinalResult<C: FinalizableItem>(
        _ component: Partial<C>
    ) -> Root {
        lowerRoot(component.completed + [component.current.finalize()])
    }

    public static func buildFinalResult<Source: FinalizableItem>(
        _ component: FinalizedGroup<Source>
    ) -> Root {
        lowerRoot(component.fragments)
    }

    public static func buildFinalResult<Source: FinalizableItem>(
        _ component: FinalizedGroup<Source>?
    ) -> Root {
        lowerRoot(component?.fragments ?? [])
    }

    static func lowerRoot(_ fragments: [SQLable]) -> SQLContent {
        var captured: [_SQLPreparationSQLBuilderFragment] = []
        captured.reserveCapacity(fragments.count)
        for fragment in fragments {
            if let provider = fragment as? any _SQLPreparationSQLBuilderFragmentProviding {
                captured.append(provider._sqlBuilderSemanticFragment)
            } else {
                captured.append(_SQLPreparationSQLBuilderFragment(
                    parts: fragment.parts,
                    kind: .untrusted
                ))
            }
        }
        let reduced = _SQLPreparationSQLBuilderSemanticReducer.reduce(captured)
        return SQL(SQLableParts(rawParts: reduced.parts))
    }

    private static func captureExpression(_ expression: any SQLable) -> _SQLPreparationSQLBuilderFragment {
        if let provider = expression as? any _SQLPreparationSQLBuilderFragmentProviding {
            return provider._sqlBuilderSemanticFragment.embedding()
        }

        if let carrier = expression as? any _SQLPreparationSemanticCarrier {
            let source = carrier._preparationSemanticSnapshot
            switch _SQLPreparationSemanticInstantiation.instantiateForSemanticEmbedding(source) {
            case .complete(let snapshot):
                let kind: _SQLPreparationSQLBuilderFragmentKind = snapshot.provenance.statementPayload == nil
                    ? .untrusted
                    : .statement
                return _SQLPreparationSQLBuilderFragment(
                    parts: snapshot.parts,
                    kind: kind,
                    semanticSnapshot: snapshot
                )
            case .unavailable:
                return _SQLPreparationSQLBuilderFragment(parts: source.parts, kind: .untrusted)
            }
        }

        let parts = expression.parts
        return _SQLPreparationSQLBuilderFragment(parts: parts, kind: .untrusted)
    }
}
