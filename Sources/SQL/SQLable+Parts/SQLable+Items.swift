//
//  SQLable+Items.swift
//  App
//
//  Created by Mihael Isaev on 04.02.2020.
//

import Foundation

extension SQLable {
    public subscript (items items: SQLable...) -> SQLable {
        self.items(items)
    }
    
    public subscript (items items: [SQLable]) -> SQLable {
        self.items(items)
    }
    
    /// Represent provided values in round brackets separated with comma
    public func items(_ items: SQLable...) -> SQLable {
        self.items(items)
    }
    /// Represent values provided as array
    public func items(_ items: [SQLable]) -> SQLable {
        let baseParts = self.parts
        if _SQLPreparationStatementComposition.isAwaitingUpdateSet(in: baseParts) {
            return updateSetItems(items, baseParts: baseParts)
        }
        var parts: [SQLPart] = baseParts
        parts.appendSpaceIfNeeded()
        for (i, v) in items.enumerated() {
            if i > 0 {
                parts.append(o: .comma)
                parts.append(o: .space)
            }
            for p in v.parts {
                switch p {
                case let p as SQLPartKeyPath:
                    parts.append(p.column)
                default:
                    parts.append(p)
                }
            }
        }
        return _SQLStructuralComposition.reconstructingSequentialContinuation(from: self, resultParts: parts)
    }

    /// Lowers one legacy SET assignment list with the exact legacy bytes. The
    /// emitted parts keep the authoritative legacy lowering (every
    /// SQLPartKeyPath becomes its unqualified column part). Supported trusted
    /// canonical equality assignments additionally finalize direct UPDATE
    /// assignment detail from the SQL-owned SET-awaiting state: each predicate
    /// is captured and freshened exactly once, the assignment column is the
    /// actual emitted LHS spelling, and the RHS occurrence is the predicate's
    /// already-freshened owner-bound occurrence. Unsupported or raw
    /// assignments keep the output unchanged and lose all direct precision.
    private func updateSetItems(
        _ items: [SQLable],
        baseParts: [SQLPart]
    ) -> SQLable {
        var tail: [SQLPart] = [SQLPartOperator.space]
        var assignments: [_SQLPreparationDMLBinding] = []
        var references: [_SQLPreparationSemanticReference] = []
        var assignmentsAreKnown = !items.isEmpty
        for (index, item) in items.enumerated() {
            if index > 0 {
                tail.append(SQLPartOperator.comma)
                tail.append(SQLPartOperator.space)
            }
            let capture = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(item)
            let lowered = legacyAssignmentParts(from: capture.parts)
            if case .trusted(let snapshot) = capture {
                references += snapshot.references
                if case .equality(let equality) = snapshot.provenance.predicateShape ?? .unavailable,
                   let lhs = lowered.first as? SQLPartColumn,
                   !lhs.name.isEmpty {
                    assignments.append(_SQLPreparationDMLBinding(
                        column: SQLPreparationColumnReference(
                            catalog: nil,
                            schema: nil,
                            table: nil,
                            column: lhs.name
                        ),
                        occurrenceId: equality.bindingOccurrenceId
                    ))
                } else {
                    assignmentsAreKnown = false
                }
            } else {
                assignmentsAreKnown = false
            }
            tail += lowered
        }
        let provenance = _SQLPreparationStatementComposition.directUpdateProvenance(
            from: baseParts,
            assignments: assignments,
            references: references,
            canFinalize: assignmentsAreKnown && assignments.count == items.count
        )
        return _SQLStructuralComposition.semanticallyAppending(
            tail,
            to: baseParts,
            provenance: provenance
        )
    }

    /// The authoritative legacy SET assignment lowering: every
    /// SQLPartKeyPath becomes its unqualified column part.
    private func legacyAssignmentParts(from parts: [SQLPart]) -> [SQLPart] {
        parts.map { part -> SQLPart in
            switch part {
            case let part as SQLPartKeyPath:
                return part.column
            default:
                return part
            }
        }
    }
}
