# SQL Source Map

This is a navigation aid, not an architecture contract. Use it to locate the smallest relevant source and test subset before broad discovery.

## Package

- `Package.swift` — SwiftPM tools 6.3 manifest, one `SQL` library target, one `SQLTests` test target, Swift 6 language mode.

## Core composition, preparation, and output

- `Sources/SQL/SQLable.swift` — public `SQLable`/`SQLPart`, structural-frame-aware `SQLableParts`, ordinary and observed preparation entrypoints.
- `Sources/SQL/SQLRaw.swift` — public value-semantic bind-aware raw interpolation carrier; literal chunks remain raw SQL text and explicit labeled `\(bind:)` values lower to ordinary unsafe-value parts.
- `Sources/SQL/PreparationObservation.swift` — single shared recursive preparation renderer/collector for ordinary preparation, unsafe-value observation, and preparation-semantic observation; owns ordered prepared text/bind segments, renderer occurrence dispositions, fail-closed finalization, and zero-SQL observation markers.
- `Sources/SQL/PreparationSemanticTrace.swift` — public read-only preparation-semantic result/value types exposed by `prepareObserving(_:)`, including connection context, direct statement traces, structural references, predicate/detail carriers, and binding-index contracts.
- `Sources/SQL/PreparationSemanticInstantiation.swift` — central trusted semantic snapshot capture/validation and the one occurrence-ID freshening/remap authority used at semantic embedding boundaries.
- `Sources/SQL/PreparationSemanticPredicate.swift` — immutable canonical predicate semantic capture and fail-closed predicate-shape provenance; public mutable predicates remain render-compatible but untrusted for semantic precision.
- `Sources/SQL/PreparationSemanticStatement.swift` — shared statement/DML semantic composition and bounded direct SELECT/INSERT/UPDATE/DELETE precision helpers, including canonical RETURNING-star restoration rules.
- `Sources/SQL/PreparationSemanticStructure.swift` — structural relation/column/projection extraction and canonical structural semantic helpers.
- `Sources/SQL/StructuralComposition.swift` — public structural SQL-region/frame model, open clause owner/kind identities, generic structural continuation, and private SQL-owned preparation provenance carried by trusted frames.
- `Sources/SQL/Parts/GroupByPart.swift` — owner-sensitive GROUP BY part.
- `Sources/SQL/Parts/OrderByPart.swift` — owner-sensitive ORDER BY part.
- `Sources/SQL/Prepared.swift` — immutable prepared result backed by one ordered text/bind segment stream plus original/formatted value collectors; exposes shared `plain` and `splitted` views.
- `Sources/SQL/SplittedQuery.swift`
- `Sources/SQL/Formatter.swift` — post-processes prepared text/bind provenance into inline or placeholder SQL without scanning caller text for marker strings.

## Declarative DDL authoring

- `Sources/SQL/CreateTable.swift` — accepted declarative CREATE TABLE surface: `TableDefinition`, `CreateTable`, existing `tableDefinitions(...)`, and the `NewColumn` / `GeneratedColumn` definition conformances.
- `Sources/SQL/GeneratedColumn.swift` — `GeneratedColumnStorage` and `GeneratedColumn` semantic value ownership.
- `Sources/SQL/AlterTable.swift` — accepted one-statement ALTER TABLE surface: `AlterTableAction`, string/type-only `AddColumn`, and `AlterTable`.
- `Sources/SQL/TypeDDL.swift` — generic TYPE / ENUM DDL composition helpers, including `type(_:)` and `enum(...)`.
- `Sources/SQL/ResultBuilders/TableDefinitionBuilder.swift` — restricted non-empty static table-definition result builder; no conditional/loop hooks.
- `Sources/SQL/ResultBuilders/AlterTableActionBuilder.swift` — restricted non-empty static ALTER-action result builder; no conditional/loop hooks.
- `Tests/SQLTests/CreateTableTests.swift` — exact CREATE TABLE PostgreSQL/MySQL/Duck SQL, GeneratedColumn participation, snapshot semantics, bind neutrality, and no-semicolon coverage.
- `Tests/SQLTests/AlterTableTests.swift` — exact AddColumn/ALTER TABLE PostgreSQL/MySQL/Duck SQL, one-statement ordering, schema qualification, and no-semicolon coverage.

Historical-schema-safe declarative DDL uses explicit string identifiers. It does not derive migration-facing table/column names from current models or key paths. Runtime query authoring is a separate source family.

## Declarative query authoring

- `Sources/SQL/SQLQuery.swift` — public reusable parameterized-query protocol; fixed `typealias Query = SQLContent`, `@SQLBuilder var query: Query { get }`, and direct `parts -> query.parts` forwarding into the existing SQLable preparation/composition pipeline.
- `Sources/SQL/DeclarativeQuery/Core/SQLBuilder.swift` — fragment-first declarative root builder whose public `Root` is `SQLContent`, plus typed current states and composition lowering.
- `Sources/SQL/DeclarativeQuery/Core/IdentifierListBuilder.swift` — identifier-name intake, including structural column paths.
- `Sources/SQL/DeclarativeQuery/From/FromBuilder.swift` — FROM sources, source continuations, nested statements, and nested core clauses.
- `Sources/SQL/DeclarativeQuery/Values/**` — semantic Row/VALUES builders and narrow INSERT ownership of DEFAULT.
- `Sources/SQL/DeclarativeQuery/Clauses/**` — typed WHERE/GROUP BY/HAVING/QUALIFY/ORDER BY/LIMIT/OFFSET requests and builders.
- `Tests/SQLTests/SQLQueryTests.swift` — normal-import SQLQuery regressions for builder-witness inheritance, direct preparation, structural forwarding, FROM/JOIN/projection/IN/EXISTS/root composition, and bind ordering.
- `Tests/SQLTests/DeclarativeQuery*Tests.swift` — focused SQL, bind-order, composition, and source-ownership regressions.

## Dialects

Architecture owners:

- `.agent/architecture/DIALECT_RENDERING.md` - cross-dialect rendering architecture.
- `.agent/architecture/dialects/DUCK.md` - Duck-specific contract, first-closure support matrix/native evidence, naming/UX, limitations, deferred families.
- `.agent/architecture/dialects/POSTGRES.md` - PostgreSQL-specific compatibility owner.
- `.agent/architecture/dialects/MYSQL.md` - MySQL-specific compatibility owner.

Core source:

- `Sources/SQL/Dialect/Dialect.swift` — built-in dialect factories and `SQLDialect.all == [.psql, .mysql, .duck]`.
- `Sources/SQL/Dialect/Dialect+Postgres.swift`
- `Sources/SQL/Dialect/Dialect+MySQL.swift`
- `Sources/SQL/Dialect/Dialect+Duck.swift`
- `Sources/SQL/Dialect/SQLRenderContext.swift`
- `Sources/SQL/SQLable+Parts/SQLable+Scoped.swift`

The first Duck closure is implemented. Representative Duck/closure source owners include:

- `Sources/SQL/Pivot.swift`
- `Sources/SQL/Unpivot.swift`
- `Sources/SQL/Merge.swift`
- `Sources/SQL/StarModifiers.swift`
- `Sources/SQL/StarProjectionParts.swift`
- `Sources/SQL/Lambda.swift`
- `Sources/SQL/Macro.swift`
- `Sources/SQL/Sequence.swift`
- `Sources/SQL/Attach.swift`
- `Sources/SQL/Copy.swift`
- `Sources/SQL/TableFunction.swift`
- `Sources/SQL/DB/DB+Catalog.swift`
- `Sources/SQL/DB/DB+Object.swift`
- `Sources/SQL/Functions/Functions+Columns.swift`
- `Sources/SQL/Functions/Functions+List.swift`
- `Sources/SQL/Functions/Functions+NestedValues.swift`
- `Sources/SQL/Functions/Functions+Table.swift`
- `Sources/SQL/Types+Nested.swift`
- `Sources/SQL/TypeDDL.swift`

This is the validated first-closure surface, not a claim that every DuckDB administration/runtime family is implemented. Deferred families remain owned by `.agent/architecture/dialects/DUCK.md` and `.agent/TECH_DEBT.md` where applicable.

## Hybrid syntax

- `Sources/SQL/Parts/HybridOperatorPart.swift`
- `Sources/SQL/HybridOperator.swift`

## Parts and fluent composition

- `Sources/SQL/Parts/**` — concrete SQL parts, including the dedicated structural GROUP BY/ORDER BY parts.
- `Sources/SQL/SQLable+Parts/**` — fluent/compositional extensions that re-enter structural continuation/preparation.

## Builders and common clause state

- `Sources/SQL/Builders/**` — builder implementations.
- `Sources/SQL/QueryParts.swift` — shared query clause state and structural materialization.
- `Sources/SQL/QueryBuilderable.swift` — builder-related protocol surface.

## Functions

- `Sources/SQL/Functions/**` — function helpers and function-related extensions. Canonical predefined `Fn.Name` values are immutable; `Functions.swift` owns `Fn.Name.custom(_:)` and `Fn.build(_:)`.

## Types, casts, predicates, and adjacent values

- `Sources/SQL/PureDate.swift` — proleptic-Gregorian civil date value.
- `Sources/SQL/PureTime.swift` — nanosecond-capable civil time-of-day value.
- `Sources/SQL/DateTime.swift` — timezone-free civil date-time value.
- `Sources/SQL/Interval.swift` — structural months/days/microseconds interval value.
- `Sources/SQL/Type.swift`
- `Sources/SQL/Type+SQLable.swift`
- `Sources/SQL/Type+Autodetect.swift`
- `Sources/SQL/Types+Nested.swift`
- `Sources/SQL/Predicates.swift`
- `Sources/SQL/ExtractFieldValue.swift`
- `Sources/SQL/Enum.swift`

## PostgreSQL-named or PostgreSQL-specific surface

- `Sources/SQL/Builders/PostgresArray.swift`
- `Sources/SQL/Builders/PostgresJsonObject.swift`
- `Sources/SQL/Functions/Functions+Postgres*.swift`
- `Sources/SQL/Functions/Functions+TextSearch.swift`

## Swift 6 / strict-concurrency-relevant roots

- `Package.swift` — Swift 6 language mode.
- `Sources/SQL/SQL.swift` — `SQLContent` concrete formed-SQL carrier plus fresh computed global `SQL` fluent root and overloaded unary/result-builder `SQL(...)` functions; deprecated `SwifQL` bridges remain in-module compatibility only.
- `Sources/SQL/Attach.swift` / `Copy.swift` — fresh computed no-value option roots.
- `Sources/SQL/Dialect/Dialect+Postgres.swift` — instance-local lazy Foundation `DateFormatter`.
- `Sources/SQL/Functions/Functions*.swift` — immutable canonical predefined `Fn.Name` storage.
- `Sources/SQL/SQLable+Parts/SQLable+Raw.swift` — static raw supplied-text correction.

The query/bind graph itself remains intentionally non-Sendable where its semantics require it; consumer actor integration is documented in `MIGRATION.md` rather than implemented as a parallel library execution layer.

## Tests

- `Tests/SQLTests/SQLTestCase.swift` - shared test helpers; `check(..., all:)` now exercises PostgreSQL/MySQL/Duck via `SQLDialect.all`.
- `Tests/SQLTests/CreateTableTests.swift` / `Tests/SQLTests/AlterTableTests.swift` - accepted declarative CREATE/ALTER SQL, snapshot, binding-neutrality, and one-statement coverage.
- `Tests/SQLTests/DuckDBDialectTests.swift` and other focused Duck suites - Duck rendering/feature coverage.
- `Tests/SQLTests/StructuralBuilderCompatibilityTests.swift` - structural composition and static-raw compatibility coverage.
- `Tests/SQLTests/FnTests.swift` - function/date migration coverage.
- `Tests/SQLTests/EstablishedOperatorCompatibilityTests.swift` - established compatibility guard.
- `Tests/SQLTests/PreparationObservationTests.swift` - same-render unsafe-value provenance, one-evaluation, fail-closed custom-hook, Duck consumed-value, and built-in compatibility coverage.
- `Tests/SQLTests/PreparationSemanticTraceTests.swift` / `PreparationSemanticProvenanceTests.swift` / `PreparationSemanticStructureTests.swift` - public trace value contracts, renderer-owned occurrence dispositions, private provenance/non-forgeability, malformed-graph failure, relation/column/projection extraction, exact-copy versus reconstruction behavior, and built-in/custom dialect trust boundaries.
- `Tests/SQLTests/PreparationSemanticPredicateTests.swift` / `PreparationSemanticSelectTests.swift` / `PreparationSemanticJoinTests.swift` / `PreparationSemanticCompositionTests.swift` - canonical predicate semantics, direct SELECT detail, JOIN/context degradation, PredicateBuilder/QueryParts/declarative/helper parity, central freshening, top-level sibling injection, and stateful one-evaluation regressions.
- `Tests/SQLTests/PreparationSemanticDMLTests.swift` - bounded direct INSERT/UPDATE/DELETE semantics, exact assignment/value/predicate binding indices, captured-target one-evaluation, Row/Values storage rules, unsupported DML fail-closed behavior, and canonical RETURNING-star restoration.
- `Tests/SQLTests/RawInterpolationTests.swift` - bind-aware `SQLRaw` API, old String-route compatibility, cross-dialect placeholder/value ordering, Optional behavior, marker-collision preservation, composition, and one-evaluation coverage.
- `Tests/SQLTests/PureDateTests.swift` - PureDate semantics and Foundation interop.
- `Tests/SQLTests/PureTimeTests.swift` - PureTime domain and canonical formatting.
- `Tests/SQLTests/DateTimeTests.swift` - civil composition and Foundation interop.
- `Tests/SQLTests/IntervalTests.swift` - structural interval semantics and arithmetic.
- `Tests/SQLTests/SharedValueBindingTests.swift` - ordinary unsafe-value binding and ordered collector behavior.
- `Tests/SQLTests/SharedValueRenderingTests.swift` - exact cross-dialect shared-value output and boundaries.
- `Tests/SQLTests/SharedValueInferenceTests.swift` - automatic and explicit schema inference boundaries.
- `Tests/SQLTests/**` - established focused feature and query tests.

Editor settings, generated output, local user state, backup branches, and transient `.artifacts/**` are not product architecture authority.
