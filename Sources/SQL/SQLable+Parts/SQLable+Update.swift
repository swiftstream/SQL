//
//  SQLable+Update.swift
//  SwifQL
//
//  Created by Mihael Isaev on 26/11/2018.
//

import Foundation

//MARK: UPDATE

extension SQLable {
    public var update: SQLable {
        var parts = self.parts
        parts.appendSpaceIfNeeded()
        parts.append(o: .update)
        return _SQLStructuralComposition.reconstructingSequentialContinuation(from: self, resultParts: parts)
    }
    
    public func update(_ tables: SQLable...) -> SQLable {
        update(tables)
    }
    
    public func update(_ tables: [SQLable]) -> SQLable {
        let baseParts = parts
        let updateBaseParts = _SQLStructuralComposition.semanticallyAppending(
            [SQLPartOperator.space, SQLPartOperator.update],
            to: baseParts,
            provenance: nil
        ).parts
        let capturedTableParts = tables.map { $0.parts }
        guard capturedTableParts.count == 1, let onlyTableParts = capturedTableParts.first else {
            var targetTail: [SQLPart] = [SQLPartOperator.space]
            for (i, tableParts) in capturedTableParts.enumerated() {
                if i > 0 {
                    targetTail.append(o: .comma)
                    targetTail.append(o: .space)
                }
                targetTail.append(contentsOf: tableParts)
            }
            return _SQLStructuralComposition.semanticallyAppending(
                targetTail,
                to: updateBaseParts,
                provenance: nil
            )
        }
        let relation = _SQLPreparationStructure.directRelation(in: onlyTableParts)
        let provenance = _SQLPreparationStatementComposition.updateCandidateProvenance(
            from: baseParts,
            relation: relation
        )
        return _SQLStructuralComposition.semanticallyAppending(
            [SQLPartOperator.space] + onlyTableParts,
            to: updateBaseParts,
            provenance: provenance
        )
    }
}
