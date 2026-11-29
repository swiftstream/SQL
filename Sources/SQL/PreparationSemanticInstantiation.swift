import Foundation

/// Private identity for one exact unsafe-value occurrence owned by a semantic
/// preparation record.
struct SQLPreparationOccurrenceId: Hashable, Sendable {
    private let rawValue: UUID

    init() {
        rawValue = UUID()
    }
}

struct _SQLPreparationSemanticReference {
    let occurrenceId: SQLPreparationOccurrenceId

    init(occurrenceId: SQLPreparationOccurrenceId) {
        self.occurrenceId = occurrenceId
    }
}

/// The single private owner of occurrence-bearing preparation semantics.
/// Predicate payloads own their binding occurrences directly; opaque payloads
/// retain tracked references when an owner cannot preserve predicate shape.
enum _SQLPreparationSemanticPayload {
    case opaque([_SQLPreparationSemanticReference])
    case predicate(_SQLPreparationPredicateShape)
    case statement(
        _SQLPreparationStatementPayload,
        references: [_SQLPreparationSemanticReference]
    )
}

struct _SQLPreparationSemanticProvenance {
    let payload: _SQLPreparationSemanticPayload

    var references: [_SQLPreparationSemanticReference] {
        switch payload {
        case .opaque(let references):
            references
        case .predicate(let shape):
            shape.trackedReferences
        case .statement(_, let references):
            references
        }
    }

    var predicateShape: _SQLPreparationPredicateShape? {
        guard case .predicate(let shape) = payload else {
            return nil
        }
        return shape
    }

    var statementPayload: _SQLPreparationStatementPayload? {
        guard case .statement(let statement, _) = payload else {
            return nil
        }
        return statement
    }

    init(references: [_SQLPreparationSemanticReference]) {
        payload = .opaque(references)
    }

    init(predicateShape: _SQLPreparationPredicateShape) {
        payload = .predicate(predicateShape)
    }

    init(
        statementPayload: _SQLPreparationStatementPayload,
        references: [_SQLPreparationSemanticReference]
    ) {
        payload = .statement(statementPayload, references: references)
    }

    func remapped(
        using remapping: [SQLPreparationOccurrenceId: SQLPreparationOccurrenceId]
    ) -> Self? {
        switch payload {
        case .opaque(let sourceReferences):
            var references: [_SQLPreparationSemanticReference] = []
            references.reserveCapacity(sourceReferences.count)
            for reference in sourceReferences {
                guard let occurrenceId = remapping[reference.occurrenceId] else {
                    return nil
                }
                references.append(_SQLPreparationSemanticReference(occurrenceId: occurrenceId))
            }
            return Self(references: references)
        case .predicate(let sourceShape):
            guard let shape = remapPredicatePayload(sourceShape, using: remapping) else {
                return nil
            }
            return Self(predicateShape: shape)
        case .statement(let statement, let sourceReferences):
            let predicateShape: _SQLPreparationPredicateShape?
            if let sourceShape = statement.predicateShape {
                guard let remappedShape = remapPredicatePayload(
                    sourceShape,
                    using: remapping
                ) else {
                    return nil
                }
                predicateShape = remappedShape
            } else {
                predicateShape = nil
            }

            var references: [_SQLPreparationSemanticReference] = []
            references.reserveCapacity(sourceReferences.count)
            for reference in sourceReferences {
                guard let occurrenceId = remapping[reference.occurrenceId] else {
                    return nil
                }
                references.append(_SQLPreparationSemanticReference(occurrenceId: occurrenceId))
            }
            guard let remappedShape = remapStatementShape(
                statement.shape,
                using: remapping
            ) else {
                return nil
            }
            let remappedStatement = _SQLPreparationStatementPayload(
                connectionContext: statement.connectionContext,
                shape: remappedShape,
                predicateShape: predicateShape
            )
            return Self(
                statementPayload: remappedStatement,
                references: references
            )
        }
    }

    private func remapStatementShape(
        _ shape: _SQLPreparationStatementShape,
        using remapping: [SQLPreparationOccurrenceId: SQLPreparationOccurrenceId]
    ) -> _SQLPreparationStatementShape? {
        switch shape {
        case .directInsert(let relation, let values):
            var remappedValues: [_SQLPreparationDMLBinding] = []
            remappedValues.reserveCapacity(values.count)
            for value in values {
                let occurrenceId: SQLPreparationOccurrenceId?
                if let sourceId = value.occurrenceId {
                    guard let freshId = remapping[sourceId] else {
                        return nil
                    }
                    occurrenceId = freshId
                } else {
                    occurrenceId = nil
                }
                remappedValues.append(_SQLPreparationDMLBinding(
                    column: value.column,
                    occurrenceId: occurrenceId
                ))
            }
            return .directInsert(relation: relation, values: remappedValues)
        case .directUpdate(let relation, let assignments):
            var remappedAssignments: [_SQLPreparationDMLBinding] = []
            remappedAssignments.reserveCapacity(assignments.count)
            for assignment in assignments {
                let occurrenceId: SQLPreparationOccurrenceId?
                if let sourceId = assignment.occurrenceId {
                    guard let freshId = remapping[sourceId] else {
                        return nil
                    }
                    occurrenceId = freshId
                } else {
                    occurrenceId = nil
                }
                remappedAssignments.append(_SQLPreparationDMLBinding(
                    column: assignment.column,
                    occurrenceId: occurrenceId
                ))
            }
            return .directUpdate(relation: relation, assignments: remappedAssignments)
        case .directDelete:
            return shape
        case .returningPending(let retained):
            guard let remappedRetained = remapStatementShape(retained, using: remapping) else {
                return nil
            }
            return .returningPending(retained: remappedRetained)
        case .updateCandidate, .updateAwaitingSet:
            return shape
        case .selectCandidate, .directSelect, .insertCandidate,
             .insertAwaitingValues, .unavailable:
            return shape
        }
    }

    private func remapPredicatePayload(
        _ shape: _SQLPreparationPredicateShape,
        using remapping: [SQLPreparationOccurrenceId: SQLPreparationOccurrenceId]
    ) -> _SQLPreparationPredicateShape? {
        switch shape {
        case .equality(let equality):
            guard let sourceId = equality.bindingOccurrenceId else {
                return .equality(equality)
            }
            guard let freshId = remapping[sourceId] else {
                return nil
            }
            return .equality(
                _SQLPreparationPredicateEquality(
                    column: equality.column,
                    bindingOccurrenceId: freshId
                )
            )
        case .comparison:
            return .comparison
        case .and(let lhs, let rhs):
            guard let freshLhs = remapPredicatePayload(lhs, using: remapping),
                  let freshRhs = remapPredicatePayload(rhs, using: remapping) else {
                return nil
            }
            return .and(freshLhs, freshRhs)
        case .or(let lhs, let rhs):
            guard let freshLhs = remapPredicatePayload(lhs, using: remapping),
                  let freshRhs = remapPredicatePayload(rhs, using: remapping) else {
                return nil
            }
            return .or(freshLhs, freshRhs)
        case .unavailable:
            return .unavailable
        }
    }
}

/// An immutable pair of the exact parts already owned by SQL and their
/// matching private semantic references.
struct _SQLPreparationSemanticSnapshot {
    let parts: [SQLPart]
    let provenance: _SQLPreparationSemanticProvenance

    var references: [_SQLPreparationSemanticReference] {
        provenance.references
    }

    init(
        parts: [SQLPart],
        provenance: _SQLPreparationSemanticProvenance
    ) {
        self.parts = parts
        self.provenance = provenance
    }

    /// Low-level tests and Wave A callers may supply raw references, but they
    /// still lower immediately into the same authoritative provenance value.
    init(
        parts: [SQLPart],
        references: [_SQLPreparationSemanticReference]
    ) {
        self.parts = parts
        provenance = _SQLPreparationSemanticProvenance(references: references)
    }
}

/// Only module-owned values can expose a trusted snapshot. Public SQLable
/// conformance does not provide this capability.
protocol _SQLPreparationSemanticCarrier: SQLable {
    var _preparationSemanticSnapshot: _SQLPreparationSemanticSnapshot { get }
}

/// Internal SQL-owned value for carrying a trusted snapshot through normal
/// SQLable composition without changing its public parts representation.
struct _SQLPreparationSemanticValue: _SQLPreparationSemanticCarrier {
    let _preparationSemanticSnapshot: _SQLPreparationSemanticSnapshot

    var parts: [SQLPart] {
        _preparationSemanticSnapshot.parts
    }

    init(snapshot: _SQLPreparationSemanticSnapshot) {
        _preparationSemanticSnapshot = snapshot
    }
}

enum _SQLPreparationSemanticCapture {
    case trusted(_SQLPreparationSemanticSnapshot)
    case untrusted([SQLPart])
    case unavailable([SQLPart])

    var parts: [SQLPart] {
        switch self {
        case .trusted(let snapshot):
            snapshot.parts
        case .untrusted(let parts), .unavailable(let parts):
            parts
        }
    }
}

enum _SQLPreparationSemanticInstantiation {
    enum Result {
        case complete(_SQLPreparationSemanticSnapshot)
        case unavailable
    }

    static func captureForSemanticEmbedding(
        _ value: SQLable
    ) -> _SQLPreparationSemanticCapture {
        if let carrier = value as? any _SQLPreparationSemanticCarrier {
            let snapshot = carrier._preparationSemanticSnapshot
            switch instantiateForSemanticEmbedding(snapshot) {
            case .complete(let freshSnapshot):
                return .trusted(freshSnapshot)
            case .unavailable:
                return .unavailable(snapshot.parts)
            }
        }

        return .untrusted(value.parts)
    }

    /// Derives a trusted snapshot only from one exact trusted statement frame.
    /// Sibling parts remain outside the frame and therefore cannot inherit its
    /// provenance implicitly.
    static func trustedTopLevelSnapshot(
        in parts: [SQLPart]
    ) -> _SQLPreparationSemanticSnapshot? {
        guard parts.count == 1,
              let frame = parts.first as? SQLStructuralFramePart,
              let provenance = frame.preparationSemanticProvenance else {
            return nil
        }

        let snapshot = _SQLPreparationSemanticSnapshot(
            parts: parts,
            provenance: provenance
        )
        let partOccurrences = trackedOccurrences(in: parts)
        let referenceOccurrences = provenance.references.map(\.occurrenceId)
        guard hasOneToOneMultiplicity(partOccurrences, referenceOccurrences) else {
            return nil
        }
        return snapshot
    }

    static func instantiateForSemanticEmbedding(
        _ snapshot: _SQLPreparationSemanticSnapshot
    ) -> Result {
        let partOccurrences = trackedOccurrences(in: snapshot.parts)
        let referenceOccurrences = snapshot.references.map(\.occurrenceId)

        guard hasOneToOneMultiplicity(
            partOccurrences,
            referenceOccurrences
        ) else {
            return .unavailable
        }

        let sourceIds = Set(partOccurrences)
        var remappedIds: Set<SQLPreparationOccurrenceId> = []
        var remapping: [SQLPreparationOccurrenceId: SQLPreparationOccurrenceId] = [:]
        for occurrenceId in partOccurrences {
            let freshId = freshOccurrenceId(
                excluding: sourceIds,
                alreadyAllocated: remappedIds
            )
            remapping[occurrenceId] = freshId
            remappedIds.insert(freshId)
        }

        guard let freshParts = remappingOccurrences(
            in: snapshot.parts,
            using: remapping
        ) else {
            return .unavailable
        }
        guard let freshProvenance = snapshot.provenance.remapped(using: remapping) else {
            return .unavailable
        }

        return .complete(
            _SQLPreparationSemanticSnapshot(
                parts: freshParts,
                provenance: freshProvenance
            )
        )
    }

    private static func hasOneToOneMultiplicity(
        _ partOccurrences: [SQLPreparationOccurrenceId],
        _ referenceOccurrences: [SQLPreparationOccurrenceId]
    ) -> Bool {
        guard partOccurrences.count == referenceOccurrences.count else {
            return false
        }

        var partCounts: [SQLPreparationOccurrenceId: Int] = [:]
        for occurrenceId in partOccurrences {
            partCounts[occurrenceId, default: 0] += 1
        }

        var referenceCounts: [SQLPreparationOccurrenceId: Int] = [:]
        for occurrenceId in referenceOccurrences {
            referenceCounts[occurrenceId, default: 0] += 1
        }

        return partCounts == referenceCounts
            && partCounts.values.allSatisfy { $0 == 1 }
    }

    private static func freshOccurrenceId(
        excluding sourceIds: Set<SQLPreparationOccurrenceId>,
        alreadyAllocated: Set<SQLPreparationOccurrenceId>
    ) -> SQLPreparationOccurrenceId {
        var occurrenceId = SQLPreparationOccurrenceId()
        while sourceIds.contains(occurrenceId) || alreadyAllocated.contains(occurrenceId) {
            occurrenceId = SQLPreparationOccurrenceId()
        }
        return occurrenceId
    }

    private static func trackedOccurrences(
        in parts: [SQLPart]
    ) -> [SQLPreparationOccurrenceId] {
        var occurrences: [SQLPreparationOccurrenceId] = []
        collectTrackedOccurrences(in: parts, into: &occurrences)
        return occurrences
    }

    private static func collectTrackedOccurrences(
        in parts: [SQLPart],
        into occurrences: inout [SQLPreparationOccurrenceId]
    ) {
        for part in parts {
            if let unsafeValue = part as? SQLPartUnsafeValue {
                if let occurrenceId = unsafeValue.preparationOccurrenceId {
                    occurrences.append(occurrenceId)
                }
                continue
            }

            if let frame = part as? SQLStructuralFramePart {
                collectTrackedOccurrences(in: frame.children, into: &occurrences)
                continue
            }

            if let scoped = part as? SQLScopedPart {
                collectTrackedOccurrences(in: scoped.parts, into: &occurrences)
                continue
            }

            if let subscriptPart = part as? SQLExpressionSubscriptPart {
                collectTrackedOccurrences(
                    in: subscriptPart.baseParts,
                    into: &occurrences
                )
                collectTrackedOccurrences(
                    in: subscriptPart.itemParts,
                    into: &occurrences
                )
                continue
            }

            if let groupBy = part as? SQLGroupByPart {
                for field in groupBy.fields {
                    collectTrackedOccurrences(in: field, into: &occurrences)
                }
                continue
            }

            if let orderBy = part as? SQLOrderByPart {
                for item in orderBy.items {
                    collectTrackedOccurrences(in: item, into: &occurrences)
                }
                continue
            }

            if let starReplace = part as? SQLStarReplacePart {
                for entry in starReplace.entries {
                    collectTrackedOccurrences(
                        in: entry.expressionParts,
                        into: &occurrences
                    )
                }
                continue
            }

            if let lambda = part as? SQLPartLambda {
                collectTrackedOccurrences(in: lambda.body, into: &occurrences)
            }
        }
    }

    private static func remappingOccurrences(
        in parts: [SQLPart],
        using remapping: [SQLPreparationOccurrenceId: SQLPreparationOccurrenceId]
    ) -> [SQLPart]? {
        let remappedParts = parts.map { part -> SQLPart? in
            if let unsafeValue = part as? SQLPartUnsafeValue,
               let occurrenceId = unsafeValue.preparationOccurrenceId,
               let newOccurrenceId = remapping[occurrenceId] {
                return unsafeValue.rekeyedForPreparationSemanticEmbedding(
                    to: newOccurrenceId
                )
            }

            if let frame = part as? SQLStructuralFramePart {
                guard let children = remappingOccurrences(
                    in: frame.children,
                    using: remapping
                ) else {
                    return nil
                }
                let provenance: _SQLPreparationSemanticProvenance?
                if let sourceProvenance = frame.preparationSemanticProvenance {
                    guard let remappedProvenance = sourceProvenance.remapped(using: remapping) else {
                        return nil
                    }
                    provenance = remappedProvenance
                } else {
                    provenance = nil
                }
                return SQLStructuralFramePart(
                    region: frame.region,
                    owners: frame.owners,
                    children: children,
                    preparationSemanticProvenance: provenance
                )
            }

            if let scoped = part as? SQLScopedPart {
                guard let nestedParts = remappingOccurrences(in: scoped.parts, using: remapping) else {
                    return nil
                }
                return SQLScopedPart(
                    scope: scoped.scope,
                    parts: nestedParts
                )
            }

            if let subscriptPart = part as? SQLExpressionSubscriptPart {
                guard let baseParts = remappingOccurrences(
                    in: subscriptPart.baseParts,
                    using: remapping
                ), let itemParts = remappingOccurrences(
                    in: subscriptPart.itemParts,
                    using: remapping
                ) else {
                    return nil
                }
                return SQLExpressionSubscriptPart(
                    baseParts: baseParts,
                    itemParts: itemParts
                )
            }

            if let groupBy = part as? SQLGroupByPart {
                var fields: [[SQLPart]] = []
                fields.reserveCapacity(groupBy.fields.count)
                for field in groupBy.fields {
                    guard let remappedField = remappingOccurrences(in: field, using: remapping) else {
                        return nil
                    }
                    fields.append(remappedField)
                }
                return SQLGroupByPart(owner: groupBy.owner, fields: fields)
            }

            if let orderBy = part as? SQLOrderByPart {
                var items: [[SQLPart]] = []
                items.reserveCapacity(orderBy.items.count)
                for item in orderBy.items {
                    guard let remappedItem = remappingOccurrences(in: item, using: remapping) else {
                        return nil
                    }
                    items.append(remappedItem)
                }
                return SQLOrderByPart(owner: orderBy.owner, items: items)
            }

            if let starReplace = part as? SQLStarReplacePart {
                var entries: [StarReplacement] = []
                entries.reserveCapacity(starReplace.entries.count)
                for entry in starReplace.entries {
                    guard let expressionParts = remappingOccurrences(
                        in: entry.expressionParts,
                        using: remapping
                    ) else {
                        return nil
                    }
                    entries.append(
                        StarReplacement(
                            SQLableParts(rawParts: expressionParts),
                            as: entry.columnName
                        )
                    )
                }
                return SQLStarReplacePart(
                    entries: entries,
                    semanticRole: starReplace.semanticRole
                )
            }

            if let lambda = part as? SQLPartLambda {
                guard let body = remappingOccurrences(in: lambda.body, using: remapping) else {
                    return nil
                }
                return SQLPartLambda(parameters: lambda.parameters, body: body)
            }

            return part
        }

        guard remappedParts.allSatisfy({ $0 != nil }) else {
            return nil
        }
        return remappedParts.compactMap { $0 }
    }
}
