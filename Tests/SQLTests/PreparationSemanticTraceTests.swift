import Foundation
import Testing
@testable import SQL

@Suite("Preparation semantic trace API")
struct PreparationSemanticTraceTests {
    private struct UnsafeObservationSignature: Equatable {
        let value: String
        let disposition: SQLUnsafeValueOccurrence.Disposition
    }

    @Test("Observed preparation shares prepared SQL and bind order across dialects")
    func observedPreparationMatchesPrepare() {
        let query = SQL.select(10, "tag")

        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let prepared = query.prepare(dialect)
            let observed = query.prepareObserving(dialect)
            let observedUnsafe = query.prepareObservingUnsafeValues(dialect)

            #expect(observed.prepared.plain == prepared.plain)
            #expect(observed.prepared.splitted.query == prepared.splitted.query)

            let expectedValues = prepared.splitted.values
            let observedValues = observed.prepared.splitted.values
            #expect(expectedValues.count == observedValues.count)
            #expect(observedValues.count == 2)
            #expect(observedValues[0] as? Int == 10)
            #expect(observedValues[1] as? String == "tag")
            #expect(observedUnsafe.prepared.plain == observed.prepared.plain)
            #expect(observedUnsafe.prepared.splitted.query == observed.prepared.splitted.query)
            #expect(unsafeOccurrences(observedUnsafe) == unsafeOccurrences(observed))

            let expectedTrace = SQLPreparationTrace.complete(
                SQLPreparationSemantics(
                    preparedBindingCount: 2,
                    connectionContext: .preserving,
                    statement: .unavailable
                )
            )
            #expect(observed.preparationTrace == expectedTrace)
            #expect(observedUnsafe.preparationTrace == expectedTrace)
        }
    }

    @Test("Public trace vocabulary is value-semantic and Sendable")
    func publicTraceVocabularyCompiles() {
        let trace: SQLPreparationTrace = .unavailable
        let connection: SQLPreparationConnectionContext = .preserving
        let statement: SQLPreparationStatementTrace = .unavailable
        let projection: SQLPreparationProjectionTrace = .unavailable
        let predicate: SQLPreparationPredicateTrace = .unavailable

        #expect(trace == .unavailable)
        #expect(connection == .preserving)
        #expect(statement == .unavailable)
        #expect(projection == .unavailable)
        #expect(predicate == .unavailable)

        assertSendable(trace)
        assertSendable(connection)
        assertSendable(statement)
        assertSendable(projection)
        assertSendable(predicate)
    }

    private func unsafeOccurrences(
        _ observed: SQLObservedPrepared
    ) -> [UnsafeObservationSignature] {
        guard case .complete(let occurrences) = observed.unsafeValueTrace else {
            Issue.record("Expected complete unsafe-value observation")
            return []
        }

        return occurrences.map { occurrence in
            UnsafeObservationSignature(
                value: String(describing: occurrence.value),
                disposition: occurrence.disposition
            )
        }
    }

    private func assertSendable<T: Sendable>(_ value: T) {
        _ = value
    }
}

@Suite("Preparation semantic occurrence instantiation")
struct PreparationSemanticOccurrenceInstantiationTests {
    @Test("A tracked snapshot instantiates to one fresh distinct occurrence")
    func oneTrackedOccurrenceGetsFreshIdentity() {
        let tracked = trackedPart(value: SemanticOccurrenceTestValue(7))
        let source = snapshot(parts: [tracked.part], ids: [tracked.occurrenceId])

        guard let fresh = instantiate(source) else { return }
        let freshId = trackedIds(in: fresh.parts)

        #expect(freshId.count == 1)
        #expect(freshId.first != tracked.occurrenceId)
        #expect(fresh.references.map(\.occurrenceId) == freshId)
    }

    @Test("Independent instantiations of one snapshot get distinct final IDs")
    func independentInstantiationsAreDistinct() {
        let tracked = trackedPart(value: SemanticOccurrenceTestValue(11))
        let source = snapshot(parts: [tracked.part], ids: [tracked.occurrenceId])

        guard let first = instantiate(source), let second = instantiate(source) else {
            return
        }

        let firstIds = trackedIds(in: first.parts)
        let secondIds = trackedIds(in: second.parts)
        #expect(firstIds.count == 1)
        #expect(secondIds.count == 1)
        #expect(firstIds[0] != secondIds[0])
        #expect(firstIds[0] != tracked.occurrenceId)
        #expect(secondIds[0] != tracked.occurrenceId)
    }

    @Test("A multi-leaf snapshot remaps every occurrence bijectively")
    func multiLeafSnapshotRemapsEveryOccurrence() {
        let first = trackedPart(value: SemanticOccurrenceTestValue(1))
        let second = trackedPart(value: SemanticOccurrenceTestValue(2))
        let parts: [SQLPart] = [
            SQLPartOperator.openBracket,
            first.part,
            SQLPartOperator.comma,
            SQLStructuralFramePart(region: .statement, children: [second.part]),
            SQLPartOperator.closeBracket
        ]
        let source = snapshot(
            parts: parts,
            ids: [first.occurrenceId, second.occurrenceId]
        )

        guard let fresh = instantiate(source) else { return }
        let freshIds = trackedIds(in: fresh.parts)

        #expect(freshIds.count == 2)
        #expect(Set(freshIds).count == 2)
        #expect(!freshIds.contains(first.occurrenceId))
        #expect(!freshIds.contains(second.occurrenceId))
        #expect(fresh.references.map(\.occurrenceId) == freshIds)
    }

    @Test("Nested repeated instantiation remains bijective")
    func nestedRepeatedInstantiationRemainsBijective() {
        let first = trackedPart(value: SemanticOccurrenceTestValue(3))
        let second = trackedPart(value: SemanticOccurrenceTestValue(4))
        let source = snapshot(
            parts: [SQLStructuralFramePart(
                region: .statement,
                children: [first.part, SQLStructuralFramePart(
                    region: .setResult,
                    children: [second.part]
                )]
            )],
            ids: [first.occurrenceId, second.occurrenceId]
        )

        guard let firstEmbedding = instantiate(source),
              let secondEmbedding = instantiate(firstEmbedding) else {
            return
        }

        let firstIds = trackedIds(in: firstEmbedding.parts)
        let secondIds = trackedIds(in: secondEmbedding.parts)
        #expect(firstIds.count == 2)
        #expect(secondIds.count == 2)
        #expect(Set(firstIds).count == 2)
        #expect(Set(secondIds).count == 2)
        #expect(Set(firstIds).isDisjoint(with: Set(secondIds)))
        #expect(secondEmbedding.references.map(\.occurrenceId) == secondIds)
    }

    @Test("Duplicate tagged part IDs fail closed")
    func duplicatePartIdFailsClosed() {
        let tracked = trackedPart(value: SemanticOccurrenceTestValue(5))
        let source = snapshot(
            parts: [tracked.part, tracked.part],
            ids: [tracked.occurrenceId]
        )

        #expect(isUnavailable(source))
    }

    @Test("A semantic reference without a matching part fails closed")
    func missingPartFailsClosed() {
        let tracked = trackedPart(value: SemanticOccurrenceTestValue(6))
        let source = snapshot(parts: [], ids: [tracked.occurrenceId])

        #expect(isUnavailable(source))
    }

    @Test("A tagged part without semantic provenance fails closed")
    func orphanTaggedPartFailsClosed() {
        let tracked = trackedPart(value: SemanticOccurrenceTestValue(7))
        let source = snapshot(parts: [tracked.part], ids: [])

        #expect(isUnavailable(source))
    }

    @Test("An orphan tracked star replacement entry fails closed")
    func orphanTrackedStarReplacementFailsClosed() {
        let tracked = trackedPart(value: SemanticOccurrenceTestValue(71))
        let replacement = SQLStarReplacePart(
            entries: [StarReplacement(
                SQLableParts(rawParts: [tracked.part]),
                as: "replacement"
            )],
            semanticRole: .starProjection
        )

        #expect(isUnavailable(snapshot(parts: [replacement], ids: [])))
    }

    @Test("Tracked star replacement entries remap while preserving their shape")
    func trackedStarReplacementRemapsAndPreservesEntries() {
        let firstValue = SemanticOccurrenceTestValue(72)
        let tracked = trackedPart(value: firstValue)
        let secondExpression: [SQLPart] = [SQLPartColumn("source")]
        let role = SQLSemanticRole(namespace: "test", name: "replacement")
        let replacement = SQLStarReplacePart(
            entries: [
                StarReplacement(
                    SQLableParts(rawParts: [tracked.part]),
                    as: "first_target"
                ),
                StarReplacement(
                    SQLableParts(rawParts: secondExpression),
                    as: "second_target"
                )
            ],
            semanticRole: role
        )
        let source = snapshot(parts: [replacement], ids: [tracked.occurrenceId])

        guard let fresh = instantiate(source),
              let freshReplacement = fresh.parts.first as? SQLStarReplacePart else {
            return
        }

        #expect(freshReplacement.entries.count == 2)
        #expect(freshReplacement.entries.map(\.columnName) == ["first_target", "second_target"])
        #expect(freshReplacement.semanticRole == role)
        #expect(freshReplacement.entries.map { $0.expressionParts.count }
            == replacement.entries.map { $0.expressionParts.count })
        #expect(freshReplacement.entries.map {
            $0.expressionParts.map { String(reflecting: type(of: $0)) }
        } == replacement.entries.map {
            $0.expressionParts.map { String(reflecting: type(of: $0)) }
        })

        let freshIds = trackedIds(in: fresh.parts)
        #expect(freshIds.count == 1)
        #expect(freshIds[0] != tracked.occurrenceId)
        #expect(fresh.references.map(\.occurrenceId) == freshIds)
        #expect(payloadIdentities(in: fresh.parts) == [ObjectIdentifier(firstValue)])
    }

    @Test("Duplicate semantic references to one tracked ID fail closed")
    func duplicateSemanticReferenceFailsClosed() {
        let tracked = trackedPart(value: SemanticOccurrenceTestValue(8))
        let source = snapshot(
            parts: [tracked.part],
            ids: [tracked.occurrenceId, tracked.occurrenceId]
        )

        #expect(isUnavailable(source))
    }

    @Test("Equal Encodable payloads remain distinct by occurrence identity")
    func equalPayloadsKeepDistinctOccurrences() {
        let firstValue = SemanticOccurrenceTestValue(9)
        let secondValue = SemanticOccurrenceTestValue(9)
        let first = trackedPart(value: firstValue)
        let second = trackedPart(value: secondValue)
        let source = snapshot(
            parts: [first.part, second.part],
            ids: [first.occurrenceId, second.occurrenceId]
        )

        guard let fresh = instantiate(source) else { return }
        let freshIds = trackedIds(in: fresh.parts)
        let unsafeParts = unsafeValues(in: fresh.parts)

        #expect(firstValue.value == secondValue.value)
        #expect(first.occurrenceId != second.occurrenceId)
        #expect(freshIds.count == 2)
        #expect(Set(freshIds).count == 2)
        #expect(unsafeParts.count == 2)
        #expect(unsafeParts[0].preparationOccurrenceId != unsafeParts[1].preparationOccurrenceId)
    }

    @Test("Arbitrary SQLable parts are not promoted to trusted provenance")
    func arbitraryPartsStayUntrusted() {
        let tracked = trackedPart(value: SemanticOccurrenceTestValue(10))
        let value = StatefulUntrustedSemanticValue(partsToReturn: [tracked.part])

        let capture = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(value)

        #expect(SQLPartUnsafeValue(SemanticOccurrenceTestValue(0)).preparationOccurrenceId == nil)
        guard case .untrusted(let capturedParts) = capture else {
            Issue.record("Expected arbitrary SQLable payload to remain untrusted")
            return
        }
        #expect(value.evaluationCount == 1)
        #expect(trackedIds(in: capturedParts) == [tracked.occurrenceId])
    }

    @Test("Freshening preserves visible parts and payload identity")
    func fresheningPreservesPublicPartsAndPayloads() {
        let firstValue = SemanticOccurrenceTestValue(12)
        let secondValue = SemanticOccurrenceTestValue(13)
        let first = trackedPart(value: firstValue)
        let second = trackedPart(value: secondValue)
        let source = snapshot(
            parts: [
                SQLPartOperator.openBracket,
                first.part,
                SQLStructuralFramePart(
                    region: .statement,
                    children: [SQLPartOperator.comma, second.part]
                ),
                SQLPartOperator.closeBracket
            ],
            ids: [first.occurrenceId, second.occurrenceId]
        )
        guard let fresh = instantiate(source) else { return }
        #expect(partShape(in: fresh.parts) == partShape(in: source.parts))
        #expect(payloadIdentities(in: fresh.parts) == [
            ObjectIdentifier(firstValue),
            ObjectIdentifier(secondValue)
        ])
        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let before = SQLableParts(rawParts: source.parts).prepare(dialect)
            let after = SQLableParts(rawParts: fresh.parts).prepare(dialect)
            #expect(after.plain == before.plain)
            #expect(after.splitted.query == before.splitted.query)
            #expect(after.splitted.values.count == before.splitted.values.count)
            #expect(after.splitted.values.map { ObjectIdentifier($0 as AnyObject) } == [
                ObjectIdentifier(firstValue),
                ObjectIdentifier(secondValue)
            ])
        }
    }

    @Test("Trusted capture uses its owned snapshot without reading parts again")
    func trustedCaptureDoesNotReevaluateParts() {
        let tracked = trackedPart(value: SemanticOccurrenceTestValue(14))
        let ownedSnapshot = snapshot(parts: [tracked.part], ids: [tracked.occurrenceId])
        let carrier = StatefulTrustedSemanticValue(snapshot: ownedSnapshot)

        let capture = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(carrier)

        guard case .trusted(let fresh) = capture else {
            Issue.record("Expected trusted semantic snapshot")
            return
        }
        #expect(carrier.evaluationCount == 0)
        #expect(fresh.references.count == 1)
        #expect(fresh.references[0].occurrenceId != tracked.occurrenceId)
    }

    @Test("Untrusted capture evaluates parts once per capture")
    func untrustedCaptureEvaluatesPartsOnce() {
        let value = StatefulUntrustedSemanticValue(partsToReturn: [SQLPartOperator.custom("x")])

        _ = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(value)
        _ = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(value)

        #expect(value.evaluationCount == 2)
    }

    private func trackedPart(
        value: Encodable
    ) -> (part: SQLPartUnsafeValue, occurrenceId: SQLPreparationOccurrenceId) {
        SQLPartUnsafeValue(value).trackedForPreparationSemantics()
    }

    private func snapshot(
        parts: [SQLPart],
        ids: [SQLPreparationOccurrenceId]
    ) -> _SQLPreparationSemanticSnapshot {
        _SQLPreparationSemanticSnapshot(
            parts: parts,
            references: ids.map(_SQLPreparationSemanticReference.init(occurrenceId:))
        )
    }

    private func instantiate(
        _ snapshot: _SQLPreparationSemanticSnapshot
    ) -> _SQLPreparationSemanticSnapshot? {
        switch _SQLPreparationSemanticInstantiation.instantiateForSemanticEmbedding(snapshot) {
        case .complete(let fresh):
            return fresh
        case .unavailable:
            Issue.record("Expected valid semantic snapshot to instantiate")
            return nil
        }
    }

    private func isUnavailable(_ snapshot: _SQLPreparationSemanticSnapshot) -> Bool {
        if case .unavailable = _SQLPreparationSemanticInstantiation.instantiateForSemanticEmbedding(snapshot) {
            return true
        }
        return false
    }

    private func trackedIds(in parts: [SQLPart]) -> [SQLPreparationOccurrenceId] {
        parts.flatMap { part -> [SQLPreparationOccurrenceId] in
            if let unsafeValue = part as? SQLPartUnsafeValue {
                return unsafeValue.preparationOccurrenceId.map { [$0] } ?? []
            }
            if let frame = part as? SQLStructuralFramePart {
                return trackedIds(in: frame.children)
            }
            if let starReplace = part as? SQLStarReplacePart {
                return starReplace.entries.flatMap { trackedIds(in: $0.expressionParts) }
            }
            return []
        }
    }

    private func unsafeValues(in parts: [SQLPart]) -> [SQLPartUnsafeValue] {
        parts.flatMap { part -> [SQLPartUnsafeValue] in
            if let unsafeValue = part as? SQLPartUnsafeValue {
                return [unsafeValue]
            }
            if let frame = part as? SQLStructuralFramePart {
                return unsafeValues(in: frame.children)
            }
            if let starReplace = part as? SQLStarReplacePart {
                return starReplace.entries.flatMap { unsafeValues(in: $0.expressionParts) }
            }
            return []
        }
    }

    private func payloadIdentities(in parts: [SQLPart]) -> [ObjectIdentifier] {
        unsafeValues(in: parts).map { value in
            ObjectIdentifier(value.unsafeValue as AnyObject)
        }
    }

    private func partShape(in parts: [SQLPart]) -> [String] {
        parts.map { part in
            let typeName = String(reflecting: type(of: part))
            guard let frame = part as? SQLStructuralFramePart else {
                return typeName
            }
            return "\(typeName)(\(partShape(in: frame.children).joined(separator: ",")))"
        }
    }
}

private final class SemanticOccurrenceTestValue: Encodable {
    let value: Int

    init(_ value: Int) {
        self.value = value
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

private final class StatefulUntrustedSemanticValue: SQLable {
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

private final class StatefulTrustedSemanticValue: _SQLPreparationSemanticCarrier {
    private(set) var evaluationCount = 0
    let _preparationSemanticSnapshot: _SQLPreparationSemanticSnapshot

    init(snapshot: _SQLPreparationSemanticSnapshot) {
        _preparationSemanticSnapshot = snapshot
    }

    var parts: [SQLPart] {
        evaluationCount += 1
        return _preparationSemanticSnapshot.parts
    }
}

private struct SemanticRendererTestValue: Encodable, Equatable {
    let value: Int
}

private struct SemanticRendererOpaquePart: SQLPart {
    let child: SQLPartUnsafeValue
}

private final class SemanticRendererSpoofDialect: SQLDialect {
    private let spoofedId: String

    init(id: String) {
        spoofedId = id
        super.init()
    }

    override var id: String? { spoofedId }
}

private final class SemanticRendererSpoofHookDialect: SQLDialect {
    override var id: String? { "psql" }
    override var bindSymbol: String { "<spoof-bind>" }
    override func bindKey(_ index: Int) -> String { "<spoof-\(index)>" }

    override func inlineUnsafeValue(
        _ value: Encodable,
        context: SQLRenderContext
    ) -> String? {
        "<spoof-inline>"
    }
}

private final class SemanticRendererInlineDialect: SQLDialect {
    override func inlineUnsafeValue(
        _ value: Encodable,
        context: SQLRenderContext
    ) -> String? {
        guard let value = value as? SemanticRendererTestValue, value.value == 21 else {
            return nil
        }
        return "<inline-tracked>"
    }
}

private final class SemanticRendererObservedHookDialect: SQLDialect {
    override func sampling(
        _ sample: SQLPartSampling,
        observingUnsafeValues observation: SQLUnsafeValueObservation
    ) -> SQLObservedParts {
        guard let value = sample.arguments.first?.value.parts.first as? SQLPartUnsafeValue else {
            return .incomplete([])
        }
        return .complete([observation.notBound(value)])
    }
}

private final class SemanticRendererIncompleteObservedHookDialect: SQLDialect {
    override func sampling(
        _ sample: SQLPartSampling,
        observingUnsafeValues observation: SQLUnsafeValueObservation
    ) -> SQLObservedParts {
        guard let value = sample.arguments.first?.value.parts.first as? SQLPartUnsafeValue else {
            return .incomplete([])
        }
        return .incomplete([observation.notBound(value)])
    }
}

@Suite("Preparation semantic renderer observation")
struct PreparationSemanticRendererObservationTests {
    @Test("Tracked bound occurrence maps to its exact sibling bind index")
    func trackedBoundOccurrenceUsesExactPreparedIndex() {
        let tracked = trackedPart(value: SemanticRendererTestValue(value: 20))
        let parts: [SQLPart] = [SQLPartUnsafeValue("sibling"), tracked.part]
        let result = render(parts, ids: [tracked.occurrenceId])

        #expect(result.semanticFinalization.status == .complete)
        #expect(result.semanticFinalization.dispositions[tracked.occurrenceId] == .bound(index: 1))
        #expect(result.prepared.splitted.values.count == 2)
        #expect(result.prepared.splitted.values[0] as? String == "sibling")
        #expect((result.prepared.splitted.values[1] as? SemanticRendererTestValue)?.value == 20)
        #expect(result.preparationTrace == .unavailable)
    }

    @Test("Tracked not-bound occurrence records no binding index")
    func trackedNotBoundOccurrenceHasNoBindingIndex() {
        let tracked = trackedPart(value: SemanticRendererTestValue(value: 21))
        let parts = [SQLUnsafeValueObservation().notBound(tracked.part)]
        let result = render(parts, ids: [tracked.occurrenceId])

        #expect(result.semanticFinalization.status == .complete)
        #expect(result.semanticFinalization.dispositions[tracked.occurrenceId] == .notBound)
        #expect(result.prepared.splitted.values.isEmpty)
        guard case .complete(let occurrences) = result.unsafeValueTrace else {
            Issue.record("Expected unsafe-value observation to remain complete")
            return
        }
        #expect(occurrences.map(\.disposition) == [.notBound])

        let inline = render(
            [tracked.part],
            ids: [tracked.occurrenceId],
            dialect: SemanticRendererInlineDialect()
        )
        #expect(inline.semanticFinalization.status == .complete)
        #expect(inline.semanticFinalization.dispositions[tracked.occurrenceId] == .notBound)
        #expect(inline.prepared.plain == "<inline-tracked>")
        #expect(inline.prepared.splitted.values.isEmpty)
    }

    @Test("Bound and not-bound occurrences do not shift each other")
    func mixedDispositionsKeepExactIndexes() {
        let notBound = trackedPart(value: SemanticRendererTestValue(value: 22))
        let bound = trackedPart(value: SemanticRendererTestValue(value: 23))
        let parts: [SQLPart] = [
            SQLPartUnsafeValue("before"),
            SQLUnsafeValueObservation().notBound(notBound.part),
            bound.part,
            SQLPartUnsafeValue("after")
        ]
        let result = render(parts, ids: [notBound.occurrenceId, bound.occurrenceId])

        #expect(result.semanticFinalization.status == .complete)
        #expect(result.semanticFinalization.dispositions[notBound.occurrenceId] == .notBound)
        #expect(result.semanticFinalization.dispositions[bound.occurrenceId] == .bound(index: 1))
        #expect(result.prepared.splitted.values.compactMap { $0 as? String } == ["before", "after"])
        #expect((result.prepared.splitted.values[1] as? SemanticRendererTestValue)?.value == 23)
    }

    @Test("Duplicate final tracked IDs make semantic finalization incomplete")
    func duplicateFinalTrackedOccurrenceFailsClosed() {
        let tracked = trackedPart(value: SemanticRendererTestValue(value: 24))
        let parts: [SQLPart] = [tracked.part, tracked.part]
        let result = render(parts, ids: [tracked.occurrenceId])

        #expect(result.semanticFinalization.status == .incomplete)
        #expect(result.semanticFinalization.dispositions[tracked.occurrenceId] == nil)
        #expect(result.preparationTrace == .unavailable)
    }

    @Test("A tracked semantic ID rendered zero times makes finalization incomplete")
    func zeroRenderedTrackedOccurrenceFailsClosed() {
        let tracked = trackedPart(value: SemanticRendererTestValue(value: 25))
        let parts: [SQLPart] = [SemanticRendererOpaquePart(child: tracked.part)]
        let result = render(parts, ids: [tracked.occurrenceId])

        #expect(result.semanticFinalization.status == .incomplete)
        #expect(result.semanticFinalization.dispositions[tracked.occurrenceId] == nil)
    }

    @Test("Equal payloads retain independent occurrence dispositions")
    func equalPayloadsRemainIndependent() {
        let firstValue = SemanticRendererTestValue(value: 26)
        let secondValue = SemanticRendererTestValue(value: 26)
        let first = trackedPart(value: firstValue)
        let second = trackedPart(value: secondValue)
        let result = render(
            [first.part, second.part],
            ids: [first.occurrenceId, second.occurrenceId]
        )

        #expect(firstValue == secondValue)
        #expect(first.occurrenceId != second.occurrenceId)
        #expect(result.semanticFinalization.status == .complete)
        #expect(result.semanticFinalization.dispositions[first.occurrenceId] == .bound(index: 0))
        #expect(result.semanticFinalization.dispositions[second.occurrenceId] == .bound(index: 1))
    }

    @Test("The same final query prepares independently in separate renderer invocations")
    func repeatedPreparationUsesFreshRendererState() {
        let tracked = trackedPart(value: SemanticRendererTestValue(value: 27))
        let parts: [SQLPart] = [SQLPartUnsafeValue("sibling"), tracked.part]
        let snapshot = semanticSnapshot(parts: parts, ids: [tracked.occurrenceId])
        let first = renderer(.psql).prepare(parts, semanticSnapshot: snapshot)
        let second = renderer(.psql).prepare(parts, semanticSnapshot: snapshot)
        let reusedRenderer = renderer(.psql)
        let reusedFirst = reusedRenderer.prepare(parts, semanticSnapshot: snapshot)
        let reusedSecond = reusedRenderer.prepare(parts, semanticSnapshot: snapshot)

        #expect(first.semanticFinalization.status == .complete)
        #expect(second.semanticFinalization.status == .complete)
        #expect(reusedFirst.semanticFinalization.status == .complete)
        #expect(reusedSecond.semanticFinalization.status == .complete)
        #expect(first.semanticFinalization.dispositions[tracked.occurrenceId] == .bound(index: 1))
        #expect(second.semanticFinalization.dispositions[tracked.occurrenceId] == .bound(index: 1))
        #expect(reusedFirst.semanticFinalization.dispositions[tracked.occurrenceId] == .bound(index: 1))
        #expect(reusedSecond.semanticFinalization.dispositions[tracked.occurrenceId] == .bound(index: 1))
        #expect(first.prepared.plain == second.prepared.plain)
        #expect(first.prepared.splitted.values.count == second.prepared.splitted.values.count)
        #expect(reusedFirst.prepared.splitted.values.count == reusedSecond.prepared.splitted.values.count)

        let carrier = StatefulTrustedSemanticValue(snapshot: snapshot)
        let observedFirst = carrier.prepareObserving(.psql)
        let observedSecond = carrier.prepareObserving(.psql)
        #expect(carrier.evaluationCount == 0)
        #expect(observedFirst.prepared.plain == observedSecond.prepared.plain)
        #expect(observedFirst.preparationTrace == .unavailable)
        #expect(observedSecond.preparationTrace == .unavailable)
    }

    @Test("Only built-in PostgreSQL MySQL and Duck dialects carry semantic capability")
    func builtInDialectCapabilityIsEligible() {
        for dialect in [SQLDialect.psql, .mysql, .duck] {
            #expect(dialect is any _SQLPreparationSemanticDialect)
            let result = renderer(dialect).prepare([], semanticSnapshot: semanticSnapshot(parts: [], ids: []))
            #expect(result.semanticFinalization.isDialectEligible)
        }
    }

    @Test("The any dialect has no semantic capability")
    func anyDialectIsIneligible() {
        let dialect = SQLDialect.any
        let result = renderer(dialect).prepare([], semanticSnapshot: semanticSnapshot(parts: [], ids: []))

        #expect(!(dialect is any _SQLPreparationSemanticDialect))
        #expect(!result.semanticFinalization.isDialectEligible)
        #expect(result.preparationTrace == .unavailable)
    }

    @Test("Custom dialects spoofing built-in IDs remain semantically ineligible")
    func spoofedIdsDoNotGrantCapability() {
        for id in ["psql", "mysql", "duckdb"] {
            let dialect = SemanticRendererSpoofDialect(id: id)
            let result = renderer(dialect).prepare([], semanticSnapshot: semanticSnapshot(parts: [], ids: []))
            #expect(!(dialect is any _SQLPreparationSemanticDialect))
            #expect(!result.semanticFinalization.isDialectEligible)
            #expect(result.preparationTrace == .unavailable)
        }
    }

    @Test("Spoofed IDs and overridden render hooks still do not grant capability")
    func spoofedRenderHooksDoNotGrantCapability() {
        let dialect = SemanticRendererSpoofHookDialect()
        let tracked = trackedPart(value: SemanticRendererTestValue(value: 28))
        let parts: [SQLPart] = [tracked.part]
        let result = renderer(dialect).prepare(
            parts,
            semanticSnapshot: semanticSnapshot(parts: parts, ids: [tracked.occurrenceId])
        )

        #expect(!(dialect is any _SQLPreparationSemanticDialect))
        #expect(!result.semanticFinalization.isDialectEligible)
        #expect(result.prepared.plain == "<spoof-inline>")
        #expect(result.semanticFinalization.dispositions[tracked.occurrenceId] == .notBound)
    }

    @Test("Observation-aware dialect hooks preserve tracked IDs through notBound")
    func observationAwareHookKeepsTrackedOccurrenceId() {
        let tracked = trackedPart(value: SemanticRendererTestValue(value: 29))
        let argument = SampleArgument(SQLableParts(rawParts: [tracked.part]))
        let sampling = SQLPartSampling(construct: .usingSample, arguments: [argument])
        let parts: [SQLPart] = [sampling]
        let result = render(parts, ids: [tracked.occurrenceId], dialect: SemanticRendererObservedHookDialect())

        #expect(result.semanticFinalization.status == .complete)
        #expect(result.semanticFinalization.dispositions[tracked.occurrenceId] == .notBound)
        #expect(result.prepared.splitted.values.isEmpty)
        #expect(result.unsafeValueTrace.isComplete)

        let incomplete = renderer(SemanticRendererIncompleteObservedHookDialect()).prepare(
            parts,
            semanticSnapshot: semanticSnapshot(parts: parts, ids: [tracked.occurrenceId])
        )
        #expect(incomplete.semanticFinalization.status == .incomplete)
        #expect(incomplete.preparationTrace == .unavailable)
        #expect(!incomplete.unsafeValueTrace.isComplete)
    }

    @Test("Dialect equality keeps its existing ID-based behavior")
    func dialectEqualityIsUnchanged() {
        #expect(SQLDialect.psql == SemanticRendererSpoofDialect(id: "psql"))
        #expect(SQLDialect.psql != SQLDialect.mysql)
        #expect(SQLDialect.any == SQLDialect.any)
        #expect(SQLDialect.psql != SQLDialect.any)
    }

    @Test("Observed rendering preserves SQL and bind order for built-in dialects")
    func builtInOutputAndBindOrderRemainUnchanged() {
        let tracked = trackedPart(value: SemanticRendererTestValue(value: 30))
        let parts: [SQLPart] = [
            SQLPartOperator("SELECT"),
            SQLPartOperator.space,
            SQLPartUnsafeValue(10),
            SQLPartOperator.comma,
            SQLPartOperator.space,
            tracked.part,
            SQLPartOperator.comma,
            SQLPartOperator.space,
            SQLPartUnsafeValue(40)
        ]
        let snapshot = semanticSnapshot(parts: parts, ids: [tracked.occurrenceId])

        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let prepared = renderer(dialect, mode: .legacy).prepare(parts).prepared
            let observedResult = renderer(dialect).prepare(parts, semanticSnapshot: snapshot)
            let observed = observedResult.prepared

            #expect(observed.plain == prepared.plain)
            #expect(observed.splitted.query == prepared.splitted.query)
            #expect(observed.splitted.values.count == 3)
            #expect(observed.splitted.values[0] as? Int == 10)
            #expect((observed.splitted.values[1] as? SemanticRendererTestValue)?.value == 30)
            #expect(observed.splitted.values[2] as? Int == 40)
            #expect(observed.splitted.values.compactMap { $0 as? Int } == prepared.splitted.values.compactMap { $0 as? Int })
            #expect(observedResult.semanticFinalization.dispositions[tracked.occurrenceId] == .bound(index: 1))
        }
    }

    private func trackedPart(
        value: Encodable
    ) -> (part: SQLPartUnsafeValue, occurrenceId: SQLPreparationOccurrenceId) {
        SQLPartUnsafeValue(value).trackedForPreparationSemantics()
    }

    private func semanticSnapshot(
        parts: [SQLPart],
        ids: [SQLPreparationOccurrenceId]
    ) -> _SQLPreparationSemanticSnapshot {
        _SQLPreparationSemanticSnapshot(
            parts: parts,
            references: ids.map(_SQLPreparationSemanticReference.init(occurrenceId:))
        )
    }

    private func renderer(
        _ dialect: SQLDialect,
        mode: SQLPreparationMode = .observeUnsafeValues
    ) -> SQLPreparationRenderer {
        SQLPreparationRenderer(dialect: dialect, mode: mode)
    }

    private func render(
        _ parts: [SQLPart],
        ids: [SQLPreparationOccurrenceId],
        dialect: SQLDialect = .psql
    ) -> SQLPreparationResult {
        renderer(dialect).prepare(parts, semanticSnapshot: semanticSnapshot(parts: parts, ids: ids))
    }
}

private extension SQLUnsafeValueTrace {
    var isComplete: Bool {
        if case .complete = self { return true }
        return false
    }
}
