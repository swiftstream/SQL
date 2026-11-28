import Testing
@testable import SQL

@Suite("Preparation semantic structure")
struct PreparationSemanticStructureTests {
    @Test("Only one exact table part produces a direct relation")
    func directRelationExtraction() {
        let table = DB.Table("events")
        #expect(_SQLPreparationStructure.directRelation(in: table.parts)
            == SQLPreparationRelationReference(catalog: nil, schema: nil, table: "events"))

        let catalogSchemaTable = DB.Schema("public")
            .inCatalog(DB.Catalog("analytics"))
            .table("events")
        #expect(_SQLPreparationStructure.directRelation(in: catalogSchemaTable.parts)
            == SQLPreparationRelationReference(
                catalog: "analytics",
                schema: "public",
                table: "events"
            ))

        let aliased = SQLableParts(parts: SQLPartTableWithAlias(
            schema: "public",
            table: "events",
            alias: "e",
            catalog: "analytics"
        ))
        #expect(_SQLPreparationStructure.directRelation(in: aliased.parts)
            == SQLPreparationRelationReference(
                catalog: "analytics",
                schema: "public",
                table: "events"
            ))
    }

    @Test("Relation extraction rejects aliases, text, and extra parts")
    func relationRejection() {
        #expect(_SQLPreparationStructure.directRelation(in: [SQLPartAlias("events")]) == nil)
        #expect(_SQLPreparationStructure.directRelation(in: [SQLPartOperator("events")]) == nil)
        #expect(_SQLPreparationStructure.directRelation(in: [
            SQLPartTable("events"), SQLPartOperator(","), SQLPartTable("users")
        ]) == nil)
        #expect(_SQLPreparationStructure.directRelation(in: [
            SQLPartTable("events"), SQLPartOperator(" ")
        ]) == nil)
    }

    @Test("Only one direct key path segment produces a column")
    func directColumnExtraction() {
        #expect(_SQLPreparationStructure.directColumn(in: DB.Column("id").parts)
            == SQLPreparationColumnReference(
                catalog: nil,
                schema: nil,
                table: nil,
                column: "id"
            ))

        let qualified = DB.Schema("public")
            .inCatalog(DB.Catalog("analytics"))
            .table("events")
            .column("created_at")
        #expect(_SQLPreparationStructure.directColumn(in: qualified.parts)
            == SQLPreparationColumnReference(
                catalog: "analytics",
                schema: "public",
                table: "events",
                column: "created_at"
            ))
    }

    @Test("Column extraction rejects nested, transformed, raw, and composite forms")
    func columnRejection() {
        #expect(_SQLPreparationStructure.directColumn(in: [SQLPartKeyPath(paths: [])]) == nil)
        #expect(_SQLPreparationStructure.directColumn(in: DB.Column("payload", "score").parts) == nil)
        #expect(_SQLPreparationStructure.directColumn(in: [
            SQLPartKeyPath(paths: ["payload", "score"])
        ]) == nil)
        #expect(_SQLPreparationStructure.directColumn(in: [
            SQLPartKeyPath(paths: ["payload"], asText: true)
        ]) == nil)
        #expect(_SQLPreparationStructure.directColumn(in: [SQLPartOperator("id")]) == nil)
        #expect(_SQLPreparationStructure.directColumn(in: [SQLPartColumn("id")]) == nil)
        #expect(_SQLPreparationStructure.directColumn(in: [
            SQLPartKeyPath(paths: ["id"]), SQLPartOperator(" + "), SQLPartKeyPath(paths: ["1"])
        ]) == nil)
        #expect(_SQLPreparationStructure.directColumn(in: [SQLPartKeyPath(paths: [""])]) == nil)
    }

    @Test("Canonical star provenance is private, copied, and shape checked")
    func canonicalStarProvenance() {
        let unqualified = SQL.asterisk
        let qualified = DB.Table("events").*
        let unqualifiedParts = visibleParts(of: unqualified)
        let qualifiedParts = visibleParts(of: qualified)
        let unqualifiedStar = unqualifiedParts.compactMap { $0 as? SQLPartOperator }.last
        let qualifiedStar = qualifiedParts.compactMap { $0 as? SQLPartOperator }.first {
            $0._value == ".*"
        }

        #expect(unqualifiedStar?.semanticRole == .starProjection)
        #expect(qualifiedStar?.semanticRole == .starProjection)
        #expect(_SQLPreparationStructure.isCanonicalStar(in: unqualifiedParts))
        #expect(_SQLPreparationStructure.isCanonicalStar(in: qualifiedParts))

        guard let unqualifiedStar, let qualifiedStar else { return }
        let copiedUnqualified = unqualifiedStar
        let copiedQualified = qualifiedStar
        #expect(copiedUnqualified.isCanonicalStarForPreparation)
        #expect(copiedQualified.isCanonicalStarForPreparation)
        #expect(copiedUnqualified == SQLPartOperator("*", semanticRole: .starProjection))

        let forgedStar = SQLPartOperator("*", semanticRole: .starProjection)
        let forgedQualifiedStar = SQLPartOperator(".*", semanticRole: .starProjection)
        let rawStar = SQLPartOperator("*")
        #expect(!forgedStar.isCanonicalStarForPreparation)
        #expect(!forgedQualifiedStar.isCanonicalStarForPreparation)
        #expect(!rawStar.isCanonicalStarForPreparation)
        #expect(!_SQLPreparationStructure.isCanonicalStar(in: [forgedStar]))
        #expect(!_SQLPreparationStructure.isCanonicalStar(in: [forgedQualifiedStar]))
        #expect(!_SQLPreparationStructure.isCanonicalStar(in: [rawStar]))

        let modifiedParts = unqualifiedParts + [
            SQLStarExcludePart(columnNames: ["secret"], semanticRole: .starProjection)
        ]
        #expect(!_SQLPreparationStructure.isCanonicalStar(in: modifiedParts))
    }

    @Test("Canonical star SQL remains exact across supported dialects")
    func canonicalStarRenderingCompatibility() {
        let unqualified = SQL.asterisk
        let qualified = DB.Table("events").*

        #expect(unqualified.prepare(.psql).plain == "*")
        #expect(unqualified.prepare(.mysql).plain == "*")
        #expect(unqualified.prepare(.duck).plain == "*")
        #expect(qualified.prepare(.psql).plain == #""events".* "#)
        #expect(qualified.prepare(.mysql).plain == "events.* ")
        #expect(qualified.prepare(.duck).plain == #""events".* "#)
    }

    private func visibleParts(of value: SQLable) -> [SQLPart] {
        if let frame = value.parts.first as? SQLStructuralFramePart {
            return frame.children
        }
        return value.parts
    }
}
