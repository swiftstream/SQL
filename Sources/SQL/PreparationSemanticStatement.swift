import Foundation

enum _SQLPreparationStatementConnectionContext {
    case preserving
    case unknown
}

/// JOIN context carried by declarative FROM fragments until SQLBuilder's
/// generic statement reducer consumes it. This never represents a statement.
enum _SQLPreparationJoinFragmentSafety: Equatable {
    case safe
    case unsafe

    func combining(_ next: Self) -> Self {
        switch (self, next) {
        case (.safe, .safe): .safe
        default: .unsafe
        }
    }
}

struct _SQLPreparationJoinFragmentMetadata {
    let safety: _SQLPreparationJoinFragmentSafety
    let references: [_SQLPreparationSemanticReference]

    func combining(_ next: Self) -> Self {
        Self(
            safety: safety.combining(next.safety),
            references: references + next.references
        )
    }
}

protocol _SQLPreparationJoinFragmentProviding {
    var _joinFragmentMetadata: _SQLPreparationJoinFragmentMetadata { get }
}

enum _SQLPreparationProjectionShape {
    case allColumns
    case columns([SQLPreparationColumnReference])
    case unavailable

    var publicTrace: SQLPreparationProjectionTrace {
        switch self {
        case .allColumns:
            .allColumns
        case .columns(let columns):
            .columns(columns)
        case .unavailable:
            .unavailable
        }
    }
}

enum _SQLPreparationStatementShape {
    case selectCandidate(_SQLPreparationProjectionShape)
    case directSelect(
        relation: SQLPreparationRelationReference,
        projection: _SQLPreparationProjectionShape
    )
    case unavailable
}

/// Statement-level facts share the single provenance payload with any tracked
/// bind references. This shape contains no occurrence identity of its own.
struct _SQLPreparationStatementPayload {
    let connectionContext: _SQLPreparationStatementConnectionContext
    let shape: _SQLPreparationStatementShape
    let predicateShape: _SQLPreparationPredicateShape?

    init(
        connectionContext: _SQLPreparationStatementConnectionContext,
        shape: _SQLPreparationStatementShape,
        predicateShape: _SQLPreparationPredicateShape? = nil
    ) {
        self.connectionContext = connectionContext
        self.shape = shape
        self.predicateShape = predicateShape
    }

    func publicStatementTrace(
        dispositions: [SQLPreparationOccurrenceId: SQLUnsafeValueOccurrence.Disposition]
    ) -> SQLPreparationStatementTrace? {
        guard case .directSelect(let relation, let projection) = shape else {
            return .unavailable
        }
        guard let predicate = publicPredicateTrace(dispositions: dispositions) else {
            return nil
        }

        return .directSelect(SQLPreparationSelectTrace(
            relation: relation,
            projection: projection.publicTrace,
            predicate: predicate
        ))
    }

    private func publicPredicateTrace(
        dispositions: [SQLPreparationOccurrenceId: SQLUnsafeValueOccurrence.Disposition]
    ) -> SQLPreparationPredicateTrace? {
        guard let predicateShape else {
            return SQLPreparationPredicateTrace.none
        }
        guard let equalities = predicateShape.trustedEqualityLeaves else {
            return .unavailable
        }

        var publicEqualities: [SQLPreparationEquality] = []
        publicEqualities.reserveCapacity(equalities.count)
        for equality in equalities {
            let bindingIndex: Int?
            if let occurrenceId = equality.bindingOccurrenceId {
                guard let disposition = dispositions[occurrenceId] else {
                    return nil
                }
                switch disposition {
                case .bound(let index):
                    bindingIndex = index
                case .notBound:
                    bindingIndex = nil
                }
            } else {
                bindingIndex = nil
            }
            publicEqualities.append(SQLPreparationEquality(
                column: equality.column,
                bindingIndex: bindingIndex
            ))
        }

        return .andEqualities(SQLPreparationEqualityConjunction(
            equalities: publicEqualities,
            hasUnrepresentedEqualities: false
        ))
    }

    var publicConnectionContext: SQLPreparationConnectionContext {
        switch connectionContext {
        case .preserving:
            .preserving
        case .unknown:
            .unknown
        }
    }
}

/// Builds semantic provenance while the SQL-owned fluent SELECT/FROM path
/// captures its children. The renderer consumes this already-owned shape and
/// does not rediscover it from rendered SQL.
enum _SQLPreparationStatementComposition {
    static func joinProvenance(
        from baseParts: [SQLPart],
        joinIsContextSafe: Bool,
        joinReferences: [_SQLPreparationSemanticReference]
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              let existing = frame.preparationSemanticProvenance,
              let existingPayload = existing.statementPayload else {
            return nil
        }

        let context: _SQLPreparationStatementConnectionContext
        if case .preserving = existingPayload.connectionContext, joinIsContextSafe {
            context = .preserving
        } else {
            context = .unknown
        }

        return _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: context,
                shape: .unavailable
            ),
            references: existing.references + joinReferences
        )
    }

    static func selectProvenance(
        from baseParts: [SQLPart],
        projection: _SQLPreparationProjectionShape,
        references: [_SQLPreparationSemanticReference]
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement else {
            return nil
        }

        let statement: _SQLPreparationStatementPayload
        let existingReferences: [_SQLPreparationSemanticReference]
        if let existing = frame.preparationSemanticProvenance {
            let context = existing.statementPayload?.connectionContext ?? .unknown
            statement = _SQLPreparationStatementPayload(
                connectionContext: context,
                shape: .unavailable,
                predicateShape: existing.statementPayload?.predicateShape
            )
            existingReferences = existing.references
        } else if frame.children.isEmpty && frame.owners.isEmpty {
            statement = _SQLPreparationStatementPayload(
                connectionContext: .preserving,
                shape: .selectCandidate(projection)
            )
            existingReferences = []
        } else {
            return nil
        }

        return _SQLPreparationSemanticProvenance(
            statementPayload: statement,
            references: existingReferences + references
        )
    }

    static func fromProvenance(
        from baseParts: [SQLPart],
        sourceRelations: [SQLPreparationRelationReference?],
        references: [_SQLPreparationSemanticReference]
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement else {
            return nil
        }

        let existing = frame.preparationSemanticProvenance
        guard existing != nil || (frame.children.isEmpty && frame.owners.isEmpty) else {
            return nil
        }

        let priorPayload = existing?.statementPayload
        var context = priorPayload?.connectionContext ?? .preserving
        if sourceRelations.contains(where: { $0 == nil }) {
            context = .unknown
        }

        let shape: _SQLPreparationStatementShape
        if case .selectCandidate(let projection)? = priorPayload?.shape,
           sourceRelations.count == 1,
           let relation = sourceRelations.first ?? nil {
            shape = .directSelect(relation: relation, projection: projection)
        } else {
            shape = .unavailable
        }

        let statement = _SQLPreparationStatementPayload(
            connectionContext: context,
            shape: shape,
            predicateShape: priorPayload?.predicateShape
        )
        return _SQLPreparationSemanticProvenance(
            statementPayload: statement,
            references: (existing?.references ?? []) + references
        )
    }

    static func whereProvenance(
        from baseParts: [SQLPart],
        predicateCapture: _SQLPreparationSemanticCapture
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              let existing = frame.preparationSemanticProvenance,
              let existingPayload = existing.statementPayload else {
            return nil
        }

        let predicateShape: _SQLPreparationPredicateShape
        let predicateReferences: [_SQLPreparationSemanticReference]
        switch predicateCapture {
        case .trusted(let snapshot):
            predicateShape = snapshot.provenance.predicateShape ?? .unavailable
            predicateReferences = snapshot.references
        case .untrusted, .unavailable:
            predicateShape = .unavailable
            predicateReferences = []
        }

        let hasPriorPredicate = existingPayload.predicateShape != nil
        let combinedPredicateShape: _SQLPreparationPredicateShape = hasPriorPredicate
            ? .unavailable
            : predicateShape
        let context = predicateShape.isContextSafe
            ? existingPayload.connectionContext
            : .unknown
        let statement = _SQLPreparationStatementPayload(
            connectionContext: context,
            shape: existingPayload.shape,
            predicateShape: combinedPredicateShape
        )
        return _SQLPreparationSemanticProvenance(
            statementPayload: statement,
            references: existing.references + predicateReferences
        )
    }

    static func whereAndProvenance(
        from baseParts: [SQLPart],
        predicateCapture: _SQLPreparationSemanticCapture
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              let existing = frame.preparationSemanticProvenance,
              let existingPayload = existing.statementPayload else {
            return nil
        }

        let predicateShape: _SQLPreparationPredicateShape
        let predicateReferences: [_SQLPreparationSemanticReference]
        switch predicateCapture {
        case .trusted(let snapshot):
            predicateShape = snapshot.provenance.predicateShape ?? .unavailable
            predicateReferences = snapshot.references
        case .untrusted, .unavailable:
            predicateShape = .unavailable
            predicateReferences = []
        }

        let combinedPredicateShape: _SQLPreparationPredicateShape
        if let priorShape = existingPayload.predicateShape,
           priorShape.isContextSafe,
           predicateShape.isContextSafe {
            combinedPredicateShape = .and(priorShape, predicateShape)
        } else if case nil = existingPayload.predicateShape,
                  predicateShape.isContextSafe {
            combinedPredicateShape = predicateShape
        } else {
            combinedPredicateShape = .unavailable
        }

        let context: _SQLPreparationStatementConnectionContext
        switch existingPayload.connectionContext {
        case .preserving where predicateShape.isContextSafe:
            context = .preserving
        default:
            context = .unknown
        }

        let statement = _SQLPreparationStatementPayload(
            connectionContext: context,
            shape: existingPayload.shape,
            predicateShape: combinedPredicateShape
        )
        return _SQLPreparationSemanticProvenance(
            statementPayload: statement,
            references: existing.references + predicateReferences
        )
    }

    /// Keeps the current statement facts only when an SQL-owned clause was
    /// built from an exact payload shape that cannot add statement structure.
    static func clauseProvenance(
        from baseParts: [SQLPart],
        payloadIsContextSafe: Bool,
        references: [_SQLPreparationSemanticReference]
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              let existing = frame.preparationSemanticProvenance,
              let existingPayload = existing.statementPayload else {
            return nil
        }

        let statement: _SQLPreparationStatementPayload
        if payloadIsContextSafe {
            statement = existingPayload
        } else {
            statement = _SQLPreparationStatementPayload(
                connectionContext: .unknown,
                shape: .unavailable,
                predicateShape: existingPayload.predicateShape
            )
        }

        return _SQLPreparationSemanticProvenance(
            statementPayload: statement,
            references: existing.references + references
        )
    }

    /// LIMIT and OFFSET accept only one exact scalar part. Direct expressions,
    /// multi-part payloads, and manually tracked unsafe values stay untrusted.
    static func isSafeLimitOffsetValue(_ parts: [SQLPart]) -> Bool {
        guard parts.count == 1, let part = parts.first else {
            return false
        }

        if let unsafeValue = part as? SQLPartUnsafeValue {
            return unsafeValue.preparationOccurrenceId == nil
        }

        return part is SQLPartSafeValue
            || part is SQLPartBool
            || part is SQLPartNull
            || part is SQLPartDate
    }

    static func projectionShape(
        for fields: [[SQLPart]]
    ) -> _SQLPreparationProjectionShape {
        guard !fields.isEmpty else {
            return .unavailable
        }

        if fields.count == 1,
           let structuralParts = directExpressionParts(fields[0]),
           _SQLPreparationStructure.isCanonicalStar(in: structuralParts) {
            return .allColumns
        }

        var columns: [SQLPreparationColumnReference] = []
        columns.reserveCapacity(fields.count)
        for field in fields {
            guard let structuralParts = directExpressionParts(field),
                  let column = _SQLPreparationStructure.directColumn(in: structuralParts) else {
                return .unavailable
            }
            columns.append(column)
        }
        return .columns(columns)
    }

    private static func directExpressionParts(_ parts: [SQLPart]) -> [SQLPart]? {
        guard parts.count == 1,
              let frame = parts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              frame.preparationSemanticProvenance == nil else {
            return parts
        }
        return frame.children
    }
}

struct _SQLPreparationSQLBuilderSourceFragment {
    let relation: SQLPreparationRelationReference?
    let isContextSafe: Bool
}

enum _SQLPreparationSQLBuilderFragmentKind {
    case statement
    case from(
        sources: [_SQLPreparationSQLBuilderSourceFragment],
        joinSafety: _SQLPreparationJoinFragmentSafety?
    )
    case whereClause
    case clause(isContextSafe: Bool)
    case untrusted
}

/// One exact SQLBuilder expression snapshot and its SQL-owned semantic role.
struct _SQLPreparationSQLBuilderFragment {
    let parts: [SQLPart]
    let kind: _SQLPreparationSQLBuilderFragmentKind
    let semanticSnapshot: _SQLPreparationSemanticSnapshot?

    init(
        parts: [SQLPart],
        kind: _SQLPreparationSQLBuilderFragmentKind,
        semanticSnapshot: _SQLPreparationSemanticSnapshot? = nil
    ) {
        self.parts = parts
        self.kind = kind
        self.semanticSnapshot = semanticSnapshot
    }

    /// A builder item is copied freely between partial/control-flow values.
    /// This is the only path that creates a fresh occurrence for its snapshot.
    func embedding() -> Self {
        guard let semanticSnapshot else { return self }
        switch _SQLPreparationSemanticInstantiation.instantiateForSemanticEmbedding(semanticSnapshot) {
        case .complete(let freshSnapshot):
            return Self(parts: freshSnapshot.parts, kind: kind, semanticSnapshot: freshSnapshot)
        case .unavailable:
            return Self(parts: parts, kind: .untrusted)
        }
    }
}

protocol _SQLPreparationSQLBuilderFragmentProviding {
    var _sqlBuilderSemanticFragment: _SQLPreparationSQLBuilderFragment { get }
}

/// The one reducer for trusted SQLBuilder statement fragments. Rendering
/// remains parts-based; this reducer only carries facts already owned by the
/// typed fragment producers.
enum _SQLPreparationSQLBuilderSemanticReducer {
    private struct State {
        var payload: _SQLPreparationStatementPayload?
        var references: [_SQLPreparationSemanticReference] = []
        var hasSelect = false
        var hasFrom = false
        var blocked = false

        mutating func failClosed(adding newReferences: [_SQLPreparationSemanticReference] = []) {
            references += newReferences
            guard let payload else {
                blocked = true
                return
            }
            self.payload = _SQLPreparationStatementPayload(
                connectionContext: .unknown,
                shape: .unavailable,
                predicateShape: payload.predicateShape
            )
            blocked = true
        }
    }

    static func reduce(
        _ fragments: [_SQLPreparationSQLBuilderFragment]
    ) -> _SQLPreparationSQLBuilderFragment {
        guard !fragments.isEmpty else {
            return _SQLPreparationSQLBuilderFragment(
                parts: SQL.parts,
                kind: .statement
            )
        }

        if fragments.count == 1 {
            let only = fragments[0]
            if let frame = only.parts.first as? SQLStructuralFramePart,
               frame.region == .statement || frame.region == .setResult {
                if let snapshot = _SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: only.parts) {
                    return _SQLPreparationSQLBuilderFragment(
                        parts: only.parts,
                        kind: .statement,
                        semanticSnapshot: snapshot
                    )
                }
                return _SQLPreparationSQLBuilderFragment(
                    parts: only.parts,
                    kind: .untrusted
                )
            }
            let statement = _SQLStructuralComposition.statementFrame(for: SQLableParts(rawParts: only.parts))
            return _SQLPreparationSQLBuilderFragment(
                parts: [statement],
                kind: .statement
            )
        }

        var result: SQLable = SQL
        for fragment in fragments {
            result = _SQLStructuralComposition.appendStatementContents(
                from: SQLableParts(rawParts: fragment.parts),
                to: result
            )
        }

        guard let root = result.parts.first as? SQLStructuralFramePart,
              root.region == .statement else {
            return _SQLPreparationSQLBuilderFragment(parts: result.parts, kind: .statement)
        }

        var state = State()
        for fragment in fragments {
            guard !fragment.parts.isEmpty else { continue }
            reduce(fragment, into: &state)
        }

        guard let payload = state.payload else {
            return _SQLPreparationSQLBuilderFragment(parts: result.parts, kind: .statement)
        }

        let provenance = _SQLPreparationSemanticProvenance(
            statementPayload: payload,
            references: state.references
        )
        let semanticRoot = root.semanticallyAppending([], provenance: provenance)
        let parts: [SQLPart] = [semanticRoot] + Array(result.parts.dropFirst())
        let snapshot = _SQLPreparationSemanticSnapshot(parts: parts, provenance: provenance)
        return _SQLPreparationSQLBuilderFragment(
            parts: parts,
            kind: .statement,
            semanticSnapshot: snapshot
        )
    }

    private static func reduce(
        _ fragment: _SQLPreparationSQLBuilderFragment,
        into state: inout State
    ) {
        let snapshot = fragment.semanticSnapshot
        let references = snapshot?.references ?? []
        guard !state.blocked else {
            state.references += references
            return
        }

        switch fragment.kind {
        case .statement:
            guard !state.hasSelect,
                  let payload = snapshot?.provenance.statementPayload else {
                state.failClosed(adding: references)
                return
            }
            state.payload = payload
            state.references = references
            state.hasSelect = true
            if case .directSelect = payload.shape {
                state.hasFrom = true
            } else if case .unavailable = payload.shape {
                state.hasFrom = true
            }

        case .from(let sources, let joinSafety):
            guard state.hasSelect, let prior = state.payload else {
                state.failClosed(adding: references)
                return
            }
            let sourcesAreSafe = !sources.isEmpty && sources.allSatisfy(\.isContextSafe)
            var context: _SQLPreparationStatementConnectionContext
            if case .preserving = prior.connectionContext, sourcesAreSafe {
                context = .preserving
            } else {
                context = .unknown
            }

            var shape: _SQLPreparationStatementShape = .unavailable
            if !state.hasFrom,
               case .selectCandidate(let projection) = prior.shape,
               sources.count == 1,
               let relation = sources.first?.relation {
                shape = .directSelect(relation: relation, projection: projection)
            }

            if let joinSafety {
                if case .preserving = context, joinSafety == .safe {
                    context = .preserving
                } else {
                    context = .unknown
                }
                shape = .unavailable
            }

            state.payload = _SQLPreparationStatementPayload(
                connectionContext: context,
                shape: shape,
                predicateShape: prior.predicateShape
            )
            state.references += references
            state.hasFrom = true

        case .whereClause:
            guard state.hasSelect, let prior = state.payload else {
                state.failClosed(adding: references)
                return
            }
            let predicate = snapshot?.provenance.statementPayload?.predicateShape
                ?? snapshot?.provenance.predicateShape
                ?? .unavailable
            let combinedPredicate: _SQLPreparationPredicateShape = prior.predicateShape == nil
                ? predicate
                : .unavailable
            let context: _SQLPreparationStatementConnectionContext = predicate.isContextSafe
                ? prior.connectionContext
                : .unknown
            state.payload = _SQLPreparationStatementPayload(
                connectionContext: context,
                shape: prior.shape,
                predicateShape: combinedPredicate
            )
            state.references += references

        case .clause(let isContextSafe):
            guard state.hasSelect, let prior = state.payload else {
                state.failClosed(adding: references)
                return
            }
            if isContextSafe {
                state.payload = prior
            } else {
                state.payload = _SQLPreparationStatementPayload(
                    connectionContext: .unknown,
                    shape: .unavailable,
                    predicateShape: prior.predicateShape
                )
            }
            state.references += references

        case .untrusted:
            state.failClosed(adding: references)
        }
    }
}

private extension _SQLPreparationPredicateShape {
    var trustedEqualityLeaves: [_SQLPreparationPredicateEquality]? {
        switch self {
        case .equality(let equality):
            return [equality]
        case .and(let lhs, let rhs):
            guard let lhsEqualities = lhs.trustedEqualityLeaves,
                  let rhsEqualities = rhs.trustedEqualityLeaves else {
                return nil
            }
            return lhsEqualities + rhsEqualities
        case .comparison, .or, .unavailable:
            return nil
        }
    }
}
