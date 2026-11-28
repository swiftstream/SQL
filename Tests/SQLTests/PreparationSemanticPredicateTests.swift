import Foundation
import Testing
@testable import SQL

@Suite("Preparation semantic predicates")
struct PreparationSemanticPredicateTests {
    @Test("Canonical equality carries one owner-bound RHS occurrence")
    func canonicalEqualityTracksExactUnsafeRightHandSide() {
        let predicate: SQLable = DB.Column("id") == 7

        guard let canonical = canonicalPredicate(predicate),
              case .predicate(let provenanceShape) = canonical._preparationSemanticSnapshot.provenance.payload,
              case .equality(let equality) = provenanceShape,
              let rhs = canonical.parts.last as? SQLPartUnsafeValue,
              let occurrenceId = rhs.preparationOccurrenceId else {
            Issue.record("Expected a trusted canonical equality with a tracked RHS")
            return
        }

        #expect(equality.column.column == "id")
        #expect(equality.bindingOccurrenceId == occurrenceId)
        #expect(provenanceShape.trackedReferences.map(\.occurrenceId) == [occurrenceId])
        #expect(canonical._preparationSemanticSnapshot.references.map(\.occurrenceId) == [occurrenceId])
        #expect(canonical._preparationSemanticSnapshot.references.map(\.occurrenceId) == provenanceShape.trackedReferences.map(\.occurrenceId))
        #expect(predicate.prepare(.psql).plain == #""id" = 7"#)
        let preparedQueries: [(SQLDialect, String)] = [
            (.psql, #""id" = $1"#),
            (.mysql, "id = ?"),
            (.duck, #""id" = $1"#)
        ]
        for (dialect, expectedQuery) in preparedQueries {
            let prepared = predicate.prepare(dialect).splitted
            #expect(prepared.query == expectedQuery)
            #expect(prepared.values.compactMap { $0 as? Int } == [7])
        }
        #expect(predicate.prepareObserving(.psql).preparationTrace == .unavailable)
    }

    @Test("Central instantiation directly remaps the authoritative predicate payload")
    func centralInstantiationRemapsPredicatePayloadAndRetainsSource() {
        let predicate: SQLable = DB.Column("id") == 17

        guard let canonical = canonicalPredicate(predicate),
              case .predicate(let sourceShape) = canonical._preparationSemanticSnapshot.provenance.payload,
              case .equality(let sourceEquality) = sourceShape,
              let sourceId = sourceEquality.bindingOccurrenceId else {
            Issue.record("Expected source predicate provenance to own the bound equality ID")
            return
        }

        guard case .complete(let fresh) = _SQLPreparationSemanticInstantiation.instantiateForSemanticEmbedding(
            canonical._preparationSemanticSnapshot
        ),
        case .predicate(let freshShape) = fresh.provenance.payload,
        case .equality(let freshEquality) = freshShape,
        let freshId = freshEquality.bindingOccurrenceId,
        let freshPartId = (fresh.parts.last as? SQLPartUnsafeValue)?.preparationOccurrenceId else {
            Issue.record("Expected central instantiation to return fresh predicate provenance and parts")
            return
        }

        #expect(sourceEquality.bindingOccurrenceId == sourceId)
        #expect(freshId != sourceId)
        #expect(freshPartId == freshId)
        #expect(fresh.references.map(\.occurrenceId) == freshShape.trackedReferences.map(\.occurrenceId))
        #expect(fresh.references.map(\.occurrenceId) == [freshId])
        #expect(canonical._preparationSemanticSnapshot.provenance.references.map(\.occurrenceId) == [sourceId])
    }

    @Test("Equality maps its exact occurrence after an untracked sibling bind")
    func equalityOccurrenceKeepsExactRendererBindIndex() {
        let predicate: SQLable = DB.Column("id") == 29

        guard let canonical = canonicalPredicate(predicate),
              case .equality(let equality) = canonical._preparationPredicateShape,
              let occurrenceId = equality.bindingOccurrenceId else {
            Issue.record("Expected a tracked canonical equality")
            return
        }

        let parts = [SQLPartUnsafeValue(3)] + canonical._preparationSemanticSnapshot.parts
        let snapshot = _SQLPreparationSemanticSnapshot(
            parts: parts,
            provenance: canonical._preparationSemanticSnapshot.provenance
        )
        let result = SQLPreparationRenderer(dialect: .psql, mode: .observeUnsafeValues)
            .prepare(parts, semanticSnapshot: snapshot)

        #expect(result.prepared.splitted.values.compactMap { $0 as? Int } == [3, 29])
        #expect(result.semanticFinalization.status == .complete)
        #expect(result.semanticFinalization.dispositions[occurrenceId] == .bound(index: 1))
    }

    @Test("Safe equality atoms have no binding occurrence")
    func safeBooleanNullAndEnumEqualityAreKnownWithoutBindings() {
        let boolean: SQLable = DB.Column("active") == true
        let null: SQLable = DB.Column("archivedAt") == nil
        let safeLiteral: SQLable = DB.Column("mode") == SQLableParts(parts: SQLPartSafeValue("manual"))
        let nullPart: SQLable = DB.Column("explicitNull") == SQLableParts(parts: SQLNull)
        let datePart: SQLable = DB.Column("createdAt") == SQLableParts(
            parts: SQLPartDate(Date(timeIntervalSince1970: 0))
        )
        let enumEquality: SQLable = \CarBrandReferences.$mainGers == GearboxType.manual

        for predicate in [boolean, null, safeLiteral, nullPart, datePart, enumEquality] {
            guard let canonical = canonicalPredicate(predicate),
                  case .equality(let equality) = canonical._preparationPredicateShape else {
                Issue.record("Expected a trusted equality leaf")
                continue
            }
            #expect(equality.bindingOccurrenceId == nil)
            #expect(canonical._preparationSemanticSnapshot.references.isEmpty)
            #expect(predicate.prepare(.psql).splitted.values.isEmpty)
        }

        #expect(boolean.prepare(.psql).plain == #""active" = TRUE"#)
        #expect(null.prepare(.psql).plain == #""archivedAt" IS NULL"#)
        #expect(safeLiteral.prepare(.psql).plain == #""mode" = 'manual'"#)
        #expect(canonicalPredicate(nullPart)?.parts.last is SQLPartNull)
        #expect(canonicalPredicate(datePart)?.parts.last is SQLPartDate)
    }

    @Test("Ordinary model enum equality uses the same immutable carrier")
    func modelEnumEqualityPreservesAllEstablishedDialects() {
        let predicate: SQLable = \CarBrandReferences.$mainGers == GearboxType.manual

        guard let canonical = canonicalPredicate(predicate),
              case .equality(let equality) = canonical._preparationPredicateShape,
              let safeRHS = canonical.parts.last as? SQLPartSafeValue else {
            Issue.record("Expected the specialized enum overload to use the canonical carrier")
            return
        }

        #expect(!(predicate is SQLPredicate))
        #expect(equality.column.column == "mainGers")
        #expect(equality.bindingOccurrenceId == nil)
        #expect((safeRHS.safeValue as? String) == "manual")
        #expect(canonical._preparationSemanticSnapshot.references.isEmpty)

        let expected: [(SQLDialect, String, String)] = [
            (
                .psql,
                #""car_brand_references"."mainGers" = 'manual'"#,
                #"WHERE "car_brand_references"."mainGers" = 'manual'"#
            ),
            (
                .mysql,
                "car_brand_references.mainGers = 'manual'",
                "WHERE car_brand_references.mainGers = 'manual'"
            ),
            (
                .duck,
                #""car_brand_references"."mainGers" = 'manual'"#,
                #"WHERE "car_brand_references"."mainGers" = 'manual'"#
            )
        ]

        for (dialect, leafSQL, whereSQL) in expected {
            #expect(predicate.prepare(dialect).plain == leafSQL)
            #expect(SwifQL.where(predicate).prepare(dialect).plain == whereSQL)
            #expect(predicate.prepare(dialect).splitted.values.isEmpty)
        }

        #expect(predicate.prepareObserving(.psql).preparationTrace == .unavailable)
    }

    @Test("Ordinary model enum inequality stays a comparison")
    func modelEnumInequalityDoesNotBecomeEquality() {
        let predicate: SQLable = \CarBrandReferences.$mainGers != GearboxType.manual

        guard let canonical = canonicalPredicate(predicate),
              case .comparison = canonical._preparationPredicateShape else {
            Issue.record("Expected ordinary enum inequality to remain a canonical comparison")
            return
        }

        #expect(canonical._preparationPredicateShape.isContextSafe)
        #expect(predicate.prepare(.psql).plain == #""car_brand_references"."mainGers" != 'manual'"#)
        #expect(predicate.prepare(.mysql).plain == "car_brand_references.mainGers != 'manual'")
        #expect(predicate.prepare(.duck).plain == #""car_brand_references"."mainGers" != 'manual'"#)
        #expect(predicate.prepare(.psql).splitted.values.isEmpty)
    }

    @Test("Unsupported equality shapes fail closed")
    func nestedRawAndNonDirectEqualityShapesAreUnavailable() {
        let rawRHS = SQLableParts(rawParts: [
            SQLPartOperator("CURRENT_TIMESTAMP"),
            SQLPartOperator.openBracket,
            SQLPartOperator.closeBracket
        ])
        let multiPart: SQLable = DB.Column("id") == rawRHS
        let nonDirectLHS: SQLable = SQLableParts(rawParts: [SQLPartSafeValue("value")]) == 7
        let operatorRHS: SQLable = DB.Column("id") == SQLableParts(rawParts: [SQLPartOperator("CURRENT_TIMESTAMP")])

        for predicate in [multiPart, nonDirectLHS, operatorRHS] {
            guard let canonical = canonicalPredicate(predicate) else {
                Issue.record("Expected a canonical carrier even when semantic precision is unavailable")
                continue
            }
            #expect(canonical._preparationPredicateShape.isContextSafe == false)
        }
    }

    @Test("Manual occurrence tags are not promoted by equality")
    func manuallyTaggedUntrustedRHSRemainsUntrusted() {
        let tagged = SQLPartUnsafeValue(41).trackedForPreparationSemantics()
        let rhs = SQLableParts(rawParts: [tagged.part])
        let predicate: SQLable = DB.Column("id") == rhs

        guard let canonical = canonicalPredicate(predicate),
              let emittedRHS = canonical.parts.last as? SQLPartUnsafeValue else {
            Issue.record("Expected a canonical carrier preserving the supplied RHS")
            return
        }

        #expect(canonical._preparationPredicateShape.isContextSafe == false)
        #expect(emittedRHS.preparationOccurrenceId == tagged.occurrenceId)
        #expect(canonical._preparationSemanticSnapshot.references.isEmpty)

        let capture = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(canonical)
        guard case .unavailable = capture else {
            Issue.record("Expected the mismatched manual tag to fail closed on embedding")
            return
        }
    }

    @Test("Unavailable parent keeps trusted child occurrences in opaque provenance")
    func unavailableParentWithTrackedTrustedChildRemainsFreshenable() {
        let child: SQLable = DB.Column("child_id") == 23
        guard let childPredicate = canonicalPredicate(child),
              let childId = childPredicate._preparationSemanticSnapshot.references.first?.occurrenceId else {
            Issue.record("Expected a tracked trusted child predicate")
            return
        }

        let parentRHS = SQLableParts(rawParts: [SQLPartUnsafeValue(29)])
        let parent: SQLable = child == parentRHS
        guard let parentPredicate = canonicalPredicate(parent) else {
            Issue.record("Expected an immutable parent carrier")
            return
        }
        #expect(parentPredicate._preparationPredicateShape.isContextSafe == false)
        guard case .opaque(let sourceReferences) = parentPredicate._preparationSemanticSnapshot.provenance.payload else {
            Issue.record("Expected unavailable parent semantics to use opaque occurrence provenance")
            return
        }
        #expect(sourceReferences.count == 1)
        let sourceId = sourceReferences[0].occurrenceId
        #expect(sourceId != childId)

        guard case .trusted(let fresh) = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(parentPredicate),
              case nil = fresh.provenance.predicateShape,
              case .opaque(let freshReferences) = fresh.provenance.payload,
              let freshPartId = fresh.parts.compactMap({ ($0 as? SQLPartUnsafeValue)?.preparationOccurrenceId }).first,
              let freshId = freshReferences.first?.occurrenceId else {
            Issue.record("Expected opaque provenance to freshen with its tracked child part")
            return
        }

        #expect(freshId != sourceId)
        #expect(freshPartId == freshId)
        #expect(freshReferences.map(\.occurrenceId) == fresh.parts.compactMap { ($0 as? SQLPartUnsafeValue)?.preparationOccurrenceId })
        #expect(parent.prepareObserving(.psql).preparationTrace == .unavailable)
    }

    @Test("Public mutable SQLPredicate stays untrusted and render-compatible")
    func publicPredicateRemainsUntrustedAndMutable() {
        var predicate = SQLPredicate(
            operator: .equal,
            lhs: DB.Column("id"),
            rhs: 7
        )

        #expect(!(predicate is _SQLPreparationPredicateCarrier))
        #expect(predicate.prepare(.psql).plain == #""id" = 7"#)
        guard case nil = _SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: predicate.parts) else {
            Issue.record("A public SQLPredicate must not produce a trusted semantic snapshot")
            return
        }

        let visiblyEquivalentEnumPredicate = SQLPredicate(
            operator: .equal,
            lhs: \CarBrandReferences.$mainGers,
            rhs: SQLableParts(parts: SQLPartSafeValue(GearboxType.manual.rawValue))
        )
        #expect(!(visiblyEquivalentEnumPredicate is _SQLPreparationPredicateCarrier))
        #expect(visiblyEquivalentEnumPredicate.prepare(.psql).plain == #""car_brand_references"."mainGers" = 'manual'"#)
        guard case nil = _SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(
            in: visiblyEquivalentEnumPredicate.parts
        ) else {
            Issue.record("A visible copy of typed enum equality inside SQLPredicate must remain untrusted")
            return
        }

        predicate.parts.append(SQLPartOperator(" tail"))
        #expect(predicate.prepare(.psql).plain == #""id" = 7 tail"#)
    }

    @Test("Canonical AND and OR retain distinct trusted boolean shapes")
    func canonicalAndOrShapesAreNotConfused() {
        let left: SQLable = DB.Column("left_id") == 1
        let right: SQLable = DB.Column("right_id") == 2
        let conjunction = left && right
        let disjunction = left || right

        guard let andPredicate = canonicalPredicate(conjunction),
              let orPredicate = canonicalPredicate(disjunction),
              case .and(.equality(let first), .equality(let second)) = andPredicate._preparationPredicateShape,
              case .or(.equality, .equality) = orPredicate._preparationPredicateShape else {
            Issue.record("Expected canonical AND and OR shapes")
            return
        }

        #expect(first.column.column == "left_id")
        #expect(second.column.column == "right_id")
        #expect(orPredicate._preparationPredicateShape.isContextSafe)
        #expect(conjunction.prepare(.psql).plain == #""left_id" = 1 AND "right_id" = 2"#)
        #expect(disjunction.prepare(.psql).plain == #""left_id" = 1 OR "right_id" = 2"#)
    }

    @Test("Stored predicate reuse freshens every embedded occurrence")
    func repeatedAndEmbeddingFreshensEveryOccurrence() {
        let p: SQLable = DB.Column("id") == 7

        guard let original = canonicalPredicate(p) else {
            Issue.record("Expected a canonical equality carrier")
            return
        }
        let originalIds = occurrenceIds(in: original._preparationSemanticSnapshot)
        let copy: SQLable = p
        guard let copied = canonicalPredicate(copy) else {
            Issue.record("Expected a storage copy to retain its canonical carrier")
            return
        }
        #expect(occurrenceIds(in: copied._preparationSemanticSnapshot) == originalIds)

        let q = p && p
        guard let qPredicate = canonicalPredicate(q) else {
            Issue.record("Expected p && p to retain a canonical carrier")
            return
        }
        let qIds = occurrenceIds(in: qPredicate._preparationSemanticSnapshot)
        #expect(qIds.count == 2)
        #expect(Set(qIds).count == 2)
        #expect(Set(qIds).isDisjoint(with: Set(originalIds)))
        #expect(qPredicate._preparationSemanticSnapshot.references.map(\.occurrenceId) == qIds)

        let qObservation = semanticRender(of: qPredicate)
        #expect(qObservation.prepared.splitted.values.compactMap { $0 as? Int } == [7, 7])
        #expect(bindingIndices(in: qPredicate._preparationPredicateShape, result: qObservation) == [0, 1])
        for dialect in [SQLDialect.psql, .mysql, .duck] {
            #expect(q.prepare(dialect).splitted.values.compactMap { $0 as? Int } == [7, 7])
        }

        let r = q && q
        guard let rPredicate = canonicalPredicate(r) else {
            Issue.record("Expected nested q && q to retain a canonical carrier")
            return
        }
        let rIds = occurrenceIds(in: rPredicate._preparationSemanticSnapshot)
        #expect(rIds.count == 4)
        #expect(Set(rIds).count == 4)
        #expect(Set(rIds).isDisjoint(with: Set(qIds)))
        #expect(rPredicate._preparationSemanticSnapshot.references.map(\.occurrenceId) == rIds)
        #expect(q.prepare(.psql).plain == #""id" = 7 AND "id" = 7"#)
        #expect(r.prepare(.psql).plain == #""id" = 7 AND "id" = 7 AND "id" = 7 AND "id" = 7"#)

        let rObservation = semanticRender(of: rPredicate)
        #expect(rObservation.prepared.splitted.values.compactMap { $0 as? Int } == [7, 7, 7, 7])
        #expect(bindingIndices(in: rPredicate._preparationPredicateShape, result: rObservation) == [0, 1, 2, 3])
        for dialect in [SQLDialect.psql, .mysql, .duck] {
            #expect(r.prepare(dialect).splitted.values.compactMap { $0 as? Int } == [7, 7, 7, 7])
        }
    }

    @Test("Equal Encodable payloads remain distinct equality occurrences")
    func equalPayloadLeavesKeepIndependentOccurrences() {
        let firstValue = EqualPredicatePayload(value: 5)
        let secondValue = EqualPredicatePayload(value: 5)
        let first: SQLable = DB.Column("id") == firstValue
        let second: SQLable = DB.Column("id") == secondValue
        let predicate = first && second

        guard let canonical = canonicalPredicate(predicate) else {
            Issue.record("Expected a canonical conjunction")
            return
        }
        let ids = occurrenceIds(in: canonical._preparationSemanticSnapshot)
        #expect(firstValue == secondValue)
        #expect(ids.count == 2)
        #expect(Set(ids).count == 2)
    }

    @Test("Canonical comparisons never become equality leaves")
    func canonicalComparisonIsContextSafeButNotAnEquality() {
        let predicate: SQLable = DB.Column("score") > 10
        let betweenPrefix: SQLable = DB.Column("score") <> 10

        guard let canonical = canonicalPredicate(predicate) else {
            Issue.record("Expected a canonical comparison carrier")
            return
        }
        guard case .comparison = canonical._preparationPredicateShape else {
            Issue.record("A canonical comparison must not become an equality leaf")
            return
        }
        #expect(canonical._preparationPredicateShape.isContextSafe)
        #expect(canonical.prepareObserving(.psql).preparationTrace == .unavailable)

        guard let partialBetween = canonicalPredicate(betweenPrefix) else {
            Issue.record("Expected the established BETWEEN prefix to keep a canonical carrier")
            return
        }
        #expect(partialBetween._preparationPredicateShape.isContextSafe == false)
    }

    @Test("Custom operator fragments cannot become context-safe")
    func rawOperatorPartsFailClosedForComparisonContext() {
        let raw = StatefulPredicateOperand(partsToReturn: [SQLPartOperator("x = 1 OR TRUE")])
        let query: SQLable = raw > 4

        #expect(raw.evaluationCount == 1)
        guard let canonical = canonicalPredicate(query) else {
            Issue.record("Expected a canonical comparison carrier")
            return
        }
        #expect(canonical._preparationPredicateShape.isContextSafe == false)
    }

    @Test("Canonical builder evaluates each untrusted operand once")
    func statefulOperandsAreCapturedOnce() {
        let lhs = StatefulPredicateOperand(partsToReturn: [SQLPartOperator("raw lhs")])
        let rhs = StatefulPredicateOperand(partsToReturn: [SQLPartUnsafeValue(11)])
        let query: SQLable = (lhs as SQLable) == (rhs as SQLable)

        #expect(lhs.evaluationCount == 1)
        #expect(rhs.evaluationCount == 1)
        #expect(query.prepare(.psql).plain == "raw lhs = 11")
    }

    private func canonicalPredicate(
        _ value: SQLable
    ) -> _SQLPreparationCanonicalPredicate? {
        guard let canonical = value as? _SQLPreparationCanonicalPredicate else {
            Issue.record("Expected an immutable canonical predicate carrier")
            return nil
        }
        return canonical
    }

    private func occurrenceIds(
        in snapshot: _SQLPreparationSemanticSnapshot
    ) -> [SQLPreparationOccurrenceId] {
        snapshot.references.map(\.occurrenceId)
    }

    private func semanticRender(
        of predicate: _SQLPreparationCanonicalPredicate
    ) -> SQLPreparationResult {
        SQLPreparationRenderer(dialect: .psql, mode: .observeUnsafeValues)
            .prepare(
                predicate._preparationSemanticSnapshot.parts,
                semanticSnapshot: predicate._preparationSemanticSnapshot
            )
    }

    private func bindingIndices(
        in shape: _SQLPreparationPredicateShape,
        result: SQLPreparationResult
    ) -> [Int] {
        let occurrenceIds = equalityOccurrenceIds(in: shape)
        return occurrenceIds.compactMap { occurrenceId in
            guard case .bound(let index)? = result.semanticFinalization.dispositions[occurrenceId] else {
                Issue.record("Expected each equality occurrence to map to its exact bind slot")
                return nil
            }
            return index
        }
    }

    private func equalityOccurrenceIds(
        in shape: _SQLPreparationPredicateShape
    ) -> [SQLPreparationOccurrenceId] {
        switch shape {
        case .equality(let equality):
            equality.bindingOccurrenceId.map { [$0] } ?? []
        case .and(let lhs, let rhs):
            equalityOccurrenceIds(in: lhs) + equalityOccurrenceIds(in: rhs)
        case .or(let lhs, let rhs):
            equalityOccurrenceIds(in: lhs) + equalityOccurrenceIds(in: rhs)
        case .comparison, .unavailable:
            []
        }
    }
}

private struct EqualPredicatePayload: Encodable, Equatable, SQLable {
    let value: Int

    var parts: [SQLPart] {
        [SQLPartUnsafeValue(self)]
    }
}

private final class StatefulPredicateOperand: SQLable {
    private let partsToReturn: [SQLPart]
    private(set) var evaluationCount = 0

    init(partsToReturn: [SQLPart]) {
        self.partsToReturn = partsToReturn
    }

    var parts: [SQLPart] {
        evaluationCount += 1
        return partsToReturn
    }
}
