import Foundation

/// Ordered FROM-item composition with local postfix ownership.
@resultBuilder
public enum FromBuilder {
    public protocol CurrentState: SQLBuilder.FinalizableItem {
        func asFromItem() -> FromItem
    }

    /// Completed result-builder boundary used by optional, branch, and loop composition.
    public protocol ControlFlowComponent {
        var finalizedFromItems: [FromItem] { get }
    }

    /// Local rendering identity carried with each completed FROM item.
    public struct FromItem {
        public enum Kind: Sendable {
            case source
            case joinContinuation
        }

        public let kind: Kind
        let parts: [SQLPart]
        let joinFragmentMetadata: _SQLPreparationJoinFragmentMetadata?
        let sourceFragment: _SQLPreparationSQLBuilderSourceFragment?
        let references: [_SQLPreparationSemanticReference]

        init(
            kind: Kind,
            parts: [SQLPart],
            joinFragmentMetadata: _SQLPreparationJoinFragmentMetadata? = nil,
            sourceFragment: _SQLPreparationSQLBuilderSourceFragment? = nil,
            references: [_SQLPreparationSemanticReference] = []
        ) {
            self.kind = kind
            self.parts = parts
            self.joinFragmentMetadata = joinFragmentMetadata
            self.sourceFragment = sourceFragment
            self.references = references
        }
    }

    public protocol SourceState {}

    public protocol AliasableCurrent: CurrentState {
        associatedtype Aliased: CurrentState
        func addingAlias(_ name: String) -> Aliased
    }

    public protocol NestedStatementCurrent: AliasableCurrent {
        var statementParts: [SQLPart] { get }
    }

    public protocol AliasableSourceState: SourceState {
        associatedtype Aliased: SourceState
    }

    public protocol ColumnListSourceState: SourceState {
        associatedtype WithColumns: SourceState
    }

    public enum SourceOpen: AliasableSourceState, ColumnListSourceState {
        public typealias Aliased = SourceAliased
        public typealias WithColumns = SourceAliasedColumns
    }

    public enum SourceAliased: ColumnListSourceState {
        public typealias WithColumns = SourceAliasedColumns
    }

    public enum SourceOrdinality: AliasableSourceState, ColumnListSourceState {
        public typealias Aliased = SourceOrdinalityAliased
        public typealias WithColumns = SourceOrdinalityAliasedColumns
    }

    public enum SourceOrdinalityAliased: ColumnListSourceState {
        public typealias WithColumns = SourceOrdinalityAliasedColumns
    }

    public enum SourceAliasedColumns: SourceState {}
    public enum SourceOrdinalityAliasedColumns: SourceState {}

    /// One snapshotted source with a statically typed local continuation state.
    public struct Source<State: SourceState>: CurrentState {
        let snapshot: [SQLPart]
        let sourceFragment: _SQLPreparationSQLBuilderSourceFragment?
        let references: [_SQLPreparationSemanticReference]

        init(
            snapshot: [SQLPart],
            sourceFragment: _SQLPreparationSQLBuilderSourceFragment? = nil,
            references: [_SQLPreparationSemanticReference] = []
        ) {
            self.snapshot = snapshot
            self.sourceFragment = sourceFragment
            self.references = references
        }

        public func finalize() -> SQLable {
            SQLableParts(rawParts: snapshot)
        }

        public func asFromItem() -> FromItem {
            FromItem(
                kind: .source,
                parts: snapshot,
                sourceFragment: sourceFragment,
                references: references
            )
        }
    }

    /// Open direct nested SELECT item before its FROM continuation.
    public struct NestedSelectOpen: NestedStatementCurrent {
        public let statementParts: [SQLPart]

        init(statementParts: [SQLPart]) {
            self.statementParts = statementParts
        }

        public func finalize() -> SQLable {
            SQLableParts(rawParts: FromBuilder.derivedParts(statementParts, alias: nil))
        }

        public func addingAlias(_ name: String) -> NestedAliased {
            NestedAliased(statementParts: statementParts, alias: name)
        }
    }

    /// Nested SELECT after its FROM/clause fragments, still aliasable.
    public struct NestedStatementOpen: NestedStatementCurrent {
        public let statementParts: [SQLPart]

        init(statementParts: [SQLPart]) {
            self.statementParts = statementParts
        }

        public func finalize() -> SQLable {
            SQLableParts(rawParts: FromBuilder.derivedParts(statementParts, alias: nil))
        }

        public func addingAlias(_ name: String) -> NestedAliased {
            NestedAliased(statementParts: statementParts, alias: name)
        }
    }

    /// Completed derived item. It cannot accept another alias or clause.
    public struct NestedAliased: CurrentState {
        let statementParts: [SQLPart]
        let alias: String

        init(statementParts: [SQLPart], alias: String) {
            self.statementParts = statementParts
            self.alias = alias
        }

        public func finalize() -> SQLable {
            SQLableParts(rawParts: FromBuilder.derivedParts(statementParts, alias: alias))
        }
    }

    public struct Partial<Current: CurrentState>: ControlFlowComponent {
        let completed: [FromItem]
        let current: Current

        init(completed: [FromItem], current: Current) {
            self.completed = completed
            self.current = current
        }

        func finalizedItems() -> [FromItem] {
            completed + [current.asFromItem()]
        }

        public var finalizedFromItems: [FromItem] { finalizedItems() }
    }

    public struct FinalizedGroup: ControlFlowComponent {
        let items: [FromItem]

        init(items: [FromItem]) {
            self.items = items
        }

        public var finalizedFromItems: [FromItem] { items }
    }

    public struct Closed: ControlFlowComponent {
        let items: [FromItem]

        init(items: [FromItem]) {
            self.items = items
        }

        public var finalizedFromItems: [FromItem] { items }
    }

    public struct EmptyClosed: ControlFlowComponent {
        public var finalizedFromItems: [FromItem] { [] }
    }

    /// Completed FROM clause lowered into one ordinary statement frame.
    public struct Result: SQLable, SQLBuilder.FinalizableItem,
        _SQLPreparationSQLBuilderFragmentProviding {
        private let children: [SQLPart]
        let joinFragmentMetadata: _SQLPreparationJoinFragmentMetadata?
        let sourceFragments: [_SQLPreparationSQLBuilderSourceFragment]
        let references: [_SQLPreparationSemanticReference]

        init(
            children: [SQLPart],
            joinFragmentMetadata: _SQLPreparationJoinFragmentMetadata?,
            sourceFragments: [_SQLPreparationSQLBuilderSourceFragment],
            references: [_SQLPreparationSemanticReference]
        ) {
            self.children = children
            self.joinFragmentMetadata = joinFragmentMetadata
            self.sourceFragments = sourceFragments
            self.references = references
        }

        public var parts: [SQLPart] {
            [SQLStructuralFramePart(region: .statement, children: children)]
        }

        public func finalize() -> SQLable { self }

        var _sqlBuilderSemanticFragment: _SQLPreparationSQLBuilderFragment {
            let parts = self.parts
            let snapshot = _SQLPreparationSemanticSnapshot(
                parts: parts,
                references: references
            )
            return _SQLPreparationSQLBuilderFragment(
                parts: parts,
                kind: .from(
                    sources: sourceFragments,
                    joinSafety: joinFragmentMetadata?.safety
                ),
                semanticSnapshot: snapshot
            )
        }
    }

    // MARK: - Expressions

    public static func buildExpression(_ expression: any SQLable) -> Source<SourceOpen> {
        let capture = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(expression)
        let relation: SQLPreparationRelationReference?
        let isContextSafe: Bool
        if expression is DB.Table || expression is DB.Schema.Table {
            relation = _SQLPreparationStructure.directRelation(in: capture.parts)
            isContextSafe = relation != nil
        } else {
            relation = nil
            isContextSafe = false
        }
        let references: [_SQLPreparationSemanticReference]
        if case .trusted(let snapshot) = capture {
            references = snapshot.references
        } else {
            references = []
        }
        return Source(
            snapshot: _SQLStructuralComposition.nestedEmbeddingParts(from: capture.parts),
            sourceFragment: _SQLPreparationSQLBuilderSourceFragment(
                relation: relation,
                isContextSafe: isContextSafe
            ),
            references: references
        )
    }

    public static func buildExpression(_ expression: SelectBuilder.Result) -> NestedSelectOpen {
        let fragment = expression._sqlBuilderSemanticFragment.embedding()
        return NestedSelectOpen(statementParts: fragment.parts)
    }

    public static func buildExpression(_ expression: Result) -> Result { expression }

    public static func buildExpression(_ request: SQLBuilder.AliasRequest) -> SQLBuilder.AliasRequest {
        request
    }

    public static func buildExpression(_ request: WhereClause) -> WhereClause { request }
    public static func buildExpression(_ request: HavingClause) -> HavingClause { request }
    public static func buildExpression(_ request: QualifyClause) -> QualifyClause { request }
    public static func buildExpression(_ request: GroupByClause) -> GroupByClause { request }
    public static func buildExpression(_ request: OrderByClause) -> OrderByClause { request }
    public static func buildExpression(_ request: LimitClause) -> LimitClause { request }
    public static func buildExpression(_ request: OffsetClause) -> OffsetClause { request }

    public static func buildExpression(_ request: WithOrdinalityRequest) -> WithOrdinalityRequest {
        request
    }

    public static func buildExpression(_ request: FromColumnsRequest) -> FromColumnsRequest {
        request
    }

    // MARK: - Straight-line composition

    public static func buildBlock() -> EmptyClosed { EmptyClosed() }

    public static func buildPartialBlock<State: SourceState>(
        first: Source<State>
    ) -> Partial<Source<State>> {
        Partial(completed: [], current: first)
    }

    public static func buildPartialBlock(first: NestedSelectOpen) -> Partial<NestedSelectOpen> {
        Partial(completed: [], current: first)
    }

    /// A completed FROM fragment may itself be used as a source item.
    public static func buildPartialBlock(first expression: Result) -> Partial<Source<SourceOpen>> {
        Partial(completed: [], current: derivedSource(expression))
    }

    public static func buildPartialBlock<Current: CurrentState>(
        accumulated: Partial<Current>,
        next: Source<SourceOpen>
    ) -> Partial<Source<SourceOpen>> {
        Partial(completed: accumulated.completed + [accumulated.current.asFromItem()], current: next)
    }

    public static func buildPartialBlock<Current: CurrentState>(
        accumulated: Partial<Current>,
        next: NestedSelectOpen
    ) -> Partial<NestedSelectOpen> {
        Partial(completed: accumulated.completed + [accumulated.current.asFromItem()], current: next)
    }

    /// A direct FROM after SELECT belongs to that nested statement.
    public static func buildPartialBlock(
        accumulated: Partial<NestedSelectOpen>,
        next: Result
    ) -> Partial<NestedStatementOpen> {
        Partial(
            completed: accumulated.completed,
            current: NestedStatementOpen(statementParts: appendStatementBody(accumulated.current.statementParts, next))
        )
    }

    /// Repeated nested statement fragments retain their literal source order.
    public static func buildPartialBlock(
        accumulated: Partial<NestedStatementOpen>,
        next: Result
    ) -> Partial<NestedStatementOpen> {
        Partial(
            completed: accumulated.completed,
            current: NestedStatementOpen(statementParts: appendStatementBody(accumulated.current.statementParts, next))
        )
    }

    /// A nested FROM without an immediately preceding SELECT is an ordinary item.
    public static func buildPartialBlock<Current: CurrentState>(
        accumulated: Partial<Current>,
        next: Result
    ) -> Partial<Source<SourceOpen>> {
        Partial(
            completed: accumulated.completed + [accumulated.current.asFromItem()],
            current: derivedSource(next)
        )
    }

    public static func buildPartialBlock<Current: NestedStatementCurrent>(
        accumulated: Partial<Current>,
        next: WhereClause
    ) -> Partial<NestedStatementOpen> {
        Partial(
            completed: accumulated.completed,
            current: NestedStatementOpen(statementParts: appendNestedFragment(
                accumulated.current.statementParts,
                next._sqlBuilderSemanticFragment.embedding()
            ))
        )
    }

    public static func buildPartialBlock<Current: NestedStatementCurrent>(
        accumulated: Partial<Current>,
        next: HavingClause
    ) -> Partial<NestedStatementOpen> {
        Partial(
            completed: accumulated.completed,
            current: NestedStatementOpen(statementParts: appendNestedFragment(
                accumulated.current.statementParts,
                _SQLPreparationSQLBuilderFragment(parts: next.parts, kind: .untrusted)
            ))
        )
    }

    public static func buildPartialBlock<Current: NestedStatementCurrent>(
        accumulated: Partial<Current>,
        next: QualifyClause
    ) -> Partial<NestedStatementOpen> {
        Partial(
            completed: accumulated.completed,
            current: NestedStatementOpen(statementParts: appendNestedFragment(
                accumulated.current.statementParts,
                _SQLPreparationSQLBuilderFragment(parts: next.parts, kind: .untrusted)
            ))
        )
    }

    public static func buildPartialBlock<Current: NestedStatementCurrent>(
        accumulated: Partial<Current>,
        next: GroupByClause
    ) -> Partial<NestedStatementOpen> {
        Partial(
            completed: accumulated.completed,
            current: NestedStatementOpen(statementParts: appendNestedFragment(
                accumulated.current.statementParts,
                _SQLPreparationSQLBuilderFragment(parts: next.parts, kind: .untrusted)
            ))
        )
    }

    public static func buildPartialBlock<Current: NestedStatementCurrent>(
        accumulated: Partial<Current>,
        next: OrderByClause
    ) -> Partial<NestedStatementOpen> {
        Partial(
            completed: accumulated.completed,
            current: NestedStatementOpen(statementParts: appendNestedFragment(
                accumulated.current.statementParts,
                next._sqlBuilderSemanticFragment.embedding()
            ))
        )
    }

    public static func buildPartialBlock<Current: NestedStatementCurrent>(
        accumulated: Partial<Current>,
        next: LimitClause
    ) -> Partial<NestedStatementOpen> {
        Partial(
            completed: accumulated.completed,
            current: NestedStatementOpen(statementParts: appendNestedFragment(
                accumulated.current.statementParts,
                next._sqlBuilderSemanticFragment.embedding()
            ))
        )
    }

    public static func buildPartialBlock<Current: NestedStatementCurrent>(
        accumulated: Partial<Current>,
        next: OffsetClause
    ) -> Partial<NestedStatementOpen> {
        Partial(
            completed: accumulated.completed,
            current: NestedStatementOpen(statementParts: appendNestedFragment(
                accumulated.current.statementParts,
                next._sqlBuilderSemanticFragment.embedding()
            ))
        )
    }

    public static func buildPartialBlock<Current: AliasableCurrent>(
        accumulated: Partial<Current>,
        next: SQLBuilder.AliasRequest
    ) -> Partial<Current.Aliased> {
        Partial(completed: accumulated.completed, current: accumulated.current.addingAlias(next.name))
    }

    public static func buildPartialBlock(
        accumulated: Partial<Source<SourceOpen>>,
        next: WithOrdinalityRequest
    ) -> Partial<Source<SourceOrdinality>> {
        var parts = accumulated.current.snapshot
        parts.append(o: .space, .custom("WITH"), .space, .custom("ORDINALITY"))
        return Partial(completed: accumulated.completed, current: Source(
            snapshot: parts,
            sourceFragment: accumulated.current.sourceFragment,
            references: accumulated.current.references
        ))
    }

    public static func buildPartialBlock(
        accumulated: Partial<Source<SourceAliased>>,
        next: WithOrdinalityRequest
    ) -> Partial<Source<SourceOrdinalityAliased>> {
        var parts = accumulated.current.snapshot
        parts.append(o: .space, .custom("WITH"), .space, .custom("ORDINALITY"))
        return Partial(completed: accumulated.completed, current: Source(
            snapshot: parts,
            sourceFragment: accumulated.current.sourceFragment,
            references: accumulated.current.references
        ))
    }

    public static func buildPartialBlock<Current: ColumnListSourceState>(
        accumulated: Partial<Source<Current>>,
        next: FromColumnsRequest
    ) -> Partial<Source<Current.WithColumns>> {
        var parts = accumulated.current.snapshot
        if !next.names.isEmpty {
            parts.append(o: .space, .openBracket)
            for (index, name) in next.names.enumerated() {
                if index > 0 { parts.append(o: .comma, .space) }
                parts.append(SQLPartAlias(name))
            }
            parts.append(o: .closeBracket)
        }
        return Partial(completed: accumulated.completed, current: Source(
            snapshot: parts,
            sourceFragment: accumulated.current.sourceFragment,
            references: accumulated.current.references
        ))
    }

    // MARK: - Control-flow boundaries

    public static func buildOptional(_ component: (any ControlFlowComponent)?) -> FinalizedGroup? {
        component.map { FinalizedGroup(items: $0.finalizedFromItems) }
    }

    public static func buildEither<Component: ControlFlowComponent>(
        first component: Component
    ) -> FinalizedGroup {
        FinalizedGroup(items: component.finalizedFromItems)
    }

    public static func buildEither<Component: ControlFlowComponent>(
        second component: Component
    ) -> FinalizedGroup {
        FinalizedGroup(items: component.finalizedFromItems)
    }

    public static func buildArray<Component: ControlFlowComponent>(
        _ components: [Component]
    ) -> FinalizedGroup {
        FinalizedGroup(items: components.flatMap(\.finalizedFromItems))
    }

    // MARK: - Ordered list assembly

    public static func buildPartialBlock<Current: CurrentState>(
        accumulated: Partial<Current>,
        next group: FinalizedGroup
    ) -> Closed {
        Closed(items: accumulated.completed + [accumulated.current.asFromItem()] + group.items)
    }

    public static func buildPartialBlock<Current: CurrentState>(
        accumulated: Partial<Current>,
        next group: FinalizedGroup?
    ) -> Closed {
        Closed(items: accumulated.completed + [accumulated.current.asFromItem()] + (group?.items ?? []))
    }

    public static func buildPartialBlock(first group: FinalizedGroup) -> Closed {
        Closed(items: group.items)
    }

    public static func buildPartialBlock(first group: FinalizedGroup?) -> Closed {
        Closed(items: group?.items ?? [])
    }

    public static func buildPartialBlock(first empty: EmptyClosed) -> Closed {
        Closed(items: [])
    }

    public static func buildPartialBlock(
        accumulated: Closed,
        next group: FinalizedGroup
    ) -> Closed {
        Closed(items: accumulated.items + group.items)
    }

    public static func buildPartialBlock(
        accumulated: Closed,
        next group: FinalizedGroup?
    ) -> Closed {
        Closed(items: accumulated.items + (group?.items ?? []))
    }

    public static func buildPartialBlock(
        accumulated: Closed,
        next empty: EmptyClosed
    ) -> Closed {
        accumulated
    }

    public static func buildPartialBlock(
        accumulated: Closed,
        next: Source<SourceOpen>
    ) -> Partial<Source<SourceOpen>> {
        Partial(completed: accumulated.items, current: next)
    }

    public static func buildPartialBlock(
        accumulated: Closed,
        next: NestedSelectOpen
    ) -> Partial<NestedSelectOpen> {
        Partial(completed: accumulated.items, current: next)
    }

    public static func buildPartialBlock(
        accumulated: Closed,
        next: Result
    ) -> Partial<Source<SourceOpen>> {
        Partial(completed: accumulated.items, current: derivedSource(next))
    }

    // MARK: - Final result

    public static func buildFinalResult<Current: CurrentState>(
        _ component: Partial<Current>
    ) -> Result {
        makeResult(component.finalizedItems())
    }

    public static func buildFinalResult(_ component: Closed) -> Result {
        makeResult(component.items)
    }

    public static func buildFinalResult(_ component: FinalizedGroup) -> Result {
        makeResult(component.items)
    }

    public static func buildFinalResult(_ component: FinalizedGroup?) -> Result {
        makeResult(component?.items ?? [])
    }

    public static func buildFinalResult(_ component: EmptyClosed) -> Result {
        makeResult([])
    }

    static func conciseResult(from sources: [any SQLable]) -> Result {
        let items = sources.map { buildExpression($0).asFromItem() }
        return makeResult(items)
    }

    private static func makeResult(_ items: [FromItem]) -> Result {
        var children: [SQLPart] = []
        children.append(o: .custom("FROM"), .space)
        var hasItem = false
        var joinFragmentMetadata: _SQLPreparationJoinFragmentMetadata?
        var sourceFragments: [_SQLPreparationSQLBuilderSourceFragment] = []
        var references: [_SQLPreparationSemanticReference] = []
        for item in items {
            guard !item.parts.isEmpty else { continue }
            if case .source = item.kind {
                sourceFragments.append(item.sourceFragment ?? _SQLPreparationSQLBuilderSourceFragment(
                    relation: nil,
                    isContextSafe: false
                ))
            }
            references.append(contentsOf: item.joinFragmentMetadata?.references ?? item.references)
            if let itemMetadata = item.joinFragmentMetadata {
                joinFragmentMetadata = joinFragmentMetadata.map { $0.combining(itemMetadata) } ?? itemMetadata
            }
            if hasItem {
                switch item.kind {
                case .source:
                    children.append(o: .comma, .space)
                case .joinContinuation:
                    children.append(o: .space)
                }
            }
            children.append(contentsOf: item.parts)
            hasItem = true
        }
        return Result(
            children: children,
            joinFragmentMetadata: joinFragmentMetadata,
            sourceFragments: sourceFragments,
            references: references
        )
    }

    private static func derivedSource(_ result: Result) -> Source<SourceOpen> {
        let fragment = result._sqlBuilderSemanticFragment.embedding()
        return Source(
            snapshot: _SQLStructuralComposition.nestedEmbeddingParts(from: fragment.parts),
            references: fragment.semanticSnapshot?.references ?? []
        )
    }

    private static func appendStatementBody(_ statementParts: [SQLPart], _ result: Result) -> [SQLPart] {
        appendNestedFragment(
            statementParts,
            result._sqlBuilderSemanticFragment.embedding()
        )
    }

    private static func appendNestedFragment(
        _ statementParts: [SQLPart],
        _ fragment: _SQLPreparationSQLBuilderFragment
    ) -> [SQLPart] {
        guard !fragment.parts.isEmpty else { return statementParts }
        let baseSnapshot = _SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: statementParts)
        let base = _SQLPreparationSQLBuilderFragment(
            parts: statementParts,
            kind: baseSnapshot == nil ? .untrusted : .statement,
            semanticSnapshot: baseSnapshot
        )
        return _SQLPreparationSQLBuilderSemanticReducer.reduce([base, fragment]).parts
    }

    private static func derivedParts(_ statementParts: [SQLPart], alias: String?) -> [SQLPart] {
        var parts: [SQLPart] = [SQLPartOperator.openBracket]
        parts.append(SQLStructuralFramePart(region: .statement, children: statementParts))
        parts.append(SQLPartOperator.closeBracket)
        if let alias {
            parts.append(o: .space, .custom("AS"), .space)
            parts.append(SQLPartAlias(alias))
        }
        return parts
    }
}
public extension FromBuilder.CurrentState {
    func asFromItem() -> FromBuilder.FromItem {
        let joinMetadata = (self as? any _SQLPreparationJoinFragmentProviding)?._joinFragmentMetadata
        let isJoinState = self is any JoinBuilder.JoinState
        let effectiveJoinMetadata = joinMetadata ?? (isJoinState
            ? _SQLPreparationJoinFragmentMetadata(safety: .unsafe, references: [])
            : nil)
        return FromBuilder.FromItem(
            kind: isJoinState || effectiveJoinMetadata != nil ? .joinContinuation : .source,
            parts: finalize().parts,
            joinFragmentMetadata: effectiveJoinMetadata,
            sourceFragment: nestedSourceFragment(from: self),
            references: effectiveJoinMetadata?.references ?? nestedSourceReferences(from: self)
        )
    }

    private func nestedSourceFragment(
        from item: any FromBuilder.CurrentState
    ) -> _SQLPreparationSQLBuilderSourceFragment? {
        let statementParts: [SQLPart]?
        if let nested = item as? any FromBuilder.NestedStatementCurrent {
            statementParts = nested.statementParts
        } else if let nested = item as? FromBuilder.NestedAliased {
            statementParts = nested.statementParts
        } else {
            statementParts = nil
        }
        guard let statementParts,
              let snapshot = _SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: statementParts),
              let payload = snapshot.provenance.statementPayload else {
            return nil
        }
        let isContextSafe: Bool
        if case .preserving = payload.connectionContext {
            isContextSafe = true
        } else {
            isContextSafe = false
        }
        return _SQLPreparationSQLBuilderSourceFragment(
            relation: nil,
            isContextSafe: isContextSafe
        )
    }

    private func nestedSourceReferences(
        from item: any FromBuilder.CurrentState
    ) -> [_SQLPreparationSemanticReference] {
        let statementParts: [SQLPart]?
        if let nested = item as? any FromBuilder.NestedStatementCurrent {
            statementParts = nested.statementParts
        } else if let nested = item as? FromBuilder.NestedAliased {
            statementParts = nested.statementParts
        } else {
            statementParts = nil
        }
        return statementParts.flatMap {
            _SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: $0)?.references
        } ?? []
    }
}

extension FromBuilder.Source: FromBuilder.AliasableCurrent where State: FromBuilder.AliasableSourceState {
    public typealias Aliased = FromBuilder.Source<State.Aliased>

    public func addingAlias(_ name: String) -> Aliased {
        var parts = snapshot
        parts.append(o: .space, .custom("AS"), .space)
        parts.append(SQLPartAlias(name))
        return FromBuilder.Source<State.Aliased>(
            snapshot: parts,
            sourceFragment: sourceFragment,
            references: references
        )
    }
}
