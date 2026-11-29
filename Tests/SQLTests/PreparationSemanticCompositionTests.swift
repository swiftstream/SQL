import Foundation
import Testing
@testable import SQL

@Suite("Preparation semantic composition")
struct PreparationSemanticCompositionTests {
    @Test("PredicateBuilder composes canonical equalities as trusted AND")
    func builderComposesCanonicalEqualities() throws {
        let components = predicateComponents {
            DB.Column("id") == 7
            DB.Column("tenant_id") == 8
        }

        guard case .and(.equality, .equality) = components._preparationPredicateShape else {
            Issue.record("Expected a trusted canonical AND shape")
            return
        }

        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(components)
        let select = try #require(directSelect(in: query.prepareObserving(.psql)))
        #expect(equalities(in: select.predicate).map(\.column.column) == ["id", "tenant_id"])
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0, 1])
    }

    @Test("Repeated stored PredicateBuilder expressions receive fresh IDs")
    func builderFreshensRepeatedStoredPredicate() throws {
        let predicate: SQLable = DB.Column("id") == 7
        let components = predicateComponents {
            predicate
            predicate
        }
        let ids = trackedOccurrenceIds(in: components.parts)

        #expect(ids.count == 2)
        #expect(Set(ids).count == 2)

        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(components)
        let select = try #require(directSelect(in: query.prepareObserving(.psql)))
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0, 1])
    }

    @Test("Conditional and optional builder children retain their semantics")
    func builderConditionalAndOptionalChildren() throws {
        let optionalPredicate: SQLable? = DB.Column("tenant_id") == 8
        let includeOptional = true
        let useActivePredicate = true
        let components = predicateComponents {
            DB.Column("id") == 7
            if let optionalPredicate {
                optionalPredicate
            }
            if useActivePredicate {
                DB.Column("active") == true
            } else {
                DB.Column("deleted") == false
            }
            if includeOptional {
                DB.Column("region_id") == 9
            }
        }

        guard case .and(.and(.and(.equality, .equality), .equality), .equality) = components._preparationPredicateShape else {
            Issue.record("Expected the surviving conditional children in one AND tree")
            return
        }

        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(components)
        let select = try #require(directSelect(in: query.prepareObserving(.psql)))
        #expect(equalities(in: select.predicate).map(\.column.column) == ["id", "tenant_id", "active", "region_id"])
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0, 1, nil, 2])
    }

    @Test("Array builder duplicate occurrences are independently freshened")
    func builderArrayFreshensDuplicateOccurrences() throws {
        let predicate: SQLable = DB.Column("id") == 7
        let components = predicateComponents {
            for _ in 0..<2 {
                predicate
            }
        }
        let ids = trackedOccurrenceIds(in: components.parts)

        #expect(ids.count == 2)
        #expect(Set(ids).count == 2)
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(components)
        let select = try #require(directSelect(in: query.prepareObserving(.psql)))
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0, 1])
    }

    @Test("Explicit And preserves grouping and trusted semantics")
    func explicitAndIsTrustedGroupedPredicate() throws {
        let predicate = And {
            DB.Column("id") == 7
            DB.Column("tenant_id") == 8
        }
        guard let carrier = predicate as? any _SQLPreparationPredicateCarrier,
              case .and(.equality, .equality) = carrier._preparationPredicateShape else {
            Issue.record("Expected explicit And to retain a trusted AND carrier")
            return
        }

        #expect((predicate.parts.first as? SQLPartOperator)?._value == "(")
        #expect((predicate.parts.last as? SQLPartOperator)?._value == ")")
        #expect(predicate.prepare(.psql).plain == #"("id" = 7 AND "tenant_id" = 8)"#)
    }

    @Test("Explicit Or keeps a trusted OR shape without equality precision")
    func explicitOrIsTrustedButNotEqualityPrecise() throws {
        let predicate = Or {
            DB.Column("id") == 7
            DB.Column("tenant_id") == 8
        }
        guard let carrier = predicate as? any _SQLPreparationPredicateCarrier,
              case .or(.equality, .equality) = carrier._preparationPredicateShape else {
            Issue.record("Expected explicit Or to retain a trusted OR carrier")
            return
        }

        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(predicate)
        let semantics = try #require(completeSemantics(query.prepareObserving(.psql)))
        #expect(semantics.connectionContext == .preserving)
        guard case .directSelect(let select) = semantics.statement else {
            Issue.record("Expected a direct SELECT trace")
            return
        }
        #expect(select.predicate == .unavailable)
    }

    @Test("Raw builder children fail closed without SQL token inference")
    func rawBuilderChildFailsClosed() throws {
        let components = predicateComponents {
            DB.Column("id") == 7
            SQLableParts(rawParts: [SQLPartOperator(#""tenant_id" = 8"#)])
        }

        guard case .unavailable = components._preparationPredicateShape else {
            Issue.record("A raw child must make the complete builder predicate unavailable")
            return
        }

        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(components)
        let semantics = try #require(completeSemantics(query.prepareObserving(.psql)))
        #expect(semantics.connectionContext == .unknown)
        guard case .directSelect(let select) = semantics.statement else {
            Issue.record("Expected a direct SELECT trace")
            return
        }
        #expect(select.predicate == .unavailable)
    }

    @Test("A stateful builder child is evaluated once")
    func statefulBuilderChildIsCapturedOnce() {
        let child = StatefulSQLable(parts: [SQLPartOperator("TRUE")])
        let components = predicateComponents {
            child
        }

        _ = components.parts
        _ = components.parts
        #expect(child.evaluationCount == 1)

        let directChild = StatefulSQLable(parts: [SQLPartOperator("TRUE")])
        let directClause = Where(directChild)
        #expect(directChild.evaluationCount == 1)
        _ = directClause.parts
        #expect(directChild.evaluationCount == 1)

        let builderChild = StatefulSQLable(parts: [SQLPartOperator("TRUE")])
        let builderClause = Where {
            builderChild
        }
        #expect(builderChild.evaluationCount == 1)
        _ = builderClause.parts
        #expect(builderChild.evaluationCount == 1)
    }

    @Test("SQLBuilder declarative SELECT star and columns match fluent traces")
    func sqlBuilderSelectAndProjectionParity() throws {
        let star = SQL {
            Select { SQL.asterisk }
            From { DB.Table("events") }
        }
        let fluentStar = SQL.select(SQL.asterisk).from(DB.Table("events"))

        let columns = SQL {
            Select {
                DB.Column("id")
                DB.Column("tenant_id")
            }
            From { DB.Table("events") }
        }
        let fluentColumns = SQL.select(DB.Column("id"), DB.Column("tenant_id"))
            .from(DB.Table("events"))

        for dialect in [SQLDialect.psql, .mysql, .duck] {
            for (declarative, fluent) in [(star as SQLable, fluentStar), (columns, fluentColumns)] {
                let observed = declarative.prepareObserving(dialect)
                let expected = fluent.prepareObserving(dialect)
                #expect(observed.prepared.plain == expected.prepared.plain)
                #expect(observed.prepared.splitted.query == expected.prepared.splitted.query)
                #expect(observed.prepared.splitted.values.map { String(describing: $0) }
                    == expected.prepared.splitted.values.map { String(describing: $0) })
                #expect(observed.preparationTrace == expected.preparationTrace)
            }
        }
    }

    @Test("SQLBuilder WHERE and PredicateBuilder AND retain exact equality indices")
    func sqlBuilderWhereAndParity() throws {
        let query = SQL {
            Select { DB.Column("id") }
            From { DB.Table("events") }
            Where {
                DB.Column("id") == 7
                DB.Column("tenant_id") == 8
            }
        }
        let select = try #require(directSelect(in: query.prepareObserving(.psql)))
        #expect(equalities(in: select.predicate).map(\.column.column) == ["id", "tenant_id"])
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0, 1])

        let disjunction = Or {
            DB.Column("id") == 7
            DB.Column("tenant_id") == 8
        }
        let unsupported = SQL {
            Select { DB.Column("id") }
            From { DB.Table("events") }
            Where(disjunction)
        }
        let semantics = try #require(completeSemantics(unsupported.prepareObserving(.psql)))
        #expect(semantics.connectionContext == .preserving)
        guard case .directSelect(let unsupportedSelect) = semantics.statement else {
            Issue.record("Expected a direct SELECT with unavailable predicate detail")
            return
        }
        #expect(unsupportedSelect.predicate == .unavailable)
    }

    @Test("SQLBuilder safe ORDER BY LIMIT and OFFSET preserve statement facts")
    func sqlBuilderSafeClausesPreserveStatement() throws {
        let query = SQL {
            Select { DB.Column("id") }
            From { DB.Table("events") }
            Where { DB.Column("tenant_id") == 7 }
            OrderBy(DB.Column("id"), .desc)
            Limit(4)
            Offset(2)
        }
        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let observed = query.prepareObserving(dialect)
            let semantics = try #require(completeSemantics(observed))
            #expect(semantics.connectionContext == .preserving)
            guard case .directSelect(let select) = semantics.statement else {
                Issue.record("Expected a safe declarative SELECT trace")
                continue
            }
            #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0])
            #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [7, 4, 2])
        }
    }

    @Test("SQLBuilder control-flow storage transfers trusted SELECT and FROM state")
    func sqlBuilderControlFlowTransfersSemantics() throws {
        let branchChoice = true
        let optional = SQL {
            Select { SQL.asterisk }
            if true {
                From { DB.Table("events") }
            }
        }
        let branch = SQL {
            Select { SQL.asterisk }
            if branchChoice {
                From { DB.Table("events") }
            } else {
                From { DB.Table("events") }
            }
        }
        let loop = SQL {
            Select { SQL.asterisk }
            for _ in 0..<1 {
                From { DB.Table("events") }
            }
        }

        for query in [optional, branch, loop] {
            let select = try #require(directSelect(in: query.prepareObserving(.psql)))
            #expect(select.relation.table == "events")
            #expect(select.projection == .allColumns)
        }
    }

    @Test("SQLBuilder preserves trusted SQLable existential and helper results")
    func sqlBuilderExistentialAndHelperParity() throws {
        var reassigned: SQLable = SQL.select(SQL.asterisk)
        reassigned = reassigned.from(DB.Table("events"))

        func queryFromHelper() -> SQLable {
            SQL.select(DB.Column("id")).from(DB.Table("events"))
        }

        let reassignedRoot = SQL { reassigned }
        let helperRoot = SQL { queryFromHelper() }
        let reassignedSelect = try #require(directSelect(in: reassignedRoot.prepareObserving(.psql)))
        let helperSelect = try #require(directSelect(in: helperRoot.prepareObserving(.psql)))
        #expect(reassignedSelect.projection == .allColumns)
        #expect(reassignedSelect.relation.table == "events")
        #expect(helperSelect.projection == .columns([column("id")]))
        #expect(helperSelect.relation.table == "events")
    }

    @Test("SQLBuilder embeds a helper-returned predicate once at the WHERE boundary")
    func sqlBuilderPredicateEmbeddingFreshensAtWhere() throws {
        let stored: SQLable = DB.Column("id") == 7
        let storedId = try #require(
            (stored as? any _SQLPreparationSemanticCarrier)?._preparationSemanticSnapshot.references.first?.occurrenceId
        )
        func predicateFromHelper() -> SQLable { stored }

        let query = SQL {
            Select { DB.Column("id") }
            From { DB.Table("events") }
            Where(predicateFromHelper())
        }
        let select = try #require(directSelect(in: query.prepareObserving(.psql)))
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0])
        #expect(statementPredicateIds(in: query).allSatisfy { $0 != storedId })
    }

    @Test("SQLBuilder raw, custom and manual part fragments fail closed")
    func sqlBuilderUntrustedFragmentsFailClosed() throws {
        let raw = SQL {
            Select { SQL.asterisk }
            From { DB.Table("events") }
            SQL.raw("CUSTOM FRAGMENT")
        }
        let rawSemantics = try #require(completeSemantics(raw.prepareObserving(.psql)))
        #expect(rawSemantics.connectionContext == .unknown)
        #expect(rawSemantics.statement == .unavailable)

        let custom = SQL {
            Select { SQL.asterisk }
            From { SQLBuilderLookalikeTable() }
        }
        let customSemantics = try #require(completeSemantics(custom.prepareObserving(.psql)))
        #expect(customSemantics.connectionContext == .unknown)
        #expect(customSemantics.statement == .unavailable)

        let trusted = SQL.select(SQL.asterisk).from(DB.Table("events"))
        let root = try #require(trusted.parts.first as? SQLStructuralFramePart)
        let reconstructed = SQLableParts(parts: root.children)
        #expect(SQL { reconstructed }.prepareObserving(.psql).preparationTrace == .unavailable)
    }

    @Test("Exact SQLableParts singleton preserves trusted frame through SQLBuilder and wrappers")
    func exactTrustedFrameCopiesRetainTrust() throws {
        let original = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(DB.Column("tenant_id") == 7)
        let frame = try #require(original.parts.first as? SQLStructuralFramePart)
        let copiedParts = SQLableParts(rawParts: [frame])
        let copiedQuery = SQL { copiedParts }
        let directWrapped = SQL(copiedParts)
        let nestedWrapped = SQL { SQL(copiedParts) }
        let existential: SQLable = copiedParts
        let existentialQuery = SQL { existential }

        func exactFrameFromHelper() -> SQLable { copiedParts }
        let helperQuery = SQL { exactFrameFromHelper() }

        #expect(copiedQuery.prepareObserving(.psql).preparationTrace == original.prepareObserving(.psql).preparationTrace)
        for query in [copiedQuery as SQLable, directWrapped, nestedWrapped, existentialQuery, helperQuery] {
            #expect(query.prepareObserving(.psql).preparationTrace == original.prepareObserving(.psql).preparationTrace)
            #expect(query.prepare(.psql).plain == original.prepare(.psql).plain)
        }
        #expect(statementPredicateIds(in: copiedQuery) == statementPredicateIds(in: original))
        #expect(statementPredicateIds(in: nestedWrapped).allSatisfy {
            !statementPredicateIds(in: original).contains($0)
        })

        let first = copiedQuery.prepareObserving(.psql)
        let second = copiedQuery.prepareObserving(.psql)
        #expect(first.preparationTrace == second.preparationTrace)
        #expect(first.prepared.plain == second.prepared.plain)
        #expect(first.prepared.splitted.query == second.prepared.splitted.query)
        #expect(first.prepared.splitted.values.map { String(describing: $0) }
            == second.prepared.splitted.values.map { String(describing: $0) })
    }

    @Test("Reconstructed and sibling-bearing frames remain untrusted through public wrappers")
    func reconstructedAndSiblingFramesRemainUntrusted() throws {
        let trusted = SQL.select(SQL.asterisk).from(DB.Table("events"))
        let frame = try #require(trusted.parts.first as? SQLStructuralFramePart)
        let reconstructed = SQLStructuralFramePart(
            region: frame.region,
            owners: frame.owners,
            children: frame.children
        )

        #expect(SQLableParts(rawParts: [reconstructed]).prepareObserving(.psql).preparationTrace == .unavailable)
        #expect(SQL(SQLableParts(rawParts: [reconstructed])).prepareObserving(.psql).preparationTrace == .unavailable)

        let withSibling = SQLableParts(rawParts: [frame, SQLPartOperator.custom("SIBLING")])
        #expect(withSibling.prepareObserving(.psql).preparationTrace == .unavailable)
        #expect(SQL(withSibling).prepareObserving(.psql).preparationTrace == .unavailable)
    }

    @Test("SQLBuilder preserves a single fragment root and its top-level suffix")
    func sqlBuilderPreservesSingleFragmentRootAndSuffix() throws {
        let statement = SQL.select(DB.Column("id"))
            .where(DB.Column("inside") == "statement-bind")
            .as(DB.Column("sourceTag") == "statement-suffix-bind")
        let statementBuilt = SQL { SQLableParts(rawParts: statement.parts) }

        let originalStatementRoot = try #require(statement.parts.first as? SQLStructuralFramePart)
        let statementRoot = try #require(statementBuilt.parts.first as? SQLStructuralFramePart)
        #expect(statementRoot.region == .statement)
        #expect(statementBuilt.parts.count == statement.parts.count)
        #expect(statementBuilt.parts.count > 1)
        #expect(statementRoot.children.count == originalStatementRoot.children.count)
        #expect(SQLableParts(parts: statementRoot.children).prepare(.psql).plain
            == SQLableParts(parts: originalStatementRoot.children).prepare(.psql).plain)
        #expect(SQLableParts(parts: Array(statementBuilt.parts.dropFirst())).prepare(.psql).plain
            == SQLableParts(parts: Array(statement.parts.dropFirst())).prepare(.psql).plain)
        #expect(statementBuilt.prepareObserving(.psql).preparationTrace == .unavailable)

        let statementRendered = statementBuilt.prepare(.psql).splitted
        let originalStatementRendered = statement.prepare(.psql).splitted
        #expect(statementRendered.query == #"SELECT "id" WHERE "inside" = $1 as "sourceTag" = $2"#)
        #expect(statementRendered.query == originalStatementRendered.query)
        #expect(statementRendered.values.map { String(describing: $0) }
            == ["statement-bind", "statement-suffix-bind"])
        #expect(statementRendered.values.map { String(describing: $0) }
            == originalStatementRendered.values.map { String(describing: $0) })

        let nestedStatement = From { statementBuilt }.prepare(.psql).splitted
        #expect(nestedStatement.query
            == #"FROM (SELECT "id" WHERE "inside" = $1) as "sourceTag" = $2"#)
        #expect(nestedStatement.values.map { String(describing: $0) }
            == ["statement-bind", "statement-suffix-bind"])

        let left = SQL.select(DB.Column("id")).where(DB.Column("side") == "left-bind")
        let right = SQL.select(DB.Column("name")).where(DB.Column("side") == "right-bind")
        let setResult = Union([left, right])
            .as(DB.Column("setTag") == "set-suffix-bind")
        let setResultBuilt = SQL { SQLableParts(rawParts: setResult.parts) }

        let originalSetRoot = try #require(setResult.parts.first as? SQLStructuralFramePart)
        let setRoot = try #require(setResultBuilt.parts.first as? SQLStructuralFramePart)
        #expect(setRoot.region == .setResult)
        #expect(setResultBuilt.parts.count == setResult.parts.count)
        #expect(setResultBuilt.parts.count > 1)
        #expect(setRoot.children.count == originalSetRoot.children.count)
        #expect(SQLableParts(parts: setRoot.children).prepare(.psql).plain
            == SQLableParts(parts: originalSetRoot.children).prepare(.psql).plain)
        #expect(SQLableParts(parts: Array(setResultBuilt.parts.dropFirst())).prepare(.psql).plain
            == SQLableParts(parts: Array(setResult.parts.dropFirst())).prepare(.psql).plain)
        #expect(setResultBuilt.prepareObserving(.psql).preparationTrace == .unavailable)

        let setRendered = setResultBuilt.prepare(.psql).splitted
        let originalSetRendered = setResult.prepare(.psql).splitted
        #expect(setRendered.query
            == #"(SELECT "id" WHERE "side" = $1) UNION (SELECT "name" WHERE "side" = $2) as "setTag" = $3"#)
        #expect(setRendered.query == originalSetRendered.query)
        #expect(setRendered.values.map { String(describing: $0) }
            == ["left-bind", "right-bind", "set-suffix-bind"])
        #expect(setRendered.values.map { String(describing: $0) }
            == originalSetRendered.values.map { String(describing: $0) })

        let nestedSetResult = From { setResultBuilt }.prepare(.psql).splitted
        #expect(nestedSetResult.query
            == #"FROM ((SELECT "id" WHERE "side" = $1) UNION (SELECT "name" WHERE "side" = $2)) as "setTag" = $3"#)
        #expect(nestedSetResult.values.map { String(describing: $0) }
            == ["left-bind", "right-bind", "set-suffix-bind"])
    }

    @Test("Generic frame mutation drops provenance through SQLableParts and SQLBuilder")
    func genericFrameMutationDropsProvenanceThroughSQLBuilder() throws {
        let trusted = SQL.select(SQL.asterisk).from(DB.Table("events"))
        let frame = try #require(trusted.parts.first as? SQLStructuralFramePart)
        let mutatedFrame = frame.appending([SQLPartOperator.custom("MUTATED")])

        #expect(mutatedFrame.preparationSemanticProvenance == nil)
        let wrapped = SQLableParts(rawParts: [mutatedFrame])
        #expect(SQL { wrapped }.prepareObserving(.psql).preparationTrace == .unavailable)
    }

    @Test("SQLBuilder top-level sibling injection invalidates statement detail")
    func sqlBuilderSiblingInjectionFailsClosed() throws {
        let query = SQL {
            Select { SQL.asterisk }
            From { DB.Table("events") }
            SQLableParts(rawParts: [SQLPartOperator.custom("SIBLING")])
        }
        let semantics = try #require(completeSemantics(query.prepareObserving(.psql)))
        #expect(semantics.connectionContext == .unknown)
        #expect(semantics.statement == .unavailable)
    }

    @Test("SQLBuilder evaluates each ordinary expression once and preserves dialect output")
    func sqlBuilderSingleEvaluationAndDialectOutput() throws {
        let custom = StatefulSQLable(parts: [SQLPartOperator.custom("TRUE")])
        let built = SQL { custom }
        #expect(custom.evaluationCount == 1)
        #expect(built.prepare(.psql).plain == "TRUE")

        let declarative = SQL {
            Select { DB.Column("id") }
            From { DB.Table("events") }
            Where { DB.Column("tenant_id") == 7 }
            OrderBy(DB.Column("id"), .desc)
            Limit(4)
            Offset(2)
        }
        let fluent = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(DB.Column("tenant_id") == 7)
            .orderBy(.desc(DB.Column("id")))
            .limit(4)
            .offset(2)
        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let actual = declarative.prepare(dialect)
            let expected = fluent.prepare(dialect)
            #expect(actual.plain == expected.plain)
            #expect(actual.splitted.query == expected.splitted.query)
            #expect(actual.splitted.values.map { String(describing: $0) }
                == expected.splitted.values.map { String(describing: $0) })
        }
        #expect(declarative.prepareObserving(CompositionCustomDialect()).preparationTrace == .unavailable)
    }

    @Test("Incomplete SQL-owned DML candidate exposes no direct statement precision")
    func incompleteDMLCandidateExposesNoDirectStatementPrecision() throws {
        let insert = SQL.insertInto(DB.Table("events"), fields: DB.Column("id"))
        let semantics = try #require(completeSemantics(insert.prepareObserving(.psql)))
        #expect(semantics.preparedBindingCount == 0)
        #expect(semantics.connectionContext == .preserving)
        #expect(semantics.statement == .unavailable)
    }

    @Test("Nested declarative SELECT retains its hidden statement frame")
    func nestedDeclarativeSelectKeepsStatementFrame() throws {
        let nested = From {
            Select { DB.Column("id") }
            From { DB.Table("events") }
            Where { DB.Column("id") == 7 }
        }
        let frames = trustedStatementFrames(in: nested.parts)
        #expect(frames.count == 1)
        guard let payload = frames.first?.preparationSemanticProvenance?.statementPayload else {
            Issue.record("Expected the nested SELECT semantic payload to remain attached to its frame")
            return
        }
        guard case .directSelect = payload.shape else {
            Issue.record("Expected nested SELECT/FROM composition to retain direct relation facts")
            return
        }
        #expect(payload.predicateShape != nil)
    }

    @Test("Where requests retain their one captured predicate snapshot")
    func whereRequestsRetainPredicateSnapshots() throws {
        let predicate: SQLable = DB.Column("id") == 7
        guard let original = predicate as? any _SQLPreparationSemanticCarrier else {
            Issue.record("Expected a canonical predicate carrier")
            return
        }
        let originalId = try #require(original._preparationSemanticSnapshot.references.first?.occurrenceId)

        let directClause = Where(predicate)
        guard case .trusted(let directSnapshot) = directClause.predicateSemanticCapture else {
            Issue.record("Expected direct Where to retain a trusted predicate snapshot")
            return
        }
        #expect(directClause.predicateParts.count == directSnapshot.parts.count)
        #expect(directSnapshot.references.first?.occurrenceId != originalId)

        let builderClause = Where {
            predicate
        }
        guard case .trusted(let builderSnapshot) = builderClause.predicateSemanticCapture else {
            Issue.record("Expected builder Where to retain a trusted predicate snapshot")
            return
        }
        #expect(builderClause.predicateParts.count == builderSnapshot.parts.count)
        #expect(builderSnapshot.references.first?.occurrenceId != originalId)
    }

    @Test("QueryParts with one WHERE retains the trusted SELECT trace")
    func queryPartsSingleWherePreservesDirectSelect() throws {
        let queryParts = QueryParts()
        queryParts.wheres = [DB.Column("id") == 7]
        let query = queryParts.appended(to: SQL.select(DB.Column("id")).from(DB.Table("events")))

        let select = try #require(directSelect(in: query.prepareObserving(.psql)))
        #expect(select.relation.table == "events")
        #expect(select.projection == .columns([column("id")]))
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0])
    }

    @Test("Repeated QueryParts WHERE predicates retain ordered AND equality semantics")
    func queryPartsRepeatedWherePreservesAndSemantics() throws {
        let queryParts = QueryParts()
        queryParts.wheres = [
            DB.Column("id") == 7,
            DB.Column("tenant_id") == 8
        ]
        let query = queryParts.appended(to: SQL.select(DB.Column("id")).from(DB.Table("events")))
        let observed = query.prepareObserving(.psql)
        let select = try #require(directSelect(in: observed))
        let prepared = observed.prepared.splitted

        #expect(equalities(in: select.predicate).map(\.column.column) == ["id", "tenant_id"])
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0, 1])
        #expect(prepared.values.compactMap { $0 as? Int } == [7, 8])
        #expect(prepared.query == #"SELECT "id" FROM "events" WHERE "id" = $1 AND "tenant_id" = $2"#)
    }

    @Test("Repeated QueryParts WHERE stays inside an untrusted statement frame")
    func queryPartsRepeatedWhereKeepsUntrustedRootAndRenderScope() throws {
        let root = SQLStructuralFramePart(
            region: .statement,
            children: [SQLPartOperator.custom("SELECT * FROM events")]
        )
        let queryParts = QueryParts()
        queryParts.wheres = [
            DB.Column("id") == 7,
            DB.Column("tenant_id") == 8
        ]

        let query = queryParts.appended(to: SQLableParts(parts: [root]))
        #expect(query.parts.count == 1)
        let updatedRoot = try #require(query.parts.first as? SQLStructuralFramePart)
        #expect(updatedRoot.region == .statement)
        #expect(updatedRoot.preparationSemanticProvenance == nil)

        let observed = query.scoped(.starPattern).prepareObserving(.duck)
        #expect(observed.preparationTrace == .unavailable)
        #expect(observed.prepared.splitted.query == #"SELECT * FROM events WHERE "id" = $1 AND "tenant_id" = $2"#)
        #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [7, 8])
    }

    @Test("Repeated use of one stored QueryParts predicate gets distinct IDs")
    func queryPartsFreshensRepeatedStoredPredicate() throws {
        let predicate: SQLable = DB.Column("id") == 7
        let queryParts = QueryParts()
        queryParts.wheres = [predicate, predicate]
        let query = queryParts.appended(to: SQL.select(DB.Column("id")).from(DB.Table("events")))

        let ids = statementPredicateIds(in: query)
        #expect(ids.count == 2)
        #expect(Set(ids).count == 2)
        let select = try #require(directSelect(in: query.prepareObserving(.psql)))
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0, 1])
    }

    @Test("QueryParts copy does not freshen until each lowering")
    func queryPartsCopyDefersFresheningUntilLowering() throws {
        let predicate: SQLable = DB.Column("id") == 7
        guard let sourceCarrier = predicate as? any _SQLPreparationSemanticCarrier else {
            Issue.record("Expected a canonical predicate carrier")
            return
        }
        let sourceIds = sourceCarrier._preparationSemanticSnapshot.references.map(\.occurrenceId)
        let original = QueryParts()
        original.wheres = [predicate]
        let copy = original.copy()

        guard let copiedCarrier = copy.wheres.first as? any _SQLPreparationSemanticCarrier else {
            Issue.record("Expected QueryParts.copy to retain the stored carrier")
            return
        }
        #expect(copiedCarrier._preparationSemanticSnapshot.references.map(\.occurrenceId) == sourceIds)

        let originalLoweredIds = trackedOccurrenceIds(in: original.buildQuery().parts)
        let copiedLoweredIds = trackedOccurrenceIds(in: copy.buildQuery().parts)
        #expect(originalLoweredIds.count == 1)
        #expect(copiedLoweredIds.count == 1)
        #expect(originalLoweredIds != sourceIds)
        #expect(copiedLoweredIds != sourceIds)
        #expect(originalLoweredIds != copiedLoweredIds)
    }

    @Test("Raw QueryParts WHERE makes predicate semantics unavailable")
    func rawQueryPartsWhereFailsClosed() throws {
        let queryParts = QueryParts()
        queryParts.wheres = [SQLableParts(rawParts: [SQLPartOperator("TRUE")])]
        let query = queryParts.appended(to: SQL.select(DB.Column("id")).from(DB.Table("events")))
        let semantics = try #require(completeSemantics(query.prepareObserving(.psql)))

        #expect(semantics.connectionContext == .unknown)
        guard case .directSelect(let select) = semantics.statement else {
            Issue.record("Expected a direct SELECT trace")
            return
        }
        #expect(select.predicate == .unavailable)
    }

    @Test("Duck QueryParts WHERE preserves SQL and bind order")
    func duckQueryPartsWherePreservesSQLAndBindOrder() {
        let queryParts = QueryParts()
        queryParts.wheres = [
            DB.Column("id") == 7,
            DB.Column("tenant_id") == 8
        ]
        let query = queryParts.appended(to: SQL.select(DB.Column("id")).from(DB.Table("events")))
        let prepared = query.prepare(.duck).splitted

        #expect(prepared.query == #"SELECT "id" FROM "events" WHERE "id" = $1 AND "tenant_id" = $2"#)
        #expect(prepared.values.compactMap { $0 as? Int } == [7, 8])
    }

    @Test("Other QueryParts clauses retain historical SQL and fail closed")
    func otherQueryPartsClausesKeepHistoricalOutput() {
        let queryParts = QueryParts()
        queryParts.groupBy = [DB.Column("category")]
        queryParts.havings = [Fn.count(DB.Column("id")) > 1]
        queryParts.orderBy = [OrderByItem.desc(DB.Column("id"))]
        queryParts.limit = 4
        queryParts.offset = 2
        let base = SQL.select(DB.Column("id")).from(DB.Table("events"))

        var historicalFragment: SQLable = SQL
        historicalFragment = historicalFragment.groupBy(queryParts.groupBy)
        historicalFragment = historicalFragment.having(queryParts.havings[0])
        historicalFragment = historicalFragment.orderBy(queryParts.orderBy)
        historicalFragment = historicalFragment.limit(queryParts.limit!)
        historicalFragment = historicalFragment.offset(queryParts.offset!)
        let historical = _SQLStructuralComposition.appendStatementContents(
            from: historicalFragment,
            to: base
        )
        let actual = queryParts.appended(to: base)

        for dialect in [SQLDialect.psql, .mysql, .duck] {
            #expect(actual.prepare(dialect).plain == historical.prepare(dialect).plain)
            #expect(actual.prepare(dialect).splitted.query == historical.prepare(dialect).splitted.query)
            #expect(actual.prepare(dialect).splitted.values.map { String(describing: $0) }
                == historical.prepare(dialect).splitted.values.map { String(describing: $0) })
            #expect(actual.prepareObserving(dialect).preparationTrace == .unavailable)
        }
    }

    @Test("Built-in dialect traces remain supported and custom dialects fail closed")
    func builtInAndCustomDialectTraceBehavior() throws {
        let queryParts = QueryParts()
        queryParts.wheres = [DB.Column("id") == 7]
        let query = queryParts.appended(to: SQL.select(DB.Column("id")).from(DB.Table("events")))

        for dialect in [SQLDialect.psql, .mysql, .duck] {
            guard case .complete(let semantics) = query.prepareObserving(dialect).preparationTrace else {
                Issue.record("Expected built-in dialect semantic support")
                continue
            }
            guard case .directSelect(let select) = semantics.statement else {
                Issue.record("Expected a direct SELECT trace")
                continue
            }
            #expect(select.predicate == .andEqualities(SQLPreparationEqualityConjunction(
                equalities: [SQLPreparationEquality(column: column("id"), bindingIndex: 0)],
                hasUnrepresentedEqualities: false
            )))
        }

        #expect(query.prepareObserving(CompositionCustomDialect()).preparationTrace == .unavailable)
    }

    @Test("Direct-column ORDER BY preserves the complete SELECT trace")
    func directColumnOrderByPreservesSelect() throws {
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(DB.Column("tenant_id") == 7)
            .orderBy(.asc(DB.Column("id"), nulls: .last))
        let observed = query.prepareObserving(.psql)
        let select = try #require(directSelect(in: observed))

        #expect(select.relation.table == "events")
        #expect(select.projection == .columns([column("id")]))
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0])
        #expect(observed.prepared.splitted.query == #"SELECT "id" FROM "events" WHERE "tenant_id" = $1 ORDER BY "id" ASC NULLS LAST"#)
    }

    @Test("Multiple direct-column ORDER BY items preserve SELECT facts")
    func multipleDirectColumnOrderItemsPreserveSelect() throws {
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .orderBy([
                .asc(DB.Column("tenant_id")),
                .desc(DB.Column("id"), nulls: .first)
            ])
        let observed = query.prepareObserving(.psql)
        let select = try #require(directSelect(in: observed))

        #expect(select.projection == .columns([column("id")]))
        #expect(select.predicate == .none)
        #expect(observed.prepared.splitted.query == #"SELECT "id" FROM "events" ORDER BY "tenant_id" ASC, "id" DESC NULLS FIRST"#)
    }

    @Test("Raw ORDER BY expression renders unchanged and fails closed")
    func rawOrderByExpressionFailsClosed() throws {
        let rawOrder = SQLableParts(rawParts: [SQLPartOperator("random()")])
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .orderBy(rawOrder)
        let observed = query.prepareObserving(.psql)
        let semantics = try #require(completeSemantics(observed))

        #expect(observed.prepared.splitted.query == #"SELECT "id" FROM "events" ORDER BY random()"#)
        #expect(semantics.connectionContext == .unknown)
        #expect(semantics.statement == .unavailable)
    }

    @Test("One safe LIMIT bind preserves SELECT facts and contributes a bind")
    func safeLimitBindPreservesSelectAndCountsBind() throws {
        let base = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(DB.Column("tenant_id") == 7)
        let before = try #require(completeSemantics(base.prepareObserving(.psql)))
        let query = base.limit(4)
        let observed = query.prepareObserving(.psql)
        let after = try #require(completeSemantics(observed))

        #expect(before.preparedBindingCount == 1)
        #expect(after.preparedBindingCount == 2)
        guard case .directSelect(let select) = after.statement else {
            Issue.record("Expected LIMIT to preserve direct SELECT facts")
            return
        }
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0])
        #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [7, 4])
    }

    @Test("Safe OFFSET bind preserves SELECT facts and WHERE bind order")
    func safeOffsetBindPreservesSelectAndBindOrder() throws {
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(DB.Column("tenant_id") == 7)
            .offset(9)
        let observed = query.prepareObserving(.psql)
        let semantics = try #require(completeSemantics(observed))

        #expect(semantics.preparedBindingCount == 2)
        guard case .directSelect(let select) = semantics.statement else {
            Issue.record("Expected OFFSET to preserve direct SELECT facts")
            return
        }
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0])
        #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [7, 9])
    }

    @Test("Safe LIMIT and OFFSET preserve facts with exact sibling bind count")
    func safeLimitAndOffsetPreserveSelectWithBindCount() throws {
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(DB.Column("tenant_id") == 7)
            .limit(4)
            .offset(2)
        let observed = query.prepareObserving(.psql)
        let semantics = try #require(completeSemantics(observed))

        #expect(semantics.preparedBindingCount == observed.prepared.splitted.values.count)
        #expect(semantics.preparedBindingCount == 3)
        guard case .directSelect(let select) = semantics.statement else {
            Issue.record("Expected LIMIT and OFFSET to preserve direct SELECT facts")
            return
        }
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0])
        #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [7, 4, 2])
    }

    @Test("Safe percentage LIMIT preserves facts and exact DuckDB output")
    func safeLimitPercentPreservesSelect() throws {
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .limit(percent: 25)
        let observed = query.prepareObserving(.duck)
        let semantics = try #require(completeSemantics(observed))

        #expect(observed.prepared.plain == #"SELECT "id" FROM "events" LIMIT 25%"#)
        #expect(observed.prepared.splitted.query == #"SELECT "id" FROM "events" LIMIT $1%"#)
        #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [25])
        #expect(semantics.preparedBindingCount == 1)
        guard case .directSelect = semantics.statement else {
            Issue.record("Expected percentage LIMIT to preserve the direct SELECT trace")
            return
        }
    }

    @Test("Multi-part LIMIT and OFFSET payloads fail closed")
    func multipartLimitAndOffsetFailClosed() throws {
        let multipart = SQLableParts(rawParts: [
            SQLPartUnsafeValue(4),
            SQLPartOperator.space,
            SQLPartOperator("+"),
            SQLPartOperator.space,
            SQLPartUnsafeValue(1)
        ])
        let base = SQL.select(DB.Column("id")).from(DB.Table("events"))

        for query in [base.limit(multipart), base.offset(multipart)] {
            let observed = query.prepareObserving(.psql)
            let semantics = try #require(completeSemantics(observed))
            #expect(semantics.connectionContext == .unknown)
            #expect(semantics.statement == .unavailable)
            #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [4, 1])
        }
    }

    @Test("QueryParts safe ORDER BY, LIMIT and OFFSET preserve WHERE provenance")
    func queryPartsSafeClausesPreserveWhereTrace() throws {
        let queryParts = QueryParts()
        queryParts.wheres = [DB.Column("tenant_id") == 7]
        queryParts.orderBy = [.desc(DB.Column("id"))]
        queryParts.limit = 4
        queryParts.offset = 2
        let query = queryParts.appended(
            to: SQL.select(DB.Column("id")).from(DB.Table("events"))
        )
        let observed = query.prepareObserving(.psql)
        let semantics = try #require(completeSemantics(observed))

        #expect(semantics.preparedBindingCount == 3)
        #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [7, 4, 2])
        guard case .directSelect(let select) = semantics.statement else {
            Issue.record("Expected QueryParts safe clauses to retain direct SELECT facts")
            return
        }
        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0])
        #expect(observed.prepared.splitted.query == #"SELECT "id" FROM "events" WHERE "tenant_id" = $1 ORDER BY "id" DESC LIMIT $2 OFFSET $3"#)
    }

    @Test("Unsafe QueryParts ORDER BY keeps SQL and fails closed")
    func queryPartsRawOrderByFailsClosedWithoutChangingSQL() throws {
        let queryParts = QueryParts()
        queryParts.orderBy = [
            .desc(SQLableParts(rawParts: [SQLPartOperator("random()")]))
        ]
        let query = queryParts.appended(
            to: SQL.select(DB.Column("id")).from(DB.Table("events"))
        )
        let observed = query.prepareObserving(.psql)
        let semantics = try #require(completeSemantics(observed))

        #expect(observed.prepared.splitted.query == #"SELECT "id" FROM "events" ORDER BY random() DESC"#)
        #expect(semantics.connectionContext == .unknown)
        #expect(semantics.statement == .unavailable)
    }

    @Test("Later LIMIT and OFFSET binds leave WHERE binding indices exact")
    func laterLimitOffsetBindsLeavePredicateIndicesExact() throws {
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(DB.Column("tenant_id") == 7 && DB.Column("region_id") == 8)
            .limit(4)
            .offset(2)
        let observed = query.prepareObserving(.psql)
        let select = try #require(directSelect(in: observed))

        #expect(equalities(in: select.predicate).map(\.bindingIndex) == [0, 1])
        #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [7, 8, 4, 2])
    }

    @Test("Safe clause SQL and bind order match PostgreSQL, MySQL and Duck")
    func safeClauseDialectParity() throws {
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .where(DB.Column("tenant_id") == 7)
            .orderBy(.desc(DB.Column("id")))
            .limit(4)
            .offset(2)
        let expectedQueries: [(SQLDialect, String)] = [
            (.psql, #"SELECT "id" FROM "events" WHERE "tenant_id" = $1 ORDER BY "id" DESC LIMIT $2 OFFSET $3"#),
            (.mysql, "SELECT id FROM events WHERE tenant_id = ? ORDER BY id DESC LIMIT ? OFFSET ?"),
            (.duck, #"SELECT "id" FROM "events" WHERE "tenant_id" = $1 ORDER BY "id" DESC LIMIT $2 OFFSET $3"#)
        ]

        for (dialect, expectedQuery) in expectedQueries {
            let observed = query.prepareObserving(dialect)
            #expect(observed.prepared.splitted.query == expectedQuery)
            #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [7, 4, 2])
            #expect(observed.preparationTrace != .unavailable)
        }

        #expect(query.prepareObserving(CompositionCustomDialect()).preparationTrace == .unavailable)
    }

    @Test("Stateful ORDER BY, LIMIT and OFFSET inputs are captured once")
    func statefulOrderLimitOffsetInputsCapturedOnce() throws {
        let order = StatefulSQLable(parts: [
            SQLPartKeyPath(table: "events", paths: ["id"])
        ])
        let limit = StatefulSQLable(parts: [SQLPartUnsafeValue(4)])
        let offset = StatefulSQLable(parts: [SQLPartUnsafeValue(2)])
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("events"))
            .orderBy(.asc(order))
            .limit(limit)
            .offset(offset)
        let observed = query.prepareObserving(.psql)

        #expect(order.evaluationCount == 1)
        #expect(limit.evaluationCount == 1)
        #expect(offset.evaluationCount == 1)
        #expect(observed.prepared.splitted.values.compactMap { $0 as? Int } == [4, 2])
        _ = try #require(directSelect(in: observed))
    }

    private func predicateComponents(
        @PredicateBuilder _ body: () -> PredicateBuilder.Components
    ) -> PredicateBuilder.Components {
        body()
    }

    private func completeSemantics(_ observed: SQLObservedPrepared) -> SQLPreparationSemantics? {
        guard case .complete(let semantics) = observed.preparationTrace else {
            Issue.record("Expected complete preparation semantics")
            return nil
        }
        return semantics
    }

    private func directSelect(in observed: SQLObservedPrepared) -> SQLPreparationSelectTrace? {
        guard let semantics = completeSemantics(observed),
              case .directSelect(let select) = semantics.statement else {
            Issue.record("Expected a direct SELECT trace")
            return nil
        }
        return select
    }

    private func equalities(
        in predicate: SQLPreparationPredicateTrace
    ) -> [SQLPreparationEquality] {
        guard case .andEqualities(let conjunction) = predicate else {
            Issue.record("Expected trusted AND equality semantics")
            return []
        }
        #expect(!conjunction.hasUnrepresentedEqualities)
        return conjunction.equalities
    }

    private func column(_ name: String) -> SQLPreparationColumnReference {
        SQLPreparationColumnReference(
            catalog: nil,
            schema: nil,
            table: nil,
            column: name
        )
    }

    private func statementPredicateIds(in query: SQLable) -> [SQLPreparationOccurrenceId] {
        guard let snapshot = _SQLPreparationSemanticInstantiation.trustedTopLevelSnapshot(in: query.parts),
              let predicateShape = snapshot.provenance.statementPayload?.predicateShape else {
            Issue.record("Expected a trusted statement predicate shape")
            return []
        }
        return predicateShape.trackedReferences.map(\.occurrenceId)
    }

    private func trackedOccurrenceIds(in parts: [SQLPart]) -> [SQLPreparationOccurrenceId] {
        parts.flatMap { part in
            if let value = part as? SQLPartUnsafeValue,
               let occurrenceId = value.preparationOccurrenceId {
                return [occurrenceId]
            }
            guard let frame = part as? SQLStructuralFramePart else {
                return []
            }
            return trackedOccurrenceIds(in: frame.children)
        }
    }

    private func trustedStatementFrames(in parts: [SQLPart]) -> [SQLStructuralFramePart] {
        parts.flatMap { part -> [SQLStructuralFramePart] in
            guard let frame = part as? SQLStructuralFramePart else { return [] }
            let own = frame.preparationSemanticProvenance?.statementPayload == nil ? [] : [frame]
            return own + trustedStatementFrames(in: frame.children)
        }
    }
}

private final class CompositionCustomDialect: SQLDialect {}

private final class StatefulSQLable: SQLable {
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

private struct SQLBuilderLookalikeTable: SQLable {
    var parts: [SQLPart] { [SQLPartTable("events")] }
}
