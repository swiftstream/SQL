import Foundation

/// Conservative structural facts used by preparation semantics.
///
/// These extractors only inspect the parts already captured by their caller.
/// They never evaluate a SQLable or infer structure from rendered SQL.
enum _SQLPreparationStructure {
    static func directRelation(
        in parts: [SQLPart]
    ) -> SQLPreparationRelationReference? {
        guard parts.count == 1, let part = parts.first else {
            return nil
        }

        if let table = part as? SQLPartTable {
            return SQLPreparationRelationReference(
                catalog: table.catalog,
                schema: table.schema,
                table: table.table
            )
        }

        if let table = part as? SQLPartTableWithAlias {
            return SQLPreparationRelationReference(
                catalog: table.catalog,
                schema: table.schema,
                table: table.table
            )
        }

        return nil
    }

    static func directColumn(
        in parts: [SQLPart]
    ) -> SQLPreparationColumnReference? {
        guard parts.count == 1,
              let keyPath = parts.first as? SQLPartKeyPath,
              keyPath.paths.count == 1,
              let column = keyPath.paths.first,
              !column.isEmpty,
              !keyPath.asText else {
            return nil
        }

        return SQLPreparationColumnReference(
            catalog: keyPath.catalog,
            schema: keyPath.schema,
            table: keyPath.table,
            column: column
        )
    }

    /// Recognizes only the current exact library-owned star shapes.
    /// Modifiers and expression wrappers deliberately fail closed.
    static func isCanonicalStar(in parts: [SQLPart]) -> Bool {
        if parts.count == 1 {
            guard let star = parts.first as? SQLPartOperator else {
                return false
            }
            return star.isCanonicalStarForPreparation && star._value == "*"
        }

        guard (parts.count == 2 || parts.count == 3),
              let star = parts[1] as? SQLPartOperator,
              star.isCanonicalStarForPreparation,
              star._value == ".*",
              directRelation(in: [parts[0]]) != nil else {
            return false
        }

        if parts.count == 3 {
            guard let trailingSpace = parts[2] as? SQLPartOperator,
                  trailingSpace._value == " " else {
                return false
            }
        }

        return true
    }
}
