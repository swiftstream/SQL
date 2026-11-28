import Foundation
import Testing
@testable import SQL

@Suite("Preparation semantic frame provenance")
struct PreparationSemanticProvenanceTests {
    private let ownerKind = SQLClauseKind(namespace: "test", name: "owner")
    private let owner = SQLClauseOwner(namespace: "test", name: "owner")

    @Test("Public frame construction has no trusted provenance")
    func publicFrameIsUntrusted() {
        let frame = SQLStructuralFramePart(region: .statement, children: [SQLPartOperator.custom("SELECT")])

        #expect(frame.preparationSemanticProvenance == nil)
        #expect(_SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: [frame]) == nil)
    }

    @Test("Exact frame copies retain trusted provenance")
    func exactCopyRetainsProvenance() {
        let frame = trustedFrame()
        let copied = frame

        #expect(copied.preparationSemanticProvenance?.references.map(\.occurrenceId) == frame.preparationSemanticProvenance?.references.map(\.occurrenceId))
        #expect(_SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: [copied]) != nil)
    }

    @Test("SQLableParts compatibility no-op retains frame provenance")
    func sqlablePartsNoOpRetainsProvenance() {
        let frame = trustedFrame()
        let value = SQLableParts(parts: [frame])

        #expect(value.parts.count == 1)
        let resultFrame = value.parts[0] as? SQLStructuralFramePart
        #expect(resultFrame?.preparationSemanticProvenance?.references.map(\.occurrenceId) == frame.preparationSemanticProvenance?.references.map(\.occurrenceId))
    }

    @Test("Generic non-empty append taints frame provenance")
    func genericAppendTaints() {
        let frame = trustedFrame().appending([SQLPartOperator.custom("suffix")])

        #expect(frame.preparationSemanticProvenance == nil)
    }

    @Test("Generic owner mutation taints frame provenance")
    func genericOwnerMutationTaints() {
        let frame = trustedFrame().appending([], owners: [ownerKind: owner])

        #expect(frame.owners[ownerKind] == owner)
        #expect(frame.preparationSemanticProvenance == nil)
    }

    @Test("Semantic-aware no-op update carries supplied provenance")
    func semanticUpdateCarriesProvenance() {
        let frame = SQLStructuralFramePart(region: .statement)
        let supplied = provenance(ids: [])
        let updated = frame.semanticallyAppending([], provenance: supplied)

        #expect(updated.children.isEmpty)
        #expect(updated.preparationSemanticProvenance?.references.isEmpty == true)
        #expect(_SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: [updated]) != nil)
    }

    @Test("Public reconstruction from visible frame fields loses trust")
    func publicReconstructionLosesTrust() {
        let trusted = trustedFrame()
        let reconstructed = SQLStructuralFramePart(
            region: trusted.region,
            owners: trusted.owners,
            children: trusted.children
        )

        #expect(reconstructed.preparationSemanticProvenance == nil)
        #expect(_SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: [reconstructed]) == nil)
    }

    @Test("Only one exact trusted top-level frame supplies a snapshot")
    func topLevelIntegrityIsExact() {
        let frame = trustedFrame()

        #expect(_SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: [frame]) != nil)
        #expect(_SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: [frame, SQLPartOperator.custom("sibling")]) == nil)

        let publicFrameWithSameChildren = SQLStructuralFramePart(
            region: .statement,
            owners: frame.owners,
            children: frame.children
        )
        #expect(_SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: [publicFrameWithSameChildren]) == nil)
    }

    @Test("Custom SQLable parts are evaluated once by prepareObserving")
    func customSQLableIsCapturedOnce() {
        let query = StatefulSQLable(partsToReturn: [SQLPartOperator.custom("SELECT 1")])
        let observed = query.prepareObserving(.psql)

        #expect(query.evaluationCount == 1)
        #expect(observed.prepared.plain == "SELECT 1")
        #expect(observed.preparationTrace == .unavailable)
    }

    @Test("Central instantiation remaps frame contents and provenance together")
    func nestedTrustedFrameRemapsWithSnapshot() {
        let tracked = SQLPartUnsafeValue(41).trackedForPreparationSemantics()
        let nestedProvenance = provenance(ids: [tracked.occurrenceId])
        let nested = SQLStructuralFramePart(
            region: .statement,
            children: [tracked.part],
            preparationSemanticProvenance: nestedProvenance
        )
        let source = _SQLPreparationSemanticSnapshot(
            parts: [nested],
            provenance: nestedProvenance
        )

        guard case .complete(let fresh) = _SQLPreparationSemanticInstantiation.instantiateForSemanticEmbedding(source) else {
            Issue.record("Expected the trusted nested frame to instantiate")
            return
        }
        let freshFrame = fresh.parts[0] as? SQLStructuralFramePart
        let freshPart = (freshFrame?.children.first as? SQLPartUnsafeValue)?.preparationOccurrenceId
        let freshReference = fresh.provenance.references.first?.occurrenceId
        let nestedReference = freshFrame?.preparationSemanticProvenance?.references.first?.occurrenceId

        #expect(freshPart != nil)
        #expect(freshPart != tracked.occurrenceId)
        #expect(freshReference == freshPart)
        #expect(nestedReference == freshPart)
    }

    @Test("Unmappable nested frame provenance makes instantiation unavailable")
    func unmappableNestedFrameProvenanceFailsClosed() {
        let tracked = SQLPartUnsafeValue(41).trackedForPreparationSemantics()
        let unmappableId = SQLPreparationOccurrenceId()
        let nested = SQLStructuralFramePart(
            region: .statement,
            children: [tracked.part],
            preparationSemanticProvenance: provenance(ids: [unmappableId])
        )
        let matchingOuterSnapshot = _SQLPreparationSemanticSnapshot(
            parts: [nested],
            provenance: provenance(ids: [tracked.occurrenceId])
        )

        guard case .unavailable = _SQLPreparationSemanticInstantiation.instantiateForSemanticEmbedding(
            matchingOuterSnapshot
        ) else {
            Issue.record("Expected unmappable nested provenance to make instantiation unavailable")
            return
        }
    }

    @Test("Duplicate, missing, and orphan occurrence IDs fail closed")
    func malformedOccurrenceProvenanceFailsClosed() {
        let tracked = SQLPartUnsafeValue(41).trackedForPreparationSemantics()
        let reference = _SQLPreparationSemanticReference(occurrenceId: tracked.occurrenceId)
        let duplicate = _SQLPreparationSemanticSnapshot(
            parts: [tracked.part, tracked.part],
            references: [reference]
        )
        let missing = _SQLPreparationSemanticSnapshot(
            parts: [],
            references: [reference]
        )
        let orphan = _SQLPreparationSemanticSnapshot(
            parts: [tracked.part],
            references: []
        )

        #expect(isUnavailable(duplicate))
        #expect(isUnavailable(missing))
        #expect(isUnavailable(orphan))
    }

    @Test("Public preparation trace remains unavailable")
    func publicTraceRemainsUnavailable() {
        #expect(SQLableParts(rawParts: [trustedFrame()]).prepareObserving(.psql).preparationTrace == .unavailable)
    }

    private func trustedFrame() -> SQLStructuralFramePart {
        let tracked = SQLPartUnsafeValue(9).trackedForPreparationSemantics()
        return SQLStructuralFramePart(
            region: .statement,
            children: [tracked.part],
            preparationSemanticProvenance: provenance(ids: [tracked.occurrenceId])
        )
    }

    private func provenance(
        ids: [SQLPreparationOccurrenceId]
    ) -> _SQLPreparationSemanticProvenance {
        _SQLPreparationSemanticProvenance(
            references: ids.map(_SQLPreparationSemanticReference.init(occurrenceId:))
        )
    }

    private func isUnavailable(_ snapshot: _SQLPreparationSemanticSnapshot) -> Bool {
        if case .unavailable = _SQLPreparationSemanticInstantiation.instantiateForSemanticEmbedding(snapshot) {
            return true
        }
        return false
    }
}

private final class StatefulSQLable: SQLable {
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
