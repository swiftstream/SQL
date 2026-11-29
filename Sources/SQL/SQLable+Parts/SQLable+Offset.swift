//
//  SQLable+Offset.swift
//  SwifQL
//
//  Created by Mihael Isaev on 14/02/2019.
//

import Foundation

//MARK: OFFSET

extension SQLable {
    public func offset(_ value: SQLable) -> SQLable {
        let baseParts = parts
        let capture = _SQLPreparationSemanticInstantiation
            .captureForSemanticEmbedding(value)
        let appendedParts: [SQLPart] = [
            SQLPartOperator.space,
            .offset,
            .space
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
}
