import Foundation

/// Reusable predicate result builder with default SQL `AND` composition.
///
/// Surviving direct children are joined with `AND`. Empty dynamic sources
/// contribute no parts and never synthesize `TRUE` / `FALSE` / empty parentheses.
@resultBuilder
public enum PredicateBuilder {
    struct Fragment {
        let parts: [SQLPart]
        let predicateShape: _SQLPreparationPredicateShape?
        let references: [_SQLPreparationSemanticReference]
    }

    /// Public builder product for reusable clause owners.
    ///
    /// Storage is module-internal only; ordinary call sites receive this type
    /// from the builder and consume it as `SQLable`.
    public struct Components: _SQLPreparationPredicateCarrier {
        let fragments: [Fragment]
        let _preparationSemanticSnapshot: _SQLPreparationSemanticSnapshot

        init(fragments: [Fragment]) {
            self.fragments = fragments
            _preparationSemanticSnapshot = _PredicateComposition.semanticSnapshot(
                fragments,
                with: .and,
                parenthesized: false
            )
        }

        var _preparationPredicateShape: _SQLPreparationPredicateShape {
            _preparationSemanticSnapshot.provenance.predicateShape ?? .unavailable
        }

        public var parts: [SQLPart] {
            _preparationSemanticSnapshot.parts
        }
    }

    public static func buildExpression(
        _ expression: SQLable
    ) -> Components {
        let capture = _SQLPreparationSemanticInstantiation.captureForSemanticEmbedding(expression)
        guard !capture.parts.isEmpty else {
            return Components(fragments: [])
        }

        switch capture {
        case .trusted(let snapshot):
            return Components(fragments: [Fragment(
                parts: snapshot.parts,
                predicateShape: snapshot.provenance.predicateShape,
                references: snapshot.references
            )])
        case .untrusted(let parts), .unavailable(let parts):
            return Components(fragments: [Fragment(
                parts: parts,
                predicateShape: nil,
                references: []
            )])
        }
    }

    public static func buildBlock(
        _ components: Components...
    ) -> Components {
        Components(fragments: components.flatMap { $0.fragments })
    }

    public static func buildOptional(
        _ component: Components?
    ) -> Components {
        component ?? Components(fragments: [])
    }

    public static func buildEither(
        first component: Components
    ) -> Components {
        component
    }

    public static func buildEither(
        second component: Components
    ) -> Components {
        component
    }

    public static func buildArray(
        _ components: [Components]
    ) -> Components {
        Components(fragments: components.flatMap { $0.fragments })
    }
}

/// Narrow internal ordinary-parts join helper.
///
/// Operates only on snapshotted `[SQLPart]` fragments. It does not create a
/// second AST, scan rendered SQL, infer ownership from prior operator tokens,
/// or hold ambient mutable state.
enum _PredicateComposition {
    enum LogicalOperator {
        case and
        case or

        var part: SQLPartOperator {
            switch self {
            case .and: .and
            case .or: .or
            }
        }

        func combining(
            _ lhs: _SQLPreparationPredicateShape,
            _ rhs: _SQLPreparationPredicateShape
        ) -> _SQLPreparationPredicateShape {
            switch self {
            case .and: .and(lhs, rhs)
            case .or: .or(lhs, rhs)
            }
        }
    }

    static func join(
        _ fragments: [[SQLPart]],
        with operator: SQLPartOperator,
        parenthesized: Bool
    ) -> [SQLPart] {
        let surviving = fragments.filter { !$0.isEmpty }
        guard !surviving.isEmpty else {
            return []
        }

        if surviving.count == 1, !parenthesized {
            return surviving[0]
        }

        var parts: [SQLPart] = []
        if parenthesized {
            parts.append(o: .openBracket)
        }
        for (index, fragment) in surviving.enumerated() {
            if index > 0 {
                parts.append(o: .space)
                parts.append(o: `operator`)
                parts.append(o: .space)
            }
            parts.append(contentsOf: fragment)
        }
        if parenthesized {
            parts.append(o: .closeBracket)
        }
        return parts
    }

    static func semanticSnapshot(
        _ fragments: [PredicateBuilder.Fragment],
        with logicalOperator: LogicalOperator,
        parenthesized: Bool
    ) -> _SQLPreparationSemanticSnapshot {
        let surviving = fragments.filter { !$0.parts.isEmpty }
        let parts = join(
            surviving.map(\.parts),
            with: logicalOperator.part,
            parenthesized: parenthesized
        )
        let references = surviving.flatMap(\.references)

        guard let firstShape = surviving.first?.predicateShape,
              firstShape.isContextSafe else {
            return _SQLPreparationSemanticSnapshot(
                parts: parts,
                provenance: _SQLPreparationSemanticProvenance(references: references)
            )
        }

        var shape = firstShape
        for fragment in surviving.dropFirst() {
            guard let nextShape = fragment.predicateShape,
                  nextShape.isContextSafe else {
                return _SQLPreparationSemanticSnapshot(
                    parts: parts,
                    provenance: _SQLPreparationSemanticProvenance(references: references)
                )
            }
            shape = logicalOperator.combining(shape, nextShape)
        }
        guard shape.isContextSafe,
              shape.hasTrackedEqualityOccurrences(matching: references) else {
            return _SQLPreparationSemanticSnapshot(
                parts: parts,
                provenance: _SQLPreparationSemanticProvenance(references: references)
            )
        }
        return _SQLPreparationSemanticSnapshot(
            parts: parts,
            provenance: _SQLPreparationSemanticProvenance(predicateShape: shape)
        )
    }
}

/// Explicit grouped `AND` composition with owned parentheses.
///
/// Non-empty groups always render `( ... )`. Empty groups contribute no parts.
public func And(
    @PredicateBuilder _ body: () -> PredicateBuilder.Components
) -> SQLable {
    let snapshot = _PredicateComposition.semanticSnapshot(
        body().fragments,
        with: .and,
        parenthesized: true
    )
    guard !snapshot.parts.isEmpty else {
        return SQLableParts(rawParts: snapshot.parts)
    }
    return _SQLPreparationCanonicalPredicate(_preparationSemanticSnapshot: snapshot)
}

/// Explicit grouped `OR` composition with owned parentheses.
///
/// Non-empty groups always render `( ... )`. Empty groups contribute no parts.
public func Or(
    @PredicateBuilder _ body: () -> PredicateBuilder.Components
) -> SQLable {
    let snapshot = _PredicateComposition.semanticSnapshot(
        body().fragments,
        with: .or,
        parenthesized: true
    )
    guard !snapshot.parts.isEmpty else {
        return SQLableParts(rawParts: snapshot.parts)
    }
    return _SQLPreparationCanonicalPredicate(_preparationSemanticSnapshot: snapshot)
}
