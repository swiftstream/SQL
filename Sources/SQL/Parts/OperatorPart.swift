//
//  OperatorPart.swift
//  SwifQL
//
//  Created by Mihael Isaev on 27.01.2020.
//

import Foundation

public struct SQLSemanticRole: Hashable, Sendable {
    public let namespace: String
    public let name: String

    public init(namespace: String, name: String) {
        self.namespace = namespace
        self.name = name
    }

    public static let starProjection = Self(
        namespace: "swifql",
        name: "starProjection"
    )
}

public protocol SQLSemanticRoleCarryingPart: SQLPart {
    var semanticRole: SQLSemanticRole? { get }
}

public struct SQLPartOperator: SQLPart, Equatable, SQLSemanticRoleCarryingPart {
    var _value: String
    public let semanticRole: SQLSemanticRole?
    private let hasCanonicalStarPreparationMarker: Bool
    
    public init (_ value: String) {
        self._value = value
        self.semanticRole = nil
        self.hasCanonicalStarPreparationMarker = false
    }

    public init (_ value: String, semanticRole: SQLSemanticRole) {
        self._value = value
        self.semanticRole = semanticRole
        self.hasCanonicalStarPreparationMarker = false
    }

    private init(
        _ value: String,
        semanticRole: SQLSemanticRole?,
        hasCanonicalStarPreparationMarker: Bool
    ) {
        self._value = value
        self.semanticRole = semanticRole
        self.hasCanonicalStarPreparationMarker = hasCanonicalStarPreparationMarker
    }

    static func canonicalUnqualifiedStar() -> Self {
        Self(
            "*",
            semanticRole: .starProjection,
            hasCanonicalStarPreparationMarker: true
        )
    }

    static func canonicalQualifiedStar() -> Self {
        Self(
            ".*",
            semanticRole: .starProjection,
            hasCanonicalStarPreparationMarker: true
        )
    }

    var isCanonicalStarForPreparation: Bool {
        hasCanonicalStarPreparationMarker
    }

    public static func == (lhs: SQLPartOperator, rhs: SQLPartOperator) -> Bool {
        lhs._value == rhs._value
    }
}

extension SQLPartOperator: SQLable {
    public var parts: [SQLPart] {
        [self]
    }
}
