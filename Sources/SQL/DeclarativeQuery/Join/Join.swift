import Foundation

extension JoinBuilder.JoinOpen {
    /// Adds an identifier-safe alias while preserving JOIN continuation ownership.
    public func `as`(_ alias: String) -> JoinBuilder.JoinSourceAliased {
        addingAlias(alias)
    }
}

/// Operator spelling for a typed JOIN source alias.
public func => (
    lhs: JoinBuilder.JoinOpen,
    rhs: String
) -> JoinBuilder.JoinSourceAliased {
    lhs.as(rhs)
}

/// Requests a typed JOIN source that can be continued by `As`, `On`, or `Using`.
public func Join(_ mode: JoinMode, _ source: SQLable) -> JoinBuilder.JoinOpen {
    let sourceCapture = SQLJoinBuilder.captureSource(source)
    return JoinBuilder.JoinOpen(
        mode: mode,
        sourceParts: _SQLStructuralComposition.nestedEmbeddingParts(from: sourceCapture.parts),
        sourceIsContextSafe: sourceCapture.isContextSafe,
        sourceReferences: sourceCapture.references
    )
}

/// Requests a nested structural JOIN source, commonly used with a lateral mode.
public func Join(
    _ mode: JoinMode,
    @SQLBuilder _ content: () -> SQLBuilder.Root
) -> JoinBuilder.JoinOpen {
    let query = content()
    let sourceCapture = SQLJoinBuilder.captureSource(query)
    let sourceParts = _SQLStructuralComposition.nestedEmbeddingParts(from: sourceCapture.parts)
    return JoinBuilder.JoinOpen(
        mode: mode,
        sourceParts: sourceParts,
        sourceIsContextSafe: sourceCapture.isContextSafe,
        sourceReferences: sourceCapture.references
    )
}

/// Predicate continuation for the immediately open JOIN item.
public func On(
    @PredicateBuilder _ body: () -> PredicateBuilder.Components
) -> JoinBuilder.OnRequest {
    JoinBuilder.OnRequest(capture: _SQLPreparationSemanticInstantiation
        .captureForSemanticEmbedding(body()))
}

/// Concise predicate continuation for the immediately open JOIN item.
public func On(_ predicate: SQLable) -> JoinBuilder.OnRequest {
    JoinBuilder.OnRequest(capture: _SQLPreparationSemanticInstantiation
        .captureForSemanticEmbedding(predicate))
}

/// Allows the explicit SQL boolean literal form `On(true)`.
public func On(_ predicate: Bool) -> JoinBuilder.OnRequest {
    On(SQLBool(predicate))
}

/// Structural last-path identifier list for a JOIN USING continuation.
public func Using(
    _ first: KeyPathLastPath,
    _ rest: KeyPathLastPath...
) -> JoinBuilder.UsingRequest {
    JoinBuilder.UsingRequest(names: ([first] + rest).map(\.lastPath))
}

/// Compatibility bridge for `Table.$column`, whose established dynamic-member
/// surface erases its structural key path to `any SQLable`.
@_disfavoredOverload
public func Using(
    _ first: any SQLable,
    _ rest: any SQLable...
) -> JoinBuilder.UsingRequest {
    let names = ([first] + rest).map { value in
        guard let name = IdentifierListBuilder.structuralColumnName(from: value) else {
            preconditionFailure("USING accepts only a single structural column path per identifier.")
        }
        return name
    }
    return JoinBuilder.UsingRequest(names: names)
}
