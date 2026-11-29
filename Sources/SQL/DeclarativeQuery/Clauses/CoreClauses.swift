import Foundation

/// A typed WHERE clause request: an independently renderable SQL fragment
/// that may also participate in specialized local builder composition.
public struct WhereClause: SQLable, _SQLPreparationSQLBuilderFragmentProviding {
    let predicateParts: [SQLPart]
    let predicateSemanticCapture: _SQLPreparationSemanticCapture

    init(predicateCapture: _SQLPreparationSemanticCapture) {
        predicateParts = predicateCapture.parts
        predicateSemanticCapture = predicateCapture
    }

    public var parts: [SQLPart] {
        guard !predicateParts.isEmpty else { return [] }
        return SQL.`where`(SQLableParts(rawParts: predicateParts)).parts
    }

    var _sqlBuilderSemanticFragment: _SQLPreparationSQLBuilderFragment {
        let parts = self.parts
        let snapshot: _SQLPreparationSemanticSnapshot?
        if case .trusted(let predicateSnapshot) = predicateSemanticCapture {
            let predicateShape = predicateSnapshot.provenance.predicateShape ?? .unavailable
            let provenance = _SQLPreparationSemanticProvenance(
                statementPayload: _SQLPreparationStatementPayload(
                    connectionContext: .preserving,
                    shape: .unavailable,
                    predicateShape: predicateShape
                ),
                references: predicateSnapshot.references
            )
            snapshot = _SQLPreparationSemanticSnapshot(parts: parts, provenance: provenance)
        } else {
            snapshot = nil
        }
        return _SQLPreparationSQLBuilderFragment(
            parts: parts,
            kind: .whereClause,
            semanticSnapshot: snapshot
        )
    }
}

/// A typed HAVING clause request: an independently renderable SQL fragment
/// that may also participate in specialized local builder composition.
public struct HavingClause: SQLable {
    let predicateParts: [SQLPart]

    init(predicateParts: [SQLPart]) {
        self.predicateParts = predicateParts
    }

    public var parts: [SQLPart] {
        guard !predicateParts.isEmpty else { return [] }
        return SQL.having(SQLableParts(rawParts: predicateParts)).parts
    }
}

/// A typed QUALIFY clause request: an independently renderable SQL fragment
/// that may also participate in specialized local builder composition.
public struct QualifyClause: SQLable {
    let predicateParts: [SQLPart]

    init(predicateParts: [SQLPart]) {
        self.predicateParts = predicateParts
    }

    public var parts: [SQLPart] {
        guard !predicateParts.isEmpty else { return [] }
        return SQL.qualify(SQLableParts(rawParts: predicateParts)).parts
    }
}

/// A typed GROUP BY clause request: an independently renderable SQL fragment
/// that may also participate in specialized local builder composition.
public struct GroupByClause: SQLable {
    let expressionParts: [[SQLPart]]

    init(expressionParts: [[SQLPart]]) {
        self.expressionParts = expressionParts
    }

    public var parts: [SQLPart] {
        let expressions = expressionParts.filter { !$0.isEmpty }
        guard !expressions.isEmpty else { return [] }
        return SQL.groupBy(expressions.map { SQLableParts(rawParts: $0) as SQLable }).parts
    }
}

/// A typed ORDER BY clause request: an independently renderable SQL fragment
/// that may also participate in specialized local builder composition.
public struct OrderByClause: SQLable, _SQLPreparationSQLBuilderFragmentProviding {
    let items: [OrderByItem]
    let isContextSafe: Bool
    let references: [_SQLPreparationSemanticReference]

    init(items: [OrderByItem]) {
        var isContextSafe = !items.isEmpty
        var references: [_SQLPreparationSemanticReference] = []
        let normalizedItems = items.compactMap { item -> OrderByItem? in
            let capturedElements = item.elements.compactMap { element -> SQLable? in
                let capture = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(element)
                if _SQLPreparationStructure.directColumn(in: capture.parts) == nil {
                    isContextSafe = false
                }
                if case .trusted(let snapshot) = capture {
                    references.append(contentsOf: snapshot.references)
                }
                guard !capture.parts.isEmpty else { return nil }
                return SQLableParts(rawParts: capture.parts)
            }
            guard !capturedElements.isEmpty else { return nil }
            return OrderByItem(elements: capturedElements, direction: item.direction, nulls: item.nulls)
        }
        self.items = normalizedItems
        self.isContextSafe = isContextSafe && !normalizedItems.isEmpty
        self.references = references
    }

    public var parts: [SQLPart] {
        guard !items.isEmpty else { return [] }
        return SQL.orderBy(items).parts
    }

    var _sqlBuilderSemanticFragment: _SQLPreparationSQLBuilderFragment {
        let parts = self.parts
        return _SQLPreparationSQLBuilderFragment(
            parts: parts,
            kind: .clause(isContextSafe: isContextSafe),
            semanticSnapshot: _SQLPreparationSemanticSnapshot(parts: parts, references: references)
        )
    }
}

/// A typed LIMIT clause request: an independently renderable SQL fragment
/// that may also participate in specialized local builder composition.
public struct LimitClause: SQLable, _SQLPreparationSQLBuilderFragmentProviding {
    let countParts: [SQLPart]
    let isContextSafe: Bool
    let references: [_SQLPreparationSemanticReference]

    init(capture: _SQLPreparationSemanticCapture) {
        self.countParts = capture.parts
        self.isContextSafe = _SQLPreparationStatementComposition.isSafeLimitOffsetValue(capture.parts)
        if case .trusted(let snapshot) = capture {
            self.references = snapshot.references
        } else {
            self.references = []
        }
    }

    public var parts: [SQLPart] {
        guard !countParts.isEmpty else { return [] }
        return SQL.limit(SQLableParts(rawParts: countParts)).parts
    }

    var _sqlBuilderSemanticFragment: _SQLPreparationSQLBuilderFragment {
        let parts = self.parts
        return _SQLPreparationSQLBuilderFragment(
            parts: parts,
            kind: .clause(isContextSafe: isContextSafe),
            semanticSnapshot: _SQLPreparationSemanticSnapshot(parts: parts, references: references)
        )
    }
}

/// A typed OFFSET clause request: an independently renderable SQL fragment
/// that may also participate in specialized local builder composition.
public struct OffsetClause: SQLable, _SQLPreparationSQLBuilderFragmentProviding {
    let countParts: [SQLPart]
    let isContextSafe: Bool
    let references: [_SQLPreparationSemanticReference]

    init(capture: _SQLPreparationSemanticCapture) {
        self.countParts = capture.parts
        self.isContextSafe = _SQLPreparationStatementComposition.isSafeLimitOffsetValue(capture.parts)
        if case .trusted(let snapshot) = capture {
            self.references = snapshot.references
        } else {
            self.references = []
        }
    }

    public var parts: [SQLPart] {
        guard !countParts.isEmpty else { return [] }
        return SQL.offset(SQLableParts(rawParts: countParts)).parts
    }

    var _sqlBuilderSemanticFragment: _SQLPreparationSQLBuilderFragment {
        let parts = self.parts
        return _SQLPreparationSQLBuilderFragment(
            parts: parts,
            kind: .clause(isContextSafe: isContextSafe),
            semanticSnapshot: _SQLPreparationSemanticSnapshot(parts: parts, references: references)
        )
    }
}

/// Creates a WHERE clause request using the established predicate grammar.
public func Where(
    @PredicateBuilder _ body: () -> PredicateBuilder.Components
) -> WhereClause {
    WhereClause(predicateCapture: _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(body()))
}

public func Where(_ predicate: any SQLable) -> WhereClause {
    WhereClause(predicateCapture: _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(predicate))
}

/// Creates a HAVING clause request using the established predicate grammar.
public func Having(
    @PredicateBuilder _ body: () -> PredicateBuilder.Components
) -> HavingClause {
    HavingClause(predicateParts: body().parts)
}

public func Having(_ predicate: any SQLable) -> HavingClause {
    HavingClause(predicateParts: predicate.parts)
}

/// Creates a QUALIFY clause request using the established predicate grammar.
public func Qualify(
    @PredicateBuilder _ body: () -> PredicateBuilder.Components
) -> QualifyClause {
    QualifyClause(predicateParts: body().parts)
}

public func Qualify(_ predicate: any SQLable) -> QualifyClause {
    QualifyClause(predicateParts: predicate.parts)
}

/// Creates a GROUP BY request using the existing grouping expression grammar.
public func GroupBy(
    @GroupByBuilder _ body: () -> GroupByBuilder.Result
) -> GroupByClause {
    GroupByClause(expressionParts: body().expressionParts)
}

public func GroupBy(
    _ first: any SQLable,
    _ rest: any SQLable...
) -> GroupByClause {
    let expressionParts = ([first] + rest).map(\.parts).filter { !$0.isEmpty }
    return GroupByClause(expressionParts: expressionParts)
}

/// Creates an ORDER BY request using existing `OrderByItem` values.
public func OrderBy(
    @OrderByBuilder _ body: () -> OrderByBuilder.Result
) -> OrderByClause {
    OrderByClause(items: body().items)
}

public func OrderBy(
    _ first: OrderByItem,
    _ rest: OrderByItem...
) -> OrderByClause {
    OrderByClause(items: [first] + rest)
}

/// Creates a concise single-expression ORDER BY request.
public func OrderBy(
    _ expression: any SQLable,
    _ direction: OrderByItem.Direction
) -> OrderByClause {
    OrderByClause(items: [OrderByItem.direction(direction, expression)])
}

/// Creates a LIMIT request. Empty `parts` render as an empty fragment, omitting the clause.
public func Limit(_ count: any SQLable) -> LimitClause {
    LimitClause(capture: _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(count))
}

/// Creates an OFFSET request. Empty `parts` render as an empty fragment, omitting the clause.
public func Offset(_ count: any SQLable) -> OffsetClause {
    OffsetClause(capture: _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(count))
}
