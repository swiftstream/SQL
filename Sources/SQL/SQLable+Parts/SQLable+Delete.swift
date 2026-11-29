//
//  SQLable+Delete.swift
//  SwifQL
//
//  Created by Mihael Isaev on 26/11/2018.
//

import Foundation

extension SQLable {
    public var delete: SQLable {
        var parts = self.parts
        parts.appendSpaceIfNeeded()
        parts.append(o: .delete)
        return _SQLStructuralComposition.reconstructingSequentialContinuation(from: self, resultParts: parts)
    }
    
    public func delete(from table: SQLable) -> SQLable {
        let baseParts = parts
        let deleteBaseParts = _SQLStructuralComposition.semanticallyAppending(
            [SQLPartOperator.space, SQLPartOperator.delete],
            to: baseParts,
            provenance: nil
        ).parts
        let tableParts = table.parts
        let relation = _SQLPreparationStructure.directRelation(in: tableParts)
        let provenance = _SQLPreparationStatementComposition.directDeleteProvenance(
            from: baseParts,
            relation: relation
        )
        return _SQLStructuralComposition.semanticallyAppending(
            [SQLPartOperator.space, SQLPartOperator.from, SQLPartOperator.space] + tableParts,
            to: deleteBaseParts,
            provenance: provenance
        )
    }
}
