//
//  SQLable+Values.swift
//  App
//
//  Created by Mihael Isaev on 25/11/2018.
//

import Foundation

extension SQLable {
    public subscript (values items: SQLable...) -> SQLable {
        values(items)
    }
    
    public subscript (values items: [SQLable]) -> SQLable {
        values(items)
    }
    
    /// Represent just `VALUES` keyword
    public var values: SQLable {
        let baseParts = self.parts
        let provenance = _SQLPreparationStatementComposition.valuesKeywordProvenance(
            from: baseParts
        )
        return _SQLStructuralComposition.semanticallyAppending(
            [SQLPartOperator.space, SQLPartOperator.values],
            to: baseParts,
            provenance: provenance
        )
    }
    
    /// Represent provided values in round brackets separated with comma
    public func values(_ items: SQLable...) -> SQLable {
        values(items)
    }
    /// Represent provided values in round brackets separated with comma
    public func values(_ items: [SQLable]) -> SQLable {
        let baseParts = self.parts
        guard _SQLPreparationStatementComposition.isAwaitingInsertValues(in: baseParts) else {
            var parts = baseParts
            parts.appendSpaceIfNeeded()
            parts.append(o: .openBracket)
            for (i, value) in items.enumerated() {
                if i > 0 {
                    parts.append(o: .comma)
                    parts.append(o: .space)
                }
                parts.append(contentsOf: value.parts)
            }
            parts.append(o: .closeBracket)
            return _SQLStructuralComposition.reconstructingSequentialContinuation(from: self, resultParts: parts)
        }

        var tail: [SQLPart] = [SQLPartOperator.space, SQLPartOperator.openBracket]
        var bindings: [_SQLPreparationDMLBinding] = []
        var references: [_SQLPreparationSemanticReference] = []
        var valuesAreKnown = !items.isEmpty
        let columns = _SQLPreparationStatementComposition.awaitingInsertColumns(in: baseParts)
        for (index, item) in items.enumerated() {
            if index > 0 {
                tail.append(SQLPartOperator.comma)
                tail.append(SQLPartOperator.space)
            }
            let capture = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(item)
            var emittedParts = capture.parts
            if case .trusted(let snapshot) = capture {
                references += snapshot.references
                valuesAreKnown = false
            }

            let occurrenceId: SQLPreparationOccurrenceId?
            if emittedParts.count == 1,
               let unsafeValue = emittedParts.first as? SQLPartUnsafeValue,
               unsafeValue.preparationOccurrenceId == nil {
                let tracked = unsafeValue.trackedForPreparationSemantics()
                emittedParts = [tracked.part]
                occurrenceId = tracked.occurrenceId
                references.append(_SQLPreparationSemanticReference(
                    occurrenceId: tracked.occurrenceId
                ))
            } else if _SQLPreparationStatementComposition.isKnownNonBindInsertValue(emittedParts) {
                occurrenceId = nil
            } else {
                occurrenceId = nil
                valuesAreKnown = false
            }

            tail += emittedParts
            if let columns, index < columns.count {
                bindings.append(_SQLPreparationDMLBinding(
                    column: columns[index],
                    occurrenceId: occurrenceId
                ))
            }
        }
        tail.append(SQLPartOperator.closeBracket)
        let provenance = _SQLPreparationStatementComposition.directInsertProvenance(
            from: baseParts,
            bindings: bindings,
            references: references,
            canFinalize: valuesAreKnown && columns?.count == items.count
        )
        return _SQLStructuralComposition.semanticallyAppending(
            tail,
            to: baseParts,
            provenance: provenance
        )
    }
    
    /// e.g. INSERT INTO CarBrands (name) VALUES ("Acura"), ("Audi"), ("BMW")
    public func values(array: [SQLable]...) -> SQLable {
        values(array: array)
    }
    /// e.g. INSERT INTO CarBrands (name) VALUES ("Acura"), ("Audi"), ("BMW")
    public func values(array: [[SQLable]]) -> SQLable {
        let baseParts = self.parts
        if array.count == 1,
           _SQLPreparationStatementComposition.isAwaitingInsertValues(in: baseParts) {
            return values(array[0])
        }
        var parts = baseParts
        parts.appendSpaceIfNeeded()
        for (i, v) in array.enumerated() {
            if i > 0 {
                parts.append(o: .comma)
                parts.append(o: .space)
            }
            parts.append(o: .openBracket)
            for (i, v) in v.enumerated() {
                if i > 0 {
                    parts.append(o: .comma)
                    parts.append(o: .space)
                }
                parts.append(contentsOf: v.parts)
            }
            parts.append(o: .closeBracket)
        }
        return _SQLStructuralComposition.reconstructingSequentialContinuation(from: self, resultParts: parts)
    }

}
