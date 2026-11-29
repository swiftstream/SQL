//
//  SQLable+OrderBy.swift
//  SwifQL
//
//  Created by Mihael Isaev on 14/02/2019.
//

import Foundation

public struct OrderByItem: SQLable {
    // MARK: - Elements
    
    let elements: [SQLable]
    
    // MARK: - Direction
    
    public enum Direction {
        case asc, desc
        
        var `operator`: SQLPartOperator {
            switch self {
            case .asc: return .asc
            case .desc: return .desc
            }
        }
    }
    
    let direction: Direction
    
    // MARK: - Nulls
    
    public enum Nulls {
        case first, last
        
        var `operator`: SQLPartOperator {
            switch self {
            case .first: return .first
            case .last: return .last
            }
        }
    }
    
    let nulls: Nulls?
    
    // MARK: - Public static initializers

    // MARK: Direction

    /// Convenient method for situations if ascending flag is known only during runtime
    public static func direction(_ value: Direction, _ elements: SQLable..., nulls: Nulls? = nil) -> OrderByItem {
        direction(value, elements, nulls: nulls)
    }

    /// Convenient method for situations if ascending flag is known only during runtime
    public static func direction(_ value: Direction, _ elements: [SQLable], nulls: Nulls? = nil) -> OrderByItem {
        OrderByItem(elements: elements, direction: value, nulls: nulls)
    }
    
    // MARK: Ascending
    
    public static func asc(_ elements: SQLable...) -> OrderByItem {
        asc(elements, nulls: nil)
    }
    
    public static func asc(_ elements: [SQLable]) -> OrderByItem {
        asc(elements, nulls: nil)
    }
    
    public static func asc(_ elements: SQLable..., nulls: Nulls?) -> OrderByItem {
        asc(elements, nulls: nulls)
    }
    
    public static func asc(_ elements: [SQLable], nulls: Nulls?) -> OrderByItem {
        OrderByItem(elements: elements, direction: .asc, nulls: nulls)
    }
    
    // MARK: Descending
    
    public static func desc(_ elements: SQLable...) -> OrderByItem {
        desc(elements, nulls: nil)
    }
    
    public static func desc(_ elements: [SQLable]) -> OrderByItem {
        desc(elements, nulls: nil)
    }
    
    public static func desc(_ elements: SQLable..., nulls: Nulls?) -> OrderByItem {
        desc(elements, nulls: nulls)
    }
    
    public static func desc(_ elements: [SQLable], nulls: Nulls?) -> OrderByItem {
        OrderByItem(elements: elements, direction: .desc, nulls: nulls)
    }
    
    // MARK: Random
    
    /// Returns results in a random order. Hybrid operator that provides proper sintaxis acording to used language.
    public static var random: SQLHybridOperator {
        .random
    }
    
    // MARK: - SQLable
    
    public var parts: [SQLPart] {
        parts(forElementParts: elements.map(\.parts))
    }

    private func parts(forElementParts elementParts: [[SQLPart]]) -> [SQLPart] {
        var parts: [SQLPart] = []
        for (i, elementParts) in elementParts.enumerated() {
            if i > 0 {
                parts.append(o: .comma)
                parts.append(o: .space)
            }
            parts.append(contentsOf: elementParts)
        }
        parts.append(o: .space)
        parts.append(o: direction.operator)
        if let nulls = nulls {
            parts.append(o: .space)
            parts.append(o: .nulls)
            parts.append(o: .space)
            parts.append(o: nulls.operator)
        }
        return parts
    }

    func preparationSemanticCapture() -> (
        parts: [SQLPart],
        isContextSafe: Bool,
        references: [_SQLPreparationSemanticReference]
    ) {
        var elementParts: [[SQLPart]] = []
        elementParts.reserveCapacity(elements.count)
        var references: [_SQLPreparationSemanticReference] = []
        var isContextSafe = !elements.isEmpty

        for element in elements {
            let capture = _SQLPreparationSemanticInstantiation
                .captureForSemanticEmbedding(element)
            elementParts.append(capture.parts)
            if _SQLPreparationStructure.directColumn(in: capture.parts) == nil {
                isContextSafe = false
            }
            if case .trusted(let snapshot) = capture {
                references.append(contentsOf: snapshot.references)
            }
        }

        return (
            parts: parts(forElementParts: elementParts),
            isContextSafe: isContextSafe,
            references: references
        )
    }
}

//MARK: ORDER BY

extension SQLable {
    /// Order query results by some rows ascending or descending
    /// # Simple example
    /// ```swift
    /// .orderBy(.asc(\User.email), .desc(\User.firstName))
    /// ```
    /// # Raw SQL (in PostgreSQL syntax)
    /// ```sql
    /// ORDER BY "User"."email" ASC, "User"."firstName" DESC
    /// ```
    /// # Raw SQL (in MySQL syntax)
    /// ```sql
    /// ORDER BY "User"."email" ASC, "User"."firstName" DESC
    /// ```
    ///
    /// # PostgreSQL nulls example
    /// ```swift
    /// .orderBy(.asc(\User.email, nulls: .first), .desc(\User.firstName, nulls: .last))
    /// ```
    /// # Raw SQL
    /// ```sql
    /// ORDER BY "User"."email" ASC NULLS FIRST, "User"."firstName" DESC NULLS LAST
    /// ```
    ///
    /// # MySQL nulls example
    /// ```swift
    /// .orderBy(.asc(\User.email == nil, \User.email), .desc(\User.firstName != nil, \User.firstName))
    /// ```
    /// # Raw SQL
    /// ```sql
    /// ORDER BY User.email IS NULL, User.email ASC, User.firstName IS NOT NULL, User.firstName DESC
    /// ```
    ///
    
    public func orderBy(_ field: SQLHybridOperator) -> SQLable {
        let baseParts = parts
        let itemParts = field.parts
        let clause = SQLOrderByPart(
            owner: _SQLStructuralComposition.currentOwner(in: baseParts, for: .orderBy),
            items: [itemParts]
        )
        let provenance = _SQLPreparationStatementComposition.clauseProvenance(
            from: baseParts,
            payloadIsContextSafe: false,
            references: []
        )
        return _SQLStructuralComposition.semanticallyAppending(
            [SQLPartOperator.space, clause],
            to: baseParts,
            provenance: provenance
        )
    }

    public func orderBy(_ field: SQLable) -> SQLable {
        let baseParts = parts
        let capture = _SQLPreparationSemanticInstantiation
            .captureForSemanticEmbedding(field)
        let clause = SQLOrderByPart(
            owner: _SQLStructuralComposition.currentOwner(in: baseParts, for: .orderBy),
            items: [capture.parts]
        )
        let references: [_SQLPreparationSemanticReference]
        if case .trusted(let snapshot) = capture {
            references = snapshot.references
        } else {
            references = []
        }
        let provenance = _SQLPreparationStatementComposition.clauseProvenance(
            from: baseParts,
            payloadIsContextSafe: _SQLPreparationStructure.directColumn(in: capture.parts) != nil,
            references: references
        )
        return _SQLStructuralComposition.semanticallyAppending(
            [SQLPartOperator.space, clause],
            to: baseParts,
            provenance: provenance
        )
    }
    
    public func orderBy(_ fields: OrderByItem...) -> SQLable {
        orderBy(fields)
    }
    
    public func orderBy(_ fields: [OrderByItem]) -> SQLable {
        let baseParts = parts
        let capturedItems = fields.map { $0.preparationSemanticCapture() }
        let clause = SQLOrderByPart(
            owner: _SQLStructuralComposition.currentOwner(in: baseParts, for: .orderBy),
            items: capturedItems.map { $0.parts }
        )
        let provenance = _SQLPreparationStatementComposition.clauseProvenance(
            from: baseParts,
            payloadIsContextSafe: !capturedItems.isEmpty
                && capturedItems.allSatisfy { $0.isContextSafe },
            references: capturedItems.flatMap { $0.references }
        )
        return _SQLStructuralComposition.semanticallyAppending(
            [SQLPartOperator.space, clause],
            to: baseParts,
            provenance: provenance
        )
    }

}
