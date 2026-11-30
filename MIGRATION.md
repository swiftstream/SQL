# Migrating from SwifQL to SQL

The project formerly known as `SwifQL` is now `SQL`. The package/product/module identity changed to `SQL`, and the canonical repository moved to `https://github.com/SwiftStream/SQL`.

This guide covers package/API migration. Database schema migrations are different: historical DDL must keep schema, table, and column identifiers as explicit strings rather than deriving them from current models or key paths.

Start with the module import:

```swift
import SwifQL
// becomes
import SQL
```

Then migrate old symbol spellings using the compiler's `deprecated, renamed:` diagnostics.

| Old | New |
|---|---|
| product `SwifQL` | product `SQL` |
| `import SwifQL` | `import SQL` |
| `SwifQL.select(...)` | `SQL.select(...)` |
| `SwifQL { ... }` | `SQL { ... }` |
| `SwifQL(query)` | `SQL(query)` |
| `SwifQLable` | `SQLable` |
| `SwifQLPart` | `SQLPart` |
| `SwifQLPrepared` | `SQLPrepared` |
| `SwifQLRenderContext` | `SQLRenderContext` |
| `SwifQLSelectBuilder` | `SQLSelectBuilder` |
| `SwifQLJoinBuilder` | `SQLJoinBuilder` |

## Module compatibility

There is no compatibility product, target, or module named `SwifQL` in the new package identity. `import SwifQL` is intentionally not part of the compatibility contract.

Compatibility is symbol-level inside module `SQL`: after `import SQL`, retained old `SwifQL*` spellings continue to compile where provided, but they are deprecated and renamed to the canonical SQL-prefixed API.

For example:

```swift
import SQL

let oldSpelling = SwifQL
    .select(\User.$id)
    .from(User.table) // deprecated root -> SQL

let canonical = SQL
    .select(\User.$id)
    .from(User.table)
```

The two call sites use the same canonical implementation identity. The old spelling is only a migration bridge. `SQL` is the public root/function spelling. `SQLContent` is the concrete formed-SQL carrier to name only when explicit concrete typing is genuinely required. Reusable `SQLQuery` conformers normally use their protocol-local `Query` shorthand instead.

The rename does **not** replace the model-backed type-safe DSL. Existing forms such as `\User.$id` and `User.table` remain first-class. SQL 2.x documentation used `Path.Column(...)` / `Path.Table(...)` for explicit structural paths; 3.0.0 makes `DB.Column(...)` / `DB.Table(...)` the canonical structural namespace. See the 3.0.0 migration section below.

## Package dependency

The canonical repository is `https://github.com/SwiftStream/SQL`. SQL 3.2.0 requires Swift 6.3 or newer and exports product/module `SQL`.

```swift
.package(
    url: "https://github.com/SwiftStream/SQL",
    from: "3.2.0"
),
.target(name: "App", dependencies: [
    .product(name: "SQL", package: "SQL"),
])
```

If your package still points at `SwifQL/SwifQL`, update the repository URL together with the product and module rename. The old repository/name remains relevant only when consuming historical SwifQL releases.

## 3.2.0: preparation semantics are additive

SQL 3.2.0 does not require normal query-source migration. Existing `prepare(_:)` calls, generated SQL, bind ordering, model-backed queries, custom `SQLable` values, and custom `SQLDialect` subclasses keep their existing role.

If your driver or integration layer wants conservative statement facts, opt in with `prepareObserving(_:)`:

```swift
let observed = query.prepareObserving(.psql)
let prepared = observed.prepared.splitted

switch observed.preparationTrace {
case .complete(let semantics):
    // inspect semantics.statement when the supported shape is available
    print(semantics.preparedBindingCount)

case .unavailable:
    // execute/use observed.prepared normally; no semantic claim is available
    break
}
```

Any `bindingIndex` in the semantic trace refers only to `observed.prepared.splitted.values` from that same call.

### Existing unsafe-value observation

`prepareObservingUnsafeValues(_:)` remains source-compatible and continues to return `SQLObservedPrepared`. It now uses the same observation path as `prepareObserving(_:)`; existing code that reads `prepared` or `unsafeValueTrace` does not need to change.

### Custom SQLable and raw SQL

Custom SQL remains render-compatible. SQL 3.2.0 deliberately does not infer statement facts from SQL text.

If a custom `SQLable` composes public structural parts that an existing SQL-owned statement can understand, supported structural facts may participate. Opaque/raw/custom text still prepares normally but may produce `preparationTrace == .unavailable`.

Do not add SQL parsing in your driver to compensate for `.unavailable`; that value is the intentional fail-closed boundary.

### Custom dialects

Existing `SQLDialect` subclasses do not gain a new required witness or override. Their ordinary SQL/bind rendering remains available through the established hooks.

Preparation statement semantics are currently available for the built-in PostgreSQL, MySQL, and Duck dialects. A downstream custom dialect should expect `.unavailable` preparation semantics and continue using `observed.prepared` normally.

### No database migration

This feature changes observation metadata only. It does not rename schema objects, alter query SQL, reorder binds, execute migrations, or add an execution runtime.

## 3.1.0: Swift 6 table isolation and implicit table names

SQL 3.1.0 keeps the existing `Table` / `@Column` model syntax while making the model metadata surface usable from nonisolated Swift 6 code.

Normal model declarations do not need new annotations:

```swift
struct Todo: Table {
    @Column("id") var id: UUID
    @Column("name") var name: String

    init() {}
}
```

Projected key paths and table-key lookup continue to use the same source shape:

```swift
let projected = Todo.$id
let key = Todo.key(for: \Todo.$id)
```

Do not add `nonisolated(unsafe)`, `@preconcurrency`, `@unchecked Sendable`, or consumer-side actor annotations merely to make SQL model metadata compile. The 3.1 contracts own the necessary nonisolated metatype behavior.

### Possibly breaking: the implicit `tableName` default changed

Before 3.1, a model that omitted `static var tableName` used the type-description spelling directly. SQL 3.1 maps simple nominal names to lower snake case:

```text
Todo        -> todo
UserProfile -> user_profile
URLValue    -> url_value
HTTPServer  -> http_server
UserId      -> user_id
URL         -> url
```

If your persisted database already uses the previous implicit spelling, make the existing schema identity explicit before upgrading:

```swift
struct UserProfile: Table {
    static var tableName: String { "UserProfile" }

    init() {}
}
```

An explicit `tableName` is unchanged by 3.1. Explicit naming is also recommended for generic, nested, qualified, or otherwise unusual type shapes where a stable database identity should not depend on Swift type-description formatting.

This naming change affects every model-backed path that derives its table component from `Self.tableName`; it does not rename database objects or run migrations for you.

## 3.0.0: database qualification and structural namespace

Version 3.0.0 makes `DB.*` the canonical structural namespace for explicit database identifiers and changes the model schema capability from a String/default convention to a structural value.

### `Schemable`

The SQL 2.x shape used a schema-name String and historical implicit `"public"` behavior. Version 3.0.0 requires a `DB.Schema` value:

```swift
// SQL 2.x concept
// static var schemaName: String { "analytics" }

// 3.0.0
static let schema = DB.Schema("analytics")
```

The schema is required and non-optional in the 3.0.0 capability contract.

For catalog-aware models, adopt `Catalogable` and provide an explicit `DB.Catalog`:

```swift
struct Event: Decodable, Table, Catalogable {
    static let tableName = "events"
    static let schema = DB.Schema("analytics")
    static let catalog = DB.Catalog("warehouse")
}
```

For model-default qualification, `Catalogable.catalog` overrides a catalog embedded in `schema`.

### Structural names

For 3.0.0 code, migrate broad structural `Path.*` uses to the `DB` namespace according to meaning:

```swift
let table = DB.Table("events")
let column = DB.Column("id")
let object = DB.Object(schema: DB.Schema("analytics"), name: "events_archive")

let qualified = DB.Schema(
    catalog: DB.Catalog("warehouse"),
    name: "analytics"
)
.table("events")
.column("payload", "user", "id")
```

`DB.Schema` may carry an outer catalog, and schema/table/column progression retains that qualification structurally. `DB.Object` replaces the old general identifier role for optionally catalog/schema-qualified database objects.

Existing downstream `SQLKeyPathable` conformers do not need a new required witness: 3.0.0 adds `catalog: String?` with a default of `nil`. Existing open `SQLDialect` hooks also remain source-compatible; catalog metadata is semantic input, not a promise that every custom or built-in dialect natively supports every catalog-qualified form.

## 3.0.0: bind-aware raw values

Version 3.0.0 adds an additive bind-aware raw interpolation route for cases where part of the statement must remain explicit caller-owned SQL structure:

```swift
let userID = 42
let query = SQL.raw("WHERE user_id = \(bind: userID)")
```

The labeled interpolation is a value bind. It participates in the same preparation traversal and ordered bind collector as ordinary SQL values, so PostgreSQL and Duck use their existing `$N` placeholders while MySQL uses `?`.

Existing raw String APIs remain source-compatible:

```swift
SQL.raw("CURRENT_TIMESTAMP")
query.raw("RETURNING id")
"FOR UPDATE".raw
```

Ordinary Swift interpolation into those String routes is still caller-owned SQL text, not a safe bind:

```swift
SQL.raw("WHERE user_id = \(userID)") // String interpolation, not binding
```

Use `\(bind:)` only for value data. Do not bind identifiers, operators, clauses, or other SQL structure, and remember that binding a value does not make a placeholder valid in a database grammar position that rejects parameters. Typed `Optional.some` and `.none` each remain one bind occurrence rather than being rewritten into a separate SQL literal path.

## SQL semantics

This identity migration is not intended to change SQL rendering, bind ordering, dialect behavior, structural composition, or preparation semantics. The same PostgreSQL, MySQL, and DuckDB behavior remains behind the renamed package/module/API surface.

Validated migration candidate:

- Swiftly Apple Swift 6.3.3: 737 tests / 63 suites
- Xcode 26.6 Apple Swift 6.3.3: 737 tests / 63 suites
- Xcode 27 Apple Swift 6.4: 737 tests / 63 suites

## Recommended migration order

1. Move the package dependency to `https://github.com/SwiftStream/SQL` at `2.0.0` or newer and make sure the project uses Swift 6.3+.
2. Update the package product dependency from `SwifQL` to `SQL`.
3. Replace `import SwifQL` with `import SQL`.
4. Replace the main fluent root from `SwifQL.<fluent>` to `SQL.<fluent>`.
5. Build the project and follow compiler rename diagnostics for remaining `SwifQL*` symbols.
6. Prefer `SQL { ... }` for declarative construction where it improves readability. Direct `SQL.<fluent>` remains the fluent form.
7. Keep intentionally historical source/examples unchanged only where they document an older release.

---

# Earlier migration: SwifQL 1.x to SwifQL 2.x

The final prerelease published under the SwifQL name was `2.0.0-beta.6.1.0`.

```swift
.package(
    url: "https://github.com/SwifQL/SwifQL",
    exact: "2.0.0-beta.6.1.0"
)
```

If you are moving from SwifQL 1.5.x or from an earlier 2.0 beta, this guide shows the changes that may require something from your code. Shared semantic values are available starting with `2.0.0-beta.6.0.0`, and `2.0.0-beta.6.0.1` remains the Swift toolchain compatibility hotfix. `2.0.0-beta.6.1.0` adds declarative table DDL authoring. Existing query source does not need to migrate to adopt it.

The good news is that normal SQL-shaped SwifQL queries mostly stay normal SQL-shaped SwifQL queries.

For example, this is still the idea:

```sql
SELECT "User"."email", "User"."name"
FROM "User"
WHERE "User"."email" = 'john@gmail.com'
ORDER BY "User"."name" ASC
LIMIT 10
```

```swift
SwifQL
    .select(\User.email, \User.name)
    .from(User.table)
    .where(\User.email == "john@gmail.com")
    .orderBy(.asc(\User.name))
    .limit(10)
```

The important migration points are below.

## Swift 6

SwifQL 2 uses Swift 6 language mode.

### Before

A SwifQL 1.5 project could stay on a Swift 5 language mode package.

### Now

The final SwifQL-named prerelease required Swift 6.3 or newer and was built with:

```swift
// swift-tools-version:6.3
```

and:

```swift
swiftLanguageModes: [.v6]
```

Release validation uses Apple Swift 6.3.3.

The macOS deployment target is still 10.15, so the Swift 6 migration does not raise that runtime platform floor by itself.

If you have a long-lived Vapor 4 / Swift 5 project and do not want to move it yet, SwifQL 1.5.x remains the simple choice.

## `SwifQLable.parts` is structural now

This is the main breaking change for custom SwifQL extensions.

If your app only builds queries through normal public SwifQL methods, you probably do not need to change anything here.

If you have helpers that manually append to `parts`, read this section.

### Was

A helper could flatten two arrays together:

```swift
extension SwifQLable {
    func appendingMyFragment(_ fragment: SwifQLable) -> SwifQLable {
        SwifQLableParts(parts: self.parts + fragment.parts)
    }
}
```

That loses the meaning of a real statement/subquery/set-result boundary once queries become more complex.

### Became

If your helper means “continue the current query”, use structural continuation:

```swift
extension SwifQLable {
    func appendingMyFragment(_ fragment: SwifQLable) -> SwifQLable {
        structurallyAppending(fragment)
    }
}
```

The normal query still looks the same:

```swift
let users = Path.Table("users")

let query = SwifQL
    .select(users.*)
    .from(users)
    .where(users.column("is_active") == true)
```

but SwifQL can now keep real SQL regions intact while that query is copied, erased to `SwifQLable`, nested, passed through builders, or continued later.

Do not mechanically replace every `parts` copy with `structurallyAppending(_:)`.

This is still valid when you intentionally want a copy of the same structural value:

```swift
let copied = SwifQLableParts(parts: query.parts)
```

## Inspecting structural query parts

If your extension needs to inspect the public representation, inspect the structural types instead of assuming that every statement is one flat token array.

```swift
if let frame = query.parts.first as? SwifQLStructuralFramePart {
    print(frame.region)

    for child in frame.children {
        if let groupBy = child as? SwifQLGroupByPart {
            print(groupBy.owner as Any)
            print(groupBy.fields)
        }

        if let orderBy = child as? SwifQLOrderByPart {
            print(orderBy.owner as Any)
            print(orderBy.items)
        }
    }
}
```

This matters most to libraries and advanced local extensions that inspect `parts` directly. Ordinary query source should not need to know about the frame.

## Custom clause ownership remains extensible

If you build your own advanced SwifQL extension, clause ownership is not a closed enum.

```swift
extension SwifQLClauseOwner {
    static let report = SwifQLClauseOwner(
        namespace: "com.example.reporting",
        name: "report"
    )
}

extension SwifQLClauseKind {
    static let reportOrder = SwifQLClauseKind(
        namespace: "com.example.reporting",
        name: "reportOrder"
    )
}

let scope = SwifQLClauseOwner.report.renderScope(for: .reportOrder)
```

The important part is that custom extensions continue through normal SwifQL composition/preparation instead of inventing a second renderer.

## Predefined `Fn.Name` values are immutable

If you only use functions normally, nothing changes:

```swift
SwifQL.select(Fn.coalesce("hello", "world"))
```

If you used a predefined function-name slot as mutable global storage, migrate it.

### Was

```swift
Fn.Name.coalesce = .custom("my_coalesce")
```

### Became

```swift
let name = Fn.Name.custom("my_coalesce")
let fn = Fn.build(name)
```

Predefined names are now immutable so Swift 6 does not turn shared mutable function-name state into a concurrency problem.

## Actors: build the query here, send a snapshot there

SwifQL 2 is clean under Swift 6 strict concurrency, but that does **not** mean every query object or every bind value is `Sendable`.

Do not solve actor warnings by sending a `SwifQLable`, `SwifQLSplittedQuery`, or arbitrary `[Encodable]` across actors with unchecked conformances.

The recommended shape is:

```text
SwifQL query on caller isolation
        ↓
prepare / normalize
        ↓
consumer-owned Sendable snapshot
        ↓
actor / database layer
```

For example:

```swift
import SwifQL

enum BindSnapshot: Sendable {
    case string(String)
    case int(Int)
}

struct QuerySnapshot: Sendable {
    let sql: String
    let binds: [BindSnapshot]
}

enum SnapshotError: Error {
    case unsupportedBind
}

func makeSnapshot(_ split: SwifQLSplittedQuery) throws -> QuerySnapshot {
    let binds = try split.values.map { value -> BindSnapshot in
        if let value = value as? String { return .string(value) }
        if let value = value as? Int { return .int(value) }
        throw SnapshotError.unsupportedBind
    }

    return QuerySnapshot(sql: split.query, binds: binds)
}

actor ConnectionActor {
    func execute(_ snapshot: QuerySnapshot) {
        // pass the snapshot to your driver
    }
}

final class Wrapper {
    let connection: ConnectionActor

    init(connection: ConnectionActor) {
        self.connection = connection
    }

    nonisolated(nonsending)
    func execute(_ query: SwifQLable) async throws {
        let split = query.prepare(.duck).splitted
        let snapshot = try makeSnapshot(split)
        await connection.execute(snapshot)
    }
}
```

Your real snapshot should support the bind types your database layer really accepts.

The rule is simple: keep the SwifQL graph on the caller isolation, and cross the actor boundary only with data that your own code can truthfully make `Sendable`.

## `SQLDialect.all` now contains three built-in dialects

Code that treated `SQLDialect.all` as “PostgreSQL + MySQL” should stop assuming there are exactly two entries.

### Was

```swift
// effectively PostgreSQL + MySQL
SQLDialect.all
```

### Now

```swift
SQLDialect.all // [.psql, .mysql, .duck]
```

For example, a test helper that loops over `SQLDialect.all` now also runs against DuckDB.

If you need one exact dialect, keep asking for that dialect explicitly:

```swift
query.prepare(.psql)
query.prepare(.mysql)
query.prepare(.duck)
```

## DuckDB uses the same SQL-shaped SwifQL style

There is no separate “Duck query language” in SwifQL.

For example:

```swift
let cities = Path.Table("cities")

let query = SwifQL
    .pivot(cities)
    .on(cities.column("year"), in: 2000, 2010)
    .using(Fn.sum(cities.column("population")) => "total")
    .groupBy(cities.column("country"))
    .orderBy(.desc(cities.column("country")))
    .limit(2)

query.prepare(.duck).plain
```

will give:

```sql
PIVOT "cities" ON "year" IN (2000, 2010) USING sum("population") as "total" GROUP BY "country" ORDER BY "country" DESC LIMIT 2
```

One DuckDB-specific runtime detail worth knowing: dynamic simplified PIVOT without an explicit `IN (...)` can be valid SQL but cannot always be prepared as one C prepared statement because DuckDB discovers the output columns while expanding it. If your execution path requires a prepared statement, prefer an explicit `IN (...)` form when appropriate.

Administration/runtime families such as INSTALL/LOAD, secrets, broad PRAGMA/configuration, CHECKPOINT, VACUUM/ANALYZE administration, variables, EXPORT/IMPORT DATABASE, SHOW/DESCRIBE/SUMMARIZE, extension-specific SQL, and the generic `name := expression` API are not part of the current SQL DuckDB support.

## Static `raw(_:)` now uses the text you pass

The static raw route was corrected while keeping its established spacing behavior.

```swift
SwifQLableParts.raw("TAIL").prepare(.psql).plain
// " TAIL"

"TAIL".raw.prepare(.psql).plain
// "TAIL"
```

Normal flat composition remains:

```text
BASE TAIL
```

If you accidentally depended on the old static-raw bug, update that call site to the SQL you actually intend to emit.

## Some predefined roots now return fresh values

The source syntax does not change:

```swift
SwifQL
AttachOption.readOnly
CopyOption.header
CopyOption.array
CopyOption.schema
```

They now produce fresh values instead of sharing stored non-Sendable instances.

If your code only uses them to build SQL, there is nothing to migrate. Do not rely on object identity for these predefined values.

## PostgreSQL date formatting changed internally, not in your SQL

You still write the same query source.

The PostgreSQL formatter is now instance-local for Swift 6 concurrency correctness, while the generated PostgreSQL date SQL remains compatible with the previous behavior.

No migration is needed unless your code depended on internal formatter identity rather than SwifQL's public SQL output.

## Quick migration checklist

- For the historical SwifQL 2 prerelease path, move the consuming project to Swift 6.3 or newer.
- The final SwifQL-named prerelease was pinned with `exact: "2.0.0-beta.6.1.0"`. New migrations should use SQL 2.0.0 from `SwiftStream/SQL` as documented at the top of this file.
- Check local/package extensions that manually append or pattern-match `SwifQLable.parts`.
- Use `structurallyAppending(_:)` when a helper means “continue this framed query”.
- Replace mutations of predefined `Fn.Name` values with `Fn.Name.custom(_:)` / `Fn.build(_:)`.
- Check code/tests that assume `SQLDialect.all` contains exactly two dialects.
- Keep SwifQL query/bind graphs on caller isolation and cross actors with your own Sendable snapshot.
- If you use DuckDB, check the documented supported feature set before assuming an administration/runtime feature exists.

The final Swift 6.3.3 validation passed 448 tests in 42 suites with zero concurrency errors and zero concurrency warnings.
