//
//  SQLable+Limit.swift
//  SwifQL
//
//  Created by Mihael Isaev on 14/02/2019.
//

import Foundation

//MARK: LIMIT

extension SQLable {
    public func limit(_ value: SQLable) -> SQLable {
        let baseParts = parts
        let capture = _SQLPreparationSemanticInstantiation
            .captureForSemanticEmbedding(value)
        let appendedParts: [SQLPart] = [
            SQLPartOperator.space,
            SQLPartOperator.limit,
            SQLPartOperator.space
        ] + capture.parts
        let references: [_SQLPreparationSemanticReference]
        if case .trusted(let snapshot) = capture {
            references = snapshot.references
        } else {
            references = []
        }
        let provenance = _SQLPreparationStatementComposition.clauseProvenance(
            from: baseParts,
            payloadIsContextSafe: _SQLPreparationStatementComposition
                .isSafeLimitOffsetValue(capture.parts),
            references: references
        )
        return _SQLStructuralComposition.semanticallyAppending(
            appendedParts,
            to: baseParts,
            provenance: provenance
        )
    }

    /// Appends DuckDB's exact percentage LIMIT form without changing the
    /// established row-count overload.
    public func limit(percent value: SQLable) -> SQLable {
        let baseParts = parts
        let capture = _SQLPreparationSemanticInstantiation
            .captureForSemanticEmbedding(value)
        let appendedParts: [SQLPart] = [
            SQLPartOperator.space,
            SQLPartOperator.limit,
            SQLPartOperator.space
        ] + capture.parts + [SQLPartOperator.custom("%")]
        let references: [_SQLPreparationSemanticReference]
        if case .trusted(let snapshot) = capture {
            references = snapshot.references
        } else {
            references = []
        }
        let provenance = _SQLPreparationStatementComposition.clauseProvenance(
            from: baseParts,
            payloadIsContextSafe: _SQLPreparationStatementComposition
                .isSafeLimitOffsetValue(capture.parts),
            references: references
        )
        return _SQLStructuralComposition.semanticallyAppending(
            appendedParts,
            to: baseParts,
            provenance: provenance
        )
    }
}
