import Foundation

@resultBuilder
public enum InsertBuilder {
    public struct Fragment {
        enum Content {
            case columns(FromColumnsRequest)
            case values(Values)
        }

        let content: Content

        init(_ content: Content) {
            self.content = content
        }
    }

    public struct Result {
        let fragments: [Fragment]

        init(fragments: [Fragment]) {
            self.fragments = fragments
        }
    }

    public static func buildExpression(_ columns: FromColumnsRequest) -> Fragment {
        Fragment(.columns(columns))
    }

    public static func buildExpression(_ values: Values) -> Fragment {
        Fragment(.values(values))
    }

    public static func buildBlock() -> Result {
        Result(fragments: [])
    }

    public static func buildPartialBlock(first fragment: Fragment) -> Result {
        Result(fragments: [fragment])
    }

    public static func buildPartialBlock(
        accumulated: Result,
        next fragment: Fragment
    ) -> Result {
        Result(fragments: accumulated.fragments + [fragment])
    }

    public static func buildOptional(_ component: Result?) -> Result {
        component ?? Result(fragments: [])
    }

    public static func buildEither(first component: Result) -> Result {
        component
    }

    public static func buildEither(second component: Result) -> Result {
        component
    }

    public static func buildArray(_ components: [Result]) -> Result {
        Result(fragments: components.flatMap(\.fragments))
    }
}

/// The declarative result-builder INSERT. It is the only new flat trusted
/// statement carrier in this wave: the initializer snapshots the target once,
/// executes the body once, lowers the exact flat parts once, and builds one
/// immutable semantic snapshot matching those exact parts. The parts getter
/// returns those already-owned flat parts, so re-rendering and copying never
/// re-execute a field value and never re-freshen occurrence IDs. Manual
/// `SQLableParts(rawParts: insert.parts)` reconstruction stays untrusted.
public struct Insert: SQLable, _SQLPreparationSemanticCarrier {
    private let loweredParts: [SQLPart]
    let _preparationSemanticSnapshot: _SQLPreparationSemanticSnapshot

    public init(
        _ target: any SQLable,
        @InsertBuilder _ body: () -> InsertBuilder.Result
    ) {
        let targetParts = target.parts
        let bodyFragments = body().fragments

        var result: [SQLPart] = []
        result.append(o: .insert, .space, .into, .space)
        result.append(contentsOf: targetParts)
        let relation = _SQLPreparationStructure.directRelation(in: targetParts)

        var references: [_SQLPreparationSemanticReference] = []
        var mappingIsExact = true
        var nonEmptyColumnsCount = 0
        var valuesCount = 0
        var orderIsColumnsThenValues = true
        var columns: [SQLPreparationColumnReference]?
        var singleRowBindings: [_SQLPreparationDMLBinding]?
        var singleRowFieldCount: Int?

        for fragment in bodyFragments {
            switch fragment.content {
            case .columns(let request):
                guard !request.names.isEmpty else { continue }
                if valuesCount > 0 {
                    orderIsColumnsThenValues = false
                }
                nonEmptyColumnsCount += 1
                result.append(o: .space, .openBracket)
                for (index, name) in request.names.enumerated() {
                    if index > 0 { result.append(o: .comma, .space) }
                    result.append(SQLPartAlias(name))
                }
                result.append(o: .closeBracket)
                let namesAreKnown = request.names.allSatisfy { !$0.isEmpty }
                columns = namesAreKnown
                    ? request.names.map {
                        SQLPreparationColumnReference(
                            catalog: nil,
                            schema: nil,
                            table: nil,
                            column: $0
                        )
                    }
                    : nil

            case .values(let values):
                valuesCount += 1
                result.append(o: .space, .custom("VALUES"), .space)
                let rowPrefix = SQLHybridOperator(
                    SQLPartOperator("("),
                    SQLPartOperator("ROW("),
                    SQLPartOperator("(")
                )
                var fragmentSingleRowBindings: [_SQLPreparationDMLBinding]?
                var fragmentSingleRowFieldCount: Int?
                for (index, row) in values.rows.enumerated() {
                    if index > 0 { result.append(o: .comma, .space) }
                    result.append(rowPrefix)
                    var rowBindings: [_SQLPreparationDMLBinding] = []
                    for (fieldIndex, fieldCapture) in row.fieldCaptures.enumerated() {
                        if fieldIndex > 0 { result.append(o: .comma, .space) }
                        let embedding = _SQLPreparationStatementComposition
                            .declarativeInsertFieldEmbedding(
                                value: fieldCapture.value,
                                trustedPredicateSnapshot: fieldCapture.trustedPredicateSnapshot
                            )
                        precondition(!embedding.parts.isEmpty, "A Row field must produce SQL parts.")
                        result.append(contentsOf: embedding.parts)
                        references.append(contentsOf: embedding.references)
                        if !embedding.isExactMapping {
                            mappingIsExact = false
                        }
                        if let columns, fieldIndex < columns.count {
                            rowBindings.append(_SQLPreparationDMLBinding(
                                column: columns[fieldIndex],
                                occurrenceId: embedding.bindingOccurrenceId
                            ))
                        }
                    }
                    result.append(o: .closeBracket)
                    if values.rows.count == 1 {
                        fragmentSingleRowBindings = rowBindings
                        fragmentSingleRowFieldCount = row.fieldCaptures.count
                    }
                }
                singleRowBindings = fragmentSingleRowBindings
                singleRowFieldCount = fragmentSingleRowFieldCount
            }
        }

        let directInsertIsSupported = relation != nil
            && nonEmptyColumnsCount == 1
            && valuesCount == 1
            && orderIsColumnsThenValues
            && mappingIsExact
            && singleRowBindings != nil
            && singleRowFieldCount == columns?.count

        self.loweredParts = result
        self._preparationSemanticSnapshot = _SQLPreparationSemanticSnapshot(
            parts: result,
            provenance: _SQLPreparationStatementComposition.declarativeInsertProvenance(
                relation: relation,
                columns: columns,
                bindings: singleRowBindings ?? [],
                references: references,
                canFinalize: directInsertIsSupported
            )
        )
    }

    /// The already-owned exact flat parts lowered once by the initializer.
    public var parts: [SQLPart] {
        loweredParts
    }
}
