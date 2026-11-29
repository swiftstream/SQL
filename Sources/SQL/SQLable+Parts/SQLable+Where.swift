//
//  SQLable+Where.swift
//  SQLCore
//
//  Created by Mihael Isaev on 13/11/2018.
//

import Foundation

//MARK: Where

extension SQLable {
    public var `where`: SQLable {
        structurallyAppending(SQLableParts(parts: [SQLPartOperator.space, .where]))
    }
    public func `where`(_ predicates: SQLable) -> SQLable {
        let baseParts = self.parts
        let predicateCapture = _SQLPreparationSemanticInstantiation
            .captureForSemanticEmbedding(predicates)
        let parts = [SQLPartOperator.space, .where, .space] + predicateCapture.parts
        let provenance = _SQLPreparationStatementComposition.whereProvenance(
            from: baseParts,
            predicateCapture: predicateCapture
        )
        return _SQLStructuralComposition.semanticallyAppending(
            parts,
            to: baseParts,
            provenance: provenance
        )
    }
}
