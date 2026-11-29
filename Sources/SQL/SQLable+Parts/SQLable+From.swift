//
//  SQLable+From.swift
//  SQLCore
//
//  Created by Mihael Isaev on 13/11/2018.
//

import Foundation

//MARK: From

extension SQLable {
    public func from(_ tables: SQLable...) -> SQLable {
        from(tables)
    }
    public func from(_ tables: [SQLable]) -> SQLable {
        let baseParts = parts
        var parts: [SQLPart] = [
            SQLPartOperator.space,
            SQLPartOperator.from,
            SQLPartOperator.space
        ]
        var capturedSources: [[SQLPart]] = []
        capturedSources.reserveCapacity(tables.count)
        var sourceRelations: [SQLPreparationRelationReference?] = []
        sourceRelations.reserveCapacity(tables.count)
        var references: [_SQLPreparationSemanticReference] = []

        for table in tables {
            let capture = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(table)
            let sourceParts = capture.parts
            capturedSources.append(sourceParts)
            sourceRelations.append(_SQLPreparationStructure.directRelation(in: sourceParts))
            if case .trusted(let snapshot) = capture {
                references.append(contentsOf: snapshot.references)
            }
        }

        for (i, sourceParts) in capturedSources.enumerated() {
            if i > 0 {
                parts.append(o: .comma)
                parts.append(o: .space)
            }
            parts.append(contentsOf: sourceParts)
        }

        let provenance = _SQLPreparationStatementComposition.fromProvenance(
            from: baseParts,
            sourceRelations: sourceRelations,
            references: references
        )
        return _SQLStructuralComposition.semanticallyAppending(
            parts,
            to: baseParts,
            provenance: provenance
        )
    }
}
