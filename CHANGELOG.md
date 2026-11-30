# Changelog

## 3.2.0

- adds `prepareObserving(_:)`, returning the executable `SQLPrepared` result together with conservative SQL-owned preparation semantics from the same preparation operation
- adds public read-only preparation trace types for connection context, direct SELECT/INSERT/UPDATE/DELETE statement detail, structural relation/column references, supported equality predicates, and exact prepared binding indices
- keeps semantic binding indices tied to the sibling prepared result; SQL does not parse rendered SQL or perform a second query traversal to recover statement facts
- keeps direct statement precision deliberately bounded and fail-closed: unsupported/raw/custom/ambiguous shapes continue to prepare normally while semantic detail may be `.unavailable`
- provides preparation statement semantics for the built-in PostgreSQL/MySQL/Duck dialects while preserving existing custom `SQLDialect` source/render compatibility without a new required override
- keeps `prepareObservingUnsafeValues(_:)` source-compatible on the same observation result and preserves existing unsafe-value trace behavior
- preserves established SQL bytes, bind ordering, custom `SQLable` composition, and ordinary `prepare(_:)` behavior
- requires no migration for normal query source; Swift 6.3+ requirement is unchanged

## 3.1.0

- makes the model-backed `Table` / `ColumnRoot` contracts compatible with Swift 6 default actor isolation without requiring consumer annotations or unsafe concurrency escape hatches
- keeps `@Column`, projected key paths such as `\User.$id`, and `Table.key(for:)` usable from nonisolated code under Swift 6.3.3 and Swift 6.4
- changes the implicit `Table.tableName` default for simple nominal type names to lower snake case, for example `UserProfile -> user_profile`, `HTTPServer -> http_server`, and `URLValue -> url_value`
- preserves explicit `static var tableName` overrides byte-for-byte; unusual, generic, nested, or otherwise decorated type shapes should continue to define an explicit stable table name
- **possibly breaking:** applications that relied on the previous implicit type-name spelling should add an explicit `tableName` before upgrading if the existing database object name must remain unchanged
- validates legacy Vapor 4 / EventLoopFuture integration and a fresh Vapor 4.122.2 async/await application on Apple Swift 6.3.3; SQL remains a query builder and does not add a database execution runtime
- requires Swift 6.3 or newer

## 3.0.0

- adds first-class `DB.Catalog`, `DB.Schema`, `DB.Table`, `DB.Column`, and `DB.Object` structural qualification, including catalog/schema metadata carried through model-backed and explicit paths
- makes `DB.*` the canonical structural namespace for SQL 3.0.0 and updates `Schemable` to require an explicit non-optional `DB.Schema`; catalog-aware models can adopt `Catalogable`
- adds bind-aware `SQLRaw` interpolation through labeled `\(bind:)`, preserving the existing dialect preparation pipeline, placeholder rules, and left-to-right bind ordering
- keeps existing raw `String` routes source-compatible; ordinary Swift interpolation in those routes remains caller-owned SQL text rather than a bind
- requires Swift 6.3 or newer
- see [MIGRATION.md](MIGRATION.md) for SQL 2.x source changes and [RELEASE_NOTES.md](RELEASE_NOTES.md) for examples and detailed behavior

## 2.2.0

- adds exact `SQLArray` constructors, structural slices, quantified `ANY` / `ALL` / `SOME` comparisons, and aggregate argument builders
- adds grouped exact binary operator composition through `.op(.custom(...), rhs)` plus `COLLATE` / `AT TIME ZONE` expression continuations and PostgreSQL `AT LOCAL`
- adds first-class SQL/JSON owners with truthful dialect boundaries: PostgreSQL `JSONExists` / `JSONValue` / `JSONQuery`, DuckDB `JSONExists` / `JSONValue`, and MySQL `JSONValue`
- keeps PostgreSQL and DuckDB runtime JSON paths bound. MySQL runtime Swift `String` paths also remain bound but are native-negative because MySQL 8.4 requires parser-literal path grammar; fixed trusted paths can remain explicit static SQL structure
- adds PostgreSQL range/multirange functions, grouped symbolic operators, aggregate helpers, and exact multirange/polymorphic type identities
- fixes `Fn.count()` to render `count(*)`, joins multiple aggregate `FILTER` predicates with `AND`, preserves PostgreSQL `TABLESAMPLE` argument grammar, and groups PostgreSQL general-expression subscript bases correctly
- keeps normal SQL 2.1 source compatible and retains the Swift 6.3+ requirement
- see [RELEASE_NOTES.md](RELEASE_NOTES.md) for examples and dialect-specific boundaries

## 2.1.0

- adds concise declarative `From(...)` for one or more fixed sources, completing the stable DESIGN-020 FROM authoring shape
- adds concise single-predicate `Where(...)`, `Having(...)`, and `Qualify(...)`
- adds concise `GroupBy(...)` for one or more grouping expressions
- adds concise `OrderBy(...)` for one or more existing `OrderByItem` values while preserving `OrderBy(expression, direction)`
- keeps all result-builder forms unchanged for conditional, looped, and multi-child composition
- preserves identical SQL preparation, bind ordering, structural composition, and PostgreSQL/MySQL/Duck rendering for equivalent concise and builder forms
- restores ordinary Swift overload preference for `+ - * / > < >= <=` when SQL is imported, while preserving the same operators for SQLable/model-backed SQL expressions
- keeps bare Swift literal defaults unchanged under direct and re-exported SQL imports: integer literals infer `Int`, floating literals infer `Double`, and string literals infer `String`
- deliberately leaves SQLable `==` / `!=` precedence unchanged so SQL equality and `== nil` / `!= nil` continue producing SQL predicates. Concrete primitive equality remains ordinary Swift `Bool`
- introduces no breaking migration. Swift 6.3+ requirement is unchanged

## 2.0.0

SwifQL becomes **SQL** in the stable 2.0 major line.

- canonical repository: `https://github.com/SwiftStream/SQL`
- package/product/module: `SQL`
- `import SwifQL` -> `import SQL`
- canonical roots: direct `SQL.<fluent>` and declarative `SQL { ... }`
- model-backed type-safe authoring such as `\User.$id` and `User.table` remains first-class. Explicit `Path.*` APIs remain available when no model type is desired
- reusable parameterized query values through `SQLQuery`, with `Query` as its shorthand for the concrete result type
- concrete formed-SQL carrier: `SQLContent`
- canonical protocol/preparation names include `SQLable`, `SQLPart`, and `SQLPrepared`
- Swift 6.3+ / Swift 6 language mode
- PostgreSQL, MySQL, and DuckDB preparation support
- expanded SQL surface including analytics, joins/set operations, PIVOT/UNPIVOT, MERGE, COPY, DML/RETURNING, DDL, sequences, macros, and table/file functions
- declarative table DDL with `CreateTable`, `AlterTable`, and `AddColumn`
- shared semantic values: `PureDate`, `PureTime`, `DateTime`, and `Interval`
- retained old `SwifQL*` symbol spellings are deprecated/renamed inside module `SQL` where compatibility bridges are provided. There is no compatibility module named `SwifQL`

See [RELEASE_NOTES.md](RELEASE_NOTES.md) for examples and [MIGRATION.md](MIGRATION.md) for the v1/v2 migration path.

## 2.0.0-beta.6.1.0

Adds declarative table DDL authoring with `CreateTable`, `AlterTable`, and `AddColumn`. The new grammar keeps historical table/schema/column identifiers explicit, uses intentionally static non-empty DDL builders, and preserves the existing fluent/legacy DDL APIs. See [RELEASE_NOTES.md](RELEASE_NOTES.md) for examples.

## 2.0.0-beta.6.0.1

This patch aligns the package minimum Swift tools floor with the validated Swift 6.3 line and runs CI on Swift 6.3.3. It introduces no SQL/API behavior changes from `2.0.0-beta.6.0.0`.

## 2.0.0-beta.6.0.0

Shared Semantic Values are now published: `PureDate`, `PureTime`, `DateTime`, and structural `Interval` use the ordinary value path and render according to the selected dialect. See [RELEASE_NOTES.md](RELEASE_NOTES.md) for examples and dialect boundaries.

## 2.0.0-beta.5.1.0

Published prerelease with unsafe-value render provenance while preserving the established preparation and binding pipeline.

## 2.0.0-beta.5.0.0

SwifQL 2 moves the package to Swift 6, expands the SQL surface, and strengthens query composition.

### Swift 6

SwifQL now uses:

```swift
// swift-tools-version:6.0
```

```swift
swiftLanguageModes: [.v6]
```

The macOS deployment target remains 10.15.

### Dialects

SwifQL 2 keeps the same preparation model across its built-in dialects:

```swift
query.prepare(.psql)
query.prepare(.mysql)
query.prepare(.duck)
```

`SQLDialect.all` now contains:

```swift
[.psql, .mysql, .duck]
```

The expanded SQL surface includes PIVOT/UNPIVOT, MERGE, COPY, table/file functions, JSON, nested types/values, LIST/lambda helpers, joins, set operations, DML/RETURNING, common DDL, sequences, macros, and ATTACH/DETACH/USE, with dialect-specific rendering where required.

Example:

```swift
let cities = Path.Table("cities")

SwifQL
    .pivot(cities)
    .on(cities.column("year"), in: 2000, 2010)
    .using(Fn.sum(cities.column("population")) => "total")
    .groupBy(cities.column("country"))
    .orderBy(.desc(cities.column("country")))
    .limit(2)
```

will give:

```sql
PIVOT "cities" ON "year" IN (2000, 2010) USING sum("population") as "total" GROUP BY "country" ORDER BY "country" DESC LIMIT 2
```

### Structural query composition

Real statement/subquery/set-result regions are now preserved inside `SwifQLable.parts`.

If you have a custom helper that means “continue this query”, migrate it from manual array concatenation:

```swift
SwifQLableParts(parts: self.parts + fragment.parts)
```

to:

```swift
structurallyAppending(fragment)
```

Normal SQL-shaped SwifQL query source remains the same wherever the old public query source did not need to change.

### Predefined `Fn.Name` values are immutable

Instead of mutating a predefined name:

```swift
Fn.Name.coalesce = .custom("my_coalesce")
```

build a custom name explicitly:

```swift
let fn = Fn.build(.custom("my_coalesce"))
```

### Strict-concurrency integration

SwifQL query/bind graphs stay intentionally non-Sendable where that is the truthful model.

For actor-based wrappers:

```text
prepare on caller isolation
→ convert to your own Sendable snapshot
→ send the snapshot across the actor boundary
```

See [MIGRATION.md](MIGRATION.md) for a complete example.

### Static `raw(_:)` fix

```swift
SwifQLableParts.raw("TAIL").prepare(.psql).plain
// " TAIL"

"TAIL".raw.prepare(.psql).plain
// "TAIL"
```

The static form now uses the supplied text correctly while preserving the established spacing behavior.

### Fresh predefined values

These call sites are unchanged:

```swift
SwifQL
AttachOption.readOnly
CopyOption.header
CopyOption.array
CopyOption.schema
```

but they now return fresh values instead of sharing stored non-Sendable instances.

### PostgreSQL date formatting

Date formatting is now instance-local for Swift 6 concurrency correctness. Generated PostgreSQL date SQL remains compatible.

### Validation

```text
Apple Swift 6.3.3
448 tests / 42 suites
concurrency errors: 0
concurrency warnings: 0
```

The current DuckDB SQL support was validated against DuckDB v1.5.5.

Full examples and migration details are in [RELEASE_NOTES.md](RELEASE_NOTES.md) and [MIGRATION.md](MIGRATION.md).

## 1.5.0

The last stable SwifQL release line for Swift 5 projects.
