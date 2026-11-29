//
//  SQLable+Returning.swift
//  SwifQL
//
//  Created by Mihael Isaev on 11/07/2019.
//

import Foundation

extension SQLable {
    /// Appends the RETURNING keyword. On a trusted supported DML statement the
    /// keyword transitions the SQL-owned state to RETURNING-pending: the prior
    /// direct DML detail is retained privately, no public statement detail is
    /// exposed, and the rendering stays byte-identical. Non-DML and untrusted
    /// receivers keep the exact legacy plain append with no trust promotion.
    public var returning: SQLable {
        let baseParts = self.parts
        let framedProvenance = _SQLPreparationStatementComposition
            .returningPendingProvenance(from: baseParts)
        if let framedProvenance {
            return _SQLStructuralComposition.semanticallyAppending(
                [SQLPartOperator.space, SQLPartOperator.returning],
                to: baseParts,
                provenance: framedProvenance
            )
        }
        if let carrier = self as? any _SQLPreparationSemanticCarrier,
           let pending = _SQLPreparationStatementComposition
               .returningPendingCarrierSnapshot(from: carrier._preparationSemanticSnapshot) {
            return _SQLPreparationSemanticValue(snapshot: pending)
        }
        return structurallyAppending(SQLableParts(parts: [
            SQLPartOperator.space,
            .returning,
        ]))
    }
    
    public func returning(_ paths: KeyPathLastPath...) -> SQLable {
        returning(paths)
    }
    
    public func returning(_ paths: [KeyPathLastPath]) -> SQLable {
        var parts: [SQLPart] = [
            SQLPartOperator.space,
            SQLPartOperator.returning,
            SQLPartOperator.space,
        ]
        for (i, p) in paths.enumerated() {
            if i > 0 {
                parts.append(o: .comma)
                parts.append(o: .space)
            }
            parts.append(SQLPartAlias(p.lastPath))
        }
        return structurallyAppending(SQLableParts(parts: parts))
    }
}