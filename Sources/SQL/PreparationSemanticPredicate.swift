import Foundation

/// Private semantic shape for canonical predicate operators.
indirect enum _SQLPreparationPredicateShape {
    case equality(_SQLPreparationPredicateEquality)
    case comparison
    case and(_SQLPreparationPredicateShape, _SQLPreparationPredicateShape)
    case or(_SQLPreparationPredicateShape, _SQLPreparationPredicateShape)
    case unavailable

    var isContextSafe: Bool {
        switch self {
        case .equality, .comparison:
            true
        case .and(let lhs, let rhs), .or(let lhs, let rhs):
            lhs.isContextSafe && rhs.isContextSafe
        case .unavailable:
            false
        }
    }

    private var trackedEqualityOccurrences: [SQLPreparationOccurrenceId] {
        var occurrences: [SQLPreparationOccurrenceId] = []
        appendTrackedEqualityOccurrences(to: &occurrences)
        return occurrences
    }

    var trackedReferences: [_SQLPreparationSemanticReference] {
        trackedEqualityOccurrences.map(_SQLPreparationSemanticReference.init(occurrenceId:))
    }

    private func appendTrackedEqualityOccurrences(
        to occurrences: inout [SQLPreparationOccurrenceId]
    ) {
        switch self {
        case .equality(let equality):
            if let bindingOccurrenceId = equality.bindingOccurrenceId {
                occurrences.append(bindingOccurrenceId)
            }
        case .and(let lhs, let rhs), .or(let lhs, let rhs):
            lhs.appendTrackedEqualityOccurrences(to: &occurrences)
            rhs.appendTrackedEqualityOccurrences(to: &occurrences)
        case .comparison, .unavailable:
            break
        }
    }

    func hasTrackedEqualityOccurrences(
        matching references: [_SQLPreparationSemanticReference]
    ) -> Bool {
        trackedEqualityOccurrences == references.map(\.occurrenceId)
    }

}

struct _SQLPreparationPredicateEquality {
    let column: SQLPreparationColumnReference
    let bindingOccurrenceId: SQLPreparationOccurrenceId?
}

protocol _SQLPreparationPredicateCarrier: _SQLPreparationSemanticCarrier {
    var _preparationPredicateShape: _SQLPreparationPredicateShape { get }
}

/// Immutable canonical predicate result. Public SQLPredicate remains a
/// separate mutable, untrusted compatibility type.
struct _SQLPreparationCanonicalPredicate: _SQLPreparationPredicateCarrier {
    let _preparationSemanticSnapshot: _SQLPreparationSemanticSnapshot

    var _preparationPredicateShape: _SQLPreparationPredicateShape {
        _preparationSemanticSnapshot.provenance.predicateShape ?? .unavailable
    }

    var parts: [SQLPart] {
        _preparationSemanticSnapshot.parts
    }
}

enum _SQLPreparationPredicateOperation: Equatable {
    case equal
    case notEqual
    case greaterThan
    case lessThan
    case greaterThanOrEqual
    case lessThanOrEqual
    case and
    case or
    case contains
    case containedBy
    case between

    var part: SQLPartOperator {
        switch self {
        case .equal: .equal
        case .notEqual: .notEqual
        case .greaterThan: .greaterThan
        case .lessThan: .lessThan
        case .greaterThanOrEqual: .greaterThanOrEqual
        case .lessThanOrEqual: .lessThanOrEqual
        case .and: .and
        case .or: .or
        case .contains: .contains
        case .containedBy: .containedBy
        case .between: .between
        }
    }
}

/// The single construction path used by canonical predicate operator
/// overloads. It snapshots operands once, preserves SQLPredicate's historical
/// parts shape, and derives private semantics only from captured structure.
enum _SQLPreparationPredicateBuilder {
    private struct Operand {
        let parts: [SQLPart]
        let references: [_SQLPreparationSemanticReference]
        let predicateShape: _SQLPreparationPredicateShape
    }

    static func build(
        _ operation: _SQLPreparationPredicateOperation,
        lhs: SQLable,
        rhs: SQLable?
    ) -> SQLable {
        let left = capture(lhs)
        let right = rhs.map { capture($0) }
        var rhsParts = right?.parts ?? []
        var references = left.references + (right?.references ?? [])
        let hasRHS: Bool
        if case .some = right {
            hasRHS = true
        } else {
            hasRHS = false
        }

        let predicateShape: _SQLPreparationPredicateShape
        switch operation {
        case .equal:
            predicateShape = equalityShape(
                lhsParts: left.parts,
                rhsParts: &rhsParts,
                hasRHS: hasRHS,
                references: &references
            )
        case .and:
            if let right,
               left.predicateShape.isContextSafe,
               right.predicateShape.isContextSafe {
                predicateShape = .and(left.predicateShape, right.predicateShape)
            } else {
                predicateShape = .unavailable
            }
        case .or:
            if let right,
               left.predicateShape.isContextSafe,
               right.predicateShape.isContextSafe {
                predicateShape = .or(left.predicateShape, right.predicateShape)
            } else {
                predicateShape = .unavailable
            }
        default:
            predicateShape = comparisonShape(
                operation,
                lhsParts: left.parts,
                rhsParts: right?.parts,
                hasRHS: hasRHS
            )
        }

        var parts = left.parts
        parts.append(SQLPartOperator.space)
        if let right {
            parts.append(operation.part)
            parts.append(SQLPartOperator.space)
            parts.append(contentsOf: rhsParts)
        } else {
            switch operation {
            case .equal:
                parts.append(SQLPartOperator.isNull)
            case .notEqual:
                parts.append(SQLPartOperator.isNotNull)
            default:
                parts.append(SQLPartOperator.null)
            }
        }

        let snapshot = _SQLPreparationSemanticSnapshot(
            parts: parts,
            provenance: provenance(
                for: predicateShape,
                references: references
            )
        )
        return _SQLPreparationCanonicalPredicate(_preparationSemanticSnapshot: snapshot)
    }

    private static func provenance(
        for predicateShape: _SQLPreparationPredicateShape,
        references: [_SQLPreparationSemanticReference]
    ) -> _SQLPreparationSemanticProvenance {
        guard predicateShape.isContextSafe,
              predicateShape.hasTrackedEqualityOccurrences(matching: references) else {
            return _SQLPreparationSemanticProvenance(references: references)
        }
        return _SQLPreparationSemanticProvenance(predicateShape: predicateShape)
    }

    private static func capture(_ value: SQLable) -> Operand {
        switch _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(value) {
        case .trusted(let snapshot):
            return Operand(
                parts: snapshot.parts,
                references: snapshot.references,
                predicateShape: snapshot.provenance.predicateShape ?? .unavailable
            )
        case .untrusted(let parts), .unavailable(let parts):
            return Operand(
                parts: parts,
                references: [],
                predicateShape: .unavailable
            )
        }
    }

    private static func equalityShape(
        lhsParts: [SQLPart],
        rhsParts: inout [SQLPart],
        hasRHS: Bool,
        references: inout [_SQLPreparationSemanticReference]
    ) -> _SQLPreparationPredicateShape {
        guard let column = _SQLPreparationStructure.directColumn(in: lhsParts) else {
            return .unavailable
        }

        guard hasRHS else {
            return .equality(
                _SQLPreparationPredicateEquality(
                    column: column,
                    bindingOccurrenceId: nil
                )
            )
        }

        guard rhsParts.count == 1, let rhsPart = rhsParts.first else {
            return .unavailable
        }

        if let unsafeValue = rhsPart as? SQLPartUnsafeValue {
            guard unsafeValue.preparationOccurrenceId == nil else {
                return .unavailable
            }

            let tracked = unsafeValue.trackedForPreparationSemantics()
            rhsParts[0] = tracked.part
            references.append(
                _SQLPreparationSemanticReference(occurrenceId: tracked.occurrenceId)
            )
            return .equality(
                _SQLPreparationPredicateEquality(
                    column: column,
                    bindingOccurrenceId: tracked.occurrenceId
                )
            )
        }

        guard isSupportedNonBindEqualityAtom(rhsParts) else {
            return .unavailable
        }
        return .equality(
            _SQLPreparationPredicateEquality(
                column: column,
                bindingOccurrenceId: nil
            )
        )
    }

    private static func comparisonShape(
        _ operation: _SQLPreparationPredicateOperation,
        lhsParts: [SQLPart],
        rhsParts: [SQLPart]?,
        hasRHS: Bool
    ) -> _SQLPreparationPredicateShape {
        guard operation != .between else {
            return .unavailable
        }

        guard isSafeAtomicPredicateOperand(lhsParts) else {
            return .unavailable
        }

        guard hasRHS else {
            return operation == .notEqual
                ? .comparison
                : .unavailable
        }

        guard let rhsParts,
              isSafeAtomicPredicateOperand(rhsParts) else {
            return .unavailable
        }
        return .comparison
    }

    private static func isSupportedNonBindEqualityAtom(_ parts: [SQLPart]) -> Bool {
        if _SQLPreparationStructure.directColumn(in: parts) != nil {
            return true
        }

        guard parts.count == 1, let part = parts.first else {
            return false
        }
        return part is SQLPartSafeValue
            || part is SQLPartBool
            || part is SQLPartNull
            || part is SQLPartDate
    }

    private static func isSafeAtomicPredicateOperand(_ parts: [SQLPart]) -> Bool {
        if isSupportedNonBindEqualityAtom(parts) {
            return true
        }

        guard parts.count == 1,
              let unsafeValue = parts.first as? SQLPartUnsafeValue else {
            return false
        }
        return unsafeValue.preparationOccurrenceId == nil
    }
}
