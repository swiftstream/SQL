import Foundation
import Testing
@testable import SQL

@Suite("Preparation semantic fluent INSERT")
struct PreparationSemanticDMLTests {
    @Test("One explicit VALUES row reports its target columns and exact binds")
    func directInsertReportsExactBindings() throws {
        let query = SQL.insertInto(DB.Table("events"), fields: "id", "name")
            .values
            .values(7, "seven")

        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let prepared = query.prepare(dialect)
            let observed = query.prepareObserving(dialect)
            let observedUnsafe = query.prepareObservingUnsafeValues(dialect)
            #expect(observed.prepared.plain == prepared.plain)
            #expect(observed.prepared.splitted.query == prepared.splitted.query)
            #expect(observed.prepared.splitted.values.map { String(describing: $0) }
                == prepared.splitted.values.map { String(describing: $0) })
            guard case .complete(let observedUnsafeOccurrences) = observed.unsafeValueTrace,
                  case .complete(let legacyUnsafeOccurrences) = observedUnsafe.unsafeValueTrace else {
                Issue.record("Expected complete unsafe-value traces for the direct INSERT")
                return
            }
            let expectedDispositions: [SQLUnsafeValueOccurrence.Disposition] = [
                .bound(index: 0),
                .bound(index: 1)
            ]
            #expect(observedUnsafeOccurrences.count == 2)
            #expect(legacyUnsafeOccurrences.count == 2)
            #expect(observedUnsafeOccurrences.map(\.disposition) == expectedDispositions)
            #expect(legacyUnsafeOccurrences.map(\.disposition) == expectedDispositions)
            #expect(observedUnsafeOccurrences.map { String(describing: $0.value) } == ["7", "seven"])
            #expect(legacyUnsafeOccurrences.map { String(describing: $0.value) } == ["7", "seven"])
            let insert = try #require(directInsert(in: observed))
            guard case .complete(let semantics) = observed.preparationTrace else {
                Issue.record("Expected complete INSERT semantics")
                return
            }
            #expect(semantics.connectionContext == .preserving)
            #expect(insert.relation.table == "events")
            #expect(insert.values.map(\.column.column) == ["id", "name"])
            #expect(insert.values.map(\.bindingIndex) == [0, 1])
        }
    }

    @Test("Qualified target relation and emitted field spelling are preserved")
    func qualifiedTargetAndFields() throws {
        let query = SQL.insertInto(
            DB.Schema("public").table("events"),
            fields: DB.Table("source").column("id")
        )
        .values
        .values(9)

        let insert = try #require(directInsert(in: query.prepareObserving(.psql)))
        #expect(insert.relation.schema == "public")
        #expect(insert.relation.table == "events")
        #expect(insert.values.map(\.column) == [SQLPreparationColumnReference(
            catalog: nil,
            schema: nil,
            table: nil,
            column: "id"
        )])
    }

    @Test("Safe non-bind values keep nil without shifting later exact indices")
    func safeSiblingDoesNotShiftIndices() throws {
        let query = SQL.insertInto(DB.Table("events"), fields: "first", "literal", "last")
            .values
            .values([
                1,
                SQLableParts(parts: SQLPartSafeValue("fixed")),
                2
            ])

        let observed = query.prepareObserving(.psql)
        let insert = try #require(directInsert(in: observed))
        #expect(insert.values.map(\.bindingIndex) == [0, nil, 1])
        #expect(observed.prepared.splitted.values.count == 2)
    }

    @Test("Implicit fields, mismatched cardinality, and multiple rows stay unavailable")
    func incompleteInsertShapesStayUnavailable() {
        let implicit = SQL.insertInto(DB.Table("events"))
            .values
            .values(1)
        let mismatch = SQL.insertInto(DB.Table("events"), fields: "id", "name")
            .values
            .values(1)
        let multipleRows = SQL.insertInto(DB.Table("events"), fields: "id")
            .values
            .values(array: [[1], [2]])
        let insertSelect = SQL.insertInto(DB.Table("events"), fields: "id")
            .select(1)
            .from(DB.Table("source"))

        #expect(!hasDirectInsert(implicit.prepareObserving(.psql)))
        #expect(!hasDirectInsert(mismatch.prepareObserving(.psql)))
        #expect(!hasDirectInsert(multipleRows.prepareObserving(.psql)))
        #expect(!hasDirectInsert(insertSelect.prepareObserving(.psql)))
    }

    @Test("VALUES without the SQL-owned keyword and raw INSERT composition stay unavailable")
    func untrustedInsertRoutesStayUnavailable() {
        let candidate = SQL.insertInto(DB.Table("events"), fields: "id", "name")
        let directCall = candidate.values([1, 2])
        let manual = SQL.insert.into[table: DB.Table("events")]
            .fields("id", "name")
            .values
            .values(1, 2)
        let conflict = SQL.insertInto(DB.Table("events"), fields: "id")
            .values
            .values(1)
            .conflict

        #expect(!hasDirectInsert(directCall.prepareObserving(.psql)))
        #expect(!hasDirectInsert(manual.prepareObserving(.psql)))
        #expect(!hasDirectInsert(conflict.prepareObserving(.psql)))
        #expect(!hasDirectInsert(SQL.insertInto(DB.Table("events"), fields: "id")
            .values
            .values(1)
            .prepareObserving(DMLCustomDialect())))
    }

    @Test("INSERT OR IGNORE and OR REPLACE never expose direct INSERT precision")
    func insertModifiersStayUnavailable() {
        let ignore = SQL.insert.or.ignore.into[table: DB.Table("events")]
            .fields("id")
            .values
            .values(1)
        let replace = SQL.insert.or.replace.into[table: DB.Table("events")]
            .fields("id")
            .values
            .values(2)

        #expect(!hasDirectInsert(ignore.prepareObserving(.duck)))
        #expect(!hasDirectInsert(replace.prepareObserving(.duck)))
    }

    @Test("DML handle remapping fails closed for a missing tracked occurrence")
    func missingDMLHandleOccurrenceFailsClosed() {
        let missingId = SQLPreparationOccurrenceId()
        let relation = SQLPreparationRelationReference(
            catalog: nil,
            schema: nil,
            table: "events"
        )
        let column = SQLPreparationColumnReference(
            catalog: nil,
            schema: nil,
            table: nil,
            column: "id"
        )
        let payload = _SQLPreparationStatementPayload(
            connectionContext: .preserving,
            shape: .directInsert(
                relation: relation,
                values: [_SQLPreparationDMLBinding(column: column, occurrenceId: missingId)]
            )
        )
        let provenance = _SQLPreparationSemanticProvenance(
            statementPayload: payload,
            references: []
        )
        let snapshot = _SQLPreparationSemanticSnapshot(
            parts: [SQLStructuralFramePart(
                region: .statement,
                preparationSemanticProvenance: provenance
            )],
            provenance: provenance
        )

        guard case .unavailable = _SQLPreparationSemanticInstantiation
            .instantiateForSemanticEmbedding(snapshot) else {
            Issue.record("Expected a missing DML occurrence handle to fail closed")
            return
        }
    }

    @Test("Duplicate tracked DML occurrences fail closed")
    func duplicateDMLOccurrenceFailsClosed() {
        let tracked = SQLPartUnsafeValue(3).trackedForPreparationSemantics()
        let relation = SQLPreparationRelationReference(
            catalog: nil,
            schema: nil,
            table: "events"
        )
        let column = SQLPreparationColumnReference(
            catalog: nil,
            schema: nil,
            table: nil,
            column: "id"
        )
        let provenance = _SQLPreparationSemanticProvenance(
            statementPayload: _SQLPreparationStatementPayload(
                connectionContext: .preserving,
                shape: .directInsert(
                    relation: relation,
                    values: [_SQLPreparationDMLBinding(
                        column: column,
                        occurrenceId: tracked.occurrenceId
                    )]
                )
            ),
            references: [_SQLPreparationSemanticReference(
                occurrenceId: tracked.occurrenceId
            )]
        )
        let snapshot = _SQLPreparationSemanticSnapshot(
            parts: [SQLStructuralFramePart(
                region: .statement,
                children: [tracked.part, tracked.part],
                preparationSemanticProvenance: provenance
            )],
            provenance: provenance
        )

        guard case .unavailable = _SQLPreparationSemanticInstantiation
            .instantiateForSemanticEmbedding(snapshot) else {
            Issue.record("Expected duplicate tracked DML occurrences to fail closed")
            return
        }
    }

    @Test("Reused fluent INSERT snapshots freshen tracked values centrally")
    func reusedInsertSnapshotFreshensOccurrences() throws {
        let query = SQL.insertInto(DB.Table("events"), fields: "id")
            .values
            .values(12)
        let original = try #require(trackedOccurrenceIds(in: query.parts).first)

        guard case .trusted(let embedded) = _SQLPreparationSemanticInstantiation
            .captureForSemanticEmbedding(query) else {
            Issue.record("Expected the SQL-owned INSERT snapshot to remain trusted")
            return
        }
        let fresh = try #require(trackedOccurrenceIds(in: embedded.parts).first)
        #expect(fresh != original)
        #expect(query.prepare(.psql).plain == SQLableParts(rawParts: embedded.parts).prepare(.psql).plain)
    }

    // MARK: - Task 02: declarative Insert / Row sidecar / SQLBuilder parity

    @Test("One-row declarative Insert matches the equivalent fluent directInsert semantics")
    func declarativeInsertMatchesFluentDirectInsertSemantics() throws {
        let declarative = Insert(DB.Table("events")) {
            Columns { "id"; "name" }
            Values { Row(7, "seven") }
        }
        let fluent = SQL.insertInto(DB.Table("events"), fields: "id", "name")
            .values
            .values(7, "seven")

        let declarativeObserved = declarative.prepareObserving(.psql)
        let fluentObserved = fluent.prepareObserving(.psql)
        let declarativeTrace = try #require(directInsert(in: declarativeObserved))
        let fluentTrace = try #require(directInsert(in: fluentObserved))

        #expect(declarativeTrace == fluentTrace)
        #expect(declarativeObserved.preparationTrace == fluentObserved.preparationTrace)
        #expect(declarativeTrace.relation.table == "events")
        #expect(declarativeTrace.values.map(\.column.column) == ["id", "name"])
        #expect(declarativeTrace.values.map(\.bindingIndex) == [0, 1])
        #expect(declarative.prepare(.psql).plain == fluent.prepare(.psql).plain)
        #expect(declarative.prepare(.psql).splitted.query == fluent.prepare(.psql).splitted.query)
        #expect(
            declarativeObserved.prepared.splitted.values.map { String(describing: $0) }
                == fluentObserved.prepared.splitted.values.map { String(describing: $0) }
        )
    }

    @Test("SQL { Insert(...) } keeps the standalone directInsert semantics")
    func sqlBuilderRootedInsertPreservesDirectInsertSemantics() throws {
        let standalone = Insert(DB.Table("events")) {
            Columns { "id" }
            Values { Row(11) }
        }
        let rooted = SQL {
            Insert(DB.Table("events")) {
                Columns { "id" }
                Values { Row(11) }
            }
        }

        #expect(rooted.prepareObserving(.psql).preparationTrace == standalone.prepareObserving(.psql).preparationTrace)
        let rootedTrace = try #require(directInsert(in: rooted.prepareObserving(.psql)))
        #expect(rootedTrace.relation.table == "events")
        #expect(rootedTrace.values.map(\.bindingIndex) == [0])
        #expect(rooted.prepare(.psql).plain == standalone.prepare(.psql).plain)
        #expect(rooted.prepare(.psql).splitted.query == standalone.prepare(.psql).splitted.query)
    }

    @Test("Helpers and existentials keep the dynamic Insert carrier trusted")
    func dynamicExistentialPreservesTrustedInsertCarrier() throws {
        func makeDynamicInsert() -> any SQLable {
            Insert(DB.Table("events")) {
                Columns { "id" }
                Values { Row(5) }
            }
        }
        let dynamic: any SQLable = makeDynamicInsert()

        let observed = dynamic.prepareObserving(.psql)
        let insert = try #require(directInsert(in: observed))
        #expect(insert.relation.table == "events")
        #expect(insert.values.map(\.bindingIndex) == [0])

        guard case .trusted(let captured) = _SQLPreparationSemanticInstantiation
            .captureForSemanticEmbedding(dynamic) else {
            Issue.record("Expected the existential Insert to stay a trusted carrier")
            return
        }
        guard let payload = captured.provenance.statementPayload,
              case .directInsert = payload.shape else {
            Issue.record("Expected the captured existential to keep direct INSERT semantics")
            return
        }
        #expect(dynamic.prepare(.psql).plain == #"INSERT INTO "events" ("id") VALUES (5)"#)
    }

    @Test("Declarative Insert SQL bytes and binds stay unchanged on psql, mysql, and duck")
    func declarativeInsertSQLBytesAndBindsUnchangedAcrossDialects() {
        let insert = Insert(DB.Table("events")) {
            Columns { "id"; "name" }
            Values { Row(7, "seven") }
        }

        #expect(insert.prepare(.psql).plain == #"INSERT INTO "events" ("id", "name") VALUES (7, 'seven')"#)
        #expect(insert.prepare(.psql).splitted.query == #"INSERT INTO "events" ("id", "name") VALUES ($1, $2)"#)
        #expect(insert.prepare(.psql).splitted.values.map { String(describing: $0) } == ["7", "seven"])

        #expect(insert.prepare(.mysql).plain == "INSERT INTO events (id, name) VALUES ROW(7, 'seven')")
        #expect(insert.prepare(.mysql).splitted.query == "INSERT INTO events (id, name) VALUES ROW(?, ?)")
        #expect(insert.prepare(.mysql).splitted.values.map { String(describing: $0) } == ["7", "seven"])

        #expect(insert.prepare(.duck).plain == #"INSERT INTO "events" ("id", "name") VALUES (7, 'seven')"#)
        #expect(insert.prepare(.duck).splitted.query == #"INSERT INTO "events" ("id", "name") VALUES ($1, $2)"#)
        #expect(insert.prepare(.duck).splitted.values.map { String(describing: $0) } == ["7", "seven"])
    }

    @Test("Declarative DEFAULT fields keep nil target binding without consuming a slot")
    func defaultFieldKeepsNilBindingWithoutConsumingSlot() throws {
        let insert = Insert(DB.Table("events")) {
            Columns { "id"; "name" }
            Values { Row(1, Default()) }
        }

        let observed = insert.prepareObserving(.psql)
        let insertTrace = try #require(directInsert(in: observed))
        #expect(insertTrace.values.map(\.column.column) == ["id", "name"])
        #expect(insertTrace.values.map(\.bindingIndex) == [0, nil])
        #expect(observed.prepared.splitted.values.count == 1)
        #expect(observed.prepared.plain == #"INSERT INTO "events" ("id", "name") VALUES (1, DEFAULT)"#)
        #expect(observed.prepared.splitted.query == #"INSERT INTO "events" ("id", "name") VALUES ($1, DEFAULT)"#)
    }

    @Test("Supported safe non-bind atoms keep nil target binding")
    func safeNonBindAtomKeepsNilBinding() throws {
        let insert = Insert(DB.Table("events")) {
            Columns { "first"; "literal"; "last" }
            Values { Row(1, SQLableParts(parts: SQLPartSafeValue("fixed")), 2) }
        }

        let observed = insert.prepareObserving(.psql)
        let insertTrace = try #require(directInsert(in: observed))
        #expect(insertTrace.values.map(\.bindingIndex) == [0, nil, 1])
        #expect(observed.prepared.splitted.values.count == 2)
        #expect(observed.prepared.plain == #"INSERT INTO "events" ("first", "literal", "last") VALUES (1, 'fixed', 2)"#)
    }

    @Test(
        "Canonical predicate field keeps nil target binding while its nested bind stays accounted"
    )
    func canonicalPredicateFieldKeepsNilBindingWhileNestedBindStaysAccounted() throws {
        let insert = Insert(DB.Table("events")) {
            Columns { "predicate_value"; "payload" }
            Values { Row(DB.Column("gate") == 7, 42) }
        }

        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let observed = insert.prepareObserving(dialect)
            let insertTrace = try #require(directInsert(in: observed))
            #expect(insertTrace.values.map(\.column.column) == ["predicate_value", "payload"])
            #expect(insertTrace.values.map(\.bindingIndex) == [nil, 1])
            guard case .complete(let occurrences) = observed.unsafeValueTrace else {
                Issue.record("Expected complete unsafe-value traces for the predicate INSERT")
                return
            }
            #expect(occurrences.map(\.disposition) == [.bound(index: 0), .bound(index: 1)])
            #expect(occurrences.map { String(describing: $0.value) } == ["7", "42"])
        }

        #expect(insert.prepare(.psql).plain == #"INSERT INTO "events" ("predicate_value", "payload") VALUES ("gate" = 7, 42)"#)
        #expect(insert.prepare(.psql).splitted.query == #"INSERT INTO "events" ("predicate_value", "payload") VALUES ("gate" = $1, $2)"#)
        #expect(insert.prepare(.mysql).plain == "INSERT INTO events (predicate_value, payload) VALUES ROW(gate = 7, 42)")
        #expect(insert.prepare(.mysql).splitted.query == "INSERT INTO events (predicate_value, payload) VALUES ROW(gate = ?, ?)")
        #expect(insert.prepare(.duck).plain == #"INSERT INTO "events" ("predicate_value", "payload") VALUES ("gate" = 7, 42)"#)
    }

    @Test("Custom and raw RowField lookalikes never gain directInsert precision")
    func customRowFieldLookalikeStaysUntrusted() {
        let trusted = Insert(DB.Table("events")) {
            Columns { "predicate_value"; "payload" }
            Values { Row(DB.Column("gate") == 7, 42) }
        }
        let lookalikeParts: [SQLPart] = [
            SQLPartKeyPath(paths: ["gate"]),
            SQLPartOperator.space,
            SQLPartOperator.equal,
            SQLPartOperator.space,
            SQLPartUnsafeValue(7)
        ]
        let custom = Insert(DB.Table("events")) {
            Columns { "predicate_value"; "payload" }
            Values { Row(DMLPredicateLookalikeField(parts: lookalikeParts), 42) }
        }
        let raw = Insert(DB.Table("events")) {
            Columns { "predicate_value"; "payload" }
            Values { Row(SQLableParts(rawParts: lookalikeParts), 42) }
        }

        for candidate in [custom, raw] {
            #expect(candidate.prepare(.psql).plain == trusted.prepare(.psql).plain)
            #expect(candidate.prepare(.psql).splitted.query == trusted.prepare(.psql).splitted.query)
            #expect(!hasDirectInsert(candidate.prepareObserving(.psql)))
        }
    }

    @Test("Multi-row declarative Insert stays render-compatible without directInsert")
    func multiRowInsertStaysRenderCompatibleWithoutPrecision() {
        let insert = Insert(DB.Table("events")) {
            Columns { "id" }
            Values { Row(1); Row(2) }
        }

        #expect(insert.prepare(.psql).plain == #"INSERT INTO "events" ("id") VALUES (1), (2)"#)
        #expect(insert.prepare(.psql).splitted.query == #"INSERT INTO "events" ("id") VALUES ($1), ($2)"#)
        #expect(insert.prepare(.mysql).plain == "INSERT INTO events (id) VALUES ROW(1), ROW(2)")
        #expect(!hasDirectInsert(insert.prepareObserving(.psql)))
    }

    @Test("Extra row fields beyond the column count stay unavailable without directInsert")
    func extraFieldsBeyondColumnsStaysUnavailableWithoutPrecision() {
        let extra = Insert(DB.Table("events")) {
            Columns { "a"; "b"; "c" }
            Values { Row(1, 2, 3, 4) }
        }

        #expect(extra.prepare(.psql).plain == #"INSERT INTO "events" ("a", "b", "c") VALUES (1, 2, 3, 4)"#)
        #expect(extra.prepare(.psql).splitted.query == #"INSERT INTO "events" ("a", "b", "c") VALUES ($1, $2, $3, $4)"#)
        #expect(extra.prepare(.duck).plain == #"INSERT INTO "events" ("a", "b", "c") VALUES (1, 2, 3, 4)"#)
        #expect(!hasDirectInsert(extra.prepareObserving(.psql)))
        #expect(!hasDirectInsert(extra.prepareObserving(.mysql)))
        #expect(!hasDirectInsert(extra.prepareObserving(.duck)))
    }

    @Test("Values-only declarative Insert stays render-compatible without directInsert")
    func valuesOnlyInsertStaysRenderCompatibleWithoutPrecision() {
        let insert = Insert(DB.Table("events")) {
            Values { Row(1) }
        }

        #expect(insert.prepare(.psql).plain == #"INSERT INTO "events" VALUES (1)"#)
        #expect(insert.prepare(.mysql).plain == "INSERT INTO events VALUES ROW(1)")
        #expect(!hasDirectInsert(insert.prepareObserving(.psql)))
    }

    @Test("Columns-only declarative Insert stays render-compatible without directInsert")
    func columnsOnlyInsertStaysRenderCompatibleWithoutPrecision() {
        let insert = Insert(DB.Table("events")) {
            Columns { "id" }
        }

        #expect(insert.prepare(.psql).plain == #"INSERT INTO "events" ("id")"#)
        #expect(insert.prepare(.mysql).plain == "INSERT INTO events (id)")
        #expect(!hasDirectInsert(insert.prepareObserving(.psql)))
    }

    @Test("Values-before-Columns ordering stays render-compatible without directInsert")
    func reorderedInsertBodyStaysRenderCompatibleWithoutPrecision() {
        let reordered = Insert(DB.Table("events")) {
            Values { Row(1, "x") }
            Columns { "id"; "name" }
        }

        #expect(reordered.prepare(.psql).plain == #"INSERT INTO "events" VALUES (1, 'x') ("id", "name")"#)
        #expect(reordered.prepare(.psql).splitted.query == #"INSERT INTO "events" VALUES ($1, $2) ("id", "name")"#)
        #expect(reordered.prepare(.duck).plain == #"INSERT INTO "events" VALUES (1, 'x') ("id", "name")"#)
        #expect(!hasDirectInsert(reordered.prepareObserving(.psql)))
    }

    @Test("Empty and partial declarative bodies render deterministically without directInsert")
    func emptyAndPartialInsertBodiesRenderDeterministicallyWithoutPrecision() {
        #expect(Insert(DB.Table("events")) {}.prepare(.psql).plain == #"INSERT INTO "events""#)
        #expect(Insert(DB.Table("events")) { Columns { "id" } }.prepare(.psql).plain == #"INSERT INTO "events" ("id")"#)
        #expect(Insert(DB.Table("events")) { Values {} }.prepare(.psql).plain == #"INSERT INTO "events" VALUES "#)

        let partial = Insert(DB.Table("events")) {
            Columns { "id"; "name" }
            Values { Row(1) }
        }
        #expect(partial.prepare(.psql).plain == #"INSERT INTO "events" ("id", "name") VALUES (1)"#)
        #expect(!hasDirectInsert(partial.prepareObserving(.psql)))

        let emptyRowInside = Insert(DB.Table("events")) {
            Columns { "id" }
            Values { Row {}; Row(1) }
        }
        #expect(emptyRowInside.prepare(.psql).plain == #"INSERT INTO "events" ("id") VALUES (), (1)"#)
        #expect(!hasDirectInsert(emptyRowInside.prepareObserving(.psql)))
    }

    @Test("Standalone VALUES never reports directInsert semantics")
    func standaloneValuesNeverReportsDirectInsert() {
        let values = Values { Row(1, "x") }

        #expect(values.prepare(.psql).plain == "VALUES (1, 'x')")
        #expect(values.prepare(.psql).splitted.query == "VALUES ($1, $2)")
        #expect(!hasDirectInsert(values.prepareObserving(.psql)))
    }

    @Test("Standalone Row never reports directInsert semantics")
    func standaloneRowNeverReportsDirectInsert() {
        let row = Row(1, "x")

        #expect(row.prepare(.psql).plain == "ROW(1, 'x')")
        #expect(row.prepare(.psql).splitted.query == "ROW($1, $2)")
        #expect(!hasDirectInsert(row.prepareObserving(.psql)))
    }

    @Test("Manual SQLableParts reconstruction from insert.parts stays untrusted")
    func manualPartsReconstructionFromInsertStaysUntrusted() {
        let insert = Insert(DB.Table("events")) {
            Columns { "id" }
            Values { Row(11) }
        }
        let manual = SQLableParts(rawParts: insert.parts)

        #expect(manual.prepare(.psql).plain == insert.prepare(.psql).plain)
        #expect(manual.prepare(.psql).splitted.query == insert.prepare(.psql).splitted.query)
        #expect(!hasDirectInsert(manual.prepareObserving(.psql)))

        guard case .untrusted = _SQLPreparationSemanticInstantiation
            .captureForSemanticEmbedding(manual) else {
            Issue.record("Expected manual parts reconstruction to stay untrusted")
            return
        }
    }

    @Test("Row and Values storage and copies never freshen occurrence IDs")
    func rowAndValuesStorageNeverFreshensOccurrences() {
        let predicate = DB.Column("gate") == 7
        let originalIds = flatTrackedOccurrenceIds(in: predicate.parts)
        #expect(originalIds.count == 1)

        let row = Row(predicate)
        #expect(rowFieldOccurrenceIds(row) == originalIds)

        let values = Values { row }
        #expect(flatTrackedOccurrenceIds(in: values.parts) == originalIds)
        #expect(flatTrackedOccurrenceIds(in: values.parts) == originalIds)

        let copied = values
        #expect(flatTrackedOccurrenceIds(in: copied.parts) == originalIds)
    }

    @Test("Insert embedding freshens the trusted predicate sidecar exactly once")
    func insertEmbeddingFreshensTrustedPredicateSidecarExactlyOnce() throws {
        let predicate = DB.Column("gate") == 7
        let originalIds = flatTrackedOccurrenceIds(in: predicate.parts)
        #expect(originalIds.count == 1)

        let row = Row(predicate)
        #expect(rowFieldOccurrenceIds(row) == originalIds)

        let insert = Insert(DB.Table("events")) {
            Columns { "c" }
            Values { row }
        }
        let embeddedIds = flatTrackedOccurrenceIds(in: insert.parts)
        #expect(embeddedIds.count == 1)
        #expect(embeddedIds != originalIds)
        #expect(flatTrackedOccurrenceIds(in: insert.parts) == embeddedIds)

        let observed = insert.prepareObserving(.psql)
        let insertTrace = try #require(directInsert(in: observed))
        #expect(insertTrace.values.map(\.bindingIndex) == [nil])
        #expect(observed.prepared.splitted.query == #"INSERT INTO "events" ("c") VALUES ("gate" = $1)"#)
    }

    @Test("Malformed and duplicate occurrence graphs fail closed")
    func malformedOccurrenceGraphFailsClosed() {
        let duplicated = SQLPartUnsafeValue(3).trackedForPreparationSemantics()
        let duplicateRow = Row(DMLSharedTrackedField(part: duplicated.part))
        let duplicateInsert = Insert(DB.Table("events")) {
            Columns { "a"; "b" }
            Values { duplicateRow }
        }
        #expect(duplicateInsert.prepare(.psql).plain == #"INSERT INTO "events" ("a", "b") VALUES (33)"#)
        guard case .unavailable = duplicateInsert.prepareObserving(.psql).preparationTrace else {
            Issue.record("Expected a duplicate tracked occurrence to fail closed")
            return
        }
        guard case .unavailable = _SQLPreparationSemanticInstantiation
            .captureForSemanticEmbedding(duplicateInsert) else {
            Issue.record("Expected the duplicate occurrence snapshot to fail central instantiation")
            return
        }

        let stray = SQLPartUnsafeValue(9).trackedForPreparationSemantics()
        let strayInsert = Insert(DB.Table("events")) {
            Columns { "a"; "b" }
            Values { Row(DMLStrayTrackedField(part: stray.part), 42) }
        }
        #expect(strayInsert.prepare(.psql).plain == #"INSERT INTO "events" ("a", "b") VALUES (9, 42)"#)
        guard case .unavailable = strayInsert.prepareObserving(.psql).preparationTrace else {
            Issue.record("Expected a stray unowned tracked occurrence to fail closed")
            return
        }
    }

    @Test("SQLBuilder flat-carrier embedding introduces no second freshening or remap")
    func sqlBuilderFlatCarrierEmbeddingIntroducesNoSecondFreshening() throws {
        let insert = Insert(DB.Table("events")) {
            Columns { "id" }
            Values { Row(11) }
        }
        let originalIds = flatTrackedOccurrenceIds(in: insert.parts)
        #expect(originalIds.count == 1)

        let rooted = SQL { insert }
        let rootedIds = trackedOccurrenceIds(in: rooted.parts)
        #expect(rootedIds.count == 1)
        #expect(rootedIds != originalIds)
        #expect(trackedOccurrenceIds(in: rooted.parts) == rootedIds)

        let rootedObserved = rooted.prepareObserving(.psql)
        let rootedTrace = try #require(directInsert(in: rootedObserved))
        #expect(rootedTrace.values.map(\.bindingIndex) == [0])
        #expect(rootedObserved.preparationTrace == insert.prepareObserving(.psql).preparationTrace)
        #expect(rooted.prepare(.psql).plain == insert.prepare(.psql).plain)
        #expect(rooted.prepare(.psql).splitted.query == insert.prepare(.psql).splitted.query)
    }

    // MARK: - Task 03: direct UPDATE + legacy SET assignments

    @Test("One direct SET equality reports exact directUpdate semantics")
    func directUpdateReportsExactAssignmentBindings() throws {
        let query = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "seven"]
            .where(DB.Column("id") == 7)

        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let observed = query.prepareObserving(dialect)
            let prepared = query.prepare(dialect)
            #expect(observed.prepared.plain == prepared.plain)
            #expect(observed.prepared.splitted.query == prepared.splitted.query)
            guard case .complete(let semantics) = observed.preparationTrace else {
                Issue.record("Expected complete UPDATE semantics")
                return
            }
            #expect(semantics.connectionContext == .preserving)
            guard case .directUpdate(let update) = semantics.statement else {
                Issue.record("Expected a direct UPDATE trace")
                return
            }
            #expect(update.relation.table == "events")
            #expect(update.assignments.map(\.column.column) == ["name"])
            #expect(update.assignments.map(\.bindingIndex) == [0])
            guard case .andEqualities(let whereEqualities) = update.predicate else {
                Issue.record("Expected an exact WHERE equality mapping")
                return
            }
            #expect(whereEqualities.equalities.map(\.column.column) == ["id"])
            #expect(whereEqualities.equalities.map(\.bindingIndex) == [1])
            #expect(whereEqualities.hasUnrepresentedEqualities == false)
        }
    }

    @Test("Two direct SET assignments preserve order and exact bind indices")
    func twoAssignmentsPreserveOrderAndExactIndices() throws {
        let query = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "a", DB.Column("email") == "b"]
        let update = try #require(directUpdate(in: query.prepareObserving(.psql)))
        #expect(update.assignments.map(\.column.column) == ["name", "email"])
        #expect(update.assignments.map(\.bindingIndex) == [0, 1])
        #expect(update.predicate == .none)
        #expect(query.prepare(.psql).splitted.query == #"UPDATE "events" SET "name" = $1, "email" = $2"#)
    }

    @Test("Mixed bound and non-bound assignments keep nil without shifting later indices")
    func mixedBoundAndNonBoundAssignments() throws {
        let query = SQL.update(DB.Table("events"))
            .set[items:
                DB.Column("name") == "seven",
                DB.Column("title") == SQLableParts(parts: SQLPartSafeValue("fixed")),
                DB.Column("count") == 5
            ]
        let update = try #require(directUpdate(in: query.prepareObserving(.psql)))
        #expect(update.assignments.map(\.column.column) == ["name", "title", "count"])
        #expect(update.assignments.map(\.bindingIndex) == [0, nil, 1])
        #expect(query.prepareObserving(.psql).prepared.splitted.values.count == 2)
        #expect(query.prepare(.psql).plain == #"UPDATE "events" SET "name" = 'seven', "title" = 'fixed', "count" = 5"#)
    }

    @Test("Schema-qualified UPDATE target keeps the exact relation reference")
    func schemaQualifiedUpdateTargetKeepsRelationReference() throws {
        let query = SQL.update(DB.Schema("public").table("events"))
            .set[items: DB.Column("name") == "seven"]
        let update = try #require(directUpdate(in: query.prepareObserving(.psql)))
        #expect(update.relation.schema == "public")
        #expect(update.relation.table == "events")
        #expect(query.prepare(.psql).splitted.query == #"UPDATE "public"."events" SET "name" = $1"#)
    }

    @Test("WHERE none, equality, and AND equality map exactly on direct UPDATE")
    func whereNoneEqualityAndConjunctionMapExactly() throws {
        let none = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "seven"]
        let noneUpdate = try #require(directUpdate(in: none.prepareObserving(.psql)))
        #expect(noneUpdate.predicate == .none)

        let single = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "seven"]
            .where(DB.Column("id") == 7)
        let singleUpdate = try #require(directUpdate(in: single.prepareObserving(.psql)))
        guard case .andEqualities(let singleEqualities) = singleUpdate.predicate else {
            Issue.record("Expected one WHERE equality")
            return
        }
        #expect(singleEqualities.equalities.map(\.column.column) == ["id"])
        #expect(singleEqualities.equalities.map(\.bindingIndex) == [1])

        let conjunction = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "seven"]
            .where(DB.Column("id") == 7 && DB.Column("tenant_id") == 8)
        let conjunctionUpdate = try #require(directUpdate(in: conjunction.prepareObserving(.psql)))
        guard case .andEqualities(let andEqualities) = conjunctionUpdate.predicate else {
            Issue.record("Expected an AND equality WHERE mapping")
            return
        }
        #expect(andEqualities.equalities.map(\.column.column) == ["id", "tenant_id"])
        #expect(andEqualities.equalities.map(\.bindingIndex) == [1, 2])
    }

    @Test("WHERE OR keeps direct UPDATE facts with unavailable predicate detail")
    func whereOrKeepsDirectUpdateWithUnavailablePredicate() throws {
        let query = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "seven"]
            .where(DB.Column("id") == 7 || DB.Column("tenant_id") == 8)
        let observed = query.prepareObserving(.psql)
        let update = try #require(directUpdate(in: observed))
        #expect(update.predicate == .unavailable)
        #expect(update.assignments.map(\.bindingIndex) == [0])
        guard case .complete(let semantics) = observed.preparationTrace else {
            Issue.record("Expected complete UPDATE semantics")
            return
        }
        #expect(semantics.connectionContext == .preserving)
    }

    @Test("Raw public mutable WHERE predicates keep UPDATE context fail closed")
    func rawWhereKeepsUpdateContextFailClosed() throws {
        let query = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "seven"]
            .where(SQLPredicate(operator: .equal, lhs: DB.Column("id"), rhs: 7))
        let observed = query.prepareObserving(.psql)
        let update = try #require(directUpdate(in: observed))
        #expect(update.predicate == .unavailable)
        guard case .complete(let semantics) = observed.preparationTrace else {
            Issue.record("Expected complete UPDATE semantics")
            return
        }
        #expect(semantics.connectionContext == .unknown)
    }

    @Test("Multi-target UPDATE stays without direct UPDATE precision")
    func multiTargetUpdateStaysWithoutDirectPrecision() {
        let query = SQL.update(DB.Table("events"), DB.Table("others"))
            .set[items: DB.Column("name") == "seven"]
        #expect(query.prepare(.psql).plain == #"UPDATE "events", "others" SET "name" = 'seven'"#)
        guard case .unavailable = query.prepareObserving(.psql).preparationTrace else {
            Issue.record("Expected a multi-target UPDATE to stay untrusted")
            return
        }
    }

    @Test("UPDATE FROM and JOIN lose direct first-tier detail through existing composition")
    func updateFromAndJoinLoseDirectFirstTierDetail() throws {
        let from = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "seven"]
            .from(DB.Table("event_source"))
        #expect(from.prepare(.psql).splitted.query == #"UPDATE "events" SET "name" = $1 FROM "event_source""#)
        let fromObserved = from.prepareObserving(.psql)
        #expect(!hasDirectUpdate(fromObserved))
        guard case .complete(let fromSemantics) = fromObserved.preparationTrace else {
            Issue.record("Expected a complete trace with unavailable statement detail")
            return
        }
        #expect(fromSemantics.statement == .unavailable)

        let joined = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "seven"]
            .join(.inner, DB.Table("event_source"), on: DB.Column("id") == DB.Column("event_id"))
        let joinedObserved = joined.prepareObserving(.psql)
        #expect(!hasDirectUpdate(joinedObserved))
    }

    @Test("Raw set(_ predicates:) keeps legacy output without direct precision")
    func rawSetFormStaysWithoutDirectPrecision() {
        let query = SQL.update(DB.Table("events"))
            .set(DB.Column("name") == "seven")
        #expect(query.prepare(.psql).splitted.query == #"UPDATE "events" SET "name" = $1"#)
        guard case .unavailable = query.prepareObserving(.psql).preparationTrace else {
            Issue.record("Expected the raw SET form to stay untrusted")
            return
        }
    }

    @Test("Comparison, nested, and raw assignments lose direct UPDATE precision")
    func unsupportedAssignmentsLoseDirectPrecision() {
        let comparison = SQL.update(DB.Table("events"))
            .set[items: DB.Column("count") > 5]
        let nestedLhs = SQL.update(DB.Table("events"))
            .set[items: (DB.Column("id") == 1) == 7]
        let raw = SQL.update(DB.Table("events"))
            .set[items: SQLableParts(rawParts: [
                SQLPartKeyPath(paths: ["name"]),
                SQLPartOperator.space,
                SQLPartOperator.equal,
                SQLPartOperator.space,
                SQLPartUnsafeValue("raw")
            ])]

        for candidate in [comparison, nestedLhs, raw] {
            #expect(!hasDirectUpdate(candidate.prepareObserving(.psql)))
        }
        #expect(comparison.prepare(.psql).splitted.query == #"UPDATE "events" SET "count" > $1"#)
        #expect(raw.prepare(.psql).splitted.query == #"UPDATE "events" SET "name" = $1"#)
    }

    @Test("Legacy schema-qualified SET lowering stays byte-for-byte")
    func legacyQualifiedSetLoweringStaysByteForByte() throws {
        let query = SQL.update(DB.Schema("public").table("events"))
            .set[items: DB.Table("source").column("name") == "seven"]
            .where(DB.Table("events").column("id") == 7)
        #expect(query.prepare(.psql).plain == #"UPDATE "public"."events" SET "name" = 'seven' WHERE "events"."id" = 7"#)
        #expect(query.prepare(.psql).splitted.query == #"UPDATE "public"."events" SET "name" = $1 WHERE "events"."id" = $2"#)
        let update = try #require(directUpdate(in: query.prepareObserving(.psql)))
        #expect(update.assignments.map(\.column) == [SQLPreparationColumnReference(
            catalog: nil,
            schema: nil,
            table: nil,
            column: "name"
        )])
    }

    @Test("Direct UPDATE SQL bytes and binds stay unchanged on psql, mysql, and duck")
    func dialectOutputAndBindsUnchanged() {
        let query = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "seven"]
            .where(DB.Column("id") == 7)

        #expect(query.prepare(.psql).plain == #"UPDATE "events" SET "name" = 'seven' WHERE "id" = 7"#)
        #expect(query.prepare(.psql).splitted.query == #"UPDATE "events" SET "name" = $1 WHERE "id" = $2"#)
        #expect(query.prepare(.mysql).plain == "UPDATE events SET name = 'seven' WHERE id = 7")
        #expect(query.prepare(.mysql).splitted.query == "UPDATE events SET name = ? WHERE id = ?")
        #expect(query.prepare(.duck).plain == #"UPDATE "events" SET "name" = 'seven' WHERE "id" = 7"#)
        #expect(query.prepare(.duck).splitted.query == #"UPDATE "events" SET "name" = $1 WHERE "id" = $2"#)
    }

    @Test("Reusing one stored canonical assignment freshens each lowering exactly once")
    func reusedStoredAssignmentFreshensPerLowering() throws {
        let assignment = DB.Column("name") == "shared"
        let originalIds = flatTrackedOccurrenceIds(in: assignment.parts)
        #expect(originalIds.count == 1)

        let query = SQL.update(DB.Table("events"))
            .set[items: assignment, assignment]
            .where(DB.Column("id") == 7)
        let embeddedIds = flatTrackedOccurrenceIds(in: query.parts)
        #expect(embeddedIds.count == 3)
        #expect(Set(embeddedIds).count == 3)
        #expect(embeddedIds.allSatisfy { !originalIds.contains($0) })

        let update = try #require(directUpdate(in: query.prepareObserving(.psql)))
        #expect(update.assignments.map(\.column.column) == ["name", "name"])
        #expect(update.assignments.map(\.bindingIndex) == [0, 1])
    }

    @Test("Direct UPDATE unsafe-value trace matches legacy observation exactly")
    func unsafeValueTraceMatchesLegacyObservation() throws {
        let query = SQL.update(DB.Table("events"))
            .set[items:
                DB.Column("name") == "seven",
                DB.Column("title") == SQLableParts(parts: SQLPartSafeValue("fixed"))
            ]
            .where(DB.Column("id") == 7)
        let observed = query.prepareObserving(.psql)
        let legacy = query.prepareObservingUnsafeValues(.psql)
        guard case .complete(let observedOccurrences) = observed.unsafeValueTrace,
              case .complete(let legacyOccurrences) = legacy.unsafeValueTrace else {
            Issue.record("Expected complete unsafe-value traces")
            return
        }
        #expect(observedOccurrences.map(\.disposition) == [.bound(index: 0), .bound(index: 1)])
        #expect(legacyOccurrences.map(\.disposition) == [.bound(index: 0), .bound(index: 1)])
        #expect(observedOccurrences.map { String(describing: $0.value) }
            == legacyOccurrences.map { String(describing: $0.value) })
    }

    // MARK: - Task 04: direct DELETE

    @Test("Direct DELETE without WHERE reports exact relation semantics")
    func directDeleteWithoutWhereReportsExactSemantics() throws {
        let query = SQL.delete(from: DB.Table("events"))
        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let observed = query.prepareObserving(dialect)
            guard case .complete(let semantics) = observed.preparationTrace else {
                Issue.record("Expected complete DELETE semantics")
                return
            }
            #expect(semantics.connectionContext == .preserving)
            guard case .directDelete(let delete) = semantics.statement else {
                Issue.record("Expected a direct DELETE trace")
                return
            }
            #expect(delete.relation.table == "events")
            #expect(delete.predicate == .none)
        }
        #expect(query.prepare(.psql).plain == #"DELETE FROM "events""#)
    }

    @Test("DELETE equality WHERE maps the exact bind index")
    func deleteEqualityWhereMapsExactIndex() throws {
        let query = SQL.delete(from: DB.Table("events"))
            .where(DB.Column("id") == 7)
        let delete = try #require(directDelete(in: query.prepareObserving(.psql)))
        guard case .andEqualities(let equalities) = delete.predicate else {
            Issue.record("Expected an exact WHERE equality mapping")
            return
        }
        #expect(equalities.equalities.map(\.column.column) == ["id"])
        #expect(equalities.equalities.map(\.bindingIndex) == [0])
        #expect(query.prepare(.psql).splitted.query == #"DELETE FROM "events" WHERE "id" = $1"#)
    }

    @Test("DELETE AND equality maps bound and supported non-bound siblings")
    func deleteConjunctionWhereMapsBoundAndNonBoundSiblings() throws {
        let query = SQL.delete(from: DB.Table("events"))
            .where(
                DB.Column("id") == 7
                    && DB.Column("name") == SQLableParts(parts: SQLPartSafeValue("fixed"))
            )
        let delete = try #require(directDelete(in: query.prepareObserving(.psql)))
        guard case .andEqualities(let equalities) = delete.predicate else {
            Issue.record("Expected an AND equality WHERE mapping")
            return
        }
        #expect(equalities.equalities.map(\.column.column) == ["id", "name"])
        #expect(equalities.equalities.map(\.bindingIndex) == [0, nil])
        #expect(query.prepareObserving(.psql).prepared.splitted.values.count == 1)
    }

    @Test("Qualified DELETE target keeps the exact relation reference")
    func qualifiedDeleteTargetKeepsRelationReference() throws {
        let query = SQL.delete(from: DB.Schema("public").table("events"))
        let delete = try #require(directDelete(in: query.prepareObserving(.psql)))
        #expect(delete.relation.schema == "public")
        #expect(delete.relation.table == "events")
        #expect(query.prepare(.psql).plain == #"DELETE FROM "public"."events""#)
    }

    @Test("DELETE WHERE OR keeps direct DELETE with unavailable predicate detail")
    func deleteWhereOrKeepsDirectDeleteWithUnavailablePredicate() throws {
        let query = SQL.delete(from: DB.Table("events"))
            .where(DB.Column("id") == 7 || DB.Column("tenant_id") == 8)
        let observed = query.prepareObserving(.psql)
        let delete = try #require(directDelete(in: observed))
        #expect(delete.predicate == .unavailable)
        guard case .complete(let semantics) = observed.preparationTrace else {
            Issue.record("Expected complete DELETE semantics")
            return
        }
        #expect(semantics.connectionContext == .preserving)
    }

    @Test("Raw public mutable DELETE WHERE keeps context fail closed")
    func rawDeleteWhereKeepsContextFailClosed() throws {
        let query = SQL.delete(from: DB.Table("events"))
            .where(SQLPredicate(operator: .equal, lhs: DB.Column("id"), rhs: 7))
        let observed = query.prepareObserving(.psql)
        let delete = try #require(directDelete(in: observed))
        #expect(delete.predicate == .unavailable)
        guard case .complete(let semantics) = observed.preparationTrace else {
            Issue.record("Expected complete DELETE semantics")
            return
        }
        #expect(semantics.connectionContext == .unknown)
    }

    @Test("Raw and non-structural DELETE targets stay unavailable")
    func rawAndNonStructuralDeleteTargetsStayUnavailable() {
        let raw = SQL.delete(from: SQLableParts(rawParts: [
            SQLPartOperator(#""events""#)
        ]))
        #expect(raw.prepare(.psql).plain == #"DELETE FROM "events""#)
        #expect(!hasDirectDelete(raw.prepareObserving(.psql)))

        let string = SQL.delete(from: "events")
        #expect(string.prepare(.psql).plain == "DELETE FROM 'events'")
        #expect(!hasDirectDelete(string.prepareObserving(.psql)))
    }

    @Test("DELETE USING loses direct precision through the existing plain append")
    func deleteUsingLosesDirectPrecision() {
        let query = SQL.delete(from: DB.Table("events"))
            .using(DB.Table("event_source"))
        #expect(query.prepare(.psql).plain == #"DELETE FROM "events" USING "event_source""#)
        guard case .unavailable = query.prepareObserving(.psql).preparationTrace else {
            Issue.record("Expected DELETE USING to stay untrusted")
            return
        }
    }

    @Test("Multi-source and manual DELETE continuations stay unavailable")
    func multiSourceAndManualDeleteStaysUnavailable() {
        let multi = SQL.delete.from(DB.Table("events"), DB.Table("others"))
        #expect(multi.prepare(.psql).plain == #"DELETE FROM "events", "others""#)
        #expect(!hasDirectDelete(multi.prepareObserving(.psql)))

        let direct = SQL.delete(from: DB.Table("events"))
        let flatChildren = (direct.parts.first as? SQLStructuralFramePart)?.children
            ?? direct.parts
        let manual = SQLableParts(rawParts: [
            SQLStructuralFramePart(region: .statement, children: flatChildren)
        ])
        #expect(manual.prepare(.psql).plain == direct.prepare(.psql).plain)
        #expect(!hasDirectDelete(manual.prepareObserving(.psql)))
    }

    @Test("Direct DELETE SQL bytes and binds stay unchanged on psql, mysql, and duck")
    func deleteDialectOutputAndBindsUnchanged() {
        let query = SQL.delete(from: DB.Table("events"))
            .where(DB.Column("id") == 7)

        #expect(query.prepare(.psql).plain == #"DELETE FROM "events" WHERE "id" = 7"#)
        #expect(query.prepare(.psql).splitted.query == #"DELETE FROM "events" WHERE "id" = $1"#)
        #expect(query.prepare(.mysql).plain == "DELETE FROM events WHERE id = 7")
        #expect(query.prepare(.mysql).splitted.query == "DELETE FROM events WHERE id = ?")
        #expect(query.prepare(.duck).plain == #"DELETE FROM "events" WHERE "id" = 7"#)
        #expect(query.prepare(.duck).splitted.query == #"DELETE FROM "events" WHERE "id" = $1"#)
    }

    @Test("Custom dialect DELETE observation stays unavailable")
    func deleteCustomDialectStaysUnavailable() {
        let query = SQL.delete(from: DB.Table("events"))
            .where(DB.Column("id") == 7)
        guard case .unavailable = query.prepareObserving(DMLCustomDialect()).preparationTrace else {
            Issue.record("Expected a custom dialect DELETE to stay unavailable")
            return
        }
    }

    @Test("Direct DELETE unsafe-value trace matches legacy observation exactly")
    func deleteUnsafeValueTraceMatchesLegacyObservation() throws {
        let query = SQL.delete(from: DB.Table("events"))
            .where(DB.Column("id") == 7)
        let observed = query.prepareObserving(.psql)
        let legacy = query.prepareObservingUnsafeValues(.psql)
        guard case .complete(let observedOccurrences) = observed.unsafeValueTrace,
              case .complete(let legacyOccurrences) = legacy.unsafeValueTrace else {
            Issue.record("Expected complete unsafe-value traces")
            return
        }
        #expect(observedOccurrences.map(\.disposition) == [.bound(index: 0)])
        #expect(legacyOccurrences.map(\.disposition) == [.bound(index: 0)])
        #expect(observedOccurrences.map { String(describing: $0.value) }
            == legacyOccurrences.map { String(describing: $0.value) })
    }

    private func directDelete(in observed: SQLObservedPrepared) -> SQLPreparationDeleteTrace? {
        guard case .complete(let semantics) = observed.preparationTrace,
              case .directDelete(let delete) = semantics.statement else {
            Issue.record("Expected a complete direct DELETE trace")
            return nil
        }
        return delete
    }

    private func hasDirectDelete(_ observed: SQLObservedPrepared) -> Bool {
        guard case .complete(let semantics) = observed.preparationTrace,
              case .directDelete = semantics.statement else {
            return false
        }
        return true
    }

    // MARK: - Task 05: canonical RETURNING * preservation

    @Test("RETURNING * preserves fluent INSERT detail across the SQL-owned transition")
    func returningStarPreservesFluentInsertDetail() throws {
        let direct = SQL.insertInto(DB.Table("events"), fields: "id")
            .values
            .values(7)
        let before = direct.prepareObserving(.psql)
        let insertTrace = try #require(directInsert(in: before))

        let pending = direct.returning
        let pendingObserved = pending.prepareObserving(.psql)
        guard case .complete(let pendingSemantics) = pendingObserved.preparationTrace else {
            Issue.record("Expected a complete trace at the pending state")
            return
        }
        #expect(pendingSemantics.statement == .unavailable)

        let restored = pending.asterisk
        let restoredObserved = restored.prepareObserving(.psql)
        let restoredInsert = try #require(directInsert(in: restoredObserved))
        #expect(restoredInsert == insertTrace)
        #expect(restoredObserved.preparationTrace == before.preparationTrace)
        #expect(restoredObserved.prepared.splitted.values.count == 1)
        guard case .complete(let restoredOccurrences) = restoredObserved.unsafeValueTrace,
              case .complete(let beforeOccurrences) = before.unsafeValueTrace else {
            Issue.record("Expected complete unsafe-value traces")
            return
        }
        #expect(restoredOccurrences.map(\.disposition) == beforeOccurrences.map(\.disposition))

        for dialect in [SQLDialect.psql, .mysql, .duck] {
            #expect(restored.prepare(dialect).plain == direct.prepare(dialect).plain + " RETURNING *")
            let prepared = restored.prepare(dialect).splitted
            #expect(prepared.values.map { String(describing: $0) }
                == direct.prepare(dialect).splitted.values.map { String(describing: $0) })
        }
        #expect(restored.prepare(.psql).splitted.query == #"INSERT INTO "events" ("id") VALUES ($1) RETURNING *"#)
        #expect(restored.prepare(.mysql).splitted.query == "INSERT INTO events (id) VALUES (?) RETURNING *")
        #expect(restored.prepare(.duck).splitted.query == #"INSERT INTO "events" ("id") VALUES ($1) RETURNING *"#)
    }

    @Test("RETURNING * preserves direct UPDATE detail and exact bind indices")
    func returningStarPreservesUpdateDetail() throws {
        let direct = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "seven"]
            .where(DB.Column("id") == 7)
        let before = direct.prepareObserving(.psql)
        let updateTrace = try #require(directUpdate(in: before))
        #expect(updateTrace.assignments.map(\.bindingIndex) == [0])
        guard case .andEqualities(let beforeEqualities) = updateTrace.predicate else {
            Issue.record("Expected an exact WHERE mapping before RETURNING")
            return
        }
        #expect(beforeEqualities.equalities.map(\.bindingIndex) == [1])

        let pendingObserved = direct.returning.prepareObserving(.psql)
        guard case .complete(let pendingSemantics) = pendingObserved.preparationTrace else {
            Issue.record("Expected a complete trace at the pending state")
            return
        }
        #expect(pendingSemantics.statement == .unavailable)

        let restored = direct.returning.asterisk
        let restoredObserved = restored.prepareObserving(.psql)
        let restoredUpdate = try #require(directUpdate(in: restoredObserved))
        #expect(restoredUpdate == updateTrace)
        #expect(restoredObserved.preparationTrace == before.preparationTrace)
        #expect(restoredObserved.prepared.splitted.values.count == 2)
        #expect(restored.prepare(.psql).splitted.query == #"UPDATE "events" SET "name" = $1 WHERE "id" = $2 RETURNING *"#)
        #expect(restored.prepare(.mysql).splitted.query == "UPDATE events SET name = ? WHERE id = ? RETURNING *")
        #expect(restored.prepare(.duck).splitted.query == #"UPDATE "events" SET "name" = $1 WHERE "id" = $2 RETURNING *"#)
    }

    @Test("RETURNING * preserves direct DELETE detail and exact bind indices")
    func returningStarPreservesDeleteDetail() throws {
        let direct = SQL.delete(from: DB.Table("events"))
            .where(DB.Column("id") == 7)
        let before = direct.prepareObserving(.psql)
        let deleteTrace = try #require(directDelete(in: before))

        let pendingObserved = direct.returning.prepareObserving(.psql)
        guard case .complete(let pendingSemantics) = pendingObserved.preparationTrace else {
            Issue.record("Expected a complete trace at the pending state")
            return
        }
        #expect(pendingSemantics.statement == .unavailable)

        let restored = direct.returning.asterisk
        let restoredObserved = restored.prepareObserving(.psql)
        let restoredDelete = try #require(directDelete(in: restoredObserved))
        #expect(restoredDelete == deleteTrace)
        #expect(restoredObserved.preparationTrace == before.preparationTrace)
        #expect(restoredObserved.prepared.splitted.values.count == 1)
        #expect(restored.prepare(.psql).splitted.query == #"DELETE FROM "events" WHERE "id" = $1 RETURNING *"#)
        #expect(restored.prepare(.mysql).splitted.query == "DELETE FROM events WHERE id = ? RETURNING *")
        #expect(restored.prepare(.duck).splitted.query == #"DELETE FROM "events" WHERE "id" = $1 RETURNING *"#)
    }

    @Test("RETURNING * keeps the flat declarative Insert carrier flat and trusted")
    func returningStarKeepsDeclarativeInsertCarrierFlat() throws {
        let insert = Insert(DB.Table("events")) {
            Columns { "id" }
            Values { Row(11) }
        }
        let before = insert.prepareObserving(.psql)
        let insertTrace = try #require(directInsert(in: before))

        let restored = insert.returning.asterisk
        #expect(restored.prepare(.psql).plain == insert.prepare(.psql).plain + " RETURNING *")
        #expect(restored.prepare(.psql).splitted.query == insert.prepare(.psql).splitted.query + " RETURNING *")
        let restoredObserved = restored.prepareObserving(.psql)
        let restoredInsert = try #require(directInsert(in: restoredObserved))
        #expect(restoredInsert == insertTrace)
        #expect(restoredObserved.preparationTrace == before.preparationTrace)
        #expect(restoredObserved.prepared.splitted.values.count == 1)

        let rooted = SQL {
            Insert(DB.Table("events")) {
                Columns { "id" }
                Values { Row(11) }
            }
            .returning
            .asterisk
        }
        let rootedObserved = rooted.prepareObserving(.psql)
        let rootedInsert = try #require(directInsert(in: rootedObserved))
        #expect(rootedInsert == insertTrace)
        #expect(rooted.prepare(.psql).plain == insert.prepare(.psql).plain + " RETURNING *")
    }

    @Test("returning(paths) and returning[items:] stay unclaimed")
    func returningPathsAndItemsStayUnclaimed() {
        let insert = SQL.insertInto(DB.Table("events"), fields: "id")
            .values
            .values(7)

        let paths = insert.returning(DB.Column("id"))
        #expect(paths.prepare(.psql).plain == #"INSERT INTO "events" ("id") VALUES (7) RETURNING "id""#)
        #expect(!hasDirectInsert(paths.prepareObserving(.psql)))

        let items = insert.returning[items: DB.Column("id")]
        #expect(items.prepare(.psql).plain == #"INSERT INTO "events" ("id") VALUES (7) RETURNING "id""#)
        #expect(!hasDirectInsert(items.prepareObserving(.psql)))
    }

    @Test("Raw fake star and manual RETURNING text stay unclaimed")
    func rawStarAndManualReturningStayUnclaimed() {
        let insert = SQL.insertInto(DB.Table("events"), fields: "id")
            .values
            .values(7)

        let rawStar = insert.returning.structurallyAppending(SQLableParts(parts: [
            SQLPartOperator.space,
            SQLPartOperator("*")
        ]))
        #expect(rawStar.prepare(.psql).plain == #"INSERT INTO "events" ("id") VALUES (7) RETURNING *"#)
        #expect(!hasDirectInsert(rawStar.prepareObserving(.psql)))

        let manualText = insert.structurallyAppending(SQLableParts(parts: [
            SQLPartOperator.space,
            SQLPartOperator.custom("RETURNING *")
        ]))
        #expect(manualText.prepare(.psql).plain == #"INSERT INTO "events" ("id") VALUES (7) RETURNING *"#)
        #expect(!hasDirectInsert(manualText.prepareObserving(.psql)))
    }

    @Test("RETURNING * observation on a custom dialect stays unavailable")
    func returningStarCustomDialectStaysUnavailable() {
        let restored = SQL.delete(from: DB.Table("events"))
            .where(DB.Column("id") == 7)
            .returning
            .asterisk
        guard case .unavailable = restored.prepareObserving(DMLCustomDialect()).preparationTrace else {
            Issue.record("Expected a custom dialect RETURNING * to stay unavailable")
            return
        }
    }

    @Test("Reused declarative Insert with RETURNING * freshens only at embedding")
    func reusedDeclarativeInsertReturningStarFreshensOnlyAtEmbedding() throws {
        let carrier = Insert(DB.Table("events")) {
            Columns { "id" }
            Values { Row(11) }
        }
        .returning
        .asterisk
        let originalIds = flatTrackedOccurrenceIds(in: carrier.parts)
        #expect(originalIds.count == 1)
        #expect(flatTrackedOccurrenceIds(in: carrier.parts) == originalIds)

        let first = SQL { carrier }
        let second = SQL { carrier }
        let firstIds = trackedOccurrenceIds(in: first.parts)
        let secondIds = trackedOccurrenceIds(in: second.parts)
        #expect(firstIds.count == 1)
        #expect(secondIds.count == 1)
        #expect(firstIds != originalIds)
        #expect(secondIds != originalIds)
        #expect(firstIds != secondIds)

        let firstInsert = try #require(directInsert(in: first.prepareObserving(.psql)))
        let secondInsert = try #require(directInsert(in: second.prepareObserving(.psql)))
        #expect(firstInsert.values.map(\.bindingIndex) == [0])
        #expect(secondInsert.values.map(\.bindingIndex) == [0])
        #expect(first.prepare(.psql).plain == second.prepare(.psql).plain)
    }

    // MARK: - Task 06: binding mapping / freshening / cross-dialect parity matrix

    @Test("Two equal Encodable payloads remain distinct occurrences with exact indices")
    func equalPayloadsStayDistinctOccurrences() throws {
        let query = SQL.insertInto(DB.Table("events"), fields: "first", "second")
            .values
            .values(7, 7)
        let observed = query.prepareObserving(.psql)
        let insert = try #require(directInsert(in: observed))
        #expect(insert.values.map(\.bindingIndex) == [0, 1])
        guard case .complete(let occurrences) = observed.unsafeValueTrace else {
            Issue.record("Expected complete unsafe-value traces")
            return
        }
        #expect(occurrences.count == 2)
        #expect(Set(occurrences.map { String(describing: $0.value) }).count == 1)
        #expect(occurrences.map(\.disposition) == [.bound(index: 0), .bound(index: 1)])
        #expect(query.prepare(.psql).splitted.query == #"INSERT INTO "events" ("first", "second") VALUES ($1, $2)"#)
    }

    @Test("Untracked multi-part expression values stay unrepresented without shifting slots")
    func untrackedExpressionValueStaysUnrepresented() throws {
        let expression = SQLableParts(rawParts: [
            SQLPartUnsafeValue(1),
            SQLPartOperator.custom("+"),
            SQLPartUnsafeValue(2)
        ])
        let query = SQL.insertInto(DB.Table("events"), fields: "id", "calc")
            .values
            .values(9, expression)
        #expect(query.prepare(.psql).splitted.query == #"INSERT INTO "events" ("id", "calc") VALUES ($1, $2+$3)"#)
        #expect(query.prepare(.psql).plain == #"INSERT INTO "events" ("id", "calc") VALUES (9, 1+2)"#)
        #expect(!hasDirectInsert(query.prepareObserving(.psql)))
    }

    @Test("Non-bound assignment does not shift later assignment or WHERE indices")
    func nonBoundAssignmentDoesNotShiftLaterIndices() throws {
        let query = SQL.update(DB.Table("events"))
            .set[items:
                DB.Column("title") == SQLableParts(parts: SQLPartSafeValue("fixed")),
                DB.Column("count") == 5
            ]
            .where(DB.Column("id") == 7)
        let update = try #require(directUpdate(in: query.prepareObserving(.psql)))
        #expect(update.assignments.map(\.column.column) == ["title", "count"])
        #expect(update.assignments.map(\.bindingIndex) == [nil, 0])
        guard case .andEqualities(let equalities) = update.predicate else {
            Issue.record("Expected an exact WHERE mapping")
            return
        }
        #expect(equalities.equalities.map(\.column.column) == ["id"])
        #expect(equalities.equalities.map(\.bindingIndex) == [1])
        #expect(query.prepareObserving(.psql).prepared.splitted.values.count == 2)
    }

    @Test("Same stored Row reused in one VALUES block embeds distinct occurrences without collision")
    func sameRowReusedInOneValuesBlockEmbedsWithoutCollision() throws {
        let row = Row(1)
        let insert = Insert(DB.Table("events")) {
            Columns { "id" }
            Values { row; row }
        }
        let embeddedIds = flatTrackedOccurrenceIds(in: insert.parts)
        #expect(embeddedIds.count == 2)
        #expect(Set(embeddedIds).count == 2)

        let observed = insert.prepareObserving(.psql)
        #expect(insert.prepare(.psql).plain == #"INSERT INTO "events" ("id") VALUES (1), (1)"#)
        #expect(observed.prepared.splitted.query == #"INSERT INTO "events" ("id") VALUES ($1), ($2)"#)
        #expect(!hasDirectInsert(observed))
    }

    @Test("MERGE statements stay without direct DML trace")
    func mergeStatementStaysWithoutDirectDMLTrace() {
        let query = SQL.merge(
            into: DB.Table("events"),
            using: DB.Table("event_source"),
            on: DB.Column("events.id") == DB.Column("event_source.id")
        )
        #expect(query.prepare(.duck).plain.contains("MERGE INTO"))
        #expect(!hasDirectInsert(query.prepareObserving(.duck)))
        #expect(!hasDirectUpdate(query.prepareObserving(.duck)))
        #expect(!hasDirectDelete(query.prepareObserving(.duck)))
    }

    @Test("Direct DML shapes keep cross-dialect semantic parity and custom dialect fails closed")
    func crossDialectParityMatrixForDirectDMLShapes() throws {
        let insert = SQL.insertInto(DB.Table("events"), fields: "id", "name")
            .values
            .values(7, "seven")
        let update = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "seven"]
            .where(DB.Column("id") == 7)
        let delete = SQL.delete(from: DB.Table("events"))
            .where(DB.Column("id") == 7)

        var insertRelations: [SQLPreparationRelationReference] = []
        var updateRelations: [SQLPreparationRelationReference] = []
        var deleteRelations: [SQLPreparationRelationReference] = []
        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let insertObserved = insert.prepareObserving(dialect)
            let insertTrace = try #require(directInsert(in: insertObserved))
            insertRelations.append(insertTrace.relation)
            #expect(insertTrace.values.map(\.column.column) == ["id", "name"])
            #expect(insertTrace.values.map(\.bindingIndex) == [0, 1])
            #expect(insertObserved.prepared.splitted.values.count == 2)

            let updateObserved = update.prepareObserving(dialect)
            let updateTrace = try #require(directUpdate(in: updateObserved))
            updateRelations.append(updateTrace.relation)
            #expect(updateTrace.assignments.map(\.column.column) == ["name"])
            #expect(updateTrace.assignments.map(\.bindingIndex) == [0])
            guard case .andEqualities(let whereEqualities) = updateTrace.predicate else {
                Issue.record("Expected an exact WHERE mapping for \(dialect)")
                return
            }
            #expect(whereEqualities.equalities.map(\.bindingIndex) == [1])
            #expect(updateObserved.prepared.splitted.values.count == 2)

            let deleteObserved = delete.prepareObserving(dialect)
            let deleteTrace = try #require(directDelete(in: deleteObserved))
            deleteRelations.append(deleteTrace.relation)
            guard case .andEqualities(let deleteEqualities) = deleteTrace.predicate else {
                Issue.record("Expected an exact DELETE WHERE mapping for \(dialect)")
                return
            }
            #expect(deleteEqualities.equalities.map(\.bindingIndex) == [0])
            #expect(deleteObserved.prepared.splitted.values.count == 1)

            #expect(!hasDirectInsert(updateObserved))
            #expect(!hasDirectUpdate(deleteObserved))
        }
        #expect(Set(insertRelations).count == 1)
        #expect(Set(updateRelations).count == 1)
        #expect(Set(deleteRelations).count == 1)

        for query in [insert, update, delete] {
            guard case .unavailable = query.prepareObserving(DMLCustomDialect()).preparationTrace else {
                Issue.record("Expected a custom dialect to stay unavailable for every direct DML shape")
                return
            }
        }
    }

    // MARK: - Correction Task 01: DML single-snapshot evaluation regressions

    @Test("Fluent INSERT semantic construction reads a stateful receiver exactly once")
    func fluentInsertReadsStatefulReceiverExactlyOnce() throws {
        let receiver = DMLStatefulSQLable { _ in [SQLStructuralFramePart(region: .statement)] }
        let query = receiver.insertInto(DB.Table("events"), fields: "id", "name")
            .values
            .values(7, "seven")

        #expect(receiver.evaluationCount == 1)
        let insert = try #require(directInsert(in: query.prepareObserving(.psql)))
        #expect(insert.relation.table == "events")
        #expect(insert.values.map(\.column.column) == ["id", "name"])
        #expect(insert.values.map(\.bindingIndex) == [0, 1])
        #expect(query.prepare(.psql).plain == #"INSERT INTO "events" ("id", "name") VALUES (7, 'seven')"#)
    }

    @Test("Fluent INSERT reads its direct target exactly once")
    func fluentInsertReadsDirectTargetExactlyOnce() throws {
        let target = DMLStatefulSQLable { _ in [SQLPartTable("events")] }
        let query = SQL.insertInto(target, fields: "id")
            .values
            .values(7)

        #expect(target.evaluationCount == 1)
        let insert = try #require(directInsert(in: query.prepareObserving(.psql)))
        #expect(insert.relation.table == "events")
        #expect(insert.values.map(\.column.column) == ["id"])
        #expect(insert.values.map(\.bindingIndex) == [0])
        #expect(query.prepare(.psql).plain == #"INSERT INTO "events" ("id") VALUES (7)"#)
    }

    @Test("Fluent UPDATE reads its receiver exactly once")
    func fluentUpdateReadsReceiverExactlyOnce() throws {
        let receiver = DMLStatefulSQLable { _ in [SQLStructuralFramePart(region: .statement)] }
        let query = receiver.update([DB.Table("events")])
            .set[items: DB.Column("name") == "seven"]

        #expect(receiver.evaluationCount == 1)
        let update = try #require(directUpdate(in: query.prepareObserving(.psql)))
        #expect(update.relation.table == "events")
        #expect(update.assignments.map(\.column.column) == ["name"])
        #expect(update.assignments.map(\.bindingIndex) == [0])
        #expect(query.prepare(.psql).splitted.query == #"UPDATE "events" SET "name" = $1"#)
    }

    @Test("Fluent UPDATE reads its direct target exactly once")
    func fluentUpdateReadsDirectTargetExactlyOnce() throws {
        let target = DMLStatefulSQLable { _ in [SQLPartTable("events")] }
        let query = SQL.update([target])
            .set[items: DB.Column("name") == "seven"]

        #expect(target.evaluationCount == 1)
        let update = try #require(directUpdate(in: query.prepareObserving(.psql)))
        #expect(update.relation.table == "events")
        #expect(update.assignments.map(\.column.column) == ["name"])
        #expect(query.prepare(.psql).splitted.query == #"UPDATE "events" SET "name" = $1"#)
    }

    @Test("Fluent DELETE reads its receiver exactly once")
    func fluentDeleteReadsReceiverExactlyOnce() throws {
        let receiver = DMLStatefulSQLable { _ in [SQLStructuralFramePart(region: .statement)] }
        let query = receiver.delete(from: DB.Table("events"))

        #expect(receiver.evaluationCount == 1)
        let delete = try #require(directDelete(in: query.prepareObserving(.psql)))
        #expect(delete.relation.table == "events")
        #expect(delete.predicate == .none)
        #expect(query.prepare(.psql).plain == #"DELETE FROM "events""#)
    }

    @Test("Fluent DELETE reads its direct target exactly once")
    func fluentDeleteReadsDirectTargetExactlyOnce() throws {
        let target = DMLStatefulSQLable { _ in [SQLPartTable("events")] }
        let query = SQL.delete(from: target)

        #expect(target.evaluationCount == 1)
        let delete = try #require(directDelete(in: query.prepareObserving(.psql)))
        #expect(delete.relation.table == "events")
        #expect(delete.predicate == .none)
        #expect(query.prepare(.psql).plain == #"DELETE FROM "events""#)
    }

    @Test("A changing UPDATE target is captured once and semantics match the emitted table")
    func changingUpdateTargetStaysConsistentWithEmittedSQL() throws {
        let target = DMLStatefulSQLable { evaluation in
            evaluation == 1 ? [SQLPartTable("events_a")] : [SQLPartTable("events_b")]
        }
        let query = SQL.update([target])
            .set[items: DB.Column("name") == "seven"]

        #expect(target.evaluationCount == 1)
        let observed = query.prepareObserving(.psql)
        #expect(target.evaluationCount == 1)
        #expect(observed.prepared.splitted.query == #"UPDATE "events_a" SET "name" = $1"#)
        let update = try #require(directUpdate(in: observed))
        #expect(update.relation.table == "events_a")
    }

    @Test("A changing DELETE target is captured once and semantics match the emitted table")
    func changingDeleteTargetStaysConsistentWithEmittedSQL() throws {
        let target = DMLStatefulSQLable { evaluation in
            evaluation == 1 ? [SQLPartTable("events_a")] : [SQLPartTable("events_b")]
        }
        let query = SQL.delete(from: target)

        #expect(target.evaluationCount == 1)
        let observed = query.prepareObserving(.psql)
        #expect(target.evaluationCount == 1)
        #expect(observed.prepared.plain == #"DELETE FROM "events_a""#)
        let delete = try #require(directDelete(in: observed))
        #expect(delete.relation.table == "events_a")
    }

    @Test("Preparation and observation never re-read captured receiver or target probes")
    func preparationNeverRereadsCapturedReceiverOrTargetProbes() throws {
        let insertReceiver = DMLStatefulSQLable { _ in [SQLStructuralFramePart(region: .statement)] }
        let insertTarget = DMLStatefulSQLable { _ in [SQLPartTable("events")] }
        let insert = insertReceiver.insertInto(insertTarget, fields: "id")
            .values
            .values(7)
        let updateTarget = DMLStatefulSQLable { _ in [SQLPartTable("events")] }
        let update = SQL.update([updateTarget])
            .set[items: DB.Column("name") == "seven"]
        let deleteTarget = DMLStatefulSQLable { _ in [SQLPartTable("events")] }
        let delete = SQL.delete(from: deleteTarget)
            .where(DB.Column("id") == 7)

        #expect(insertReceiver.evaluationCount == 1)
        #expect(insertTarget.evaluationCount == 1)
        #expect(updateTarget.evaluationCount == 1)
        #expect(deleteTarget.evaluationCount == 1)

        for dialect in [SQLDialect.psql, .mysql, .duck] {
            #expect(insert.prepare(dialect).plain == insert.prepareObserving(dialect).prepared.plain)
            #expect(update.prepare(dialect).plain == update.prepareObserving(dialect).prepared.plain)
            #expect(delete.prepare(dialect).plain == delete.prepareObserving(dialect).prepared.plain)
        }

        #expect(insertReceiver.evaluationCount == 1)
        #expect(insertTarget.evaluationCount == 1)
        #expect(updateTarget.evaluationCount == 1)
        #expect(deleteTarget.evaluationCount == 1)

        let insertTrace = try #require(directInsert(in: insert.prepareObserving(.psql)))
        #expect(insertTrace.relation.table == "events")
        let updateTrace = try #require(directUpdate(in: update.prepareObserving(.psql)))
        #expect(updateTrace.relation.table == "events")
        let deleteTrace = try #require(directDelete(in: delete.prepareObserving(.psql)))
        #expect(deleteTrace.relation.table == "events")
    }

    @Test("Ordinary direct DML through the corrected paths keeps psql, mysql, and duck bytes")
    func correctedDirectDMLKeepsCrossDialectBytes() {
        let insert = SQL.insertInto(DB.Table("events"), fields: "id", "name")
            .values
            .values(7, "seven")
        let update = SQL.update(DB.Table("events"))
            .set[items: DB.Column("name") == "seven"]
            .where(DB.Column("id") == 7)
        let delete = SQL.delete(from: DB.Table("events"))
            .where(DB.Column("id") == 7)

        #expect(insert.prepare(.psql).plain == #"INSERT INTO "events" ("id", "name") VALUES (7, 'seven')"#)
        #expect(insert.prepare(.mysql).plain == "INSERT INTO events (id, name) VALUES (7, 'seven')")
        #expect(insert.prepare(.duck).plain == #"INSERT INTO "events" ("id", "name") VALUES (7, 'seven')"#)

        #expect(update.prepare(.psql).plain == #"UPDATE "events" SET "name" = 'seven' WHERE "id" = 7"#)
        #expect(update.prepare(.mysql).plain == "UPDATE events SET name = 'seven' WHERE id = 7")
        #expect(update.prepare(.duck).plain == #"UPDATE "events" SET "name" = 'seven' WHERE "id" = 7"#)

        #expect(delete.prepare(.psql).plain == #"DELETE FROM "events" WHERE "id" = 7"#)
        #expect(delete.prepare(.mysql).plain == "DELETE FROM events WHERE id = 7")
        #expect(delete.prepare(.duck).plain == #"DELETE FROM "events" WHERE "id" = 7"#)
    }

    private func directUpdate(in observed: SQLObservedPrepared) -> SQLPreparationUpdateTrace? {
        guard case .complete(let semantics) = observed.preparationTrace,
              case .directUpdate(let update) = semantics.statement else {
            Issue.record("Expected a complete direct UPDATE trace")
            return nil
        }
        return update
    }

    private func hasDirectUpdate(_ observed: SQLObservedPrepared) -> Bool {
        guard case .complete(let semantics) = observed.preparationTrace,
              case .directUpdate = semantics.statement else {
            return false
        }
        return true
    }

    private func directInsert(in observed: SQLObservedPrepared) -> SQLPreparationInsertTrace? {
        guard case .complete(let semantics) = observed.preparationTrace,
              case .directInsert(let insert) = semantics.statement else {
            Issue.record("Expected a complete direct INSERT trace")
            return nil
        }
        return insert
    }

    private func hasDirectInsert(_ observed: SQLObservedPrepared) -> Bool {
        guard case .complete(let semantics) = observed.preparationTrace,
              case .directInsert = semantics.statement else {
            return false
        }
        return true
    }

    private func trackedOccurrenceIds(in parts: [SQLPart]) -> [SQLPreparationOccurrenceId] {
        parts.flatMap { (part) -> [SQLPreparationOccurrenceId] in
            guard let frame = part as? SQLStructuralFramePart else { return [] }
            return frame.children.compactMap {
                ($0 as? SQLPartUnsafeValue)?.preparationOccurrenceId
            }
        }
    }

    /// Collects tracked occurrence ids from flat statement parts and from the
    /// children of single statement frames, covering Row fields, declarative
    /// Insert parts, and Values parts alike.
    private func flatTrackedOccurrenceIds(in parts: [SQLPart]) -> [SQLPreparationOccurrenceId] {
        parts.flatMap { (part) -> [SQLPreparationOccurrenceId] in
            if let frame = part as? SQLStructuralFramePart {
                return frame.children.compactMap {
                    ($0 as? SQLPartUnsafeValue)?.preparationOccurrenceId
                }
            }
            return [part].compactMap {
                ($0 as? SQLPartUnsafeValue)?.preparationOccurrenceId
            }
        }
    }

    private func rowFieldOccurrenceIds(_ row: Row) -> [SQLPreparationOccurrenceId] {
        row.fields.flatMap { (field) -> [SQLPreparationOccurrenceId] in
            guard case .expression(let fieldParts) = field else { return [] }
            return fieldParts.compactMap {
                ($0 as? SQLPartUnsafeValue)?.preparationOccurrenceId
            }
        }
    }

}

private final class DMLCustomDialect: SQLDialect {}

/// A custom RowField whose parts are superficially identical to the canonical
/// predicate rendering but carries no internal trusted carrier.
private struct DMLPredicateLookalikeField: RowField {
    let parts: [SQLPart]

    var rowFieldValue: RowFieldValue { .expression(parts) }
}

/// A custom RowField that emits the same already-tracked occurrence twice.
private struct DMLSharedTrackedField: RowField {
    let part: SQLPart

    var rowFieldValue: RowFieldValue { .expression([part, part]) }
}

/// A custom RowField that emits one already-tracked occurrence it does not own.
private struct DMLStrayTrackedField: RowField {
    let part: SQLPart

    var rowFieldValue: RowFieldValue { .expression([part]) }
}

/// A stateful SQLable probe that counts every `.parts` evaluation and can
/// return different parts on later reads.
private final class DMLStatefulSQLable: SQLable {
    private let builder: (Int) -> [SQLPart]
    private(set) var evaluationCount = 0

    init(builder: @escaping (Int) -> [SQLPart]) {
        self.builder = builder
    }

    var parts: [SQLPart] {
        evaluationCount += 1
        return builder(evaluationCount)
    }
}
