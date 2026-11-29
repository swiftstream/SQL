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

indirect enum _SQLPreparationStatementShape {
    case selectCandidate(_SQLPreparationProjectionShape)
    case directSelect(
        relation: SQLPreparationRelationReference,
        projection: _SQLPreparationProjectionShape
    )
    case insertCandidate(
        relation: SQLPreparationRelationReference,
        columns: [SQLPreparationColumnReference]
    )
    case insertAwaitingValues(
        relation: SQLPreparationRelationReference,
        columns: [SQLPreparationColumnReference]
    )
    case directInsert(
        relation: SQLPreparationRelationReference,
        values: [_SQLPreparationDMLBinding]
    )
    case updateCandidate(relation: SQLPreparationRelationReference)
    case updateAwaitingSet(relation: SQLPreparationRelationReference)
    case directUpdate(
        relation: SQLPreparationRelationReference,
        assignments: [_SQLPreparationDMLBinding]
    )
    case directDelete(relation: SQLPreparationRelationReference)
    case returningPending(retained: _SQLPreparationStatementShape)
    case unavailable
}

/// A DML value's exact emitted column and optional tracked unsafe occurrence.
/// Numeric prepared binding indices are resolved only from renderer dispositions.
struct _SQLPreparationDMLBinding {
    let column: SQLPreparationColumnReference
    let occurrenceId: SQLPreparationOccurrenceId?
}

/// One Row field's exact semantic embedding at the declarative INSERT
/// boundary. The declarative Insert is the only place where Row fields are
/// lowered into statement-owned semantics: nothing here re-evaluates a field
/// value, no Row-local or Insert-local fresh-ID dictionary exists, and
/// trusted predicate sidecars are freshened by the central instantiation.
struct _SQLPreparationInsertFieldEmbedding {
    /// The exact parts this field contributes to the Insert statement.
    let parts: [SQLPart]
    /// The direct target binding handle, when this field is one exact bind.
    let bindingOccurrenceId: SQLPreparationOccurrenceId?
    /// Trusted references owned by the final statement provenance.
    let references: [_SQLPreparationSemanticReference]
    /// False when the field is an untrusted expression and no target
    /// relationship precision may be invented for it.
    let isExactMapping: Bool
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
        switch shape {
        case .directInsert(let relation, let values):
            var publicValues: [SQLPreparationColumnBinding] = []
            publicValues.reserveCapacity(values.count)
            for value in values {
                let bindingIndex: Int?
                if let occurrenceId = value.occurrenceId {
                    guard let disposition = dispositions[occurrenceId] else {
                        return nil
                    }
                    switch disposition {
                    case .bound(let index): bindingIndex = index
                    case .notBound: bindingIndex = nil
                    }
                } else {
                    bindingIndex = nil
                }
                publicValues.append(SQLPreparationColumnBinding(
                    column: value.column,
                    bindingIndex: bindingIndex
                ))
            }
            return .directInsert(SQLPreparationInsertTrace(
                relation: relation,
                values: publicValues
            ))
        case .directUpdate(let relation, let assignments):
            guard let predicate = publicPredicateTrace(dispositions: dispositions) else {
                return nil
            }
            var publicAssignments: [SQLPreparationColumnBinding] = []
            publicAssignments.reserveCapacity(assignments.count)
            for assignment in assignments {
                let bindingIndex: Int?
                if let occurrenceId = assignment.occurrenceId {
                    guard let disposition = dispositions[occurrenceId] else {
                        return nil
                    }
                    switch disposition {
                    case .bound(let index): bindingIndex = index
                    case .notBound: bindingIndex = nil
                    }
                } else {
                    bindingIndex = nil
                }
                publicAssignments.append(SQLPreparationColumnBinding(
                    column: assignment.column,
                    bindingIndex: bindingIndex
                ))
            }
            return .directUpdate(SQLPreparationUpdateTrace(
                relation: relation,
                assignments: publicAssignments,
                predicate: predicate
            ))
        case .directDelete(let relation):
            guard let predicate = publicPredicateTrace(dispositions: dispositions) else {
                return nil
            }
            return .directDelete(SQLPreparationDeleteTrace(
                relation: relation,
                predicate: predicate
            ))
        case .directSelect(let relation, let projection):
            guard let predicate = publicPredicateTrace(dispositions: dispositions) else {
                return nil
            }
            return .directSelect(SQLPreparationSelectTrace(
                relation: relation,
                projection: projection.publicTrace,
                predicate: predicate
            ))
        case .returningPending:
            return .unavailable
        case .selectCandidate, .insertCandidate, .insertAwaitingValues,
             .updateCandidate, .updateAwaitingSet, .unavailable:
            return .unavailable
        }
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
    static func insertCandidateProvenance(
        from baseParts: [SQLPart],
        relation: SQLPreparationRelationReference?,
        columns: [SQLPreparationColumnReference]?
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              frame.children.isEmpty,
              frame.owners.isEmpty,
              let relation,
              let columns,
              !columns.isEmpty else {
            return nil
        }
        return _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: .preserving,
                shape: .insertCandidate(relation: relation, columns: columns)
            ),
            references: []
        )
    }

    static func valuesKeywordProvenance(
        from baseParts: [SQLPart]
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              let existing = frame.preparationSemanticProvenance,
              let payload = existing.statementPayload,
              case .insertCandidate(let relation, let columns) = payload.shape else {
            return nil
        }
        return _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: payload.connectionContext,
                shape: .insertAwaitingValues(relation: relation, columns: columns)
            ),
            references: existing.references
        )
    }

    static func isAwaitingInsertValues(in parts: [SQLPart]) -> Bool {
        guard parts.count == 1,
              let frame = parts.first as? SQLStructuralFramePart,
              let payload = frame.preparationSemanticProvenance?.statementPayload,
              case .insertAwaitingValues = payload.shape else {
            return false
        }
        return true
    }

    static func awaitingInsertColumns(
        in parts: [SQLPart]
    ) -> [SQLPreparationColumnReference]? {
        guard parts.count == 1,
              let frame = parts.first as? SQLStructuralFramePart,
              let payload = frame.preparationSemanticProvenance?.statementPayload,
              case .insertAwaitingValues(_, let columns) = payload.shape else {
            return nil
        }
        return columns
    }

    /// The one INSERT non-bind classifier for both declarative and fluent
    /// INSERT: exactly one part from the closed structurally safe atom set,
    /// which never consumes a bind slot.
    static func isKnownNonBindInsertValue(_ parts: [SQLPart]) -> Bool {
        guard parts.count == 1, let part = parts.first else { return false }
        return part is SQLPartSafeValue
            || part is SQLPartBool
            || part is SQLPartNull
            || part is SQLPartDate
    }

    static func directInsertProvenance(
        from baseParts: [SQLPart],
        bindings: [_SQLPreparationDMLBinding],
        references: [_SQLPreparationSemanticReference],
        canFinalize: Bool
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              let existing = frame.preparationSemanticProvenance,
              let payload = existing.statementPayload,
              case .insertAwaitingValues(let relation, let columns) = payload.shape else {
            return nil
        }
        let isValid = canFinalize && !bindings.isEmpty && bindings.count == columns.count
        let shape: _SQLPreparationStatementShape = isValid
            ? .directInsert(relation: relation, values: bindings)
            : .unavailable
        return _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: isValid ? payload.connectionContext : .unknown,
                shape: shape
            ),
            references: existing.references + references
        )
    }

    /// Establishes the private UPDATE target candidate only from one exact
    /// clean statement frame and exactly one direct structural relation.
    /// Multi-target or non-structural targets stay outside the candidate.
    static func updateCandidateProvenance(
        from baseParts: [SQLPart],
        relation: SQLPreparationRelationReference?
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              frame.children.isEmpty,
              frame.owners.isEmpty,
              let relation else {
            return nil
        }
        return _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: .preserving,
                shape: .updateCandidate(relation: relation)
            ),
            references: []
        )
    }

    /// The SQL-owned `.set` keyword transition: it consumes exactly one
    /// existing private UPDATE target candidate and keeps every other shape
    /// outside the SET-awaiting state.
    static func setKeywordProvenance(
        from baseParts: [SQLPart]
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              let existing = frame.preparationSemanticProvenance,
              let payload = existing.statementPayload,
              case .updateCandidate(let relation) = payload.shape else {
            return nil
        }
        return _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: payload.connectionContext,
                shape: .updateAwaitingSet(relation: relation)
            ),
            references: existing.references
        )
    }

    static func isAwaitingUpdateSet(in parts: [SQLPart]) -> Bool {
        guard parts.count == 1,
              let frame = parts.first as? SQLStructuralFramePart,
              let payload = frame.preparationSemanticProvenance?.statementPayload,
              case .updateAwaitingSet = payload.shape else {
            return false
        }
        return true
    }

    /// Finalizes direct UPDATE assignment detail only from the trusted
    /// SET-awaiting state. Unsupported or partial assignment sets keep their
    /// already owned references but lose all direct UPDATE precision.
    static func directUpdateProvenance(
        from baseParts: [SQLPart],
        assignments: [_SQLPreparationDMLBinding],
        references: [_SQLPreparationSemanticReference],
        canFinalize: Bool
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              let existing = frame.preparationSemanticProvenance,
              let payload = existing.statementPayload,
              case .updateAwaitingSet(let relation) = payload.shape else {
            return nil
        }
        let isValid = canFinalize && !assignments.isEmpty
        let shape: _SQLPreparationStatementShape = isValid
            ? .directUpdate(relation: relation, assignments: assignments)
            : .unavailable
        return _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: isValid ? payload.connectionContext : .unknown,
                shape: shape
            ),
            references: existing.references + references
        )
    }

    /// Establishes direct DELETE detail only from one exact clean statement
    /// frame plus exactly one direct structural relation. Raw, custom, or
    /// non-structural targets stay outside the semantic path, and WHERE
    /// provenance is reused unchanged from the accepted Wave C model.
    static func directDeleteProvenance(
        from baseParts: [SQLPart],
        relation: SQLPreparationRelationReference?
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              frame.children.isEmpty,
              frame.owners.isEmpty,
              let relation else {
            return nil
        }
        return _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: .preserving,
                shape: .directDelete(relation: relation)
            ),
            references: []
        )
    }

    /// Only finalized direct DML shapes are retained across the SQL-owned
    /// RETURNING pending state. Candidates, awaiting states, and unavailable
    /// shapes are never retained.
    private static func isRetainableDMLShape(
        _ shape: _SQLPreparationStatementShape
    ) -> Bool {
        switch shape {
        case .directInsert, .directUpdate, .directDelete:
            return true
        case .selectCandidate, .directSelect, .insertCandidate,
             .insertAwaitingValues, .updateCandidate, .updateAwaitingSet,
             .returningPending, .unavailable:
            return false
        }
    }

    /// Step 1 of the SQL-owned RETURNING * transition for one exact framed
    /// fluent DML statement: retain the trusted direct DML shape privately and
    /// expose no public statement detail while RETURNING is pending.
    static func returningPendingProvenance(
        from baseParts: [SQLPart]
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              let existing = frame.preparationSemanticProvenance,
              let payload = existing.statementPayload,
              isRetainableDMLShape(payload.shape) else {
            return nil
        }
        return _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: payload.connectionContext,
                shape: .returningPending(retained: payload.shape),
                predicateShape: payload.predicateShape
            ),
            references: existing.references
        )
    }

    /// Step 1 for one exact trusted flat DML carrier: the snapshot stays flat,
    /// the RETURNING keyword bytes are appended to the already-owned parts,
    /// and the retained direct DML shape is carried in the pending payload.
    static func returningPendingCarrierSnapshot(
        from snapshot: _SQLPreparationSemanticSnapshot
    ) -> _SQLPreparationSemanticSnapshot? {
        guard let payload = snapshot.provenance.statementPayload,
              isRetainableDMLShape(payload.shape) else {
            return nil
        }
        let pending = _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: payload.connectionContext,
                shape: .returningPending(retained: payload.shape),
                predicateShape: payload.predicateShape
            ),
            references: snapshot.provenance.references
        )
        return _SQLPreparationSemanticSnapshot(
            parts: snapshot.parts + continuationTail(
                for: snapshot.parts,
                appending: SQLPartOperator.returning
            ),
            provenance: pending
        )
    }

    /// Step 2 for one exact framed RETURNING-pending DML statement: only the
    /// SQL-owned canonical star restore path consumes the pending state and
    /// re-exposes the retained prior direct DML shape with the same context
    /// and the same occurrence/reference graph. No new bind is created.
    static func returningAsteriskProvenance(
        from baseParts: [SQLPart]
    ) -> _SQLPreparationSemanticProvenance? {
        guard baseParts.count == 1,
              let frame = baseParts.first as? SQLStructuralFramePart,
              frame.region == .statement,
              let existing = frame.preparationSemanticProvenance,
              let payload = existing.statementPayload,
              case .returningPending(let retained) = payload.shape else {
            return nil
        }
        return _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: payload.connectionContext,
                shape: retained,
                predicateShape: payload.predicateShape
            ),
            references: existing.references
        )
    }

    /// Step 2 for one exact trusted flat RETURNING-pending DML carrier: the
    /// snapshot stays flat and the canonical star bytes restore the retained
    /// prior direct DML shape.
    static func returningAsteriskCarrierSnapshot(
        from snapshot: _SQLPreparationSemanticSnapshot
    ) -> _SQLPreparationSemanticSnapshot? {
        guard let payload = snapshot.provenance.statementPayload,
              case .returningPending(let retained) = payload.shape else {
            return nil
        }
        let restored = _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: payload.connectionContext,
                shape: retained,
                predicateShape: payload.predicateShape
            ),
            references: snapshot.provenance.references
        )
        return _SQLPreparationSemanticSnapshot(
            parts: snapshot.parts + continuationTail(
                for: snapshot.parts,
                appending: SQLPartOperator.canonicalUnqualifiedStar()
            ),
            provenance: restored
        )
    }

    /// Mirrors the established normalized continuation spacing: the appended
    /// keyword is preceded by one space unless the receiver already ends with
    /// one.
    private static func continuationTail(
        for parts: [SQLPart],
        appending keyword: SQLPartOperator
    ) -> [SQLPart] {
        if let last = parts.last as? SQLPartOperator, last._value == " " {
            return [keyword]
        }
        return [SQLPartOperator.space, keyword]
    }
    ///
    /// - Default emits the existing DEFAULT marker with no bind consumed.
    /// - Exactly one ordinary untracked unsafe value is tagged on the exact
    ///   emitted occurrence and becomes the direct binding handle.
    /// - One supported structurally safe non-bind atom keeps nil binding.
    /// - An authorized trusted predicate sidecar is instantiated through the
    ///   central embedding exactly once; its fresh parts are the field's exact
    ///   emission and all fresh references join the statement provenance with
    ///   nil target binding, because nested predicate bind occurrences are
    ///   bookkeeping references only and never target binding handles.
    /// - Any other expression gains no invented precision.
    static func declarativeInsertFieldEmbedding(
        value: RowFieldValue,
        trustedPredicateSnapshot: _SQLPreparationSemanticSnapshot?
    ) -> _SQLPreparationInsertFieldEmbedding {
        if let snapshot = trustedPredicateSnapshot {
            switch _SQLPreparationSemanticInstantiation.instantiateForSemanticEmbedding(snapshot) {
            case .complete(let freshSnapshot):
                return _SQLPreparationInsertFieldEmbedding(
                    parts: freshSnapshot.parts,
                    bindingOccurrenceId: nil,
                    references: freshSnapshot.references,
                    isExactMapping: true
                )
            case .unavailable:
                return _SQLPreparationInsertFieldEmbedding(
                    parts: snapshot.parts,
                    bindingOccurrenceId: nil,
                    references: [],
                    isExactMapping: false
                )
            }
        }

        switch value {
        case .defaultKeyword:
            return _SQLPreparationInsertFieldEmbedding(
                parts: [SQLPartOperator("DEFAULT")],
                bindingOccurrenceId: nil,
                references: [],
                isExactMapping: true
            )
        case .expression(let fieldParts):
            if fieldParts.count == 1,
               let unsafeValue = fieldParts.first as? SQLPartUnsafeValue,
               unsafeValue.preparationOccurrenceId == nil {
                let tracked = unsafeValue.trackedForPreparationSemantics()
                return _SQLPreparationInsertFieldEmbedding(
                    parts: [tracked.part],
                    bindingOccurrenceId: tracked.occurrenceId,
                    references: [
                        _SQLPreparationSemanticReference(occurrenceId: tracked.occurrenceId)
                    ],
                    isExactMapping: true
                )
            }
            if isKnownNonBindInsertValue(fieldParts) {
                return _SQLPreparationInsertFieldEmbedding(
                    parts: fieldParts,
                    bindingOccurrenceId: nil,
                    references: [],
                    isExactMapping: true
                )
            }
            return _SQLPreparationInsertFieldEmbedding(
                parts: fieldParts,
                bindingOccurrenceId: nil,
                references: [],
                isExactMapping: false
            )
        }
    }

    /// Builds the one immutable direct-INSERT provenance for a declarative
    /// Insert snapshot. Bodies outside the supported shape keep their already
    /// owned references but lose all direct INSERT precision.
    static func declarativeInsertProvenance(
        relation: SQLPreparationRelationReference?,
        columns: [SQLPreparationColumnReference]?,
        bindings: [_SQLPreparationDMLBinding],
        references: [_SQLPreparationSemanticReference],
        canFinalize: Bool
    ) -> _SQLPreparationSemanticProvenance {
        let isValid = canFinalize
            && relation != nil
            && columns != nil
            && !bindings.isEmpty
            && bindings.count == columns?.count
        let shape: _SQLPreparationStatementShape
        if isValid, let relation {
            shape = .directInsert(relation: relation, values: bindings)
        } else {
            shape = .unavailable
        }
        return _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: isValid ? .preserving : .unknown,
                shape: shape
            ),
            references: references
        )
    }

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
            // A trusted flat statement carrier was already freshened once by
            // the central carrier capture. Wrap that already-freshened flat
            // statement into trusted statement-frame semantics generically,
            // without a second parts evaluation, a second freshening, or any
            // rendered-token rediscovery of the statement kind.
            if case .statement = only.kind,
               let snapshot = only.semanticSnapshot,
               snapshot.provenance.statementPayload != nil {
                let wrappedParts: [SQLPart] = [
                    SQLStructuralFramePart(
                        region: .statement,
                        children: only.parts,
                        preparationSemanticProvenance: snapshot.provenance
                    )
                ]
                return _SQLPreparationSQLBuilderFragment(
                    parts: wrappedParts,
                    kind: .statement,
                    semanticSnapshot: _SQLPreparationSemanticSnapshot(
                        parts: wrappedParts,
                        provenance: snapshot.provenance
                    )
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
