//
//  SQLable+Select.swift
//  SQLCore
//
//  Created by Mihael Isaev on 13/11/2018.
//

import Foundation

//MARK: Select

extension SQLable {
    public var select: SQLable {
        let baseParts = parts
        let selectParts: [SQLPart] = [
            SQLPartOperator.space,
            SQLPartOperator.select
        ]
        let provenance = _SQLPreparationStatementComposition.selectProvenance(
            from: baseParts,
            projection: .unavailable,
            references: []
        )
        return _SQLStructuralComposition.semanticallyAppending(
            selectParts,
            to: baseParts,
            provenance: provenance
        )
    }
    
    public func select(_ fields: SQLable...) -> SQLable {
        select(fields)
    }
    
    public func select(_ fields: [SQLable]) -> SQLable {
        let baseParts = parts
        var parts: [SQLPart] = [
            SQLPartOperator.space,
            SQLPartOperator.select,
            SQLPartOperator.space
        ]
        var capturedFields: [[SQLPart]] = []
        capturedFields.reserveCapacity(fields.count)
        var references: [_SQLPreparationSemanticReference] = []

        for field in fields {
            let capture = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(field)
            capturedFields.append(capture.parts)
            if case .trusted(let snapshot) = capture {
                references.append(contentsOf: snapshot.references)
            }
        }

        for (i, fieldParts) in capturedFields.enumerated() {
            if i > 0 {
                parts.append(o: .comma)
                parts.append(o: .space)
            }
            parts.append(contentsOf: fieldParts)
        }

        let provenance = _SQLPreparationStatementComposition.selectProvenance(
            from: baseParts,
            projection: _SQLPreparationStatementComposition.projectionShape(for: capturedFields),
            references: references
        )
        return _SQLStructuralComposition.semanticallyAppending(
            parts,
            to: baseParts,
            provenance: provenance
        )
    }
}
