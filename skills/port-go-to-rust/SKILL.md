---
name: port-go-to-rust
description: Port an existing Laravel for Go app (laravel/go, module go.laravel.com) to Laravel for Rust (laravel/rust, crate laravel-rust), any size. Use whenever someone wants to migrate, convert, rewrite or port a Laravel Go app, or part of one (a route, handler, model, job, migration, test suite), to Rust or "Laravel Rust", or asks how a Laravel Go feature maps to the Rust framework, even if they don't say "port".
---

# Port a Laravel for Go app to Laravel for Rust

Both frameworks are Laravel re-expressed in a compiled language, from the same docs tree,
so most features exist on both sides under similar names. The shape differs:

| | Laravel for Go | Laravel for Rust |
|---|---|---|
| Handler | `func(r *web.Request) *web.Response` | `async fn` with extractors, returns `laravel::Result<impl IntoResponse>` |
| Errors | `return web.Fail(err)`, `web.Abort(404)` | `?` on `laravel::Result`, `return Err(abort(404))` |
| Dependencies | `services.From(ctx)` and one `Services` struct; no container | container: `Inject<T>`, `laravel::resolve`, singletons |
| Context | `r` / `ctx` passed explicitly to every call | Tokio task-local context, read implicitly |
| Registration | explicit slices in `bootstrap/app.go` | attribute macros and `src/app.rs` builder calls |
| Models | plain structs + generic functions (`model.Find[T]`) | `#[model]` structs with associated query methods |
| Validation | `Rules()` on the input struct | `#[validate]` input structs, `Valid<T>` |
| Routes | named with `.Name(..)` | no names: `route!(handler)` |
| JSON | `encoding/json/v2` | `serde_json` |
| Async | goroutines, `ctx` cancellation | `async`/`.await` on Tokio |

So a port is a **re-expression**, not a line-by-line translation. Keep behaviour and data
identical; let the code take Rust's shape. Signs of a transliteration that fights the
framework: a hand-rolled `Services` struct passed around instead of `Inject<T>`, `ctx`
parameters threaded through every function, `.unwrap()` where Go returned an error,
`HashMap<String, Value>` where Go had a struct.

## Ground rules

- **Never invent framework APIs.** Neither framework is in your training data.
  `references/go-rust-map.md` is the verified Go → Rust mapping. When something isn't
  there, read the installed Rust docs and source (below) before writing the call. If it
  doesn't exist, record a gap; don't fake it.
- **Behaviour parity beats code parity.** Same routes, status codes, JSON bytes,
  validation messages, schema and queue semantics. Clients must not notice the swap.
- **Keep the database.** The Rust app must run against the Go app's production database
  unchanged. Read the map's data section before porting migrations: the frameworks own
  different internal tables and write some column formats differently.
- **Keep the frontend.** Both servers speak Inertia v3 and the same page object, so
  `resources/js`, `resources/css`, `package.json` and `vite.config.ts` carry over as long
  as handlers emit the same prop keys and model JSON. Server templates
  (`resources/views/*.html`) must be rewritten from Go `html/template` to MiniJinja.
- **Work in vertical slices** that compile and pass tests.
- **Don't test migrations by porting a throwaway app** unless the user asks; the parity
  checks below run against the real app.

## Finding the frameworks

- **Rust (target):** after scaffolding, `.agents/skills/writing-laravel-rust-apps/scripts/docs-path.sh`
  prints the docs of the exact `laravel-rust` version in `Cargo.lock`; the crate source
  sits next to it in the cargo registry. The app's `.agents/skills/` hold the framework's
  own agent skills: read them once.
- **Go (source):** `go list -m -f '{{.Dir}}' go.laravel.com` in the Go app gives the
  installed module, with `docs/` inside. The Go app's `.agents/skills/` explain its
  conventions.
- **`references/go-rust-map.md`** in this skill: built from `go.laravel.com` v0.1.0
  (commit e149f59) and `laravel-rust` 0.1.4. Installed docs win when they disagree; note
  the disagreement in your report.

## Workflow

### 1. Inventory the Go app

```bash
bash <skill-dir>/scripts/inventory.sh /path/to/go-app > PORT_INVENTORY.md
go run . route:list --json > source-routes.json   # in the Go app
```

The inventory lists routes, handlers, middleware, models, services, jobs, events,
listeners, commands, migrations, seeders, factories, policies, tests, everything
registered in `bootstrap/app.go`, the app's own packages outside the framework layout,
the frontend, and non-framework Go modules (each needs a Rust crate or a rewrite).

**Record the Go baseline:** `go test ./...` green, plus a schema dump of a freshly
migrated scratch database (sorted `PRAGMA table_info`/`index_list`/`foreign_key_list`
per table on SQLite, `information_schema` elsewhere).

### 2. Write the port plan

`PORT_PLAN.md` next to the Rust app:
1. **Scope**: whole app or a slice.
2. **Mapping table**: every inventory item → its Rust module and framework feature, from
   the map.
3. **Module audit**: every non-framework Go module → a crate, a framework built-in, a
   hand-written replacement, or a **blocker**.
4. **Gaps** from the map's "NOT FOUND in Rust" list, each with a decision (hand-write,
   crate, drop, keep in Go behind a proxy). Gaps are the user's call.
5. **Cutover compatibility** (see "What survives the cutover").
6. **Slice order** and how each slice is verified.

Show the plan before writing Rust when the app is bigger than a handful of routes or
has blockers.

### 3. Scaffold

`laravel new <app> --rust`, or clone `github.com/laravel/rust`, delete `.git`, and run
every `laravel <cmd>` as `cargo run -- <cmd>`. Copy `APP_KEY` and `APP_URL` from the Go
app's environment (same key = encrypted data and cookies keep working; check the map).
Pick the database feature in `Cargo.toml` to match the Go driver.

**Strip the skeleton's examples** (routes, handlers, pages, jobs, tests) before porting,
or they pollute route and schema parity.

**Frontend:** copy `resources/js`, `resources/css`, `package.json`, the lock file and
`vite.config.ts` from the Go app, then port the root view (`resources/views/app.html`)
from Go template syntax to MiniJinja (the map's frontend section has each tag).

### 4. Port in dependency order

Each step compiles (`cargo build`, `cargo clippy`) before the next.

1. **Config**: Go `config.Config` fields and `Options.Configure` → typed config sections.
2. **Migrations**: one Rust migration per Go `db.Migration`, same names, same tables,
   columns, indexes and foreign keys. Both are forward-only. Check the map's data section
   for whether existing migration rows are recognised and for framework-owned tables.
3. **Models**: Go structs with `model:` tags → `#[model]` structs. Nullable pointer
   fields → `Option<T>`. JSON tags → serde attributes with the **same keys**.
4. **Factories and seeders.**
5. **Services**: fields on Go's `Services` struct → container bindings resolved with
   `Inject<T>`; plain functions taking `ctx` → plain functions (context is implicit).
6. **Auth and policies**: `auth.Via`, guards, `auth.Ability` → the Rust guard,
   middleware and `#[policy]`. Port token lookups byte for byte so live tokens survive.
7. **Validation**: `Rules()` input structs → `#[validate]` structs. Messages must stay
   byte-identical; check the map for wording and rule-order differences.
8. **Handlers and routes**: one Rust handler module per Go handler package. Same URI,
   method and middleware. Go route names have no Rust equivalent: keep them in the plan
   and convert every `route.URL("name", ..)` call site to `route!(handler, ..)`.
9. **Middleware**, **jobs, events, listeners, mail, notifications, broadcasting**,
   **console commands and schedule**: Go registers each in a slice; Rust registers
   through macros or `src/app.rs`. An unregistered job or listener is a silent parity
   bug on both sides: check every Go slice entry has its Rust registration.
10. **Tests**: port `go test` tests to `#[laravel::test]`, same assertions.

### 5. Prove parity

- `cargo build`, `cargo clippy`, `cargo test` green.
- **Route parity**: `cargo run -- route:list --json > port-routes.json`, then
  `python3 -I scripts/parity/routes.py diff source-routes.json port-routes.json --ignore '^/(up$|_workflow)'`.
  Go lists `/up` and names; Rust lists `/_workflow/resume` and no names, so expect
  `NAME` lines and read the middleware lines.
- **Schema parity**: the same dump on a fresh Rust-migrated database, diffed against
  the Go baseline.
- **Behaviour parity**: every Go test has a Rust counterpart.
- **Mutation check**: `python3 -I scripts/parity/mutate.py mutants.json -- cargo test --quiet`.
  5–10 mutants that each break one behaviour; all must be `KILLED`. `NO-BUILD` is not a
  survivor, rewrite it.
- **Side-by-side replay** (required for any app with API clients; the only check that
  catches byte-level JSON differences). Both sides run in-process, no servers:
  1. Make a parity dir with `fixture.sqlite` (production-like data), `requests.json`
     (every endpoint, error paths, signed in and anonymous, Unicode and HTML in inputs)
     and `tokens.json` (tokens issued by the **Go** app, used on both sides).
  2. Go: copy `scripts/parity/replay_test.go` to the Go app's `tests/parity/` and run
     `PARITY_DIR=... PARITY_APP_KEY=... go test ./tests/parity -run Replay -count=1` → `go.json`.
  3. Rust: copy `scripts/parity/replay_test.rs` to `tests/parity.rs` and run
     `PARITY_DIR=... PARITY_APP_KEY=... cargo test --test parity` → `rust.json`.
     App-specific env goes in `PARITY_GO_ENV` / `PARITY_RUST_ENV` (`K=V,K=V`).
     Each run copies `fixture.sqlite` fresh, so reruns are stable.
  4. `python3 -I scripts/parity/compare.py go.json rust.json --mask ...` until it
     reports 0. Mask only volatile values (issued tokens, "now" timestamps) and check
     those separately: a Rust-issued token must work against the Go app, and the reverse.

Report what passed, what didn't, and every open gap.

## Differences that trip up every port

Verified against both frameworks; details and evidence are in `references/go-rust-map.md`.
- **No named routes in Rust.** Every `.Name(..)`, `urls.Route(r, "x.y", ..)`,
  `RouteIs("admin.*")` and `{{route "x.y"}}` becomes `route!(handler, ..)` /
  `redirect!(..)` / a path check. Keep the Go names in the plan to map each call site.
- **Registration is discovered, and fails silently.** Rust finds `#[job]`, `#[listener]`,
  `#[command]` through `inventory`: a file without its `mod` line in `lib.rs` never
  registers, and a lib not named `app` needs `discover(env!("CARGO_CRATE_NAME"))`.
  Check every entry of each Go slice has a Rust counterpart that actually registers.
- **JSON bytes change.** Go (json/v2, no options) writes `map[string]any` keys in random
  order and whole floats as `1`; Rust (`serde_json` with `preserve_order`) writes
  insertion order and `1.0`. Go untagged struct fields are PascalCase; serde defaults to
  snake_case. Use structs with explicit renames for every body, and integer types for
  integral values.
- **Missing models:** Go `Find`/`First` return a NotFound error (404
  `{"message":"Not Found"}`); Rust `find` returns `None`, and route binding answers 404
  "No query results for model `Post` with the key `42`." in every mode, model name and
  key included. Reproduce Go's body in the error renderer if clients see it. Debug error
  keys also differ (`error`/`trace` vs `error`/`file`/`line`/`causes`).
- **Input is stricter in Rust.** A missing non-`Option` field is a 422 "The X field is
  required." (Go used the zero value); rules skip null only on `Option` fields; the
  `Json<T>` extractor answers 415 on a non-JSON `Content-Type`; validated inputs must
  declare `anyone`, `authenticated` or `authorize(..)` or they don't compile.
- **`wants_json()` reads only `Accept`.** Go's `ExpectsJSON` is true on every API route.
  Error rendering still returns JSON on API routes, but handler branches on it change.
- **Queries:** Rust `like` is `ILIKE` on Postgres (use `like_case_sensitive`); each
  `filter(..)` is parenthesised and ANDed, so build `OR`s inside one expression. A
  non-optional `BelongsTo` fails to eager-load when the parent row is missing (Go gave
  nil).
- **`db:seed` runs only the default seeder in Rust** (Go ran all of them in order). Add a
  default seeder that calls the others. Go's factory `For` makes a parent per model; Rust
  shares one.
- **Migrations:** Rust `migrate` takes no lock (don't run it from several pods at once)
  and its table macros hard-code default names. The schema dump file is named after the
  connection, not `default-schema.sql`.
- **Services build lazily.** Go builds `Services` at startup and fails fast; Rust builds
  singletons on first use, so a broken factory fails the first request. A
  `#[env(.., required)]` config field fails startup of every command, `key:generate`
  included.
- **Context:** plain `tokio::spawn` loses the request context: use
  `laravel::task::spawn`. A command that relied on `ctx` cancellation for Ctrl+C must call
  `console.trap_shutdown()`.
- **Environment and defaults:** duplicate `.env` keys keep the last value in Go, the
  first in Rust. Rust's default `QUEUE_CONNECTION` is always `database` (Go: `sync`
  without `DATABASE_URL`). The default SQLite path moves from `storage/database.sqlite`
  to `storage/app/database.sqlite`: set `DATABASE_URL` explicitly.
- **Time and logs:** Go's `date.Now(ctx)` uses the server location; `laravel::now()` is
  UTC. Format strings move from Go layouts to strftime. JSON log lines nest
  (`request.id`, `fields{}`), the daily file becomes `laravel.YYYY-MM-DD.log`, and
  `RUST_LOG` overrides `LOG_LEVEL`: update log queries and alerts.
- **Templates:** `html/template` → MiniJinja (`{{.Body}}` → `{{ inertia }}`,
  `{{vite "a.tsx"}}` → `{{ vite("a.tsx") }}`). The JS frontend is unchanged.
- **Gaps:** read the map's "NOT FOUND in Rust" lists before planning; for example Go's
  `r.OnFinish`, the `number` helpers and several queue assertions have no Rust
  equivalent.

## What survives the cutover

With the same `APP_KEY` and the same database (details and evidence: the cutover
verdict table at the top of the map's section D):
- **Survive:** password hashes (bcrypt `$2y$`, same cost), encrypted columns and `crypt`
  payloads (byte-identical format; JSON payloads only if the field names and time formats
  match), encrypted cookies, signed URLs (HMAC-SHA256 over the raw `APP_KEY`, if the route
  paths stay), app-defined API tokens (neither framework owns a token format; port the
  lookup byte for byte), feature-flag values, stored files, and the `migrations` table
  (identical on both sides; keep the migration names identical and the history is adopted).
- **Framework tables** (`cache`, `cache_locks`, `jobs`, `failed_jobs`, `job_batches`,
  `job_batch_jobs`, `sessions`, `features`, workflow tables) have identical DDL. Neither
  side has a password-reset table.
- **Don't survive:**
  - Logged-in sessions and remember-me cookies (payload shapes differ; Go writes the
    remember id as `"42"`, Rust as `42`). Every user signs in once; open forms get a 419.
  - Password-reset links already emailed (same cache key, field `signature` in Go,
    `hash` in Rust).
  - In-flight framework jobs (mail, SMS, Slack, broadcast, notifications, workflow
    advance: Rust names them `….v1`) and queued listeners. **Drain the queues.** User jobs
    cross only if both sides pin the same job name (`JobName()` / `#[job(name = ..)]`) and
    the same data field names (json tags / serde renames).
  - Cached values whose JSON shape differs, and the cache prefix if it's derived: set
    `CACHE_PREFIX` explicitly on both sides, or flush.
  - Cursor-pagination cursors over timestamp columns (Go `{"time"}`, Rust `{"timestamp"}`).
  - Schedule overlap locks (different hash inputs): avoid running both schedulers at once.
- **SQLite only:** Go stores timestamps as `2006-01-02 15:04:05.999999999`, Rust as
  `YYYY-MM-DDTHH:MM:SS.ffffff+00:00`. Each reads the other, but once both formats share
  a table, `ORDER BY`, `>` and `=` on those columns are wrong. Rewrite the column to the
  new format in a forward migration at cutover. Postgres and MySQL are unaffected.


## Translation habits

- `if err != nil { return web.Fail(err) }` → `?`. Don't `.unwrap()` what Go handled.
- `ctx` parameters disappear: Rust reads the request context implicitly. Keep explicit
  parameters only for real data.
- `services.From(ctx).Mailer` → `Inject<Mailer>` in handlers, `laravel::resolve` elsewhere.
- Pointer fields (`*string`) → `Option<String>`; zero-value semantics (`""`, `0`) stay
  plain types. Decide per column from the schema.
- `time.Time` (always UTC) → the framework's Jiff types (also UTC).
- Goroutines and `errgroup` → `tokio::spawn` / `futures::join!`; never block the
  runtime with sync IO inside a handler.
- Slices helpers and loops → iterators.

## Reference files

- `references/go-rust-map.md`: Go → Rust for every feature area, side-by-side code,
  cheat-sheet rows, compatibility rows (what survives the cutover) and "NOT FOUND" lists
  for both directions. Read its cheat sheets first, then the sections you need.
- `scripts/inventory.sh`: step 1 (detects Go or Rust).
- `scripts/parity/`: `replay_test.go`, `replay_test.rs`, `compare.py`, `routes.py`,
  `mutate.py`, used in step 5.
