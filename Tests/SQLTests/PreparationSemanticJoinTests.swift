import Foundation
import Testing
@testable import SQL

@Suite("Preparation semantic JOIN safety")
struct PreparationSemanticJoinTests {
    @Test("Canonical fluent JOINs preserve context and drop direct SELECT detail")
    func safeFluentJoinForms() throws {
        let users = DB.Table("users")
        let profiles = DB.Table("profiles")
        let on = users.column("id") == profiles.column("user_id")

        let left = SQL.select(users.column("id")).from(users).join(.left, profiles, on: on)
        let innerUsing = SQL.select(users.column("id")).from(users)
            .join(.inner, profiles, using: [users.column("id")])
        let cross = SQL.select(users.column("id")).from(users).join(.cross, profiles)

        for query in [left, innerUsing, cross] {
            for dialect in [SQLDialect.psql, .mysql, .duck] {
                let semantics = try #require(completeSemantics(query, dialect: dialect))
                #expect(semantics.connectionContext == .preserving)
                #expect(semantics.statement == .unavailable)
            }
        }

        let bound = SQL.select(users.column("id")).from(users).join(
            .left,
            profiles,
            on: (users.column("id") == 7) && (profiles.column("tenant") == "north")
        )
        #expect(bound.prepare(.psql).splitted.query ==
            #"SELECT "users"."id" FROM "users" LEFT JOIN "profiles" ON "users"."id" = $1 AND "profiles"."tenant" = $2"#)
        #expect(bound.prepare(.mysql).splitted.query ==
            "SELECT users.id FROM users LEFT JOIN profiles ON users.id = ? AND profiles.tenant = ?")
        #expect(bound.prepare(.duck).splitted.query ==
            #"SELECT "users"."id" FROM "users" LEFT JOIN "profiles" ON "users"."id" = $1 AND "profiles"."tenant" = $2"#)
        #expect(bound.prepare(.psql).splitted.values.map { String(describing: $0) } == ["7", "north"])
    }

    @Test("Conditionless POSITIONAL JOIN preserves Duck context")
    func conditionlessPositionalJoinPreservesDuckContext() throws {
        let base = SQL.select(DB.Column("id")).from(DB.Table("left_table"))
        let query = base.join(.positional, DB.Table("right_table"))
        let semantics = try #require(completeSemantics(query, dialect: .duck))

        #expect(semantics.connectionContext == .preserving)
        #expect(semantics.statement == .unavailable)
    }

    @Test("Custom JoinState defaults retain JOIN spacing and fail closed")
    func customJoinStateDefaultIsUnsafeContinuation() {
        let state = ExternalJoinState()
        let item = state.asFromItem()
        #expect(item.kind == .joinContinuation)
        #expect(item.joinFragmentMetadata?.safety == .unsafe)
        #expect(item.joinFragmentMetadata?.references.isEmpty == true)

        let sourceItem = FromBuilder.FromItem(kind: .source, parts: DB.Table("users").parts)
        let partial = FromBuilder.Partial<ExternalJoinState>(completed: [sourceItem], current: state)
        let from: FromBuilder.Result = FromBuilder.buildFinalResult(partial)
        #expect(from.prepare(.psql).plain == #"FROM "users" JOIN "profiles""#)
    }

    @Test("Public JOIN mode lookalikes cannot forge canonical provenance")
    func publicModesRemainUntrusted() throws {
        let base = SQL.select(DB.Column("id")).from(DB.Table("users"))
        let table = DB.Table("profiles")
        let trustedPredicate = DB.Column("id") == DB.Column("user_id")
        let lookalikes = [
            JoinMode([.custom("LEFT"), .space, .join]),
            JoinMode([.custom("CUSTOM"), .space, .join, .space, .custom("ODD")])
        ]

        for mode in lookalikes {
            #expect(!mode.hasCanonicalProvenance)
            let semantics = try #require(completeSemantics(base.join(mode, table, on: trustedPredicate)))
            #expect(semantics.connectionContext == .unknown)
            #expect(semantics.statement == .unavailable)
        }

        #expect(JoinMode.left.hasCanonicalProvenance)
        #expect(JoinMode(JoinMode.left.parts).hasCanonicalProvenance == false)
        let shippedModes: [JoinMode] = [
            .none, .left, .leftLateral, .leftOuter, .leftOuterLateral,
            .right, .rightLateral, .rightOuter, .rightOuterLateral,
            .inner, .outer, .cross, .crossLateral, .full, .fullOuter,
            .semi, .anti, .asOf, .asOfLeft, .positional, .natural,
            .naturalInner, .naturalLeft, .naturalRight, .naturalFull, .naturalFullOuter
        ]
        #expect(shippedModes.allSatisfy { $0.hasCanonicalProvenance })
    }

    @Test("Raw and custom JOIN sources remain unsafe even with table-shaped parts")
    func unsafeSourcesFailClosed() throws {
        let base = SQL.select(DB.Column("id")).from(DB.Table("users"))
        let on = DB.Column("id") == DB.Column("user_id")
        let custom = JoinLookalikeSource()

        let sources: [SQLable] = [SQL.raw("profiles"), custom]
        for source in sources {
            let semantics = try #require(completeSemantics(base.join(.left, source, on: on)))
            #expect(semantics.connectionContext == .unknown)
            #expect(semantics.statement == .unavailable)
        }
    }

    @Test("Raw and public mutable JOIN predicates remain unsafe")
    func unsafePredicatesFailClosed() throws {
        let base = SQL.select(DB.Column("id")).from(DB.Table("users"))
        let table = DB.Table("profiles")
        let predicates: [SQLable] = [
            SQL.raw("users.id = profiles.user_id"),
            JoinLookalikePredicate(),
            SQLPredicate(operator: .equal, lhs: DB.Column("id"), rhs: DB.Column("user_id"))
        ]

        for predicate in predicates {
            let semantics = try #require(completeSemantics(base.join(.left, table, on: predicate)))
            #expect(semantics.connectionContext == .unknown)
            #expect(semantics.statement == .unavailable)
        }

        let canonical = try #require(completeSemantics(
            base.join(.left, table, on: DB.Column("id") == DB.Column("user_id"))
        ))
        #expect(canonical.connectionContext == .preserving)
    }

    @Test("A trusted nested statement can be a safe JOIN source")
    func trustedNestedStatementSource() throws {
        let nested = SQL.select(DB.Column("id")).from(DB.Table("profiles"))
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("users"))
            .join(.left, nested, on: DB.Column("id") == DB.Column("user_id"))
        let semantics = try #require(completeSemantics(query))
        #expect(semantics.connectionContext == .preserving)
        #expect(semantics.statement == .unavailable)
    }

    @Test("A nested statement with unknown context is not a safe JOIN source")
    func unknownNestedStatementSource() throws {
        let nested = SQL.select(DB.Column("id")).from(SQL.raw("profiles"))
        let query = SQL.select(DB.Column("id"))
            .from(DB.Table("users"))
            .join(.left, nested, on: DB.Column("id") == DB.Column("user_id"))
        let semantics = try #require(completeSemantics(query))
        #expect(semantics.connectionContext == .unknown)
        #expect(semantics.statement == .unavailable)
    }

    @Test("Manually appended JOIN text cannot forge preserving context")
    func manualJoinTextCannotForgeSafety() throws {
        let base = SQL.select(DB.Column("id")).from(DB.Table("users"))
        let manual = base.raw("LEFT JOIN profiles ON users.id = profiles.user_id")
        #expect(completeSemantics(manual)?.connectionContext != .preserving)
    }

    @Test("QueryParts preserves canonical JOIN safety through storage, copy, and lowering")
    func queryPartsJoinParityAndCopy() throws {
        let base = SQL.select(DB.Column("id")).from(DB.Table("users"))
        let predicate: SQLable = DB.Column("id") == 7
        let parts = QueryParts()
        parts.joins.append(SQLJoinBuilder(.left, DB.Table("profiles"), on: predicate))
        let storedID = trackedIDs(in: parts.joins[0].predicates?.parts ?? []).first
        let copy = parts.copy()
        #expect(copy.joins[0].mode.hasCanonicalProvenance)
        #expect(trackedIDs(in: copy.joins[0].predicates?.parts ?? []).first == storedID)

        let originalLoweringIDs = trackedIDs(in: parts.appended(to: base).parts)
        let copiedLoweringIDs = trackedIDs(in: copy.appended(to: base).parts)
        #expect(originalLoweringIDs.count == 1)
        #expect(copiedLoweringIDs.count == 1)
        #expect(originalLoweringIDs.first != copiedLoweringIDs.first)

        let safe = try #require(completeSemantics(parts.appended(to: base)))
        #expect(safe.connectionContext == .preserving)
        #expect(safe.statement == .unavailable)
        let fluent = base.join(.left, DB.Table("profiles"), on: predicate)
        for dialect in [SQLDialect.psql, .mysql, .duck] {
            #expect(parts.appended(to: base).prepare(dialect).plain == fluent.prepare(dialect).plain)
            #expect(parts.appended(to: base).prepare(dialect).splitted.values.map { String(describing: $0) } == ["7"])
        }
        let unsafeParts = QueryParts()
        unsafeParts.joins.append(SQLJoinBuilder(.left, JoinLookalikeSource(), on: predicate))
        let unsafe = try #require(completeSemantics(unsafeParts.appended(to: base)))
        #expect(unsafe.connectionContext == .unknown)
        #expect(unsafe.statement == .unavailable)
    }

    @Test("Declarative JOIN captures canonical mode and source safety, including aliases")
    func declarativeJoinSourceMetadata() {
        let open = Join(.left, DB.Table("profiles"))
        #expect(open.hasCanonicalMode)
        #expect(open.sourceIsContextSafe)
        #expect(open._joinFragmentMetadata.safety == .unsafe)
        let aliased = open.as("p")
        #expect(aliased.hasCanonicalMode)
        #expect(aliased.sourceIsContextSafe)
        #expect(aliased._joinFragmentMetadata.safety == .unsafe)

        let natural = Join(.cross, DB.Table("profiles"))
        #expect(natural._joinFragmentMetadata.safety == .safe)
        #expect(JoinMode(JoinMode.cross.parts).hasCanonicalProvenance == false)
    }

    @Test("Declarative ON and USING carry safety through FromBuilder reduction")
    func declarativeOnUsingMetadata() throws {
        let safeOn = From {
            DB.Table("users")
            Join(.left, DB.Table("profiles")).as("p")
            On(DB.Column("id") == DB.Column("user_id"))
        }
        #expect(safeOn.joinFragmentMetadata?.safety == .safe)
        #expect(safeOn.prepareObserving(.psql).preparationTrace == .unavailable)

        let publicPredicate = SQLPredicate(
            operator: .equal,
            lhs: DB.Column("id"),
            rhs: DB.Column("user_id")
        )
        let unsafeOn = From {
            DB.Table("users")
            Join(.left, DB.Table("profiles"))
            On(publicPredicate)
        }
        #expect(unsafeOn.joinFragmentMetadata?.safety == .unsafe)

        let safeUsing = From {
            DB.Table("users")
            Join(.inner, DB.Table("profiles"))
            Using(DB.Table("users").column("id"))
        }
        #expect(safeUsing.joinFragmentMetadata?.safety == .safe)

        let boundOn = From {
            DB.Table("users")
            Join(.left, DB.Table("profiles"))
            On(DB.Column("id") == 7)
        }
        let boundMetadata = try #require(boundOn.joinFragmentMetadata)
        #expect(boundMetadata.safety == .safe)
        #expect(boundMetadata.references.count == 1)
        #expect(trackedIDs(in: boundOn.parts) == boundMetadata.references.map(\.occurrenceId))
    }

    @Test("SQLBuilder consumes safe declarative JOIN metadata through the shared reducer")
    func sqlBuilderSafeOnUsingAndAliasParity() throws {
        let users = DB.Table("users")
        let profiles = DB.Table("profiles")
        let onPredicate: SQLable = DB.Column("id") == 7

        let onJoin = SQL {
            Select { SQL.asterisk }
            From {
                users
                Join(.left, profiles)
                On(onPredicate)
            }
        }
        let usingJoin = SQL {
            Select { SQL.asterisk }
            From {
                users
                Join(.inner, profiles)
                Using(users.column("id"))
            }
        }
        let aliasedJoin = SQL {
            Select { SQL.asterisk }
            From {
                users
                Join(.left, profiles).as("p")
                On(DB.Column("id") == DB.Column("user_id"))
            }
        }

        for query in [onJoin, usingJoin, aliasedJoin] {
            for dialect in [SQLDialect.psql, .mysql, .duck] {
                let semantics = try #require(completeSemantics(query, dialect: dialect))
                #expect(semantics.connectionContext == .preserving)
                #expect(semantics.statement == .unavailable)
            }
        }

        let fluent = SQL.select(SQL.asterisk)
            .from(users)
            .join(.left, profiles, on: onPredicate)
        for dialect in [SQLDialect.psql, .mysql, .duck] {
            let actual = onJoin.prepare(dialect)
            let expected = fluent.prepare(dialect)
            #expect(actual.plain == expected.plain)
            #expect(actual.splitted.query == expected.splitted.query)
            #expect(actual.splitted.values.map { String(describing: $0) }
                == expected.splitted.values.map { String(describing: $0) })
        }
        #expect(onJoin.prepare(.psql).splitted.query ==
            #"SELECT * FROM "users" LEFT JOIN "profiles" ON "id" = $1"#)
        #expect(onJoin.prepare(.mysql).splitted.query ==
            "SELECT * FROM users LEFT JOIN profiles ON id = ?")
        #expect(onJoin.prepare(.duck).splitted.query ==
            #"SELECT * FROM "users" LEFT JOIN "profiles" ON "id" = $1"#)
        #expect(usingJoin.prepare(.psql).splitted.query ==
            #"SELECT * FROM "users" INNER JOIN "profiles" USING ("id")"#)
        #expect(usingJoin.prepare(.mysql).splitted.query ==
            "SELECT * FROM users INNER JOIN profiles USING (id)")
        #expect(usingJoin.prepare(.duck).splitted.query ==
            #"SELECT * FROM "users" INNER JOIN "profiles" USING ("id")"#)
        #expect(onJoin.prepare(.psql).splitted.values.compactMap { $0 as? Int } == [7])
        #expect(onJoin.prepare(.mysql).splitted.values.compactMap { $0 as? Int } == [7])
        #expect(onJoin.prepare(.duck).splitted.values.compactMap { $0 as? Int } == [7])
        #expect(usingJoin.prepare(.psql).splitted.values.isEmpty)
    }

    @Test("SQLBuilder declarative JOIN unsafe siblings downgrade connection context")
    func sqlBuilderUnsafeJoinMetadataFailsClosed() throws {
        let users = DB.Table("users")
        let profiles = DB.Table("profiles")
        let mutablePredicate = SQLPredicate(
            operator: .equal,
            lhs: DB.Column("id"),
            rhs: DB.Column("user_id")
        )
        let fakeMode = SQL {
            Select { SQL.asterisk }
            From {
                users
                Join(JoinMode([.custom("LEFT"), .space, .join]), profiles)
                On(DB.Column("id") == DB.Column("user_id"))
            }
        }
        let rawOn = SQL {
            Select { SQL.asterisk }
            From {
                users
                Join(.left, profiles)
                On(SQL.raw("users.id = profiles.user_id"))
            }
        }
        let customOn = SQL {
            Select { SQL.asterisk }
            From {
                users
                Join(.left, profiles)
                On(JoinLookalikePredicate())
            }
        }
        let publicPredicate = SQL {
            Select { SQL.asterisk }
            From {
                users
                Join(.left, profiles)
                On(mutablePredicate)
            }
        }

        for query in [fakeMode, rawOn, customOn, publicPredicate] {
            let semantics = try #require(completeSemantics(query))
            #expect(semantics.connectionContext == .unknown)
            #expect(semantics.statement == .unavailable)
        }
    }

    @Test("SQLBuilder optional branch and array transfer safe JOIN classification")
    func sqlBuilderJoinControlFlowTransfer() throws {
        func safeFrom() -> FromBuilder.Result {
            From {
                DB.Table("users")
                Join(.left, DB.Table("profiles"))
                On(DB.Column("id") == DB.Column("user_id"))
            }
        }

        let includeJoin = true
        let optional = SQL {
            Select { SQL.asterisk }
            if includeJoin {
                safeFrom()
            }
        }
        let branch = SQL {
            Select { SQL.asterisk }
            if includeJoin {
                safeFrom()
            } else {
                safeFrom()
            }
        }
        let loop = SQL {
            Select { SQL.asterisk }
            for _ in 0..<1 {
                safeFrom()
            }
        }

        for query in [optional, branch, loop] {
            let semantics = try #require(completeSemantics(query))
            #expect(semantics.connectionContext == .preserving)
            #expect(semantics.statement == .unavailable)
        }
    }

    @Test("SQLBuilder manual JOIN-shaped parts cannot forge Task05 metadata")
    func sqlBuilderManualJoinLookalikeFailsClosed() throws {
        let manualFrom = From {
            DB.Table("users")
            SQLableParts(rawParts: [
                SQLPartOperator.custom("LEFT JOIN"),
                SQLPartOperator.space,
                SQLPartTable("profiles"),
                SQLPartOperator.space,
                SQLPartOperator.custom("ON"),
                SQLPartOperator.space,
                SQLPartOperator.custom("TRUE")
            ])
        }
        let query = SQL {
            Select { SQL.asterisk }
            manualFrom
        }
        let semantics = try #require(completeSemantics(query))
        #expect(semantics.connectionContext == .unknown)
        #expect(semantics.statement == .unavailable)
    }

    @Test("Declarative raw predicates and custom sources remain unsafe")
    func declarativeUnsafeInputs() {
        let rawOn = From {
            DB.Table("users")
            Join(.left, DB.Table("profiles"))
            On(SQL.raw("users.id = profiles.user_id"))
        }
        #expect(rawOn.joinFragmentMetadata?.safety == .unsafe)

        let customOn = From {
            DB.Table("users")
            Join(.left, DB.Table("profiles"))
            On(JoinLookalikePredicate())
        }
        #expect(customOn.joinFragmentMetadata?.safety == .unsafe)

        let customSource = From {
            DB.Table("users")
            Join(.left, JoinLookalikeSource())
            On(DB.Column("id") == DB.Column("user_id"))
        }
        #expect(customSource.joinFragmentMetadata?.safety == .unsafe)
    }

    @Test("Fluent JOIN captures stateful source and ON parts once")
    func fluentCaptureIsSingleEvaluation() {
        let sourceCounter = JoinCaptureCounter()
        let predicateCounter = JoinCaptureCounter()
        let source = StatefulJoinValue(counter: sourceCounter, capturedParts: DB.Table("profiles").parts)
        let predicate = StatefulJoinValue(
            counter: predicateCounter,
            capturedParts: (DB.Column("id") == DB.Column("user_id")).parts
        )
        _ = SQL.select(DB.Column("id"))
            .from(DB.Table("users"))
            .join(.left, source, on: predicate)
        #expect(sourceCounter.count == 1)
        #expect(predicateCounter.count == 1)
    }

    @Test("Declarative JOIN captures stateful source and ON parts once")
    func declarativeCaptureIsSingleEvaluation() {
        let sourceCounter = JoinCaptureCounter()
        let predicateCounter = JoinCaptureCounter()
        let source = StatefulJoinValue(counter: sourceCounter, capturedParts: DB.Table("profiles").parts)
        let predicate = StatefulJoinValue(
            counter: predicateCounter,
            capturedParts: (DB.Column("id") == DB.Column("user_id")).parts
        )
        let result = From {
            DB.Table("users")
            Join(.left, source)
            On(predicate)
        }
        #expect(sourceCounter.count == 1)
        #expect(predicateCounter.count == 1)
        #expect(result.joinFragmentMetadata?.safety == .unsafe)
    }

    @Test("Declarative output preserves JOIN SQL and bind order across built-in dialects")
    func declarativeSQLAndBindingsStayStable() {
        let query = From {
            DB.Table("users")
            Join(.left, DB.Table("profiles")).as("p")
            On(DB.Table("users").column("id") == 7)
        }
        let psql = query.prepare(.psql).splitted
        #expect(psql.query == #"FROM "users" LEFT JOIN "profiles" AS "p" ON "users"."id" = $1"#)
        #expect(psql.values.compactMap { $0 as? Int } == [7])
        let mysql = query.prepare(.mysql).splitted
        #expect(mysql.query == "FROM users LEFT JOIN profiles AS p ON users.id = ?")
        #expect(mysql.values.compactMap { $0 as? Int } == [7])
        let duck = query.prepare(.duck).splitted
        #expect(duck.query == #"FROM "users" LEFT JOIN "profiles" AS "p" ON "users"."id" = $1"#)
        #expect(duck.values.compactMap { $0 as? Int } == [7])
    }

    @Test("Custom dialects keep JOIN preparation semantics unavailable")
    func customDialectFailsClosed() {
        let query = SQL.select(DB.Column("id")).from(DB.Table("users"))
            .join(.left, DB.Table("profiles"), on: DB.Column("id") == DB.Column("user_id"))
        #expect(query.prepareObserving(JoinCustomDialect()).preparationTrace == .unavailable)
    }

    @Test("A canonical mode copy preserves provenance but public reconstruction does not")
    func canonicalModeCopyBoundary() {
        let canonical = JoinMode.naturalFullOuter
        let copied = canonical
        let reconstructed = JoinMode(canonical.parts)
        #expect(copied.hasCanonicalProvenance)
        #expect(!reconstructed.hasCanonicalProvenance)
        #expect(copied.parts == reconstructed.parts)
    }

    private func completeSemantics(
        _ query: SQLable,
        dialect: SQLDialect = .psql
    ) -> SQLPreparationSemantics? {
        guard case .complete(let semantics) = query.prepareObserving(dialect).preparationTrace else {
            return nil
        }
        return semantics
    }

    private func trackedIDs(in parts: [SQLPart]) -> [SQLPreparationOccurrenceId] {
        var ids: [SQLPreparationOccurrenceId] = []
        for part in parts {
            if let unsafe = part as? SQLPartUnsafeValue,
               let id = unsafe.preparationOccurrenceId {
                ids.append(id)
            } else if let frame = part as? SQLStructuralFramePart {
                ids.append(contentsOf: trackedIDs(in: frame.children))
            }
        }
        return ids
    }
}

private struct JoinLookalikeSource: SQLable {
    var parts: [SQLPart] { [SQLPartTable("profiles")] }
}

private struct JoinLookalikePredicate: SQLable {
    var parts: [SQLPart] {
        [SQLPartColumn("id"), SQLPartOperator.equal, SQLPartColumn("user_id")]
    }
}

private final class JoinCaptureCounter {
    var count = 0
}

private struct StatefulJoinValue: SQLable {
    let counter: JoinCaptureCounter
    let capturedParts: [SQLPart]

    var parts: [SQLPart] {
        counter.count += 1
        return capturedParts
    }
}

private final class JoinCustomDialect: SQLDialect {}

private struct ExternalJoinState: JoinBuilder.JoinState {
    func finalize() -> SQLable {
        SQLableParts(rawParts: [SQLPartOperator.custom("JOIN"), SQLPartOperator.space, SQLPartTable("profiles")])
    }
}
