import Foundation

/// Typed current states and local transitions for declarative JOIN items.
public enum JoinBuilder {
    public protocol JoinState: FromBuilder.CurrentState {}

    public struct JoinOpen: JoinState, FromBuilder.AliasableCurrent, SQLable {
        public typealias Aliased = JoinSourceAliased

        let joinParts: [SQLPart]
        private let canBeContextSafe: Bool
        private let allowsNoCondition: Bool
        let hasCanonicalMode: Bool
        let sourceIsContextSafe: Bool
        let _joinFragmentMetadata: _SQLPreparationJoinFragmentMetadata

        init(
            mode: JoinMode,
            sourceParts: [SQLPart],
            sourceIsContextSafe: Bool,
            sourceReferences: [_SQLPreparationSemanticReference]
        ) {
            var parts: [SQLPart] = []
            parts.append(contentsOf: mode.parts)
            parts.append(o: .space)
            parts.append(contentsOf: sourceParts)
            self.joinParts = parts
            self.hasCanonicalMode = mode.hasCanonicalProvenance
            self.sourceIsContextSafe = sourceIsContextSafe
            self.canBeContextSafe = mode.hasCanonicalProvenance && sourceIsContextSafe
            self.allowsNoCondition = mode.allowsNoCondition
            self._joinFragmentMetadata = _SQLPreparationJoinFragmentMetadata(
                safety: mode.hasCanonicalProvenance && sourceIsContextSafe && mode.allowsNoCondition
                    ? .safe : .unsafe,
                references: sourceReferences
            )
        }

        init(
            joinParts: [SQLPart],
            canBeContextSafe: Bool,
            allowsNoCondition: Bool,
            hasCanonicalMode: Bool,
            sourceIsContextSafe: Bool,
            metadata: _SQLPreparationJoinFragmentMetadata
        ) {
            self.joinParts = joinParts
            self.canBeContextSafe = canBeContextSafe
            self.allowsNoCondition = allowsNoCondition
            self.hasCanonicalMode = hasCanonicalMode
            self.sourceIsContextSafe = sourceIsContextSafe
            self._joinFragmentMetadata = metadata
        }

        public var parts: [SQLPart] { joinParts }
        public func finalize() -> SQLable { SQLableParts(rawParts: joinParts) }

        public func addingAlias(_ name: String) -> JoinSourceAliased {
            var parts = joinParts
            parts.append(o: .space, .custom("AS"), .space)
            parts.append(SQLPartAlias(name))
            return JoinSourceAliased(
                joinParts: parts,
                canBeContextSafe: canBeContextSafe,
                hasCanonicalMode: hasCanonicalMode,
                sourceIsContextSafe: sourceIsContextSafe,
                metadata: _joinFragmentMetadata
            )
        }

        func addingOn(_ request: OnRequest) -> JoinOnQualified {
            var parts = joinParts
            if !request.predicateParts.isEmpty {
                parts.append(o: .space, .custom("ON"), .space)
                parts.append(contentsOf: request.predicateParts)
            }
            let safe = canBeContextSafe && request.isContextSafe
            return JoinOnQualified(
                joinParts: parts,
                metadata: _SQLPreparationJoinFragmentMetadata(
                    safety: safe ? .safe : .unsafe,
                    references: _joinFragmentMetadata.references + request.references
                )
            )
        }

        func addingUsing(_ names: [String]) -> JoinUsing {
            var parts = joinParts
            parts.append(o: .space, .custom("USING"), .space, .openBracket)
            for (index, name) in names.enumerated() {
                if index > 0 { parts.append(o: .comma, .space) }
                parts.append(SQLPartColumn(name))
            }
            parts.append(o: .closeBracket)
            return JoinUsing(
                joinParts: parts,
                metadata: _SQLPreparationJoinFragmentMetadata(
                    safety: canBeContextSafe ? .safe : .unsafe,
                    references: _joinFragmentMetadata.references
                )
            )
        }
    }

    public struct JoinSourceAliased: JoinState, SQLable {
        let joinParts: [SQLPart]
        private let canBeContextSafe: Bool
        let hasCanonicalMode: Bool
        let sourceIsContextSafe: Bool
        let _joinFragmentMetadata: _SQLPreparationJoinFragmentMetadata

        init(
            joinParts: [SQLPart],
            canBeContextSafe: Bool,
            hasCanonicalMode: Bool,
            sourceIsContextSafe: Bool,
            metadata: _SQLPreparationJoinFragmentMetadata
        ) {
            self.joinParts = joinParts
            self.canBeContextSafe = canBeContextSafe
            self.hasCanonicalMode = hasCanonicalMode
            self.sourceIsContextSafe = sourceIsContextSafe
            self._joinFragmentMetadata = metadata
        }

        public var parts: [SQLPart] { joinParts }
        public func finalize() -> SQLable { SQLableParts(rawParts: joinParts) }

        func addingOn(_ request: OnRequest) -> JoinOnQualified {
            var parts = joinParts
            if !request.predicateParts.isEmpty {
                parts.append(o: .space, .custom("ON"), .space)
                parts.append(contentsOf: request.predicateParts)
            }
            let safe = canBeContextSafe && request.isContextSafe
            return JoinOnQualified(
                joinParts: parts,
                metadata: _SQLPreparationJoinFragmentMetadata(
                    safety: safe ? .safe : .unsafe,
                    references: _joinFragmentMetadata.references + request.references
                )
            )
        }

        func addingUsing(_ names: [String]) -> JoinUsing {
            var parts = joinParts
            parts.append(o: .space, .custom("USING"), .space, .openBracket)
            for (index, name) in names.enumerated() {
                if index > 0 { parts.append(o: .comma, .space) }
                parts.append(SQLPartColumn(name))
            }
            parts.append(o: .closeBracket)
            return JoinUsing(
                joinParts: parts,
                metadata: _SQLPreparationJoinFragmentMetadata(
                    safety: canBeContextSafe ? .safe : .unsafe,
                    references: _joinFragmentMetadata.references
                )
            )
        }
    }

    public struct JoinOnQualified: JoinState, SQLable {
        let joinParts: [SQLPart]
        let _joinFragmentMetadata: _SQLPreparationJoinFragmentMetadata

        init(joinParts: [SQLPart], metadata: _SQLPreparationJoinFragmentMetadata) {
            self.joinParts = joinParts
            self._joinFragmentMetadata = metadata
        }

        public var parts: [SQLPart] { joinParts }
        public func finalize() -> SQLable { SQLableParts(rawParts: joinParts) }
    }

    public struct JoinUsing: JoinState, FromBuilder.AliasableCurrent, SQLable {
        public typealias Aliased = JoinUsingAliased
        let joinParts: [SQLPart]
        let _joinFragmentMetadata: _SQLPreparationJoinFragmentMetadata

        init(joinParts: [SQLPart], metadata: _SQLPreparationJoinFragmentMetadata) {
            self.joinParts = joinParts
            self._joinFragmentMetadata = metadata
        }

        public var parts: [SQLPart] { joinParts }
        public func finalize() -> SQLable { SQLableParts(rawParts: joinParts) }

        public func addingAlias(_ name: String) -> JoinUsingAliased {
            var parts = joinParts
            parts.append(o: .space, .custom("AS"), .space)
            parts.append(SQLPartAlias(name))
            return JoinUsingAliased(joinParts: parts, metadata: _joinFragmentMetadata)
        }
    }

    public struct JoinUsingAliased: JoinState, SQLable {
        let joinParts: [SQLPart]
        let _joinFragmentMetadata: _SQLPreparationJoinFragmentMetadata

        init(joinParts: [SQLPart], metadata: _SQLPreparationJoinFragmentMetadata) {
            self.joinParts = joinParts
            self._joinFragmentMetadata = metadata
        }

        public var parts: [SQLPart] { joinParts }
        public func finalize() -> SQLable { SQLableParts(rawParts: joinParts) }
    }

    public struct OnRequest: SQLable {
        let predicateParts: [SQLPart]
        let isContextSafe: Bool
        let references: [_SQLPreparationSemanticReference]

        init(capture: _SQLPreparationSemanticCapture) {
            self.predicateParts = capture.parts
            self.isContextSafe = SQLJoinBuilder.isTrustedContextSafePredicate(capture)
            if case .trusted(let snapshot) = capture {
                self.references = snapshot.provenance.references
            } else {
                self.references = []
            }
        }

        public var parts: [SQLPart] {
            guard !predicateParts.isEmpty else { return [] }
            var parts: [SQLPart] = []
            parts.append(o: .custom("ON"), .space)
            parts.append(contentsOf: predicateParts)
            return parts
        }
    }

    public struct UsingRequest: SQLable {
        let names: [String]

        init(names: [String]) { self.names = names }

        public var parts: [SQLPart] {
            var parts: [SQLPart] = []
            parts.append(o: .custom("USING"), .space, .openBracket)
            for (index, name) in names.enumerated() {
                if index > 0 { parts.append(o: .comma, .space) }
                parts.append(SQLPartColumn(name))
            }
            parts.append(o: .closeBracket)
            return parts
        }
    }
}

extension JoinBuilder.JoinOpen: _SQLPreparationJoinFragmentProviding {}
extension JoinBuilder.JoinSourceAliased: _SQLPreparationJoinFragmentProviding {}
extension JoinBuilder.JoinOnQualified: _SQLPreparationJoinFragmentProviding {}
extension JoinBuilder.JoinUsing: _SQLPreparationJoinFragmentProviding {}
extension JoinBuilder.JoinUsingAliased: _SQLPreparationJoinFragmentProviding {}

public extension JoinBuilder.JoinState {
    func asFromItem() -> FromBuilder.FromItem {
        let metadata = (self as? any _SQLPreparationJoinFragmentProviding)?._joinFragmentMetadata
            ?? _SQLPreparationJoinFragmentMetadata(safety: .unsafe, references: [])
        return FromBuilder.FromItem(
            kind: .joinContinuation,
            parts: finalize().parts,
            joinFragmentMetadata: metadata
        )
    }
}

extension FromBuilder {
    public static func buildExpression(_ expression: JoinBuilder.JoinSourceAliased) -> JoinBuilder.JoinSourceAliased {
        expression
    }

    public static func buildExpression(_ expression: JoinBuilder.JoinOpen) -> JoinBuilder.JoinOpen {
        expression
    }

    public static func buildPartialBlock(first: JoinBuilder.JoinOpen) -> Partial<JoinBuilder.JoinOpen> {
        Partial(completed: [], current: first)
    }

    public static func buildPartialBlock(first: JoinBuilder.JoinSourceAliased) -> Partial<JoinBuilder.JoinSourceAliased> {
        Partial(completed: [], current: first)
    }

    /// A JOIN is a distinct ordered element; the local reducer supplies its spacing.
    public static func buildPartialBlock<Current: CurrentState>(
        accumulated: Partial<Current>,
        next: JoinBuilder.JoinOpen
    ) -> Partial<JoinBuilder.JoinOpen> {
        Partial(completed: accumulated.completed + [accumulated.current.asFromItem()], current: next)
    }

    public static func buildPartialBlock<Current: CurrentState>(
        accumulated: Partial<Current>,
        next: JoinBuilder.JoinSourceAliased
    ) -> Partial<JoinBuilder.JoinSourceAliased> {
        Partial(completed: accumulated.completed + [accumulated.current.asFromItem()], current: next)
    }

    public static func buildPartialBlock(
        accumulated: Closed,
        next: JoinBuilder.JoinOpen
    ) -> Partial<JoinBuilder.JoinOpen> {
        Partial(completed: accumulated.items, current: next)
    }

    public static func buildPartialBlock(
        accumulated: Closed,
        next: JoinBuilder.JoinSourceAliased
    ) -> Partial<JoinBuilder.JoinSourceAliased> {
        Partial(completed: accumulated.items, current: next)
    }

    public static func buildExpression(_ request: JoinBuilder.OnRequest) -> JoinBuilder.OnRequest {
        request
    }

    public static func buildExpression(_ request: JoinBuilder.UsingRequest) -> JoinBuilder.UsingRequest {
        request
    }

    public static func buildPartialBlock(
        accumulated: Partial<JoinBuilder.JoinOpen>,
        next: JoinBuilder.OnRequest
    ) -> Partial<JoinBuilder.JoinOnQualified> {
        Partial(completed: accumulated.completed, current: accumulated.current.addingOn(next))
    }

    public static func buildPartialBlock(
        accumulated: Partial<JoinBuilder.JoinSourceAliased>,
        next: JoinBuilder.OnRequest
    ) -> Partial<JoinBuilder.JoinOnQualified> {
        Partial(completed: accumulated.completed, current: accumulated.current.addingOn(next))
    }

    public static func buildPartialBlock(
        accumulated: Partial<JoinBuilder.JoinOpen>,
        next: JoinBuilder.UsingRequest
    ) -> Partial<JoinBuilder.JoinUsing> {
        Partial(completed: accumulated.completed, current: accumulated.current.addingUsing(next.names))
    }

    public static func buildPartialBlock(
        accumulated: Partial<JoinBuilder.JoinSourceAliased>,
        next: JoinBuilder.UsingRequest
    ) -> Partial<JoinBuilder.JoinUsing> {
        Partial(completed: accumulated.completed, current: accumulated.current.addingUsing(next.names))
    }

    public static func buildPartialBlock(
        accumulated: Partial<JoinBuilder.JoinUsing>,
        next: SQLBuilder.AliasRequest
    ) -> Partial<JoinBuilder.JoinUsingAliased> {
        Partial(completed: accumulated.completed, current: accumulated.current.addingAlias(next.name))
    }
}
