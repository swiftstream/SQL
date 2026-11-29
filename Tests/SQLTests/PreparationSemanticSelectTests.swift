import Foundation
import Testing
@testable import SQL

@Suite("Preparation semantic direct SELECT")
struct PreparationSemanticSelectTests {
    @Test("A canonical star and one direct relation finalize as direct SELECT")
    func canonicalStarFromOneRelation() throws {
        let query = SQL.select(SQL.asterisk).from(DB.Table("events"))
        let expected = SQLPreparationSemantics(
            preparedBindingCount: 0,
            connectionContext: .preserving,
            statement: .directSelect(
                SQLPreparationSelectTrace(
                    relation: SQLPreparationRelationReference(
                        catalog: nil,
                        schema: nil,
                        table: "events"
                    ),
                    projection: .allColumns,
                    predicate: .none
                )
            )
        )

        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let observed = query.prepareObserving(dialect)
            #expect(observed.prepared.plain == query.prepare(dialect).plain)
            #expect(observed.prepared.splitted.query == query.prepare(dialect).splitted.query)
            #expect(observed.preparationTrace == .complete(expected))
        }
    }

    @Test("One and multiple direct columns retain projection order")
    func directColumnProjections() throws {
        let relation = DB.Table("events")
        let one = SQL.select(DB.Column("id")).from(relation)
        let oneTrace = try #require(selectTrace(one))
        #expect(oneTrace.projection == .columns([
            SQLPreparationColumnReference(
                catalog: nil,
                schema: nil,
                table: nil,
                column: "id"
            )
        ]))
        #expect(oneTrace.predicate == .none)

        let multiple = SQL.select(DB.Column("id"), DB.Column("created_at"))
            .from(relation)
        let multipleTrace = try #require(selectTrace(multiple))
        #expect(multipleTrace.projection == .columns([
            SQLPreparationColumnReference(
                catalog: nil,
                schema: nil,
                table: nil,
                column: "id"
            ),
            SQLPreparationColumnReference(
                catalog: nil,
                schema: nil,
                table: nil,
                column: "created_at"
            )
        ]))
    }

    @Test("Catalog and schema spelling stays structural, and aliases keep base identity")
    func qualifiedAndAliasedRelations() throws {
        let qualified = DB.Schema("analytics")
            .inCatalog(DB.Catalog("warehouse"))
            .table("events")
        let qualifiedTrace = try #require(selectTrace(
            SQL.select(DB.Column("id")).from(qualified)
        ))
        #expect(qualifiedTrace.relation == SQLPreparationRelationReference(
            catalog: "warehouse",
            schema: "analytics",
            table: "events"
        ))

        let alias = SQLableParts(parts: SQLPartTableWithAlias(
            schema: "analytics",
            table: "events",
            alias: "e",
            catalog: "warehouse"
        ))
        let aliasTrace = try #require(selectTrace(
            SQL.select(DB.Column("id")).from(alias)
        ))
        #expect(aliasTrace.relation == qualifiedTrace.relation)
    }

    @Test("Unsupported projections stay direct while multiple sources lose detail")
    func unsupportedProjectionAndMultipleSources() throws {
        let expression = SQL.select(Fn.count(DB.Column("id")))
            .from(DB.Table("events"))
        let expressionTrace = try #require(selectTrace(expression))
        #expect(expressionTrace.projection == .unavailable)
        #expect(expressionTrace.predicate == .none)

        let multipleSources = SQL.select(DB.Column("id"))
            .from([DB.Table("events"), DB.Table("users")])
        let multipleObserved = multipleSources.prepareObserving(.psql)
        #expect(completeSemantics(multipleObserved)?.connectionContext == .preserving)
        #expect(completeSemantics(multipleObserved)?.statement == .unavailable)
    }

    @Test("Raw sources and unsupported dialects fail closed")
    func rawSourceAndCustomDialect() throws {
        let rawSource = SQL.select(DB.Column("id")).from(SQL.raw("events"))
            .prepareObserving(.psql)
        #expect(completeSemantics(rawSource)?.connectionContext == .unknown)
        #expect(completeSemantics(rawSource)?.statement == .unavailable)

        let direct = SQL.select(DB.Column("id")).from(DB.Table("events"))
        #expect(direct.prepareObserving(PreparationSelectCustomDialect()).preparationTrace == .unavailable)
    }

    @Test("Public fake star roles and raw star text do not establish projection")
    func fakeStarsAreNotTrusted() throws {
        let fakeRole = SQLableParts(parts: SQLPartOperator("*", semanticRole: .starProjection))
        let rawText = SQLableParts(parts: SQLPartOperator("*"))
        let relation = DB.Table("events")

        #expect(try #require(selectTrace(SQL.select(fakeRole).from(relation))).projection == .unavailable)
        #expect(try #require(selectTrace(SQL.select(rawText).from(relation))).projection == .unavailable)
    }

    @Test("Raw SELECT tokens and predicate-only values have no statement provenance")
    func untrustedAndPredicateOnlyValuesStayUnavailable() {
        let rawSelect = SQLableParts(rawParts: [
            SQLPartOperator("SELECT"),
            SQLPartOperator.space,
            SQLPartOperator("*"),
            SQLPartOperator.space,
            SQLPartOperator("FROM"),
            SQLPartOperator.space,
            SQLPartOperator("events")
        ])
        #expect(rawSelect.prepareObserving(.psql).preparationTrace == .unavailable)

        let predicate = DB.Column("id") == 7
        #expect(predicate.prepareObserving(.psql).preparationTrace == .unavailable)
    }

    @Test("Observed binding count and SQL outputs match ordinary preparation")
    func outputAndBindingParity() throws {
        let query = SQL.select(7, "tag").from(DB.Table("events"))
        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let prepared = query.prepare(dialect)
            let observed = query.prepareObserving(dialect)
            let semantics = try #require(completeSemantics(observed))
            #expect(observed.prepared.plain == prepared.plain)
            #expect(observed.prepared.splitted.query == prepared.splitted.query)
            #expect(observed.prepared.splitted.values.count == 2)
            #expect(observed.prepared.splitted.values[0] as? Int == 7)
            #expect(observed.prepared.splitted.values[1] as? String == "tag")
            #expect(semantics.preparedBindingCount == observed.prepared.splitted.values.count)
            #expect(semantics.preparedBindingCount == prepared.splitted.values.count)
            #expect(semantics.statement == .directSelect(
                SQLPreparationSelectTrace(
                    relation: SQLPreparationRelationReference(
                        catalog: nil,
                        schema: nil,
                        table: "events"
                    ),
                    projection: .unavailable,
                    predicate: .none
                )
            ))
            #expect(unsafeOccurrences(observed) == [
                .init(value: "7", disposition: .bound(index: 0)),
                .init(value: "tag", disposition: .bound(index: 1))
            ])
        }
    }

    @Test("Stateful projection and source parts are each evaluated once")
    func childrenAreCapturedOnce() throws {
        let projection = PreparationSelectStatefulValue(parts: [
            SQLPartKeyPath(paths: ["id"])
        ])
        let source = PreparationSelectStatefulValue(parts: [SQLPartTable("events")])
        let query = SQL.select(projection).from(source)

        #expect(projection.evaluationCount == 1)
        #expect(source.evaluationCount == 1)
        #expect(try #require(selectTrace(query)).projection == .columns([
            SQLPreparationColumnReference(
                catalog: nil,
                schema: nil,
                table: nil,
                column: "id"
            )
        ]))
    }

    @Test("Canonical WHERE equality finalizes its exact binding index")
    func canonicalWhereEqualityUsesExactBindingIndex() throws {
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(DB.Column("id") == 7)
        let observed = query.prepareObserving(.psql)
        let semantics = try #require(completeSemantics(observed))
        guard case .directSelect(let select) = semantics.statement else {
            Issue.record("Expected a direct SELECT statement trace")
            return
        }

        #expect(select.predicate == .andEqualities(SQLPreparationEqualityConjunction(
            equalities: [SQLPreparationEquality(
                column: SQLPreparationColumnReference(
                    catalog: nil,
                    schema: nil,
                    table: nil,
                    column: "id"
                ),
                bindingIndex: 0
            )],
            hasUnrepresentedEqualities: false
        )))
        #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [7])
    }

    @Test("WHERE equality maps around an untracked earlier sibling bind")
    func equalityIndexIncludesEarlierProjectionBind() throws {
        let query = SQL.select(11)
            .from(DB.Table("events"))
            .where(DB.Column("id") == 29)
        let observed = query.prepareObserving(.psql)
        let select = try #require(directSelectTrace(observed))

        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [1])
        #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [11, 29])
    }

    @Test("Canonical AND equality reports bound and non-bound siblings in order")
    func conjunctionKeepsBoundAndNonBoundEqualityOrder() throws {
        let predicate = (DB.Column("id") == 7) && (DB.Column("active") == true)
        let observed = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(predicate)
            .prepareObserving(.psql)
        let select = try #require(directSelectTrace(observed))

        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0, nil])
        #expect(equalities(in: select.predicate).map(\.column.column) == ["id", "active"])
    }

    @Test("Repeated canonical predicates get fresh IDs at the WHERE boundary")
    func repeatedPredicateEmbeddingFreshensEqualityOccurrences() throws {
        let p: SQLable = DB.Column("id") == 7
        let q = p && p
        let repeated = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(q)
        let qObserved = repeated.prepareObserving(.psql)
        let qSelect = try #require(directSelectTrace(qObserved))

        #expect(equalities(in: qSelect.predicate).map(\.bindingIndex) == [0, 1])
        #expect(Set(predicateOccurrenceIds(in: repeated)).count == 2)

        let nested = q && q
        let nestedStatement = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(nested)
        let nestedObserved = nestedStatement.prepareObserving(.psql)
        let nestedSelect = try #require(directSelectTrace(nestedObserved))

        #expect(equalities(in: nestedSelect.predicate).map(\.bindingIndex) == [0, 1, 2, 3])
        #expect(Set(predicateOccurrenceIds(in: nestedStatement)).count == 4)
    }

    @Test("OR and trusted comparison preserve connection context without equality precision")
    func safeUnsupportedPredicatesKeepContext() throws {
        let disjunction = (DB.Column("left_id") == 1) || (DB.Column("right_id") == 2)
        let comparison: SQLable = DB.Column("score") > 5
        for predicate in [disjunction, comparison] {
            let semantics = try #require(completeSemantics(
                SQL.select(DB.Column("id"))
                    .from(DB.Table("events"))
                    .where(predicate)
                    .prepareObserving(.psql)
            ))
            #expect(semantics.connectionContext == .preserving)
            guard case .directSelect(let select) = semantics.statement else {
                Issue.record("Expected a direct SELECT statement trace")
                continue
            }
            #expect(select.predicate == .unavailable)
        }
    }

    @Test("Public and raw WHERE predicates lose context certainty")
    func untrustedWherePredicatesLoseContextCertainty() throws {
        let publicPredicate = SQLPredicate(
            operator: .equal,
            lhs: DB.Column("id"),
            rhs: 7
        )
        let rawPredicate = SQLableParts(rawParts: [SQLPartOperator("TRUE OR FALSE")])

        let predicates: [SQLable] = [publicPredicate, rawPredicate]
        for predicate in predicates {
            let semantics = try #require(completeSemantics(
                SQL.select(DB.Column("id"))
                    .from(DB.Table("events"))
                    .where(predicate)
                    .prepareObserving(.psql)
            ))
            #expect(semantics.connectionContext == .unknown)
            guard case .directSelect(let select) = semantics.statement else {
                Issue.record("Expected a direct SELECT statement trace")
                continue
            }
            #expect(select.predicate == .unavailable)
        }
    }

    @Test("Manually tagged untrusted WHERE occurrences are not promoted")
    func manualPredicateOccurrenceIsNotPromoted() {
        let tracked = SQLPartUnsafeValue(37).trackedForPreparationSemantics()
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(SQLableParts(rawParts: [tracked.part]))
        let frame = query.parts.first as? SQLStructuralFramePart

        #expect(frame?.preparationSemanticProvenance?.references.isEmpty == true)
        #expect(frame?.preparationSemanticProvenance?.statementPayload?.predicateShape != nil)
        #expect(_SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: query.parts) == nil)
        #expect(query.prepareObserving(.psql).preparationTrace == .unavailable)
    }

    @Test("Non-bind equality leaves remain trusted with nil binding indexes")
    func nonBindEqualitiesFinalizeWithNilIndices() throws {
        let predicates: [(SQLable, String)] = [
            (DB.Column("archived_at") == nil, "archived_at"),
            (DB.Column("active") == true, "active"),
            (
                DB.Column("created_at") == SQLableParts(parts: SQLPartDate(Date(timeIntervalSince1970: 0))),
                "created_at"
            ),
            (
                DB.Column("mode") == SQLableParts(parts: SQLPartSafeValue("manual")),
                "mode"
            ),
            (\CarBrandReferences.$mainGers == GearboxType.manual, "mainGers")
        ]

        for (predicate, column) in predicates {
            let observed = SQL.select(DB.Column("id"))
                .from(DB.Table("events"))
                .where(predicate)
                .prepareObserving(.psql)
            let select = try #require(directSelectTrace(observed))
            let traceEqualities = equalities(in: select.predicate)

            #expect(traceEqualities.count == 1)
            #expect(traceEqualities.first?.column.column == column)
            #expect(traceEqualities.first?.bindingIndex == nil)
            #expect(observed.prepared.splitted.values.isEmpty)
        }
    }

    @Test("Repeated preparation and observed preparation preserve output and bind order")
    func preparationIsStableAndMatchesOrdinaryRendering() throws {
        let query = SQL.select(3)
            .from(DB.Table("events"))
            .where((DB.Column("left_id") == 7) && (DB.Column("right_id") == 8))
        let first = query.prepareObserving(.psql)
        let second = query.prepareObserving(.psql)

        #expect(first.preparationTrace == second.preparationTrace)
        #expect(first.prepared.plain == second.prepared.plain)
        #expect(first.prepared.splitted.query == second.prepared.splitted.query)
        #expect(first.prepared.splitted.values.compactMap { $0 as? Int } == [3, 7, 8])
        #expect(second.prepared.splitted.values.compactMap { $0 as? Int } == [3, 7, 8])

        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let ordinary = query.prepare(dialect)
            let observed = query.prepareObserving(dialect)
            #expect(observed.prepared.plain == ordinary.plain)
            #expect(observed.prepared.splitted.query == ordinary.splitted.query)
            #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [3, 7, 8])
        }

        guard case .complete(let occurrences) = first.unsafeValueTrace else {
            Issue.record("Expected complete unsafe-value observation")
            return
        }
        #expect(occurrences.map { String(describing: $0.value) } == ["3", "7", "8"])
        #expect(occurrences.map(\.disposition) == [
            .bound(index: 0),
            .bound(index: 1),
            .bound(index: 2)
        ])
    }

    @Test("WHERE trace remains unavailable for custom dialect and incomplete WHERE")
    func unsupportedObservationBoundariesFailClosed() {
        let base = SQL.select(DB.Column("id")).from(DB.Table("events"))
        let customDialect = base
            .where(DB.Column("id") == 7)
            .prepareObserving(PreparationSelectCustomDialect())
        #expect(customDialect.preparationTrace == .unavailable)

        let incompleteWhere = base.where
        #expect(incompleteWhere.prepare(.psql).plain == #"SELECT "id" FROM "events" WHERE"#)
        #expect(incompleteWhere.prepareObserving(.psql).preparationTrace == .unavailable)
    }

    @Test("Public frame reconstruction and arbitrary siblings cannot preserve trust")
    func frameReconstructionAndSiblingTaint() throws {
        let query = SQL.select(DB.Column("id")).from(DB.Table("events"))
        let frame = try #require(query.parts.first as? SQLStructuralFramePart)
        let reconstructed = SQLStructuralFramePart(
            region: frame.region,
            owners: frame.owners,
            children: frame.children
        )
        #expect(SQLableParts(rawParts: [reconstructed])
            .prepareObserving(.psql).preparationTrace == .unavailable)

        let withSibling = SQLableParts(rawParts: [frame, SQLPartOperator(";")])
        #expect(withSibling.prepareObserving(.psql).preparationTrace == .unavailable)
    }

    private func selectTrace(_ query: SQLable) -> SQLPreparationSelectTrace? {
        guard case .complete(let semantics) = query.prepareObserving(.psql).preparationTrace,
              case .directSelect(let select) = semantics.statement else {
            Issue.record("Expected a complete direct SELECT trace")
            return nil
        }
        return select
    }

    private func completeSemantics(_ observed: SQLObservedPrepared) -> SQLPreparationSemantics? {
        guard case .complete(let semantics) = observed.preparationTrace else {
            Issue.record("Expected complete preparation semantics")
            return nil
        }
        return semantics
    }

    private func directSelectTrace(_ observed: SQLObservedPrepared) -> SQLPreparationSelectTrace? {
        guard let semantics = completeSemantics(observed),
              case .directSelect(let select) = semantics.statement else {
            Issue.record("Expected a complete direct SELECT trace")
            return nil
        }
        return select
    }

    private func equalities(
        in predicate: SQLPreparationPredicateTrace
    ) -> [SQLPreparationEquality] {
        guard case .andEqualities(let conjunction) = predicate else {
            Issue.record("Expected a trusted AND-equality predicate trace")
            return []
        }
        #expect(!conjunction.hasUnrepresentedEqualities)
        return conjunction.equalities
    }

    private func predicateOccurrenceIds(in query: SQLable) -> [SQLPreparationOccurrenceId] {
        guard let snapshot = _SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: query.parts),
              let predicateShape = snapshot.provenance.statementPayload?.predicateShape else {
            Issue.record("Expected a trusted statement predicate shape")
            return []
        }
        return predicateShape.trackedReferences.map(\.occurrenceId)
    }

    private func unsafeOccurrences(
        _ observed: SQLObservedPrepared
    ) -> [UnsafeOccurrence] {
        guard case .complete(let occurrences) = observed.unsafeValueTrace else {
            Issue.record("Expected complete unsafe-value observation")
            return []
        }
        return occurrences.map {
            UnsafeOccurrence(
                value: String(describing: $0.value),
                disposition: $0.disposition
            )
        }
    }

    private struct UnsafeOccurrence: Equatable {
        let value: String
        let disposition: SQLUnsafeValueOccurrence.Disposition
    }
}

private final class PreparationSelectCustomDialect: SQLDialect {}

private final class PreparationSelectStatefulValue: SQLable {
    private let storedParts: [SQLPart]
    private(set) var evaluationCount = 0

    init(parts: [SQLPart]) {
        storedParts = parts
    }

    var parts: [SQLPart] {
        evaluationCount += 1
        return storedParts
    }
}
