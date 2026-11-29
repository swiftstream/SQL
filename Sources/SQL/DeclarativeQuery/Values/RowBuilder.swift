@resultBuilder
public enum RowBuilder {
    public struct Result {
        /// One capture per surviving field, taken exactly once at expression
        /// evaluation time. Control-flow boundaries only move these captures;
        /// they never re-evaluate a field or freshen occurrence IDs.
        let captures: [_RowFieldSemanticCapture]

        init(captures: [_RowFieldSemanticCapture]) {
            self.captures = captures
        }
    }

    public static func buildExpression(_ field: any RowField) -> Result {
        Result(captures: [_RowFieldSemanticCapture(capturing: field)])
    }

    public static func buildBlock(_ components: Result...) -> Result {
        Result(captures: components.flatMap(\.captures))
    }

    public static func buildOptional(_ component: Result?) -> Result {
        component ?? Result(captures: [])
    }

    public static func buildEither(first component: Result) -> Result {
        component
    }

    public static func buildEither(second component: Result) -> Result {
        component
    }

    public static func buildArray(_ components: [Result]) -> Result {
        Result(captures: components.flatMap(\.captures))
    }
}
