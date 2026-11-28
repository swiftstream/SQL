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

/// An immutable pair of the exact parts already owned by SQL and their
/// matching private semantic references.
struct _SQLPreparationSemanticSnapshot {
    let parts: [SQLPart]
    let references: [_SQLPreparationSemanticReference]

    init(
        parts: [SQLPart],
        references: [_SQLPreparationSemanticReference]
    ) {
        self.parts = parts
        self.references = references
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

        let freshParts = remappingOccurrences(
            in: snapshot.parts,
            using: remapping
        )
        var freshReferences: [_SQLPreparationSemanticReference] = []
        for reference in snapshot.references {
            guard let freshId = remapping[reference.occurrenceId] else {
                return .unavailable
            }
            freshReferences.append(
                _SQLPreparationSemanticReference(occurrenceId: freshId)
            )
        }

        return .complete(
            _SQLPreparationSemanticSnapshot(
                parts: freshParts,
                references: freshReferences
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
    ) -> [SQLPart] {
        parts.map { part in
            if let unsafeValue = part as? SQLPartUnsafeValue,
               let occurrenceId = unsafeValue.preparationOccurrenceId,
               let newOccurrenceId = remapping[occurrenceId] {
                return unsafeValue.rekeyedForPreparationSemanticEmbedding(
                    to: newOccurrenceId
                )
            }

            if let frame = part as? SQLStructuralFramePart {
                return SQLStructuralFramePart(
                    region: frame.region,
                    owners: frame.owners,
                    children: remappingOccurrences(in: frame.children, using: remapping)
                )
            }

            if let scoped = part as? SQLScopedPart {
                return SQLScopedPart(
                    scope: scoped.scope,
                    parts: remappingOccurrences(in: scoped.parts, using: remapping)
                )
            }

            if let subscriptPart = part as? SQLExpressionSubscriptPart {
                return SQLExpressionSubscriptPart(
                    baseParts: remappingOccurrences(
                        in: subscriptPart.baseParts,
                        using: remapping
                    ),
                    itemParts: remappingOccurrences(
                        in: subscriptPart.itemParts,
                        using: remapping
                    )
                )
            }

            if let groupBy = part as? SQLGroupByPart {
                return SQLGroupByPart(
                    owner: groupBy.owner,
                    fields: groupBy.fields.map {
                        remappingOccurrences(in: $0, using: remapping)
                    }
                )
            }

            if let orderBy = part as? SQLOrderByPart {
                return SQLOrderByPart(
                    owner: orderBy.owner,
                    items: orderBy.items.map {
                        remappingOccurrences(in: $0, using: remapping)
                    }
                )
            }

            if let starReplace = part as? SQLStarReplacePart {
                let entries = starReplace.entries.map { entry in
                    StarReplacement(
                        SQLableParts(
                            rawParts: remappingOccurrences(
                                in: entry.expressionParts,
                                using: remapping
                            )
                        ),
                        as: entry.columnName
                    )
                }
                return SQLStarReplacePart(
                    entries: entries,
                    semanticRole: starReplace.semanticRole
                )
            }

            if let lambda = part as? SQLPartLambda {
                return SQLPartLambda(
                    parameters: lambda.parameters,
                    body: remappingOccurrences(in: lambda.body, using: remapping)
                )
            }

            return part
        }
    }
}
