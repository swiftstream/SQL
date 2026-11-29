import Foundation

public enum RowFieldValue {
    case expression([SQLPart])
    case defaultKeyword
}

public protocol RowField {
    var rowFieldValue: RowFieldValue { get }
}

public struct DefaultFieldRequest: SQLable {
    public init() {}

    public var rowFieldValue: RowFieldValue { .defaultKeyword }

    public var parts: [SQLPart] { [SQLPartOperator.custom("DEFAULT")] }
}

public func Default() -> DefaultFieldRequest {
    DefaultFieldRequest()
}

/// One Row field's private semantic capture, taken exactly once at Row
/// construction time before any public flattening.
///
/// The `value` is the existing `RowFieldValue` used for rendering. The
/// optional trusted snapshot is retained only for the closed, non-forgeable
/// internal predicate carrier family when its existing predicate provenance
/// is context-safe. Creating, copying, and storing this capture never
/// freshens occurrence IDs; the declarative Insert is the only semantic
/// embedding boundary that instantiates the retained snapshot.
struct _RowFieldSemanticCapture {
    let value: RowFieldValue
    let trustedPredicateSnapshot: _SQLPreparationSemanticSnapshot?

    /// Captures one dynamic field. Canonical predicate carriers are read
    /// through their already-owned snapshot directly without freshening and
    /// render from `snapshot.parts`; every other field consumes the existing
    /// public `rowFieldValue` exactly once and retains no trusted sidecar.
    init(capturing field: any RowField) {
        if let carrier = field as? any _SQLPreparationPredicateCarrier {
            let snapshot = carrier._preparationSemanticSnapshot
            value = .expression(snapshot.parts)
            trustedPredicateSnapshot = snapshot.provenance.predicateShape?.isContextSafe == true
                ? snapshot
                : nil
            return
        }
        value = field.rowFieldValue
        trustedPredicateSnapshot = nil
    }

    init(
        value: RowFieldValue,
        trustedPredicateSnapshot: _SQLPreparationSemanticSnapshot? = nil
    ) {
        self.value = value
        self.trustedPredicateSnapshot = trustedPredicateSnapshot
    }
}

public struct Row: SQLable {
    let fieldCaptures: [_RowFieldSemanticCapture]

    /// The same `[RowFieldValue]` sequence existing owners and tests consume.
    var fields: [RowFieldValue] {
        fieldCaptures.map(\.value)
    }

    public init(@RowBuilder _ body: () -> RowBuilder.Result) {
        self.init(fieldCaptures: body().captures)
    }

    public init(_ first: any RowField, _ rest: any RowField...) {
        self.init(fieldCaptures: ([first] + rest).map { _RowFieldSemanticCapture(capturing: $0) })
    }

    init(fieldCaptures: [_RowFieldSemanticCapture]) {
        self.fieldCaptures = fieldCaptures
    }

    public var parts: [SQLPart] {
        var result: [SQLPart] = [SQLPartOperator("ROW(")]
        _appendRowFields(fields, to: &result)
        result.append(SQLPartOperator(")"))
        return result
    }
}

func _appendRowFields(
    _ fields: [RowFieldValue],
    to parts: inout [SQLPart]
) {
    for (index, field) in fields.enumerated() {
        if index > 0 {
            parts.append(SQLPartOperator(","))
            parts.append(SQLPartOperator(" "))
        }

        switch field {
        case .expression(let fieldParts):
            precondition(!fieldParts.isEmpty, "A Row field must produce SQL parts.")
            parts.append(contentsOf: fieldParts)
        case .defaultKeyword:
            parts.append(SQLPartOperator("DEFAULT"))
        }
    }
}
