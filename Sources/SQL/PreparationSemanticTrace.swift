//
//  PreparationSemanticTrace.swift
//  SwifQL
//
//  Created by SwifQL contributors.
//

/// A semantic summary of one observed preparation, when the library can
/// establish that the summary is trustworthy.
public enum SQLPreparationTrace: Hashable, Sendable {
    case unavailable
    case complete(SQLPreparationSemantics)
}

/// Read-only semantic facts associated with one prepared query.
public struct SQLPreparationSemantics: Hashable, Sendable {
    public let preparedBindingCount: Int
    public let connectionContext: SQLPreparationConnectionContext
    public let statement: SQLPreparationStatementTrace
}

/// Whether the constructed SQL shape preserves the current connection context.
public enum SQLPreparationConnectionContext: Hashable, Sendable {
    case preserving
    case unknown
}

/// The statement shape that could be established for a preparation.
public enum SQLPreparationStatementTrace: Hashable, Sendable {
    case directSelect(SQLPreparationSelectTrace)
    case directInsert(SQLPreparationInsertTrace)
    case directUpdate(SQLPreparationUpdateTrace)
    case directDelete(SQLPreparationDeleteTrace)
    case unavailable
}

/// A structural relation spelling supplied to SQL.
public struct SQLPreparationRelationReference: Hashable, Sendable {
    public let catalog: String?
    public let schema: String?
    public let table: String
}

/// A structural column spelling supplied to SQL.
public struct SQLPreparationColumnReference: Hashable, Sendable {
    public let catalog: String?
    public let schema: String?
    public let table: String?
    public let column: String
}

/// The projection detail established for a direct SELECT.
public enum SQLPreparationProjectionTrace: Hashable, Sendable {
    case allColumns
    case columns([SQLPreparationColumnReference])
    case unavailable
}

/// The predicate detail established for a statement.
public enum SQLPreparationPredicateTrace: Hashable, Sendable {
    case none
    case andEqualities(SQLPreparationEqualityConjunction)
    case unavailable
}

/// Equality leaves represented by a trusted conjunction.
public struct SQLPreparationEqualityConjunction: Hashable, Sendable {
    public let equalities: [SQLPreparationEquality]
    public let hasUnrepresentedEqualities: Bool
}

/// One trusted equality and its exact prepared binding slot, when available.
public struct SQLPreparationEquality: Hashable, Sendable {
    public let column: SQLPreparationColumnReference
    public let bindingIndex: Int?
}

/// A target column and its corresponding exact prepared binding slot, if any.
public struct SQLPreparationColumnBinding: Hashable, Sendable {
    public let column: SQLPreparationColumnReference
    public let bindingIndex: Int?
}

/// Detailed facts for a directly constructed SELECT.
public struct SQLPreparationSelectTrace: Hashable, Sendable {
    public let relation: SQLPreparationRelationReference
    public let projection: SQLPreparationProjectionTrace
    public let predicate: SQLPreparationPredicateTrace
}

/// Detailed facts for a directly constructed INSERT.
public struct SQLPreparationInsertTrace: Hashable, Sendable {
    public let relation: SQLPreparationRelationReference
    public let values: [SQLPreparationColumnBinding]
}

/// Detailed facts for a directly constructed UPDATE.
public struct SQLPreparationUpdateTrace: Hashable, Sendable {
    public let relation: SQLPreparationRelationReference
    public let assignments: [SQLPreparationColumnBinding]
    public let predicate: SQLPreparationPredicateTrace
}

/// Detailed facts for a directly constructed DELETE.
public struct SQLPreparationDeleteTrace: Hashable, Sendable {
    public let relation: SQLPreparationRelationReference
    public let predicate: SQLPreparationPredicateTrace
}
