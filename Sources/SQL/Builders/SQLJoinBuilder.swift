//
//  SQLJoinBuilder.swift
//  App
//
//  Created by Mihael Isaev on 22/02/2019.
//

import Foundation

public struct JoinMode {
    let parts: [SQLPartOperator]
    let hasCanonicalProvenance: Bool
    let allowsNoCondition: Bool
    
    public init (_ parts: SQLPartOperator...) {
        self.parts = parts
        self.hasCanonicalProvenance = false
        self.allowsNoCondition = false
    }
    
    public init (_ parts: [SQLPartOperator]) {
        self.parts = parts
        self.hasCanonicalProvenance = false
        self.allowsNoCondition = false
    }

    private init(canonicalParts parts: [SQLPartOperator], allowsNoCondition: Bool = false) {
        self.parts = parts
        self.hasCanonicalProvenance = true
        self.allowsNoCondition = allowsNoCondition
    }

    private static func canonical(_ parts: SQLPartOperator..., allowsNoCondition: Bool = false) -> JoinMode {
        JoinMode(canonicalParts: parts, allowsNoCondition: allowsNoCondition)
    }
    
    public static var none: JoinMode { .canonical(.join) }
    
    public static var left: JoinMode { .canonical(.left, .space, .join) }
    public static var leftLateral: JoinMode { .canonical(.left, .space, .join, .space, .lateral) }
    
    public static var leftOuter: JoinMode { .canonical(.left, .space, .outer, .space, .join) }
    public static var leftOuterLateral: JoinMode { .canonical(.left, .space, .outer, .space, .join, .space, .lateral) }

    public static var right: JoinMode { .canonical(.right, .space, .join) }
    public static var rightLateral: JoinMode { .canonical(.right, .space, .join, .space, .lateral) }

    public static var rightOuter: JoinMode { .canonical(.right, .space, .outer, .space, .join) }
    public static var rightOuterLateral: JoinMode { .canonical(.right, .space, .outer, .space, .join, .space, .lateral) }

    public static var inner: JoinMode { .canonical(.inner, .space, .join) }
    public static var outer: JoinMode { .canonical(.outer, .space, .join) }
    
    public static var cross: JoinMode { .canonical(.cross, .space, .join, allowsNoCondition: true) }
    public static var crossLateral: JoinMode { .canonical(.cross, .space, .join, .space, .lateral, allowsNoCondition: true) }

    public static var full: JoinMode { .canonical(.custom("FULL"), .space, .join) }
    public static var fullOuter: JoinMode { .canonical(.custom("FULL"), .space, .outer, .space, .join) }

    public static var semi: JoinMode { .canonical(.custom("SEMI"), .space, .join) }
    public static var anti: JoinMode { .canonical(.custom("ANTI"), .space, .join) }

    public static var asOf: JoinMode { .canonical(.custom("ASOF"), .space, .join) }
    public static var asOfLeft: JoinMode { .canonical(.custom("ASOF"), .space, .left, .space, .join) }

    public static var positional: JoinMode { .canonical(.custom("POSITIONAL"), .space, .join, allowsNoCondition: true) }
    public static var natural: JoinMode { .canonical(.custom("NATURAL"), .space, .join, allowsNoCondition: true) }
    public static var naturalInner: JoinMode { .canonical(.custom("NATURAL"), .space, .inner, .space, .join, allowsNoCondition: true) }
    public static var naturalLeft: JoinMode { .canonical(.custom("NATURAL"), .space, .left, .space, .join, allowsNoCondition: true) }
    public static var naturalRight: JoinMode { .canonical(.custom("NATURAL"), .space, .right, .space, .join, allowsNoCondition: true) }
    public static var naturalFull: JoinMode { .canonical(.custom("NATURAL"), .space, .custom("FULL"), .space, .join, allowsNoCondition: true) }
    public static var naturalFullOuter: JoinMode {
        .canonical(.custom("NATURAL"), .space, .custom("FULL"), .space, .outer, .space, .join, allowsNoCondition: true)
    }
}

public struct SQLJoinBuilder: SQLable {
    let mode: JoinMode
    let table: SQLable
    let matchCondition: SQLable?
    let predicates: SQLable?
    private let usingColumns: [String]?

    struct SemanticCapture {
        let parts: [SQLPart]
        let isContextSafe: Bool
        let references: [_SQLPreparationSemanticReference]
    }

    struct SourceCapture {
        let parts: [SQLPart]
        let isContextSafe: Bool
        let references: [_SQLPreparationSemanticReference]
    }

    static func captureSource(_ source: SQLable) -> SourceCapture {
        let initialCapture = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(source)
        let capture: _SQLPreparationSemanticCapture
        switch initialCapture {
        case .trusted:
            capture = initialCapture
        case .untrusted, .unavailable:
            if let snapshot = _SQLPreparationSemanticInstantiation
                .trustedTopLevelSnapshot(in: initialCapture.parts) {
                switch _SQLPreparationSemanticInstantiation.instantiateForSemanticEmbedding(snapshot) {
                case .complete(let freshSnapshot):
                    capture = .trusted(freshSnapshot)
                case .unavailable:
                    capture = initialCapture
                }
            } else {
                capture = initialCapture
            }
        }
        let safeRelation = (source is DB.Table || source is DB.Schema.Table)
            && _SQLPreparationStructure.directRelation(in: capture.parts) != nil
        let references: [_SQLPreparationSemanticReference]
        let safeStatement: Bool
        if case .trusted(let snapshot) = capture {
            references = snapshot.provenance.references
            safeStatement = snapshot.provenance.statementPayload?.connectionContext == .preserving
        } else {
            references = []
            safeStatement = false
        }
        return SourceCapture(
            parts: capture.parts,
            isContextSafe: safeRelation || safeStatement,
            references: references
        )
    }
    
    public init (_ mode: JoinMode? = nil, _ table: SQLable, on predicates: SQLable? = nil) {
        self.mode = mode ?? .none
        self.table = table
        self.matchCondition = nil
        self.predicates = predicates
        self.usingColumns = nil
    }

    init (_ mode: JoinMode, _ table: SQLable, using columns: [KeyPathLastPath]) {
        self.mode = mode
        self.table = table
        self.matchCondition = nil
        self.predicates = nil
        self.usingColumns = columns.map(\.lastPath)
    }

    public init(
        _ mode: JoinMode? = nil,
        _ table: SQLable,
        matchCondition: SQLable,
        on predicates: SQLable? = nil
    ) {
        self.mode = mode ?? .none
        self.table = table
        self.matchCondition = matchCondition
        self.predicates = predicates
        self.usingColumns = nil
    }

    public init(
        _ mode: JoinMode,
        _ table: SQLable,
        matchCondition: SQLable,
        using columns: [KeyPathLastPath]
    ) {
        precondition(!columns.isEmpty, "JOIN MATCH_CONDITION USING requires at least one column")
        self.mode = mode
        self.table = table
        self.matchCondition = matchCondition
        self.predicates = nil
        self.usingColumns = columns.map(\.lastPath)
    }
    
    public var parts: [SQLPart] {
        captureSemantic().parts
    }

    func captureSemantic() -> SemanticCapture {
        let sourceCapture = Self.captureSource(table)
        let sourceParts = sourceCapture.parts

        let matchCapture = matchCondition.map {
            _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding($0)
        }
        let predicateCapture = predicates.map {
            _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding($0)
        }

        var parts: [SQLPart] = []
        parts.appendSpaceIfNeeded()
        parts.append(contentsOf: mode.parts)
        parts.append(o: .space)
        parts.append(contentsOf: sourceParts)
        if let matchCapture {
            parts.append(o: .space, .custom("MATCH_CONDITION"), .space, .openBracket)
            parts.append(contentsOf: matchCapture.parts)
            parts.append(o: .closeBracket)
        }
        if let predicateCapture {
            parts.append(o: .space)
            parts.append(o: .on)
            parts.append(o: .space)
            parts.append(contentsOf: predicateCapture.parts)
        } else if let usingColumns = usingColumns {
            parts.append(o: .space)
            parts.append(o: .using)
            parts.append(o: .space)
            parts.append(o: .openBracket)
            for (index, column) in usingColumns.enumerated() {
                if index > 0 {
                    parts.append(o: .comma)
                    parts.append(o: .space)
                }
                parts.append(SQLPartColumn(column))
            }
            parts.append(o: .closeBracket)
        }
        let predicateSafe = predicateCapture.map(Self.isTrustedContextSafePredicate) ?? true
        let matchSafe = matchCapture.map(Self.isTrustedContextSafePredicate) ?? true
        let hasCondition = predicateCapture != nil || usingColumns != nil || matchCapture != nil
        let conditionSafe = predicateSafe && matchSafe && (hasCondition || mode.allowsNoCondition)
        let references = sourceCapture.references
            + (matchCapture.map { Self.semanticReferences(in: $0) } ?? [])
            + (predicateCapture.map { Self.semanticReferences(in: $0) } ?? [])
        return SemanticCapture(
            parts: parts,
            isContextSafe: mode.hasCanonicalProvenance && sourceCapture.isContextSafe && conditionSafe,
            references: references
        )
    }

    private static func semanticReferences(
        in capture: _SQLPreparationSemanticCapture
    ) -> [_SQLPreparationSemanticReference] {
        guard case .trusted(let snapshot) = capture else { return [] }
        return snapshot.provenance.references
    }

    static func isTrustedContextSafePredicate(_ capture: _SQLPreparationSemanticCapture) -> Bool {
        guard case .trusted(let snapshot) = capture,
              let shape = snapshot.provenance.predicateShape else {
            return false
        }
        return shape.isContextSafe
    }
}
