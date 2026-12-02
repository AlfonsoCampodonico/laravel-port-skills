---
name: port-rust-to-go
description: Port an existing Laravel for Rust app (laravel/rust, crate laravel-rust) to Laravel for Go (laravel/go, module go.laravel.com), any size. Use whenever someone wants to migrate, convert, rewrite or port a Laravel Rust app, or part of one (a route, handler, model, job, migration, test suite), to Go or "Laravel Go", or asks how a Laravel Rust feature maps to the Go framework, even if they don't say "port".
---

# Port a Laravel for Rust app to Laravel for Go

Both frameworks are Laravel re-expressed in a compiled language, from the same docs tree,
so most features exist on both sides under similar names. The shape differs:

| | Laravel for Rust | Laravel for Go |
|---|---|---|
| Handler | `async fn` with extractors, returns `laravel::Result<impl IntoResponse>` | `func(r *web.Request) *web.Response` |
| Errors | `?` on `laravel::Result`, `return Err(abort(404))` | `return web.Fail(err)`, `web.Abort(404)` |
| Dependencies | container: `Inject<T>`, `laravel::resolve`, singletons | `services.From(ctx)` and one `Services` struct; no container |
| Context | Tokio task-local context, read implicitly | `r` / `ctx` passed explicitly to every call |
| Registration | attribute macros and `src/app.rs` builder calls | explicit slices in `bootstrap/app.go`; nothing is discovered |
| Models | `#[model]` structs with associated query methods | plain structs + generic functions (`model.Find[T]`) |
| Validation | `#[validate]` input structs, `Valid<T>` | `Rules()` on the input struct, `r.Validate[T]()` |
| Routes | no names: `route!(handler)` | named with `.Name(..)` (opt-in) |
| JSON | `serde_json` | `encoding/json/v2` |
| Async | `async`/`.await` on Tokio | goroutines, `ctx` cancellation |

So a port is a **re-expression**, not a line-by-line translation. Keep behaviour and data
identical; let the code take Go's shape. Signs of a transliteration that fights the
framework: a global registry imitating the container, `map[string]any` where Rust had a
typed struct, `panic` where Rust returned `Err`, goroutines spawned where Rust only
awaited sequentially.

## Ground rules

- **Never invent framework APIs.** Neither framework is in your training data.
  `references/go-rust-map.md` is the verified mapping (written Go | Rust; read it right
  to left). When something isn't there, read the installed Go docs and source (below)
  before writing the call. If it doesn't exist, record a gap; don't fake it.
- **Behaviour parity beats code parity.** Same routes, status codes, JSON bytes,
  validation messages, schema and queue semantics. Clients must not notice the swap.
- **Keep the database.** The Go app must run against the Rust app's production database
  unchanged. Read the map's data section before porting migrations: the frameworks own
  different internal tables and write some column formats differently.
- **Keep the frontend.** Both servers speak Inertia v3 and the same page object, so
  `resources/js`, `resources/css`, `package.json` and `vite.config.ts` carry over as long
  as handlers emit the same prop keys and model JSON. Rust props are snake_case
  identifiers unless renamed: keep the exact keys in Go maps and `json` tags. Server
  templates (`resources/views/*.html`) must be rewritten from MiniJinja to Go
  `html/template`.
- **Explicit registration is a parity trap.** Every job, listener, command, seeder,
  migration and morph type must appear in its slice in `bootstrap/app.go`. An
  unregistered job fails at dispatch; an unregistered listener is silently never called.
- **Work in vertical slices** that build and pass tests.
- **Don't test migrations by porting a throwaway app** unless the user asks; the parity
  checks below run against the real app.

## Finding the frameworks

- **Go (target):** `go list -m -f '{{.Dir}}' go.laravel.com` gives the installed module,
  with `docs/` inside; the app's `.agents/skills/` hold the framework's own agent skills
  (read them once). The framework repo may be private: the skeleton's `go.mod` can carry
  `replace go.laravel.com => ../go-framework`, or set `GOPRIVATE=go.laravel.com` with
  GitHub credentials. Check `go list -m go.laravel.com` resolves before porting.
- **Rust (source):** `.agents/skills/writing-laravel-rust-apps/scripts/docs-path.sh` in
  the Rust app prints the docs of the version in `Cargo.lock`; the crate source is next to
  it in the cargo registry.
- **`references/go-rust-map.md`** in this skill: built from `go.laravel.com` v0.1.0
  (commit e149f59) and `laravel-rust` 0.1.4. Installed docs win when they disagree; note
  the disagreement in your report.

## Workflow

### 1. Inventory the Rust app

```bash
bash <skill-dir>/scripts/inventory.sh /path/to/rust-app > PORT_INVENTORY.md
cargo run --quiet -- route:list --json > source-routes.json   # in the Rust app
```

The inventory lists routes, handlers, middleware, models, services, jobs, events,
listeners, console and schedule, config, migrations, seeders, factories, policies,
tests, `src/app.rs` registrations, the attribute macros in use (each one is a feature to
map), the app's own modules outside the framework layout, the frontend, and non-framework
crates (each needs a Go module or a rewrite).

**Record the Rust baseline:** `cargo test` green, plus a schema dump of a freshly
migrated scratch database (sorted `PRAGMA table_info`/`index_list`/`foreign_key_list`
per table on SQLite, `information_schema` elsewhere).

### 2. Write the port plan

`PORT_PLAN.md` next to the Go app:
1. **Scope**: whole app or a slice.
2. **Mapping table**: every inventory item → its Go package and framework feature, from
   the map.
3. **Crate audit**: every non-framework crate → a Go module, a framework built-in, a
   hand-written replacement, or a **blocker**.
4. **Gaps** from the map's "NOT FOUND in Go" list, each with a decision (hand-write,
   module, drop, keep in Rust behind a proxy). Gaps are the user's call.
5. **Cutover compatibility** (see "What survives the cutover").
6. **Slice order** and how each slice is verified.

Show the plan before writing Go when the app is bigger than a handful of routes or has
blockers.

### 3. Scaffold

`laravel new <app> --go`, or clone `github.com/laravel/go`, delete `.git`, and run every
`laravel <cmd>` as `go run . <cmd>`. The module is always named `app`. Copy `APP_KEY` and
`APP_URL` from the Rust app's environment (check the map for which encrypted data
survives). List the database driver matching the Rust feature (`sqlite.Driver`,
`mysql.Driver`, `postgres.Driver`) in `bootstrap/app.go` and run `go mod tidy`; the
SQLite driver needs network for that step.

**Strip the skeleton's examples** (routes, handlers, events, listeners, jobs, pages,
schedules, tests) before porting. Also clear the local disks' `Mount` in
`Options.Configure` if the Rust app serves no `/storage/...` routes, and leave
`Routes.Health` empty if it has no `/up`.

**Frontend:** copy `resources/js`, `resources/css`, `package.json`, the lock file and
`vite.config.ts` from the Rust app, then port `resources/views/app.html` from MiniJinja
to Go template syntax (the map's frontend section has each tag).

### 4. Port in dependency order

Each step builds (`go build ./...`, `go vet ./...`) before the next.

1. **Config**: typed config sections → `config.Config` fields and `Options.Configure`.
2. **Migrations**: one Go `db.Migration{Name, Run}` per Rust migration, same names, same
   tables, columns, indexes and foreign keys, registered in `migrations.All`. Both are
   forward-only. Check the map's data section for whether existing migration rows are
   recognised and for framework-owned tables.
3. **Models**: `#[model]` structs → plain structs with `model:` tags. `Option<T>` →
   pointer or nullable types. Serde renames and skips → `json` tags with the **same
   keys**.
4. **Factories and seeders**, registered explicitly.
5. **Services**: container bindings and `Inject<T>` → fields on the `Services` struct,
   built in `services.New`, read with `services.From(ctx)`.
6. **Auth and policies**: Rust guards and middleware → `auth.Via` and friends;
   `#[policy]` → `auth.Ability`. Port token lookups byte for byte so live tokens survive.
7. **Validation**: `#[validate]` structs → input structs with `Rules()`. Messages must
   stay byte-identical; check the map for wording and rule-order differences.
8. **Handlers and routes**: one Go handler package per Rust handler module. Same URI,
   method and middleware. Rust has no route names; add `.Name(..)` only where Go code
   needs `route.URL`.
9. **Middleware** (struct values in stacks), **jobs, events, listeners, mail,
   notifications, broadcasting**, **console commands and schedule**, each added to its
   slice in `bootstrap/app.go`.
10. **Tests**: `#[laravel::test]` tests → `go test` with the skeleton's `tests.New(t)`,
    same assertions.

### 5. Prove parity

- `go build ./...`, `go vet ./...`, `go test ./...` green.
- **Route parity**: `go run . route:list --json > port-routes.json`, then
  `python3 -I scripts/parity/routes.py diff source-routes.json port-routes.json --ignore '^/(up$|_workflow|storage)'`.
  Rust lists `/_workflow/resume`; Go lists `/up` and the storage mounts when enabled.
  Read the middleware lines (names are compared case- and underscore-insensitively).
- **Schema parity**: the same dump on a fresh Go-migrated database, diffed against the
  Rust baseline.
- **Behaviour parity**: every Rust test has a Go counterpart.
- **Mutation check**: `python3 -I scripts/parity/mutate.py mutants.json -- go test ./... -count=1`.
  5–10 mutants that each break one behaviour; all must be `KILLED`. `NO-BUILD` is not a
  survivor, rewrite it.
- **Side-by-side replay** (required for any app with API clients; the only check that
  catches byte-level JSON differences). Both sides run in-process, no servers:
  1. Make a parity dir with `fixture.sqlite` (production-like data), `requests.json`
     (every endpoint, error paths, signed in and anonymous, Unicode and HTML in inputs)
     and `tokens.json` (tokens issued by the **Rust** app, used on both sides).
  2. Rust: copy `scripts/parity/replay_test.rs` to `tests/parity.rs` and run
     `PARITY_DIR=... PARITY_APP_KEY=... cargo test --test parity` → `rust.json`.
  3. Go: copy `scripts/parity/replay_test.go` to `tests/parity/` and run
     `PARITY_DIR=... PARITY_APP_KEY=... go test ./tests/parity -run Replay -count=1` → `go.json`.
     App-specific env goes in `PARITY_RUST_ENV` / `PARITY_GO_ENV` (`K=V,K=V`). Each run
     copies `fixture.sqlite` fresh, so reruns are stable.
  4. `python3 -I scripts/parity/compare.py rust.json go.json --mask ...` until it reports
     0. Mask only volatile values (issued tokens, "now" timestamps) and check those
     separately: a Go-issued token must work against the Rust app, and the reverse.

Report what passed, what didn't, and every open gap.

## Differences that trip up every port

Verified against both frameworks; details and evidence are in `references/go-rust-map.md`
(rows are Go | Rust: read them right to left).
- **Registration is explicit in Go.** Every `#[job]`, `#[listener]`, `#[command]`,
  seeder, migration and morph type the Rust app discovered must be added to its slice in
  `bootstrap/app.go`. A missing listener is silently never called.
- **Route names are new.** Rust has none (`route!(handler)`); Go needs `.Name(..)` only
  where code generates URLs (`urls.Route`, `{{route ..}}`). Resources are named
  automatically.
- **JSON bytes change.** Rust (`serde_json` + `preserve_order`) writes keys in insertion
  order and whole floats as `1.0`; Go (json/v2, no options) writes `map[string]any` keys
  in **random order** and floats as `1`. Serde's snake_case keys must be spelled out in
  `json` tags (untagged Go fields encode PascalCase). Use structs for every body.
- **Missing models:** Rust route binding answers 404 "No query results for model `Post`
  with the key `42`."; Go answers `{"message":"Not Found"}`. Rust `find` returns `None`;
  Go `Find`/`First`/`SelectOne` return a `*db.NotFoundError`, so check `db.IsNotFound(err)` where Rust
  matched on `None`. Reproduce Rust's body in `Errors.Render` if clients depend on it.
- **Input is looser in Go.** A missing field gets its zero value instead of Rust's 422
  "The X field is required."; add `rule.Required` to every field Rust declared
  non-`Option`. Go never answers 415 for a non-JSON body. Authorization on input structs
  is optional in Go: port each `authorize(..)` to an `Authorize(r) error` method, or the
  check silently disappears.
- **`ExpectsJSON` is true on every API route in Go**, while Rust's `wants_json()` read
  only `Accept`. Handler branches on it change for clients without an `Accept` header.
- **Queries:** Rust `like` was `ILIKE` on Postgres; Go's `like` is case-sensitive, so use
  `WhereLike(col, pat, false)`. Rust parenthesised each `filter(..)`; Go's
  `OrWhere` follows SQL precedence, so wrap groups in `WhereGroup`.
- **`db:seed` runs all seeders in Go** (Rust ran only the default). Register only the
  seeders that should run, in order. Go's factory `For` creates a parent per model.
- **Migrations:** Go `migrate` takes a lock and honours configured table names. The
  schema dump is `default-schema.sql`.
- **Services build eagerly.** A broken service factory now fails at startup, not on the
  first request.
- **Context is explicit.** Every DB, cache, queue, mail and config call takes `ctx`;
  goroutines get `ctx` passed in. Ctrl+C handling comes from `ctx` cancellation and
  `Signals()`, not `trap_shutdown`.
- **Environment and defaults:** duplicate `.env` keys keep the **last** value in Go (Rust
  kept the first). Without `DATABASE_URL` Go defaults the queue to `sync` (Rust:
  `database`). The default SQLite path moves from `storage/app/database.sqlite` to
  `storage/database.sqlite`: set `DATABASE_URL` explicitly.
- **Time and logs:** `laravel::now()` was UTC; Go's `date.Now(ctx)` uses the server
  location, so run Go with `TZ=UTC` or convert. strftime formats → Go layouts. JSON log
  lines flatten (`request_id`), the daily file becomes `laravel-YYYY-MM-DD.log`, and
  `LOG_LEVEL` replaces `RUST_LOG`.
- **Templates:** MiniJinja → `html/template` (`{{ inertia }}` → `{{.Body}}`,
  `{{ vite("a.tsx") }}` → `{{vite "a.tsx"}}`). The JS frontend is unchanged.
- **Gaps:** read the map's "NOT FOUND in Go" lists before planning; for example the
  container (`app.swap`), the Inertia handler extractor, `inertia::null()`,
  `chop_start`/`chop_end`, and the `_where` closure variants of fakes have no Go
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

- `?` → `if err != nil { return web.Fail(err) }` in handlers, `return err` elsewhere.
  Never `panic`.
- Implicit context → explicit `ctx` (or `r`) as the first parameter of every function
  that touches the DB, cache, queue, mail or config.
- `Inject<T>` / `laravel::resolve::<T>()` → `services.From(ctx).T`.
- `Option<T>` → pointer or nullable type; plain types where Rust used plain types.
- Jiff timestamps (UTC) → `time.Time` (UTC).
- `tokio::spawn` / `join!` → goroutines with `errgroup`, passing `ctx`.
- Iterator chains → loops or `slices` helpers.

## Reference files

- `references/go-rust-map.md`: Go ↔ Rust for every feature area, side-by-side code,
  cheat-sheet rows, compatibility rows (what survives the cutover) and "NOT FOUND" lists
  for both directions. Read its cheat sheets first (right to left), then the sections
  you need.
- `scripts/inventory.sh`: step 1 (detects Go or Rust).
- `scripts/parity/`: `replay_test.rs`, `replay_test.go`, `compare.py`, `routes.py`,
  `mutate.py`, used in step 5.
