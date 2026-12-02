# Laravel for Go <-> Laravel for Rust concept map

Built from `go.laravel.com` v0.1.0 (commit e149f59, Go 1.27) and `laravel-rust` 0.1.4 (and
its sibling crates 0.1.4). Rows are written **Go | Rust**: read left to right when porting
Go -> Rust, right to left for Rust -> Go. Compatibility rows have one column per direction.
Every API name was checked against docs or source; when the installed versions disagree,
the installed versions win.

## How to read it

1. The cutover verdict table at the top of section D (sessions, tokens, hashes, encrypted
   data, cache, queued jobs) and the data-section headline (can the port run on the existing
   database?). Those decide the plan.
2. The **Cheat-sheet rows** at the end of each section: the fast lookup while translating.
3. The **Compatibility rows**: what crosses the cutover unchanged.
4. The **NOT FOUND lists**: gaps that need a decision.
5. The numbered topic sections, for the details behind a row.

## Evidence prefixes

- `go:docs/` = the Go module's `docs/`; `go:src/` = the Go module root
  (`go list -m -f '{{.Dir}}' go.laravel.com`); `go:app/` = the Go skeleton (`github.com/laravel/go`).
- `go:std/` = `$(go env GOROOT)/src/`.
- `rust:docs/` = the `laravel-rust-0.1.4/docs/` crate directory in the cargo registry
  (`.agents/skills/writing-laravel-rust-apps/scripts/docs-path.sh` prints it);
  `rust:crate/<name>/` = a sibling crate directory in the same registry.
- `go:port/`, `rust:app3/`, `rust:port/`, `rust:appP/` = trial ports used while building this
  map (a RealWorld JSON API in Go and Rust, an Inertia app in Rust). They are not shipped;
  treat those citations as "seen working in a real port".

## Contents

- A. Core: structure, bootstrapping, registration, config, services, context, errors, console, processes, logging, tracing, time, lottery, URLs, dev/deploy, packages
- B. HTTP: routing, middleware, requests, responses, JSON encoding, errors, validation, session, cookies, CSRF, rate limiting, HTTP client
- C. Data: database, queries, models, relationships, schema, migrations, factories, seeding, pagination, search, redis
- D. Auth, IO and async: cutover verdict, authentication, authorization, passwords, verification, social login, hashing, encryption, mail, notifications, Slack, SMS, filesystem, cache, queues, events, scheduling, broadcasting, workflows, feature flags
- E. Frontend (Inertia, views, templates, head, Vite), testing, strings



---

# A. Core: structure, bootstrapping, registration, config, services, context, errors, console, processes, logging, tracing, time, lottery, URLs, dev/deploy, packages

The big shape difference: Go lists everything explicitly in one `laravel.Options` struct; Rust discovers attribute-marked items through `inventory` and configures the rest with an `ApplicationBuilder`. Go passes `ctx`/`r` explicitly; Rust keeps request state in a Tokio task-local. Go handlers return `*web.Response` and fail with `web.Fail(err)`; Rust handlers return `laravel::Result<T>` and use `?`.

---

## 1. Project structure and entrypoint

### 1.1 Layout

| Concern | Go (`go:app/`) | Rust (`rust:appP/`) |
|---|---|---|
| Module / crate name | Go module `app` (imports `app/models`) | `[lib] name = "app"`, must stay `app` (discovery keyed on crate `app`) |
| Entrypoint | `main.go` | `src/main.rs` |
| App wiring | `bootstrap/app.go` (`Options()`) | `src/app.rs` (`configure()`) |
| Module list | implicit (Go packages) | `src/lib.rs` `mod` declarations |
| Routes | `routes/{web,api,channels}.go` | `src/routes/{web,api,channels}.rs` |
| Handlers | `handlers/<resource>/` | `src/http/handlers/` |
| Middleware | in `bootstrap/app.go` | `src/http/middleware/` (e.g. `HandleInertiaRequests`) |
| Models | `models/` | `src/models/` |
| Services | `services/services.go` | `with_services` / `#[singleton]` fns anywhere |
| Commands + schedule | `commands/{commands.go,inspire.go,schedule.go}` | `src/console/mod.rs` (`#[command]` + `#[schedule::tasks]`) |
| Events / listeners / jobs | `events/`, `listeners/listeners.go`, `jobs/jobs.go` | `src/events/`, `src/listeners/` (attributes) |
| Migrations | `database/migrations/*.go` + `migrations.All` | `database/migrations/*.rs` via `migrations!` + `build.rs` |
| Config | `config.Config` (framework) + services struct | `src/config/{database,cors,services}.rs` |
| Views | `resources/resources.go` embeds views (`//go:embed`) | `resources/views/` read from disk at runtime |
| Test bootstrap | `tests/tests.go`, tests in `tests/feature` (`package feature_test`) | `src/testing.rs` |

Evidence: `go:docs/structure.md`, `rust:docs/structure.md`, `go:app/bootstrap/app.go`, `rust:appP/src/app.rs`, `rust:appP/build.rs` (`rerun-if-changed=database/migrations`, `database/schema`).

Pitfall (Rust): a file without a `mod` line in `lib.rs` is silently not compiled, so its `#[command]`, `#[listener]`, `#[job]` never register (`rust:docs/structure.md` L149). A lib renamed away from `app` needs `events.discover(env!("CARGO_CRATE_NAME"))`.

### 1.2 main and the CLI

Go (`go:app/main.go`):
```go
func main() {
	laravel.Run(bootstrap.Options())
}
```

Rust (`rust:appP/src/main.rs`):
```rust
#[global_allocator]
static GLOBAL: mimalloc::MiMalloc = mimalloc::MiMalloc;

fn main() -> ExitCode {
    app::configure().run()
}
```

| Action | Go | Rust |
|---|---|---|
| Run a command | `laravel <cmd>`, `go run . <cmd>`, `./app <cmd>` | `laravel <cmd>`, `cargo run -- <cmd>`, `./target/release/<package> <cmd>` |
| No args | `serve` on 127.0.0.1:8000 | `serve` on 127.0.0.1:8000 |
| Binary name | `go build -o app .` -> `app` | package name from `Cargo.toml`, not `app` |

- Go `Run` sets the slog default, exports `.env` into the process env, then dispatches. Exit codes: 1 on error, 2 on CLI misuse, `console.ExitError` code, 130 on interrupt (`go:src/command.go` L31-90).
- Rust `run()` exports `.env`, initialises logging (exits 1 if a log channel is unwritable), keeps any pre-installed `tracing` subscriber, and fails if called inside a Tokio runtime (`rust:crate/laravel-rust-0.1.4/src/foundation/console.rs`). Inside a runtime, use `serve`.

---

## 2. Bootstrapping and registration

### 2.1 Wiring the app

Go (`go:app/bootstrap/app.go`):
```go
func Options() laravel.Options {
	return laravel.Options{
		Routes: laravel.Routes{Web: routes.Web, API: routes.API, Channels: routes.Channels, Health: "/up"},
		Middleware: func(m *laravel.Middleware, cfg *config.Config) {
			m.Web.Append(auth.Session[models.User]{})
			m.Web.Append(inertia.Middleware{Share: share, ErrorPage: "Error"})
		},
		Views:      resources.Views,
		Drivers:    []db.Driver{postgres.Driver},
		Migrations: migrations.All,
		Schema:     schema.Dumps,
		Seeders:    seeders.All,
		Commands:   commands.All,
		Schedule:   commands.Schedule,
		Listeners:  listeners.All,
		Jobs:       jobs.All,
		Services:   laravel.BuildServices(services.New),
	}
}
```

Rust (`rust:appP/src/app.rs`):
```rust
pub fn configure() -> ApplicationBuilder {
    Application::configure()
        .with_migrations(laravel::db::migrations!("database/migrations"))
        .with_schema(laravel::db::schema!("database/schema"))
        .with_auth(|auth, _| { auth.session::<model::Users<User>>(); })
        .with_routing(|routing, _| { routing.web(routes::web::routes).health("/up"); })
        .with_middleware(|middleware, _| {
            middleware.web(|web| { web.append(inertia::middleware(HandleInertiaRequests)); });
        })
        .with_head(|head, config| {
            head.defaults(Head::new().title_template(format!("%s - {}", config.app.name)));
        })
}
```
API-only variant (`rust:app3/src/app.rs`): `routing.api(routes::api::routes).health("/up")`, `middleware.api(|api| { api.prepend(resolve_user); })`.

Other Go `Options` fields (`go:src/laravel.go` L84-): `Config`, `Configure func(cfg, *config.Env)`, `Env`, `Packages`, `Users`, `ViewFuncs`, `Errors web.Errors`, `Password`, `Head`, `Logger`, `LogHandler`, `QueryListener`, `Cache`, `CacheStores`, `SessionStores`, `DB`, `Morphs`, `Searchable`, `SearchEngines`, `Features`, `FeatureStore`, `Mailers`, `SlackActions`, `Workflows`, `WorkflowStore`, `Register func(app *Registrar) error`, `QueueConnections`, `NotificationChannels`, `SocialProviders`, `Ticks []Tick`, `TracerProvider`.

Rust `ApplicationBuilder` methods (`rust:crate/laravel-rust-0.1.4/src/foundation/mod.rs`): `replace_env`, `for_testing`, `with_env`, `with_envs`, `with_config`, `with_providers`, `with_services`, `with_events`, `with_auth`, `booted`, `with_routing`, `with_middleware`, `with_logging`, `with_views`, `with_errors`, `with_head`, `with_commands`, `with_seeders`, `with_schedule`, `with_ticks`, `with_migrations`, `with_schema`, `refresh_database`, `seed`, `seed_once`, `run`, `create`, `try_create`. `Application` methods: `configure`, `boot`, `scope`, `resolve`, `tick`, `host`, `routes`, `config`, `encrypter`, `into_router`.

### 2.2 How each kind of thing registers

| Thing | Go (explicit list in `Options`) | Rust |
|---|---|---|
| Command | `commands.All = []laravel.Command{&Inspire{}}` | `#[command("name")] async fn` (discovered); clap struct: `with_commands(\|commands, _\| commands.add::<T>())` |
| Schedule | `Schedule: commands.Schedule`, `func Schedule(ctx context.Context, s *schedule.Schedule) { s.Command("inspire").Hourly() }` | `#[schedule::tasks] fn schedule(schedule: &mut Schedule)` (optional `config: &Config`), discovered |
| Listener | `listeners.All = []laravel.Listener{laravel.Listen(HandleExample)}` | `#[listener]` fn, discovered |
| Job | `jobs.All = []any{...}` | `#[derive(Queueable)]` + `#[job]` impl, discovered |
| Migration | `migrations.All = []db.Migration{{Name: "0001_01_01_000000_create_users_table", Run: createUsersTable}}` | one `.rs` file per migration in `database/migrations/`, compiled by `migrations!`; name = file stem |
| Seeder | `seeders.All = []laravel.Seeder{{Name: "database", Run: database}}` | `with_seeders` |
| Service | `Services: laravel.BuildServices(services.New)` | `#[singleton]`, `#[bind]`, or `with_services` |
| Feature flag | `Options.Features` | `#[flag]`, discovered |
| Config section | fields on services struct / `Configure` | `#[derive(Section)]`, `#[config::section] fn` |

Failure modes differ (`go:docs/structure.md` L192):
- Go: forgetting a job in `jobs.All` is an error at dispatch; forgetting a listener in `listeners.All` means it is silently never called.
- Rust: forgetting the `mod` line silently drops everything in the file. Nothing errors.

Migrations: Go migration bodies call helpers like `cache.CreateTables(ctx)`; the Rust equivalent file can be just `laravel::cache::tables!();`. Both record history in a `migrations` table with `id`, `migration` (string), `batch` (integer) (`go:src/db/migrate.go` L218-237, `rust:crate/laravel-rust-database-0.1.4/src/db/migrations.rs` L180-196). Keep Rust file stems identical to Go `Name` values and the history carries over.

### 2.3 Test bootstrap

Go (`go:app/tests/tests.go`):
```go
func New(t *testing.T, with ...laraveltest.Option) *laraveltest.Client {
	return laraveltest.New(t, bootstrap.Options(), laraveltest.Env(map[string]string{ /* overrides */ }),
		laraveltest.RefreshDatabase, with...)
}
```
Rust (`rust:appP/src/testing.rs`):
```rust
pub fn configure() -> ApplicationBuilder {
    crate::configure()
        .for_testing(env!("CARGO_MANIFEST_DIR"))
        .with_envs([/* overrides */])
        .refresh_database()
}
pub fn create() -> Application { configure().create() }
```
Both skeletons use the same override list: `APP_ENV=testing`, `APP_DEBUG=true`, `BCRYPT_ROUNDS=4`, `BROADCAST_CONNECTION=discard`, `CACHE_STORE=memory`, `FEATURE_STORE=memory`, `INERTIA_SSR=false`, `MAIL_MAILER=log`, `OTEL_SDK_DISABLED=true`, `QUEUE_CONNECTION=sync`, `SEARCH_ENGINE=database`, `SESSION_DRIVER=memory`, `SMS_SENDER=log`, `WORKFLOW_STORE=memory`.

To override env for one test:
- Go: `tests.New(t, laraveltest.Env(map[string]string{"K": "V"}))`
- Rust: `fn app() -> Application { app::testing::configure().with_env("K", "V").create() }` plus `#[laravel::test(app = app)]`

### 2.4 Lifecycle order

| Phase | Go (`go:docs/lifecycle.md`) | Rust (`rust:docs/lifecycle.md`) |
|---|---|---|
| 1 | read config from env | provider `config()` hooks |
| 2 | `Configure` hook | app config files / `with_config` |
| 3 | packages' `Register` | providers' `register()` |
| 4 | app `Register` | discovery + app `with_*` callbacks |
| 5 | middleware | checks (env problems, routes) |
| 6 | validation, which lists every problem | `boot`: provider `boot()`, then `booted` callbacks |
| 7 | `services.New` runs once, eagerly | services built lazily on first `Inject`/`resolve` |

Shutdown: `SERVER_SHUTDOWN_TIMEOUT` defaults to 20s on both. A request still running at the deadline gets a 503.

---

## 3. Configuration and environment

### 3.1 Reading built-in config

| | Go | Rust |
|---|---|---|
| Accessor | `config.From(ctx).App.Name` | `laravel::config().app.name` |
| Env check | `cfg.App.Env == config.Local` | `config.app.env.is_local()`, `Environment::Local` |
| Route functions | get `cfg` as their 2nd argument | `with_routing(\|routing, config\| ...)` |

### 3.2 Custom settings

Go: put fields on the services struct and read them in `services.New` with `env.String`, `env.Int`, `env.Bool`, `env.List`, `env.Require`, `config.Value[T](name, fallback, parse)`.
```go
func New(env *config.Env, app *laravel.App) Services {
	return Services{Stripe: stripe.New(env.String("STRIPE_KEY", ""))}
}
```
Rust: declare a section.
```rust
#[derive(Clone, Section)]
pub struct StripeConfig {
    #[env("STRIPE_KEY", required)]
    pub key: String,
    #[env("STRIPE_TIMEOUT", default = 30, seconds)]
    pub timeout: ExactDuration,
}
// handler: Section<StripeConfig> extractor, or laravel::config().section::<StripeConfig>()
```
`#[env]` options: `required`, `default =`, `seconds`/`minutes`, `separator = ","`. Override a built-in section with `#[config::section] fn database(env: &Env) -> Database { Database::from_env(env) ... }` or `with_config`.

### 3.3 Env parsing semantics

| Item | Go | Rust |
|---|---|---|
| Unset / blank | fallback; blank = `""`, `null`, `(null)`, `empty`, `(empty)` | `env.get::<T>(k)` -> `None` for unset/blank/null/empty |
| Invalid value | returns fallback AND records a problem | returns `None` AND records a problem |
| Required missing | `env.Require` records a problem | `env.require` records a problem, returns `Default` until validation |
| Problem text | `config: APP_DEBUG is set to "maybe", which isn't true or false` | ``the environment is invalid:\n  - `APP_DEBUG` is set to `maybe`, which is invalid: provided string was not `true` or `false` `` |
| `.env` parser | godotenv | dotenvy |
| Duplicate key in `.env` | LAST assignment wins | FIRST assignment wins (`rust:crate/laravel-rust-core-0.1.4/src/config/dotenv.rs` L61-77) |
| `.env.testing` | preferred in tests | `for_testing` |
| Base path | `Root()` walks up to `go.mod`; `APP_BASE_PATH` works in `.env` | default `.`; `APP_BASE_PATH` in `.env` is NOT honoured |
| Storage path | `app.StoragePath("app", "invoices", "1234.pdf")` (variadic join) | `storage_path("app/invoices/1234.pdf")` (one string) |
| Log level | `LOG_LEVEL` | `RUST_LOG` overrides `LOG_LEVEL` (`config/logging.rs` L85) |

Required secrets: a Rust `required` section field fails startup for every command, including `key:generate` on a fresh clone. Go docs advise an empty fallback for the same reason.

### 3.4 Defaults that differ

| Var | Go | Rust |
|---|---|---|
| `QUEUE_CONNECTION` | `database` if `DATABASE_URL` set, else `sync` | always `database` (`config/queue.rs` L19) |
| Database selection | `DATABASE_URL` + `Options.Drivers` | `DB_CONNECTION` + `DATABASE_URL` + cargo feature `database-postgres`/`database-sqlite`/`database-mysql` |
| SQLite URL | `sqlite:storage/database.sqlite` | `sqlite://storage/app/database.sqlite?mode=rwc` |

The same on both: `APP_NAME=Laravel`, `APP_ENV=production`, `APP_DEBUG=false`, `APP_URL=http://localhost`, `SESSION_DRIVER=cookie`, `SESSION_LIFETIME=120` (minutes), `CACHE_STORE=memory`, `LOG_CHANNEL=stderr`, `SERVER_HOST=127.0.0.1`, `SERVER_PORT=8000`, `SERVER_MAX_CONNECTIONS=8192`, `SERVER_SHUTDOWN_TIMEOUT=20s`.

Porting note: a Go SQLite app's database file sits at `storage/database.sqlite`; the Rust default is `storage/app/database.sqlite`. Set `DATABASE_URL` explicitly or move the file.

---

## 4. Services, container, prelude

### 4.1 Declaring a service

Go (`go:app/services/services.go`, `go:docs/services.md`):
```go
type Services struct {
	Stripe *stripe.Client
}

func New(env *config.Env, app *laravel.App) Services {
	return Services{Stripe: stripe.New(env.String("STRIPE_KEY", ""))}
}

func From(ctx context.Context) *Services {
	return laravel.ServicesOf[*Services](ctx)
}
// use: services.From(r).Stripe
```

Rust (`rust:docs/container.md`):
```rust
#[laravel::singleton]
async fn stripe(config: Section<StripeConfig>) -> laravel::Result<Stripe> {
    Ok(Stripe::new(&config.key))
}

// or explicitly:
.with_services(|app| {
    app.singleton(async |app| Ok(Stripe::new(..)));
    app.instance(value);
    app.bind(..);
    app.singleton_as(..);
})

// use: handler arg `stripe: Inject<Stripe>`, or `laravel::resolve::<Stripe>().await?` (Arc<Stripe>)
```
Trait binding: `#[singleton(as = dyn Geocoder)]`. Contract traits need the `async-trait` crate.

### 4.2 Semantics

| | Go | Rust |
|---|---|---|
| When built | once, eagerly at startup, including for every console command | lazily on first `Inject`/`resolve` |
| Factory failure | startup fails | that request fails; the factory is retried on the next resolve |
| Missing type | `ServicesOf` panics | resolve returns an error |
| Re-register | n/a (one struct) | replaces the earlier registration |
| Register as | value struct | `T`, not `Arc<T>` |
| Test fake | `services.From(client.Context()).X = fake` | `swap` / `swap_as` |

### 4.3 Prelude

Rust only: `use laravel::prelude::*` brings `Request`, `Response`, `Redirect`, `Json`, `Query`, `StatusCode`, `Router`, `Params`, `Session`, `Inject`, `Application`, `Valid`, `Authenticated`, `route!`, `redirect!`, `view`, `data!`, the `Enum`/`Newtype` derives, and extension traits (`context`/`with_context`, `or_abort`, `can`/`authorize`, duration spans like `5.minutes()`). It does NOT export `Result`/`Error`; write `laravel::Result`. Tests: `use laravel::testing::prelude::*`. Go has no prelude; import each package (`go.laravel.com/web`, `go.laravel.com/model`, ...).

---

## 5. Request context

### 5.1 Values

Go (`go:docs/context.md`, `go:src/log/log.go`):
```go
func Identify(r *web.Request, next web.Next) *web.Response {
	tenant, _, _ := strings.Cut(r.Host, ".")
	return next(r.WithContext(log.With(r, "tenant", tenant))) // returns a NEW ctx
}
if tenant, ok := log.Value(ctx, "tenant"); ok { ... }
ctx = log.WithHidden(ctx, "impersonator", admin.ID)
impersonator, ok := log.Hidden[int64](ctx, "impersonator")
```
Also `log.Without`, `log.Attrs(r)`, `log.WithoutHidden`. Typed request-local values use `context.WithValue` with a private key type.

Rust (`rust:crate/laravel-rust-core-0.1.4/src/context/values.rs`):
```rust
laravel::context::add("tenant", tenant);        // mutates the current task's context
let t: Option<String> = laravel::context::get("tenant");
laravel::context::add_hidden("impersonator", admin.id);
```
Also `has`, `forget`, `get_hidden`, `forget_hidden`, `all`. Values are JSON-serialised.

Key difference: Go's `log.With` returns a new context, so you must pass it on (`next(r.WithContext(...))`), and values do not flow back up. Rust's `context::add` mutates the task-local, so later code in the same request sees the value without anything being passed down.

Go: jobs start with the dispatching context's log values, and hidden values travel to the job as JSON (`go:docs/context.md` L91-104). Whether Rust hidden values reach jobs: not verified.

### 5.2 Memoising per request

| | Go | Rust |
|---|---|---|
| No arg | `var UserCount = laravel.Once(func(ctx context.Context) (int, error) {...})` | `#[laravel::once] async fn user_count() -> laravel::Result<i64>` or `laravel::once(...)` |
| Keyed | `laravel.OnceFor(func(ctx, id int64) (User, error) {...})`, key must be `comparable` | `laravel::once_for(key, async \|k\| ...)`; args must be `Hash`, result `Clone` |
| Errors | remembered like any result; panics and ctx-cancelled results are not | as above (error results not documented as remembered) |

### 5.3 After the response and background work

| | Go | Rust |
|---|---|---|
| After response, quick cleanup | `r.OnFinish(func() {...})` | NOT FOUND |
| Background, from a handler | `r.Background(func(ctx context.Context) error {...})` | `laravel::task::background(fut)` |
| Background, no request | `laravel.Background(ctx, fn)` | `laravel::task::background(fut)` |
| Spawn keeping context | n/a (`go` loses nothing but panics crash the process) | `laravel::task::spawn` (plain `tokio::spawn` LOSES the context) |
| Other | `task.Run` (concurrency) | `task::spawn_blocking`, `map`, `timeout`, `sleep`, `join!`/`try_join!`/`select!` |

Go helpers called with `context.Background()` or `t.Context()` panic with a message naming the function. A raw `go` goroutine that panics ends the process. The request ctx is cancelled on disconnect, route timeout, shutdown, and once the response is sent; timeouts and shutdown answer 503.

---

## 6. Error handling model

### 6.1 Handler shape

Go:
```go
func Show(r *web.Request) *web.Response {
	post, err := model.FromRoute[models.Post](r, "post")
	if err != nil {
		return web.Fail(err)
	}
	if !post.Published {
		return web.Abort(404)
	}
	return web.JSON(post)
}
```
Rust:
```rust
async fn show(post: Post) -> laravel::Result<Json<Post>> {
    laravel::abort_unless(post.published, 404)?;
    Ok(Json(post))
}
```

### 6.2 Construction

| Need | Go | Rust |
|---|---|---|
| Wrap with context | `fmt.Errorf("charging: %w", err)` | `.context("charging")?` / `.with_context(\|\| ..)?` |
| Plain message | `errors.New` / `web.Errorf(status, fmt, ...)` | `laravel::Error::msg("..")` |
| With status | `&web.Error{Status: 409, Message: "...", Header: h, Err: err}` | `laravel::Error::new(409, e)` |
| Typed status | `StatusCode() int` method on the error type | `#[derive(thiserror::Error, Status)] #[status(409)]` |
| Abort | `web.Abort(404)`, `web.Abortf(409, "fmt %d", x)` | `laravel::abort!(404)`, `abort!(409, "fmt {}", x)`, `laravel::abort(429).with_header(..)`, `laravel::abort_with(503, msg)` |
| Conditional | `if cond { return web.Abort(403) }` | `abort_if(cond, 403)?`, `abort_unless(cond, 403)?`, `.or_abort(404)?` |
| Validation error | `web.Invalid("email", "msg")` | `invalid!(email => "msg")` |
| Custom response | `Respond(r) *web.Response` (`web.Responder`) | `errors.render(..)` |
| Report and continue | `r.Report(err)`, `laravel.Report(ctx, err)` | `laravel::report(err)` |
| Inspect | `web.StatusOf(err)`, `web.PublicMessage(err)`, `errors.As` | `err.status()`, `is::<T>()`, `downcast_ref`, `chain()`, `location()` |

### 6.3 App-wide hooks

Go `Options.Errors` is `web.Errors{Ignore func(error) bool, Report func(ctx, error), Render func(r, err) *web.Response (nil = default), Respond func(r, res, err) *web.Response, DontFlash []string}`.

Rust:
```rust
.with_errors(|errors, config| {
    errors.status::<PaymentFailed>(503);
    errors.report(|e: &PaymentFailed| { .. });
    errors.dont_report::<Ignorable>();
    errors.render(|e: &PaymentFailed, request, status| -> Option<Response> { .. });
    errors.respond(|response, error, request| response);
    errors.dont_flash(["card_number"]);
})
```

### 6.4 Wire differences

| Case | Go | Rust |
|---|---|---|
| Missing model row, JSON | `{"message":"Not Found"}` outside debug (`go:src/web/error.go` `PublicMessage` L533) | ``{"message":"No query results for model `User` with the key `7`."}`` or ``"No query results for model `User`."`` (`rust:crate/laravel-rust-database-0.1.4/src/model/mod.rs` L351-361) |
| Missing row, `Error()` text in logs | `db: no row in <table> matched the query` | model-not-found message above |
| Debug JSON extras | `error` (type) and `trace` | `type`, `file`, `line` |
| Error view data | `web.ErrorPage{Status, Title, Message}` | `status`, `message` |
| Inertia error page | `inertia.Middleware{ErrorPage: "Error"}` | `fn error_page(&self) -> Option<&str>` on the middleware impl |
| Server error log | slog line with `location=` and `type=` | JSON `error{type,location,causes}` |

An API client that matches on the 404 message text breaks across the port in either direction.

---

## 7. Console commands

Go (`go:app/commands/inspire.go`, `go:docs/console.md`):
```go
type Publish struct{ force bool }

func (*Publish) Name() string        { return "posts:publish" }
func (*Publish) Description() string { return "Publish a post." }
func (c *Publish) Flags(f *flag.FlagSet) { f.BoolVar(&c.force, "force", false, "Publish even if scheduled.") }
func (*Publish) Arguments() []laravel.Argument {
	return []laravel.Argument{{Name: "id", Description: "The post ID.", Required: true}}
}
func (c *Publish) Run(ctx context.Context, con *console.Console) error {
	id := con.Args[0]
	con.Info("Publishing " + id)
	return nil
}
```
Rust (`rust:docs/console.md`):
```rust
/// Publish a post.
#[command("posts:publish")]
pub async fn publish(
    /// The post ID.
    id: i64,
    /// Publish even if scheduled.
    #[arg(long)] force: bool,
    console: &mut Console,
) -> laravel::Result<()> {
    console.info(format!("Publishing {id}"));
    Ok(())
}
```

| | Go | Rust |
|---|---|---|
| Args parsing | `flag.FlagSet` + `Arguments()` (`Name, Description, Required, Many`), values in `c.Args` (strings) | clap, typed params; doc comments are help text |
| Injection | `services.From(ctx)` | params `Inject<T>`, `Section<T>`, `&Application` |
| Aliases | `Aliases() []string` | `#[command("x", visible_alias = "y")]` |
| Long running / ticks | `LongRunning() bool`, `WithTicks() bool` | `#[command(.., long_running)]`, `with_ticks` |
| Exit code | `console.Exit(n)`; error -> printed, reported, exit 1; misuse -> 2 | return `u8` or `Ok(n)` |
| Ctrl+C default | cancels ctx; an error wrapping it exits 130 | terminates immediately |
| Signals | `Signals() []os.Signal` (e.g. `console.ShutdownSignals()`), receive on `c.Signals` | `console.trap_shutdown()?` + `is_requested()`/`wait()`; `console.trap(Signal::Hangup, ..)` |
| Duplicate names | clash with framework/own command refuses to start; app replaces a package command | same name replaces, including framework commands |
| Output | `Info/Step/Success/Warn/Error` (stderr), `Line/NewLine/Table` (stdout), `f` variants, `Note`, `Markup` + `console.Escape`, `Verbose/VeryVerbose/Debug`, `c.Verbosity` | `info/warn/error/step/success/line/new_line/table/note/markup` + `escape_markup`, `verbose/very_verbose/debug`, `is_verbose` |
| Prompts | `Ask/Secret/Confirm(ctx, q, default)`, options `console.Default/Required/Validate/Placeholder/Hint/Suggest/SuggestFunc/Multiline`, `Choice/MultiChoice/Select/MultiSelect`, `console.Item` | `console.ask(q).required(true).default(..).validate(..).autocomplete(..).multiline().await?`, `password`, `confirm`, `choice`, `multiselect`, `Choice::new(v, label).hint(..)`; errors `PromptError::Cancelled` (exit 130), `PromptError::NonInteractive` |
| Progress | `Progress`, `Spinner`, `ProgressEach`, `Spin`, `ProgressGroup` | `progress()?`, `spinner()?`, `progress_each`, `spin` |
| Tests | `client.Command("...")`, `CommandArgs`, `laraveltest.Answer`, `laraveltest.Signal` | `app.command("..")`, `expects_question`, `expects_password`, `expects_confirmation`, `expects_choice`, `sends_signal` |
| Background in command | `laravel.Background`; the command waits before exit | `task::background`; tests do not wait for it |

Trap: a Go command that relies on ctx cancellation for clean Ctrl+C shutdown gets killed outright in Rust unless it calls `trap_shutdown`.

---

## 8. Processes

Go (`go:docs/processes.md`):
```go
res, err := process.Run(ctx, "git", "log")
if err != nil { return err }
fmt.Println(res.Output, res.ExitCode)

res, err = process.Dir("/repo").Timeout(2*time.Minute).Run(ctx, "make")
```
Rust (`rust:docs/processes.md`):
```rust
let result = process::run(["git", "log"]).await?;
println!("{} {:?}", result.output(), result.exit_code());

Process::new(["make"]).path("/repo").timeout(2.minutes()).run().await?.ensure_successful()?;
```

| | Go | Rust |
|---|---|---|
| Result | `*process.Result{Command, ExitCode, Output, ErrorOutput}`, `Successful/Failed/EnsureSuccessful` | `ProcessResult`: `exit_code()` -> `Option`, `output()`, `output_bytes`, `ensure_successful()?` |
| Killed exit code | `-1` | `None` |
| Shell | `process.Shell(ctx, line)`, `StartShell` | `Process::shell(..)` |
| Timeout default | 60s; `Timeout(0)` = none | `.timeout(..)`, `.forever()` |
| Options | `Dir`, `IdleTimeout`, `Env`, `UnsetEnv`, `WithoutInheritingEnv`, `Input`, `Stdout(w)/Stderr(w)`, `Quietly` | `.path`, `.idle_timeout`, `.env/.envs/.remove_env/.without_inheriting_env`, `.input`, `.on_output(\|o\| o.kind()/o.text())`, `.quietly()` |
| Async | `Start` -> `Running`: `Wait/Chunks(ctx)/WaitUntil(ctx, fn)/Stop(grace)/Signal/PID/Done` | `.start()?` -> `RunningProcess`: `wait/chunks/wait_until/stop/signal/id/running`; DROPPING it kills the process |
| Errors | `StartError`, `ExitError`, `TimeoutError{Idle}` | `ProcessFailed`, `ProcessTimedOut`, `io::Error` `NotFound` |
| Fakes | `processtest.New(client).Respond(pattern, processtest.Result{..} / NewSequence / AnswerFunc / TimedOut / FailedToStart).PreventStrayProcesses()`, `Assert*` | `process::fake().with(pattern, "out" / process::result().output(..).exit_code(..) / process::sequence(..) / closure)`; keep the handle alive |

---

## 9. Logging

Go: `slog` (always the `*Context` functions so lines carry context values and request ID).
```go
slog.InfoContext(ctx, "Order placed.", "order", order.ID)
```
Rust: `tracing` macros.
```rust
tracing::info!(order = order.id, "Order placed.");
```

| | Go | Rust |
|---|---|---|
| Level syntax | `LOG_LEVEL=info,app/orders=debug` (per package path) | `LOG_LEVEL=info,app=debug,sqlx=warn` (EnvFilter); `RUST_LOG` wins |
| Levels | slog levels | `trace/debug/info/warn/error/off` |
| Format | `LOG_FORMAT`, `LOG_<CH>_FORMAT`, `LOG_<CH>_LEVEL` | no `LOG_<CH>_FORMAT`; in code: `#[config::section] fn logging` with `LogChannel::daily().level("warn").format(LogFormat::Json)` |
| Daily file name | `laravel-2026-11-12.log` | `laravel.2026-10-04.log` |
| Daily retention | `LOG_DAILY_DAYS=14` | channel config |
| JSON line | flat: `time, level, message, <fields...>, request_id, context` | nested: `time, level, message, target, request{id,method,path,route}, fields{}, context{}, error{type,location,causes}` |
| Request ID | `r.ID()`, `web.RequestID(ctx)` | `RequestId` extractor |
| Extend | `Options.LogHandler func(next slog.Handler, env) (slog.Handler, error)`, `Options.Logger`, `web.LogHandler` | `with_logging(\|logging, _\| logging.layer(..))` |
| SQL logs | `Options.QueryListener` | target `sqlx::query` |
| Disconnected client | | logged as status 499 |

Same on both: `X-Request-Id` header, request lines logged at info only when local, `LOG_CHANNEL=stderr` default, Cloud socket channels. Any log pipeline that parses JSON fields (`request_id` vs `request.id`) or globs `laravel-*.log` breaks across the port.

---

## 10. Tracing

| | Go | Rust |
|---|---|---|
| Enable | built in, `OTEL_*` env | cargo feature `opentelemetry` + `OTEL_*` env |
| Span | `ctx, span := tracing.Start(ctx, "charge", "order", id); defer span.End()` | `#[tracing::instrument(skip_all, fields(order = id))]` or `.instrument(tracing::info_span!("charge"))` |
| Custom provider | `Options.TracerProvider` set in `main.go` | `logging.tracer_provider(p)` (opentelemetry_sdk 0.33) |
| Scheduled task span name | task name | task description |
| Propagation | `TRACEPARENT`/`TRACESTATE` | same |

---

## 11. Time

Go:
```go
now := date.Now(ctx)                          // server location, usually UTC
due := date.AddMonths(now, 1)
s := due.Format("January 2, 2006")
date.IsPast(ctx, due); date.ForHumans(ctx, due)
```
Rust:
```rust
let now = laravel::now();                     // ZonedDateTime, ALWAYS UTC
let due = now.plus(1.month());
let s = due.strftime("%B %-d, %Y").to_string();
due.is_past(); due.for_humans();
```

| | Go | Rust |
|---|---|---|
| Types | `time.Time`, `time.Duration`, `date.Date` | Jiff via `laravel::time`: `ZonedDateTime`, `Timestamp`, `civil::Date`; config durations `ExactDuration` |
| Now | `date.Now(ctx)`, server location | `laravel::now()`, no args, UTC |
| Format | Go layouts | strftime; panics on a bad format string |
| Helpers | `AddMonths`, `IsPast(ctx, t)`, `DiffInDays`, `ForHumans(ctx, t)`, `CompactForHumans`, `DurationForHumans`, `StartOfDay`, `TodayIn` | `plus/minus`, `is_past()`, `diff_in_days`, `for_humans()`, `compact_for_humans`, `start_of_day()?`, `in_tz("America/Chicago")?`, `laravel::time::today()` |
| Template | `date`, `forHumans` funcs | `date`, `for_humans` filters |
| Test clock | `client.Travel(31*24*time.Hour)` | `app.travel(31.days())` |

Both serialise timestamps as RFC 3339 text and store with microsecond precision (`DB_TIME_PRECISION`). Exact fractional-second byte equality of JSON output between `time.Time` and Jiff `Timestamp`: not verified. Snapshot tests on JSON timestamps should be re-checked.

Trap: a Go server with a non-UTC `TZ` produces local times from `date.Now`; the Rust port always produces UTC.

---

## 12. Lottery

| | Go | Rust |
|---|---|---|
| Draw | `lottery.Odds(1, 20).Draw(ctx)` | `Lottery::odds(1, 20).draw()` (const fn) |
| Session sweep | `cfg.Session.Lottery` | session config `lottery` field |
| Tests | `laraveltest.Lottery(lottery.AlwaysWin)`, `AlwaysLose`, `lottery.Fix(true, false)` | `Lottery::always_win()`, `always_lose()`, `fix([..])`, `determine_results_normally()` |

---

## 13. URLs and signed URLs

Go generates by route NAME; Rust by HANDLER path.

Go:
```go
u, err := urls.Route(r, "users.show", "user", 1)
s, err := urls.TemporarySignedRoute(r, "unsubscribe", 30*time.Minute, "user", 42)
```
Rust:
```rust
let u = route!(users::show, 1)?;
let p = route!(users::index, page = 2)?;
let s = url::temporary_signed_route(unsubscribe, 30.minutes(), 42)?;
```

| | Go | Rust |
|---|---|---|
| Route URL | `urls.Route(ctx, name, k, v, ...)` or `urls.Params` | `route!(handler, args)?`, `url::route(handler, params)` |
| Optional param | `""` | `None` |
| Custom param type | `String()` method | `impl RouteParam` |
| Plain URL | `urls.To` | `url::to` |
| Asset | `view.VendorAsset` | `url::vendor_asset` |
| Current URL | `r.FullURL()` | `request.url()`, `request.full_url()` |
| Previous URL | `r.Session().PreviousURL()` -> `""` if none | `session.previous_url()` -> `Option` |
| Signed | `urls.SignedRoute`, `TemporarySignedRoute`, `TemporarySignedRouteUntil` | `url::signed_route(h, args)?`, `url::temporary_signed_route(h, ttl, args)?` |
| Verify | `middleware.ValidateSignature{Ignore: []string{"utm_source"}}` | `ValidateSignature::ignore(["utm_source"])` |
| Errors | `urls.ErrExpired`, `urls.ErrInvalidSignature` | `InvalidSignature::Expired`, `InvalidSignature::Incorrect` |
| In templates | by name | `route("users::show", user)` |

Route names do not carry over: Go `"users.show"` vs Rust handler path `users::show`. Every `urls.Route` call needs rewriting.

Signing is byte-compatible: HMAC-SHA256, hex, over the lowercased origin (default `:80`/`:443` stripped) + path with trailing `/` trimmed + `?query` (minus `signature`), keyed with the raw `APP_KEY` string including the `base64:` prefix; previous keys are accepted; `expires` is unix seconds; both honour `APP_SIGNED_URL_IGNORE` (`go:src/urls/signed.go` L100-215, `go:src/urls/urls.go` L352-368; `rust:crate/laravel-rust-http-0.1.4/src/routing/signed.rs` L132-245). Links already emailed keep validating if the path and `APP_KEY` stay the same.

---

## 14. Development, deployment, installation

| | Go | Rust |
|---|---|---|
| New app | `laravel new --go` | `laravel new --rust` |
| Dev loop | `laravel dev` (`npm run dev:server`, `dev:queue`, `dev:vite`) | same |
| Checks | `go test ./...`, `gofmt`, `go vet` | `cargo test`, `cargo fmt`, `cargo clippy --all-targets` |
| Build | `go build -o app .`; views embedded | `cargo build --release`; ship `resources/views/` next to the binary |
| Build cache | Go build cache | `.cargo/config.toml` sets `build-dir` to a shared cache |
| Trusted proxies | `m.Proxies = []string{"10.0.0.0/8"}` | `middleware.trust_proxies([..])` |
| Queue restart on deploy | `queue:restart` documented | not in docs |
| Managed queues (Cloud) | built in | needs the `sqs` cargo feature |

Deploy trap: a Rust image built from only the binary renders no views; Go embeds them.

---

## 15. Packages

Go (`go:docs/packages.md`):
```go
type Billing struct{}

func (Billing) Register(app *laravel.Registrar) error {
	app.Migrations(migrations.All...)
	app.Commands(&SyncInvoices{})
	app.Views(views)            // go:embed FS
	return nil
}
// Options{Packages: []laravel.Package{billing.Billing{}}}
```
Rust (`rust:docs/packages.md`):
```rust
pub struct Billing;

impl ServiceProvider for Billing {
    fn config(&self, config: &mut Config, env: &Env) { .. }
    fn register(&self, app: &mut Registrar) {
        app.views().namespace("billing", laravel::embed!("resources/views"));
        app.migrations().add(laravel::db::migrations!("database/migrations"));
        app.discover(env!("CARGO_CRATE_NAME"));
    }
    async fn boot(&self, container: &Container) -> laravel::Result<()> { Ok(()) }
}
// .with_providers(|p| p.add(Billing))
```

| | Go | Rust |
|---|---|---|
| Registrar | `Env, Config, Services, Web/API/Bare, Channels, Middleware, Views, ViewFuncs, Assets, Migrations, Seeders, Commands, Jobs, Workflows, Schedule, Listeners, Ticks, Features, Errors, LogHandler, CacheStore/SessionStore/FeatureStore/WorkflowStore, Mailer, QueueConnection, NotificationChannels, SlackActions, SearchEngine` | `routing()`, `middleware()`, `views()`, `routing().assets`, `events()`, `commands()`, `schedule()`, `ticks()`, `errors()`, `logging()`, `head()`, `migrations()`, `discover(..)`, `config.discover`, `config.set`, `section_mut` |
| Assets / views | `go:embed` | `laravel::embed!` |
| Auth guards | | cannot register guards |
| Dependency | Go module | `laravel-rust` with `default-features = false` |
| Discovery of attributes | n/a | must call `app.discover(env!("CARGO_CRATE_NAME"))`, else the package's `#[command]`/`#[listener]` are invisible |

---

## Cheat-sheet rows

| Go | Rust |
|---|---|
| `laravel.Run(bootstrap.Options())` | `app::configure().run()` |
| `go run . migrate` | `cargo run -- migrate` |
| `laravel.Options{...}` | `Application::configure().with_*(...)` |
| `Routes: laravel.Routes{Web: routes.Web, Health: "/up"}` | `.with_routing(\|routing, _\| { routing.web(routes::web::routes).health("/up"); })` |
| `m.Web.Append(x)` | `middleware.web(\|web\| { web.append(x); })` |
| `Commands: []laravel.Command{&Inspire{}}` | `#[command("inspire")] async fn inspire(console: &mut Console) -> laravel::Result<()>` |
| `Schedule: func(ctx, s *schedule.Schedule) { s.Command("inspire").Hourly() }` | `#[schedule::tasks] fn schedule(schedule: &mut Schedule)` |
| `Listeners: []laravel.Listener{laravel.Listen(F)}` | `#[listener]` fn |
| `Jobs: []any{...}` | `#[derive(Queueable)]` + `#[job]` |
| `db.Migration{Name: "...", Run: f}` | `database/migrations/<name>.rs` + `migrations!("database/migrations")` |
| `Services: laravel.BuildServices(services.New)` | `#[singleton] async fn x(..) -> laravel::Result<X>` / `with_services` |
| `services.From(ctx).Stripe` | `stripe: Inject<Stripe>` / `laravel::resolve::<Stripe>().await?` |
| `config.From(ctx).App.Name` | `laravel::config().app.name` |
| `env.String("K", "")` | `#[env("K", default = "")]` on a `Section` field / `env.get::<String>("K")` |
| `env.Require("K")` | `#[env("K", required)]` / `env.require` |
| `app.StoragePath("a", "b")` | `storage_path("a/b")` |
| `log.With(ctx, "k", v)` (new ctx) | `laravel::context::add("k", v)` (mutates) |
| `log.Value(ctx, "k")` | `laravel::context::get::<T>("k")` |
| `log.WithHidden` / `log.Hidden[T]` | `context::add_hidden` / `context::get_hidden` |
| `laravel.Once(fn)` / `laravel.OnceFor(fn)` | `#[laravel::once]` / `laravel::once_for(key, ..)` |
| `r.Background(fn)` / `laravel.Background(ctx, fn)` | `laravel::task::background(fut)` |
| `go func(){...}()` | `laravel::task::spawn(..)` (not `tokio::spawn`) |
| `return web.Fail(err)` | `?` |
| `fmt.Errorf("x: %w", err)` | `.context("x")?` |
| `web.Abort(404)` | `laravel::abort!(404)` |
| `web.Abortf(409, "f %d", x)` | `abort!(409, "f {}", x)` |
| `&web.Error{Status: 409, Err: e}` | `laravel::Error::new(409, e)` |
| `StatusCode() int` method | `#[derive(Status)] #[status(409)]` |
| `web.Invalid("email", "msg")` | `invalid!(email => "msg")` |
| `laravel.Report(ctx, err)` | `laravel::report(err)` |
| `Options.Errors: web.Errors{...}` | `.with_errors(\|errors, config\| ...)` |
| `c.Info("x")` | `console.info("x")` |
| `console.Exit(2)` | `return Ok(2)` (u8) |
| `c.Confirm(ctx, "Sure?", false)` | `console.confirm("Sure?").await?` |
| `process.Run(ctx, "git", "log")` | `process::run(["git", "log"]).await?` |
| `res.ExitCode == -1` | `result.exit_code().is_none()` |
| `slog.InfoContext(ctx, "msg", "k", v)` | `tracing::info!(k = v, "msg")` |
| `tracing.Start(ctx, "name")` | `#[tracing::instrument]` / `info_span!` |
| `date.Now(ctx)` | `laravel::now()` |
| `t.Format("January 2, 2006")` | `t.strftime("%B %-d, %Y")` |
| `client.Travel(d)` | `app.travel(31.days())` |
| `lottery.Odds(1, 20).Draw(ctx)` | `Lottery::odds(1, 20).draw()` |
| `urls.Route(r, "users.show", "user", 1)` | `route!(users::show, 1)?` |
| `urls.TemporarySignedRoute(r, name, 30*time.Minute, ...)` | `url::temporary_signed_route(h, 30.minutes(), ..)?` |
| `middleware.ValidateSignature{Ignore: ...}` | `ValidateSignature::ignore([..])` |
| `m.Proxies = []string{..}` | `middleware.trust_proxies([..])` |
| `Register(app *laravel.Registrar) error` | `impl ServiceProvider { fn register(&self, app: &mut Registrar) }` |
| `laraveltest.Env(map)` | `.with_env("K", "V")` / `.with_envs([..])` |

## Compatibility rows

| item | Go->Rust | Rust->Go | evidence |
|---|---|---|---|
| `migrations` table (`id`, `migration`, `batch`) | survives if Rust file stems equal Go `Name`s | survives if Go `Name`s equal Rust file stems | go:src/db/migrate.go L218-237; rust:crate/laravel-rust-database-0.1.4/src/db/migrations.rs L180-196 |
| Signed URLs (HMAC-SHA256 hex, `expires` unix s, raw `APP_KEY` incl. `base64:`) | survive with same `APP_KEY` and same paths | same | go:src/urls/signed.go L100-215; rust:crate/laravel-rust-http-0.1.4/src/routing/signed.rs L132-245 |
| `APP_SIGNED_URL_IGNORE` | same | same | as above |
| Route names in URL generation | do NOT survive (name -> handler path) | do NOT survive | go:docs/urls.md; rust:docs/urls.md |
| `.env` with duplicate keys | DIFFERENT value (last -> first wins) | DIFFERENT value (first -> last wins) | rust:crate/laravel-rust-core-0.1.4/src/config/dotenv.rs L61-77; go godotenv |
| `APP_BASE_PATH` set in `.env` | ignored by Rust | honoured by Go | go:docs/configuration.md; rust:docs/configuration.md |
| `QUEUE_CONNECTION` unset, no `DATABASE_URL` | `sync` -> `database` | `database` -> `sync` | rust config/queue.rs L19; go:docs/configuration.md |
| SQLite `DATABASE_URL` default | path changes (`storage/database.sqlite` -> `storage/app/database.sqlite`) | reverse | go:docs/database.md; rust:docs/database.md |
| Database selection | add `DB_CONNECTION` + cargo feature | add `Options.Drivers` | same |
| Core env defaults (`APP_*`, `SESSION_*`, `CACHE_STORE`, `SERVER_*`, `LOG_CHANNEL`) | same | same | both configuration.md |
| Test env overrides | same list | same list | go:app/tests/tests.go; rust:appP/src/testing.rs |
| 404 JSON for missing model | `"Not Found"` -> ``"No query results for model `X` ..."`` | reverse | go:src/web/error.go L533; rust:crate/laravel-rust-database-0.1.4/src/model/mod.rs L351-361 |
| Debug error JSON keys | `error`,`trace` -> `type`,`file`,`line` | reverse | go:docs/errors.md; rust:docs/errors.md |
| JSON log line shape | flat `request_id` -> nested `request.id`, `fields{}` | reverse | go:docs/logging.md; rust:docs/logging.md |
| Daily log file name | `laravel-YYYY-MM-DD.log` -> `laravel.YYYY-MM-DD.log` | reverse | same |
| `LOG_LEVEL` per-package syntax | `app/orders=debug` -> `app=debug` (EnvFilter); `RUST_LOG` overrides | reverse | rust config/logging.rs L85 |
| `X-Request-Id` header | same | same | both logging.md |
| OTEL env + `TRACEPARENT` propagation | same | same | both tracing.md |
| Scheduled-task span name | name -> description | reverse | both tracing.md |
| `SERVER_SHUTDOWN_TIMEOUT` (20s), 503 at deadline | same | same | both lifecycle.md |
| Clock zone | server-local -> always UTC | UTC -> server-local | go:docs/time.md; rust:docs/time.md |
| Timestamp JSON | RFC 3339 on both; fractional digits not verified | same caveat | both time.md |
| Console exit codes (1 error, 130 cancel) | same; Go 2 for misuse | same | go:src/command.go L31-90; rust:docs/console.md |

## NOT FOUND lists

NOT FOUND in Rust (present in Go):
- `r.OnFinish` (run cleanup after the response is sent).
- `LOG_<CH>_FORMAT` / `LOG_<CH>_LEVEL` env per channel (Rust configures channels in code).
- `APP_BASE_PATH` read from `.env`.
- Variadic `StoragePath`/`PublicPath` joins.
- `queue:restart` in the docs.
- A single eager services struct; a startup failure for a broken service factory.
- Duplicate-command-name refusal at startup (Rust replaces silently).
- Ctrl+C cancelling the command context by default.
- Location-aware `date.Now(ctx)`.
- `web.ErrorPage.Title` in error views.
- Package-registered auth guards (Rust packages cannot register guards).

NOT FOUND in Go (present in Rust):
- Attribute discovery (`#[command]`, `#[listener]`, `#[job]`, `#[singleton]`, `#[bind]`, `#[flag]`, `#[schedule::tasks]`, `#[derive(Section)]`); Go needs explicit lists.
- Lazy container with `bind`/`singleton_as`/trait bindings and `swap_as`.
- `laravel::prelude`.
- Typed config sections with `#[env(.., required)]` that fail startup.
- Mutable request context (`context::add` visible to later code without passing a new ctx).
- `RUST_LOG` precedence; EnvFilter targets like `sqlx::query`.
- Typed clap command arguments and `visible_alias`.
- `PromptError::NonInteractive`.
- Kill-on-drop for running processes.
- `in_tz(..)` on the value, strftime formatting.
- Route URL generation by handler path (`route!`), `RouteParam` trait.
- 499 status logged for disconnected clients.
- `ServiceProvider::boot` async hook and `config()` hook for packages.


---

# B. HTTP: routing, middleware, requests, responses, JSON encoding, errors, validation, session, cookies, CSRF, rate limiting, HTTP client, URLs

Status codes and messages are the same on both sides for nearly everything (404/405/413/419/422/429/503, "Too Many Attempts.", "This action is unauthorized.", the validation catalog). Response BYTES are not: JSON key order, missing-model messages, debug error keys and float formatting differ. Session payloads do not survive a cutover; encrypted cookies and signed URLs do.

---

## 1. Routing

### 1.1 Route files and registration

```go
// bootstrap/app.go
laravel.Routes{Web: routes.Web, API: routes.API, APIPrefix: "/api/v1", Bare: routes.Bare, Health: "/up"}
func Web(route *routing.Router, cfg *config.Config) {
    route.Get("/users/{user}", users.Show).Name("users.show")
}
```

```rust
.with_routing(|routing, config| routing
    .web(routes::web).api(routes::api).api_prefix("/api/v1").routes(routes::bare).health("/up"))
pub fn web(route: &mut Router) { route.get("/users/{user}", users::show); }
```

- Go `Bare` = Rust `.routes()`. In Rust, `web`/`api`/`routes` may be called more than once.
- Verbs: Go `Get/Post/Put/Patch/Delete/Options/Match([]string{..},h)/Any`; Rust `get/post/put/patch/delete/options/on(&[Method::GET, ..], h)/any`. GET also answers HEAD on both.
- `Redirect/PermanentRedirect` = `redirect/permanent_redirect` (302/301). `route.View("/about","about",nil)` takes a data arg; Rust `route.view("/about","about")` takes none. `route.Inertia` = `route.inertia`.
- Health route: Go answers 200 before any middleware. Rust answers 200 once booted and 503 if boot failed (rust:docs/routing.md "Health").
- `route:list`: Go flags `--middleware/-v --json --path --name --handler --method`; Rust `-v --json --path --handler` (no `--name`, no `--method`).

Evidence: go:docs/routing.md, rust:docs/routing.md.

### 1.2 Parameters and constraints

```go
route.Get("/posts/{post}", posts.Show).Where("post", routing.Number)
route.Get("/files/{path...}", files.Show)
id, err := r.PathInt("post")      // int64; web.Fail(err) -> 404
slug := r.PathValue("slug")       // "" when absent
```

```rust
route.get("/posts/{post}", posts::show);         // type is the constraint
route.get("/files/{*path}", files::show);
pub async fn show(Params(id): Params<u64>) -> .. // bad value -> 404 before the handler
```

- Optional `{year?}` on both; Rust reads it as `Option<T>` in `Params`.
- Go constraints: `routing.Number|Alpha|AlphaNumeric|UUID|ULID|In(..)|Matches(re)`, also on routers. Rust has no `Where`; use a typed param (a serde enum with `rename_all` for an `In` list).
- Go refuses to start when two routes are ambiguous. Rust matches segment by segment.
- Domains: Go `PathValue("account")`; Rust puts domain params first in the tuple `Params<(String, u64)>` and first in `route!(users::show, "acme", 42)`. Precedence differs: Go picks the most specific domain (fewer params beat more); Rust: among routes with a domain, the first one registered wins.

### 1.3 Model binding

```go
post, err := model.FromRoute[models.Post](r, "post") // *db.NotFoundError -> 404
route.Get("/posts/{post:slug}", posts.Show)
```

```rust
pub async fn show(post: Post) -> laravel::Result<..>      // handler arg
let post: Post = request.model("post").await?;            // in middleware
route.get("/posts/{post:slug}", posts::show);
```

The 404 body differs: see 5.2.

### 1.4 Named routes vs handler routes (biggest structural difference)

```go
route.Get("/users/{user}", users.Show).Name("users.show")
u, err := urls.Route(r, "users.show", "user", 7)         // (string, error)
return web.RedirectRoute("users.show", "user", 7)
// template: {{route "posts.show" "post" .Post.ID}}
route.Prefix("/admin").Name("admin.").Group(func(route *routing.Router) {..})
r.RouteIs("admin.*")
```

```rust
let u = route!(users::show, 7)?;                 // identified by handler, not name
let u = route!(users::index, page = 2)?;         // named params / query
return Ok(redirect!(users::show, &post));
// template: {{ route("posts::show", post) }}
request.route_is(users::show)
```

- Rust has NO route names. Every `.Name(..)`, `urls.Route(r,"x.y",..)`, `RouteIs("x.*")` and `{{route "x.y"}}` must be rewritten to point at the handler. Wildcard name patterns have no direct equivalent.
- Rust redirect and view routes cannot be linked by handler; link them by URI.
- Current route: Go `r.Route()` (fields `Name`, `URI`, `Handler`); Rust `request.current_route()` (Option, `.uri()`, `.handler()`), `request.route("account") -> Option<&str>`, `request.route_as::<u64>("id")` (404 on bad value). Global middleware sees no route on either side.

### 1.5 Groups, prefixes, middleware exclusion, head

```go
admin := route.Prefix("/admin").Middleware(auth.Authenticate{})
admin.Get("/", dashboard.Show)                  // Group(func) is optional
route.Get("/x", h).Without(middleware.ValidateCSRFToken{})
route.Get("/", h).WithHead(head.Head{Title: "Home"})
```

```rust
route.prefix("/admin").middleware(Authenticate).group(|route| {
    route.get("/", dashboard::show);
});
route.get("/x", h).without_middleware::<PreventRequestForgery>();
route.get("/", h).with_head(Head::new().title("Home"));
```

### 1.6 Resources

```go
route.Resource("photos", routing.Resource{Index: photos.Index, Show: photos.Show, Parameter: "slug"})
route.Singleton("profile", routing.Singleton{Show: profile.Show, Edit: profile.Edit})
route.Prefix("/photos/{photo}").Name("photos.").Resource("comments", ..)  // nested
// names photos.index etc.; "blog-posts" -> {blog_post}
```

```rust
resource!(photos);                                // module provides the actions
resource!(invoices::{index, show});
resource!(photos).except([Action::Create, Action::Edit]);
resource!(photos::comments).shallow();            // nested by module path
resource!(profile).single();
resource!(photos).middleware_for([Action::Store], Authenticate);
resource!(photos).without_middleware_for::<T>([Action::Index]);
// module blog_posts -> /blog-posts/{blog_post}
```

### 1.7 Fallback, method spoofing, limits, timeouts, CORS

| Go | Rust | Notes |
|---|---|---|
| `route.Fallback(h)`; skeleton returns `web.Abort(http.StatusNotFound)` | `route.fallback(h)`; skeleton `async \|\| laravel::abort(404)` | `public/` files served first; fallback covers only its group prefix |
| `_method` field, template `{{methodField "DELETE"}}` | `_method` field, hidden input written by hand | |
| `.Limits(web.Limits{Body, Uploads, Fields, Files})`, `web.NoLimit` | middleware `LimitBody::megabytes(10)`, `LimitUploads::megabytes(500)`, `::bytes(..)`, `::none()` | Go defaults Body 2 MiB, Uploads 16 MiB, Fields 1000, Files 20; over limit = 413 on both |
| Fields limit counts JSON body, form body, query string | 1000-field limit documented for forms | `SERVER_MAX_INPUT_VARS`, `SERVER_MAX_FILE_UPLOADS` on both |
| `.Timeout(d)` route/router, default 30s, `0` = none, 503 | `Timeout::after(2.minutes())`, `Timeout::none()` | closest setting to the route wins (Rust) |
| `m.Replace(middleware.HandleCORS{Paths, AllowedOrigins, AllowedOriginPatterns []*regexp.Regexp, AllowedMethods, AllowedHeaders, ExposedHeaders, MaxAge, AllowCredentials})` | `src/config/cors.rs`: `Cors{paths, methods: Allowed::Any, origins: Allowed::only([..]), origin_patterns, headers, exposed_headers, max_age, credentials}`; middleware `HandleCors` | CORS is code in Go, a config file in Rust |

Evidence: go:docs/routing.md, go:docs/requests.md (limits), rust:docs/routing.md, rust:docs/middleware.md, rust:docs/cors section of routing.md.

---

## 2. Middleware

### 2.1 Defining

```go
type EnsureRole struct{ Role string }
func (m EnsureRole) Handle(r *web.Request, next web.Next) *web.Response {
    if !ok { return web.Abort(http.StatusForbidden) }
    return next(r)
}
web.MiddlewareFunc(func(r *web.Request, next web.Next) *web.Response {..})
web.WrapMiddleware(stdlibMiddleware)        // net/http adapter
```

```rust
#[middleware]
pub async fn ensure_role(user: User, request: Request, next: Next, role: Role)
    -> laravel::Result<Response> {
    laravel::abort_unless(user.role == role, 403)?;
    next.run(request).await
}
route.get("/x", h).middleware(ensure_role(Role::Admin));   // params after next, must be Clone
layer(tower_layer)                                          // tower adapter
```

- Go settings live in struct fields; Rust settings are function params after `next`, extractors before `request`.
- Go returns `*web.Response` (errors are responses); Rust returns `laravel::Result<Response>` and uses `?`.

### 2.2 Registering, ordering

```go
Middleware: func(m *laravel.Middleware, cfg *config.Config) {
    m.Global.Append(x{}); m.Web.Append(y{}); m.API.Append(z{})
    m.Replace(middleware.TrimStrings{Except: []string{"password"}})
    m.Remove(middleware.ConvertEmptyStrings{})
    m.Proxies = []string{"10.0.0.0/8"}
}
route.Get("/", h).Middleware(a{}, b{})
var admin = []web.Middleware{auth.Authenticate{}, EnsureRole{Role: "admin"}}
```

```rust
.with_middleware(|middleware, config| {
    middleware.append(X); middleware.prepend(Y);
    middleware.web(|web| web.append(Z)); middleware.api(|api| api.append(Z));
    middleware.replace(TrimStrings::except(["password"]));
    middleware.remove::<ConvertEmptyStringsToNull>();
    middleware.trust_proxies(["10.0.0.0/8"]); middleware.trust_hosts([..]);
})
route.get("/", h).middleware((A, B));                       // tuple
let admin = MiddlewareGroup::new().with(Authenticate).with(ensure_role(Role::Admin));
```

- Order is identical: global, then web/api group, then outer-to-inner route groups, then route. Global runs before routing and before the session.
- Default stack names differ:

| Go (`go:src/middleware/`) | Rust |
|---|---|
| `SecurityHeaders` | `SecurityHeaders` |
| `TrustHosts{Hosts}` | `TrustHosts`, configured by `middleware.trust_hosts([..])` |
| `HandleCORS` | `HandleCors` |
| `SpoofMethods` | `SpoofMethods` |
| `TrimStrings{Except}` | `TrimStrings::except([..])` |
| `ConvertEmptyStrings` (-> Go nil) | `ConvertEmptyStringsToNull` (-> JSON null) |
| `EncryptCookies{Except}` | `EncryptCookies::except([..])` |
| `StartSession` (web) | `StartSession` (web) |
| `ValidateCSRFToken{Except, AllowSameSite}` | `PreventRequestForgery::new().except([..]).allow_same_site()` |
| `ThrottlePerMinute(60)` | `Throttle::per_minute(60)` |
| `CacheHeaders{Public, MaxAge, ETag, NoStore, SharedMaxAge}` | `CacheHeaders::new().public().max_age(5.minutes()).etag()` |
| `ValidateSignature{Ignore}` | `ValidateSignature`, `ValidateSignature::ignore([..])` |

### 2.3 Terminable / after-response work

Go: `r.OnFinish(func())` runs after the response is written. Rust: no general after-response hook found in the docs read; the only one is `File::delete_after_send()` for downloads. Port `OnFinish` work to a queued job or a spawned task.

---

## 3. Requests and input

### 3.1 Request object

- Go `*web.Request` embeds `*http.Request` and is a `context.Context`; the body is read before the handler runs.
- Rust `Request` must be the LAST handler argument. `Valid<T>` and `Request` cannot both be taken; use `ValidRequest<T>` and `.into_parts()`.

| Go | Rust | Trap |
|---|---|---|
| `r.URL.Path` | `request.path()` | |
| `r.FullURL()` | `request.full_url()` (`url()` = without query) | |
| `r.Root()` | `request.origin()` | |
| `r.Host`, `r.Hostname()` | `request.host()` | |
| `r.IsSecure()` | `request.is_secure()` | |
| `r.IP()` -> string | `request.ip()` -> `IpAddr` | type change |
| `r.Is("admin/*")` | `request.resembles("admin/*")` | rename |
| `r.FullURLWithQuery(url.Values{..})` / `FullURLWithoutQuery("page")` | `full_url_with_query([("sort","name")])` / `full_url_without_query(["page"])` | |
| `r.Header.Get("User-Agent")` -> `""` | `request.header("user-agent")` -> `Option<&str>` | "" vs None |
| `r.Header.Values(k)` | `request.headers().get_all(k)` | |
| `r.BearerToken()` -> `""` | `request.bearer_token()` -> Option | |
| `r.Accepts("text/csv")` | `request.accepts(&["text/csv"])` | |
| `r.Prefers(a, b)` -> `""`; no Accept = first type | `request.prefers(&[a, b])` -> Option | |
| `r.ExpectsJSON()` | `request.wants_json()` | see below |
| `r.IsPrefetch()` | `request.prefetch()` | |
| `r.CookieValue("theme")` -> `""`; `r.Cookie` -> `http.ErrNoCookie` | `request.cookie("theme")` -> `Option<String>` | |

`ExpectsJSON` trap: Go returns true for EVERY api-group route even without an `Accept` header. Rust `wants_json()` is true only when JSON is the most-preferred Accept type. Rust's error renderer uses an internal `expects_json()` and api-group requests still get JSON errors (rust:docs/errors.md), but handler code that branches on `wants_json()` behaves differently for curl-style clients with no Accept header.

### 3.2 Body binding

```go
type CreatePost struct { Title string `json:"title"`; Draft bool `json:"draft"` }
in, err := r.Bind[CreatePost]()        // or r.BindInto(&x)
// missing field -> zero value; wrong type -> 422 "The age field must be an integer."
```

```rust
#[laravel::input]
pub struct CreatePost { title: String, #[serde(default)] draft: bool }
let input: CreatePost = request.parse()?;
// missing non-Option field -> 422 "The title field is required."
```

- Biggest binding trap: a Go struct field silently becomes its zero value when missing; a Rust non-`Option` field is a 422 "required" error. Checkbox bools need `#[serde(default)]`. Use `Option<T>` for nullable/optional.
- Query: Go `r.Query[T]()` / `r.QueryInto(&f)` with an optional `Rules()`; Rust `#[laravel::query]` struct with `#[default]` / `#[default = 1]`, extractor `Query<T>` or `request.query::<T>().await?`. Missing required query field = 400 (not 422) on both, HTML error page for browsers, JSON otherwise.
- Raw JSON: Go `r.JSON[T]()` / `JSONInto`: 400 on empty or malformed. Rust `request.json()?`: 400 when not JSON, 422 when the JSON does not fit (e.g. "The 1.sku field is required."). Rust `Json<T>` extractor: 415 when Content-Type is not JSON (rust:crate/laravel-rust-http-0.1.4/src/http/json.rs doc comment). Go has no 415.
- Raw bytes: Go `io.ReadAll(r.Body)` (empty for multipart); Rust `request.content()` -> Option (None for multipart).
- Old input: Go `r.Session().OldInput("email")` -> `(v, ok)`, `web.Back().WithInput()`; Rust `request.old::<String>("email")` -> Option, `Redirect::back().with_input(&request)`.
- Input in middleware: Go `r.BindInto`, `r.Transform(func(key string, value any) any)`; Rust `request.load_input().await?` then `parse()`, `request.transform_input(|input| ..)` over a `serde_json` map.
- Field transforms: Go tag `transform:"lowercase"`; Rust attribute `#[transform(lowercase)]`.

### 3.3 Uploads

| Go | Rust |
|---|---|
| field `*web.Upload` (nil if absent), `[]*web.Upload` | `UploadedFile`, `Option<UploadedFile>`, `Vec<UploadedFile>` |
| `.Name` | `.client_name()` |
| `.Size` | `.size()` |
| `.ContentType()` -> `application/octet-stream` when unknown | `.content_type()` -> Option (None for CSV/text) |
| `.Extension()` -> `""` | `.extension()` -> Option |
| `.Open()`, `.Path()` | `.bytes().await`, `.path()` |
| `.Store(r, storage.Use("public"), "avatars")` | `.store("avatars").disk("public").await?` |
| `.StoreAs(r, disk, "avatars", "profile.png")` | `.store_as(..)` |

Content-type fallback differs: code that compares to `"application/octet-stream"` must handle `None` in Rust.

---

## 4. Responses and JSON encoding

### 4.1 Constructors

```go
return web.Text("ok")                                // text/plain; charset=utf-8
return web.HTML("<p>hi</p>")                         // text/html; charset=utf-8
return web.JSON(post).WithStatus(http.StatusAccepted).WithHeader("X-Id", "1")
return web.Created(post)                             // 201
return web.NoContent()                               // 204
```

```rust
return "ok";                                         // text/plain
return Html::raw("<p>hi</p>");
return Json(post).with_status(StatusCode::ACCEPTED).with_header("X-Id", "1");
return (StatusCode::ACCEPTED, Json(post));
return Created(post);  return NoContent;
// mixed return types: -> laravel::Result<Response> and .into_response()
```

- `web.JSON` calls `json.Marshal` and renders a 500 if encoding fails (go:src/web/response.go L62-96). Rust `Json` uses `serde_json::to_vec`; a serialize error becomes a reported 500.
- `WithHeader` replaces; use `res.Header.Add` to append. Rust `.with_header` / `.with_headers([..])`.

### 4.2 JSON encoding: bytes that change

Go: `encoding/json/v2`, `json.Marshal(v)` with NO options (go:src/web/response.go L78). Defaults (go:std/encoding/json/v2/options.go, jsontext/options.go):

| Behavior | Go json/v2 default | Rust serde_json (features `preserve_order`, `arbitrary_precision`) |
|---|---|---|
| `map[string]any` / `HashMap` key order | RANDOM: unsorted unless `Deterministic(true)` (go:std/encoding/json/v2/arshal_default.go L866). json v1 sorted; v2 does not | `json!` / `Value` maps keep insertion order; `HashMap` random; `BTreeMap` sorted |
| struct field order | declaration order | declaration order |
| nil slice | `[]` (FormatNilSliceAsNull false) | `Vec` has no nil; `Option<Vec>` None -> `null` |
| nil map | `{}` | `Option<Map>` None -> `null` |
| nil pointer / None | `null` | `null` unless `#[serde(skip_serializing_if = "Option::is_none")]` |
| `<`, `>`, `&` | NOT escaped (`EscapeForHTML` false; v1 escaped) | not escaped |
| U+2028/U+2029 | not escaped (`EscapeForJS` false) | not escaped |
| invalid UTF-8 in string | marshal error -> 500 (`AllowInvalidUTF8` false) | Rust `String` is always valid UTF-8 |
| float `1.0` | `1` | `1.0` (serde_json writes the `.0`) |
| omit rules | `omitempty` = empty JSON value; `omitzero` = Go zero value | `skip_serializing_if` |
| hidden model fields | `json:"-"` | `#[serde(skip)]` |

Evidence: rust `laravel-rust-0.1.4/Cargo.toml` L453, L504-505 (serde_json features; also enabled in core, http, client, cache crates).

Consequences for a porter:
- A Go handler returning `map[string]any{..}` sends keys in a different order on every request; Rust `json!` sends them in source order. Clients that diff bytes or hash bodies (ETag over JSON, snapshot tests, signatures) see changes. Port Go maps to structs or `json!` in a fixed order; port Rust `json!` to a Go struct if order matters.
- `f64` values that are whole numbers: Go `1`, Rust `1.0`. Snapshot tests and strict clients notice. Use integer types where the value is integral.
- Go nil slices are `[]`, so Go APIs never emitted `null` for an empty list. A Rust `Option<Vec<T>>` that is None emits `null`: keep `Vec<T>` (empty) for list fields.

### 4.3 Cookies on responses

```go
res.WithCookie(cookie.New("theme", "dark", 30*24*time.Hour))
res.WithCookie(cookie.Forever("theme", "dark")); res.WithCookie(cookie.Session("t", "v"))
res.WithoutCookie("theme")                       // or cookie.Forget("theme")
```

```rust
res.with_cookie(("theme", "dark"))               // tuple = SESSION cookie (no max-age)
res.with_cookie(Cookie::new("theme", "dark").max_age(30.days()))
Cookie::new("t", "v").forever().path("/").domain(..).secure(true).http_only(true).same_site(SameSite::None)
res.without_cookie("theme")
```

Trap: the Rust tuple shorthand makes a session cookie; give it `.max_age` to match a Go `cookie.New(.., d)`.

### 4.4 Redirects

| Go | Rust |
|---|---|
| `web.Redirect("/x")` | `Redirect::to("/x")` |
| `web.Back()` | `Redirect::back()` |
| `web.RedirectRoute("users.show", "user", 7)` | `redirect!(users::show, 7)`, `Redirect::route(users::show, 7)` |
| `.WithQuery(url.Values{"tab": {"comments"}})` | `.with_query([("tab","comments")])` |
| `.WithFragment("top")` | `.with_fragment("top")` |
| `.With("status", "saved")` | `.with("status", "saved")` |
| `.WithError(field, msg)`, `.WithErrors(*web.InputError)`, `.WithInput()` | `invalid!(field => msg)`, `.with_input(&request)` |
| `auth.RedirectIntended("/dashboard")`, `auth.RedirectIntendedRoute("dashboard")` | `Redirect::intended(dashboard::show, ())` |
| `.WithStatus(http.StatusSeeOther)` | `.status(303)`, `.permanent()` |

Both default to 302; with Inertia, 302 becomes 303 after PUT/PATCH/DELETE on both.

### 4.5 Files and streams

| Go | Rust |
|---|---|
| `web.Download(path, name)` | `File::download(path).name(name)` |
| `web.File(path)` | `File::new(path).content_type(..)` |
| `web.DiskFile`, `web.DiskDownload` | storage helpers (see storage section) |
| `web.Attachment(name, io.Reader)` | `Download::new(name, contents)`, `Download::stream`, `Download::try_stream` |
| (none) | `File::delete_after_send()` |
| `web.Stream(func(w io.Writer) error)` (text/plain) | `Streamed::channel(async \|sender\| ..).content_type(..)`, `Streamed::new(stream)` |
| `web.StreamJSON(iter)`, `web.JSONStream[T]{Items, Key}.Response()` | `JsonStream::try_new(cursor).key("users")` |
| `web.StreamEvents(func(send func(web.Event) error) error)`, `web.Events(iter)` | `EventStream::channel(..)`, `Event::new("name", Json(..))` |

SSE: Go auto-encodes non-string `Data` as JSON; Rust requires wrapping it in `Json(..)`. Unnamed events are `update` on both. In Rust an error ends the stream without the final `</stream>` marker.

---

## 5. Errors and exception rendering

### 5.1 Raising

```go
return web.Fail(err)                                // status from the error
return web.Abort(http.StatusNotFound)
return web.Abortf(http.StatusConflict, "seat %d taken", n)
return web.Fail(&web.Error{Status: 409, Err: err, Message: "..", Header: h})
type Taken struct{}; func (Taken) StatusCode() int { return 409 }
func (e MyErr) Respond(r *web.Request) *web.Response { .. }  // web.Responder
web.Invalid("email", "That email is banned.")
```

```rust
let post = Post::find(id).await?;                   // ? into laravel::Error
laravel::abort!(404);  laravel::abort!(409, "seat {} taken", n);
return Err(laravel::abort(429).with_header("Retry-After", "60"));
laravel::abort_with(503, "Down for maintenance");
laravel::abort_unless(user.is_admin, 403)?;  laravel::abort_if(cond, 403)?;
let x = maybe.or_abort(404)?;
laravel::Error::new(409, e);  laravel::Error::msg("..");
#[derive(thiserror::Error, Debug, Status)] #[status(409)] struct Taken;
something().context("loading invoice")?;
invalid!(email => "That email is banned.");
```

### 5.2 Response bodies

JSON error body:
- Go: `map[string]any{"message", "errors"?, "error"?, "trace"?}` (go:src/web/error.go L580-595) marshalled by json/v2: key order RANDOM. Debug 5xx adds `error` (Go type name) and `trace` (stack lines).
- Rust: `json!({"message": ..})` (preserve_order: `message` first); debug 5xx adds `error` (type name), `file`, `line`, `causes` (array) (rust:crate/laravel-rust-http-0.1.4/src/errors/mod.rs L417-450).
- 5xx message is `"Server Error"` on both, unless the error came from `web.Abort`/`web.Abortf`/a `web.Error` without `Err` (Go) or `abort_with`/an abort (Rust). 4xx shows the message of the error that set the status, without context wrapping.
- HTML error pages: status + reason phrase, except 403 shows the message. Views `resources/views/errors/404.html`, fallbacks `4xx.html`/`5xx.html`. Go view data is `web.ErrorPage{Status, Title, Message}`; Rust templates get `status` and `message`.

Missing-model 404 (byte difference in production):

| | Go | Rust |
|---|---|---|
| non-debug | `{"message":"Not Found"}` | `{"message":"No query results for model `Post` with the key `42`."}` |
| debug | `db: no row in posts matched the query` | same as non-debug |
| `first_or_fail` | same as above | `No query results for model `Post`.` |
| query builder | | `No query results.` |

Evidence: go:src/db/db.go L888-906 (`NotFoundError` is `sql.ErrNoRows`), go:src/web/error.go L533-550 (`PublicMessage` maps ErrNoRows to the reason phrase outside debug); rust:crate/laravel-rust-database-0.1.4/src/model/mod.rs L328-360, db/builder/execute.rs L27. Rust leaks the model name and key to clients in production; Go does not.

### 5.3 Handler configuration

```go
Errors: web.Errors{
    Ignore: []error{..}, Report: func(..) {..}, Render: func(..) *web.Response {..},
    Respond: func(..) *web.Response {..}, DontFlash: []string{"password"},
}
status := web.StatusOf(err); msg := web.PublicMessage(err, debug)
r.Report(err); laravel.Report(ctx, err)
```

```rust
.with_errors(|errors, config| {
    errors.report::<PaymentFailed>(|e| ..); errors.report_all(|e| ..);
    errors.dont_report::<Ignorable>(); errors.status::<Overloaded>(503);
    errors.render(|e: &InvalidSignature, request, status| Some((status, "..")));
    errors.respond(|response, error, request| response);
    errors.dont_flash(["password"]);
})
laravel::report(err);
```

- Panics become 500 on both.
- Inertia error page: Go `inertia.Middleware{ErrorPage: "Error"}`; Rust `fn error_page(&self) -> Option<&str>`.

---

## 6. Validation

### 6.1 Form request shape

```go
type StorePost struct { Title string `json:"title"`; Body *string `json:"body"` }
func (f *StorePost) Rules() validation.Rules {
    return validation.For(f,
        rule.Field(&f.Title, rule.Required, rule.Max(255), model.Unique[models.Post]("title")),
        rule.Field(&f.Body, rule.Max(5000)).Label("post body"))
}
func (StorePost) Authorize(r *web.Request) error { return auth.Allow(user != nil) } // optional
in, err := r.Validate[StorePost]()              // r.ValidateIn[StorePost]("login") for a bag
```

```rust
#[laravel::input]
#[validate(authorize(PostPolicy::create))]       // REQUIRED: anyone | authenticated | authorize(..)
pub struct StorePost {
    #[validate(required, max_length(255), unique(Post::title))] title: String,
    #[validate(max_length(5000), label = "post body")] body: Option<String>,
}
pub async fn store(Valid(input): Valid<StorePost>) -> ..
// or: request.validate::<StorePost>().await? with ValidationError::Invalid / ::Failed
impl ValidatesRequest for StorePost {
    async fn authorize(request: &Request) -> laravel::Result<bool> { .. }
    async fn rules(&self, request: &Request, rules: Rules) -> laravel::Result<Rules> {
        Ok(rules.field("title", [Rule::max_length(100)]))   // ADDS to the field rules
    }
}
```

- Authorization: optional in Go, mandatory in Rust (compile error without `anyone`, `authenticated`, `authorize(..)` or a `ValidatesRequest` impl). `authenticated` on a guest gives the Authenticate redirect or 401.
- Order is the same: authorize, decode input, run rules (go:docs/validation.md L439+; rust:crate/laravel-rust-http-0.1.4/src/validation/request.rs L53, L90). Denied = 403 "This action is unauthorized." on both.
- Go `Rules(r *web.Request) (validation.Rules, error)` may read the request; Rust does the same in `ValidatesRequest::rules`.
- Missing/null: Go rules skip a missing, blank or null value; a non-pointer field gets the zero value, a pointer means nullable. Rust rules skip null only on `Option` fields; a non-`Option` field that is missing or null fails "required" at decode (rust:crate/laravel-rust-http-0.1.4/src/validation/typed.rs L475, L1300).
- `validation.Sometimes[T]` (`.Present`, `.Value`, `.Get()`) = `Sometimes<T>` (`Missing`/`Present`, `present()`, `is_missing()`, `is_null()`).
- Error bags: Go `r.ValidateIn[T]("login")`; Rust `#[validate(anyone, form = "login")]`. The `_form` hidden field works on both.

### 6.2 Rule renames

| Go `rule.` | Rust `#[validate(..)]` |
|---|---|
| `Max(n)`/`Min(n)` on string | `max_length(n)`/`min_length(n)` |
| `Max(n)`/`Min(n)` on number | `max_value(n)`/`min_value(n)` |
| `Max(n)` on slice | `max_items(n)` |
| `Size(12)` | no `size`: `min_length(12), max_length(12)` |
| `Between(0, 5)` | `between(0.0, 5.0)` (numeric) |
| `In(..)`/`NotIn(..)` | `one_of(..)`/`not_one_of(..)` (compares serde names) |
| `Same(&f.X)`, `GT/GTE/LT/LTE(&f.X)` | `same(x)`, `gt(x)`, `gte(x)`, `lt(x)`, `lte(x)` |
| `Decimal(2)`, `DecimalBetween(2, 4)` | `decimal(2)`, `decimal(2, 4)` |
| `MultipleOf(n)` | `multiple_of(n)` |
| `Date` | `date` |
| `DateTime` (RFC 3339 with seconds) | `datetime` ("with a UTC offset") |
| `DateFormat("02/01/2006")` (Go layout) | `date_format("%d/%m/%Y")` (strftime) |
| `After(&f.StartsOn)` | `after(starts_on)` |
| `AfterToday`, `TodayOrAfter`, .. | `after_today`, `today_or_after`, .. |
| `Bail` | `bail` |
| `Each(..).Label("tag")` | `each(..).label("tag")` |
| `Distinct` inside `Each` | `distinct` on the field |
| `rule.Field(..).Label("email address")` | `label = "email address"` |
| `rule.Required.Message("..")` | `required.message("..")` |
| `.Invalid("..")` (type-mismatch message) | `invalid = ".."` |
| `model.Unique[models.Post]("title")` | `unique(Post::title)` |

### 6.3 Messages and the 422 body

- Catalogs match Laravel PHP English wording on both (go:src/validation/messages.go L124+; rust:crate/laravel-rust-http-0.1.4/src/validation/messages.rs `default()`): "The :attribute field is required.", "The :attribute has already been taken.", "The selected :attribute is invalid.", "The :attribute field confirmation does not match.", "The :attribute field must be an integer.", "The :attribute field must not be greater than :max characters.", "The :attribute field must be at least :min.".
- Default labels: snake_case and camelCase both become lowercase words; list paths stay as written (Go `defaultLabel` messages.go L94-113; Rust `path.snake().replace('_', " ")` messages.rs L140).
- 422 JSON: `{"message":"<first> (and N more error[s])","errors":{"field":["..",..]}}`, nested keys dotted (`items.0.sku`). Summary message identical (go:src/web/error.go L185-203; rust:crate/laravel-rust-http-0.1.4/src/validation/invalid_input.rs L137-150). `errors` itself is ordered on both (Go `validation.Errors` MarshalJSONTo, go:src/validation/validation.go L113, L156; Rust `IndexMap<String, Vec<String>>` invalid_input.rs L49-53). Only the top-level `message`/`errors` order differs (Go random, Rust `message` first).
- Delivery is the same: web form -> redirect back + flashed errors/old input; Inertia -> `errors` prop; JSON/api -> 422; browser without a session -> 422 page.

---

## 7. Session, cookies, CSRF

### 7.1 Session

Config is the same on both: `SESSION_DRIVER` (cookie if unset; skeleton uses database; also redis, file, memory), `SESSION_LIFETIME` 120, `SESSION_ENCRYPT`, `SESSION_COOKIE`, `SESSION_DOMAIN`, `SESSION_SAME_SITE` lax, `SESSION_EXPIRE_ON_CLOSE`, `SESSION_CONNECTION`, `SESSION_TABLE`, lottery 2/100.

- `SESSION_SECURE_COOKIE` default: Go = request arrived over HTTPS; Rust = `APP_URL` is https. Behind a TLS-terminating proxy with an http `APP_URL`, Rust cookies lose `Secure`.
- Table `sessions` identical: `id` string PK, `user_id` bigint nullable index, `ip_address` string(45), `user_agent` text, `payload` longtext, `last_activity` timestamp index (go:src/session/migration.go L26-31; rust:docs/session.md).

Payload format does NOT match:

| | Go (go:src/session/session.go L59-66) | Rust (rust:crate/laravel-rust-http-0.1.4/src/session/mod.rs L116-389) |
|---|---|---|
| shape | `{"token","data":{..},"flash_new":[],"flash_old":[],"previous_url"}` | flat attributes map |
| CSRF token | `token` | `_token` |
| flash | `flash_new`, `flash_old` | `_flash.new`, `_flash.old` |
| previous URL | `previous_url` | `_previous.url` |
| auth user | `data` -> `_auth.web.id` | `_auth.web` nesting |
| cookie driver payload | `{"id","session","expires"}` (go:src/middleware/session.go ~L125-150) | `{"id"(default ""),"data":{..},"expires"}` (session/middleware.rs L52-57, L270-285) |
| invalid UTF-8 | allowed (`jsontext.AllowInvalidUTF8(true)`, session.go L39) | n/a |

Cutover result: every user is logged out, CSRF tokens and flashed data are lost. Plan a forced re-login or drain sessions.

API: Go `r.Session()` with `Value[T](k)` -> `(v, ok)`, `Get`, `Has`, `Exists`, `Pull[T]`, `All`, `Put`, `Flash`, `Reflash`, `Keep`, `Now`, `Forget`, `Flush` (keeps the CSRF token), `Regenerate`, `Invalidate`, `PreviousURL()`, `r.HasSession()`; custom stores implement `session.Store` (`Read`, `Write`, `Destroy`). Rust: `request.session()?` with `previous_url()` (rust:docs/urls.md) and `request.old::<T>(k)`; check rust:docs/session.md for the rest before porting.

### 7.2 Encrypted cookies

- Same Laravel-compatible scheme: value = encrypt(hex(HMAC-SHA1(key, name + "v2")) + "|" + value); decryption tries every key (go:src/cookie/cookie.go L70-99; rust:crate/laravel-rust-http-0.1.4/src/cookie/mod.rs L193-216). Survives the cutover given the same `APP_KEY`/previous keys and the same crypt payload (see the encryption section).
- Set-Cookie escaping: Go `cookie.Escape` percent-encodes all but unreserved characters (cookie.go L101-130); Rust uses the `cookie` crate's `.encoded()` (mod.rs L102, L248). Exact encoding set not compared.
- Except lists: `EncryptCookies{Except: []string{"theme"}}` = `EncryptCookies::except(["theme"])`.
- Tampered or undecryptable: Go `r.Cookie` -> `ErrNoCookie`, `CookieValue` -> `""`; Rust `None`.
- Forever = 400 days on both. Defaults inherit Path, Domain, Secure, SameSite from session config, HttpOnly on.
- Tests: Go `client.WithCookie(..)`, `AssertCookie`, `AssertCookieExpired`; Rust `.cookie(..)`, `assert_cookie`, `assert_cookie_expired`.

### 7.3 CSRF

- Same mechanism: `Sec-Fetch-Site: same-origin` passes; otherwise the session token via `_token`, `X-CSRF-TOKEN`, or the `XSRF-TOKEN` cookie echoed back in `X-XSRF-TOKEN`. GET/HEAD/OPTIONS exempt. Failure = 419 on both.
- Go `middleware.ValidateCSRFToken{Except, AllowSameSite}`, templates `{{csrfField}}`, `{{csrfToken}}`. Rust `PreventRequestForgery::new().except([..]).allow_same_site()`, templates `{{ csrf_field() }}`, `{{ csrf_token() }}`.
- Tokens do not carry over (session payload, 7.1).

---

## 8. Rate limiting

```go
route.Post("/login", h).Middleware(middleware.ThrottlePerMinute(5).WithBucket("login"))
middleware.ThrottlePer(100, 5*time.Minute).WithLimits(rate.PerDay(1000)).Globally()
middleware.ThrottlePerMinute(60).WithKey("team:1")
q, err := rate.Attempt(ctx, "login:"+email, rate.PerMinute(5))   // (Quota, error)
var tooMany *rate.TooManyAttemptsError
if errors.As(err, &tooMany) { return web.Fail(tooMany.On("email", "Too many logins. Try in :seconds seconds.")) }
rate.Check(..); rate.Hit(..); rate.Clear(..)
```

```rust
route.post("/login", h).middleware(Throttle::per_minute(5).bucket("login"));
Throttle::per(100, 5.minutes()).and(Limit::per_day(1000)).global();
Throttle::per_minute(60).by("team:1");
rate_limit::attempt(&key, Limit::per_minute(5)).await??;    // nested Result
rate_limit::check(..); rate_limit::hit(..); rate_limit::clear(..);
// TooManyAttempts: retry_after(), headers()
```

- Same token bucket, same headers `X-RateLimit-Limit`, `X-RateLimit-Remaining`, `Retry-After` on 429, same message "Too Many Attempts." (go:src/rate/rate.go L120; rust:crate/laravel-rust-cache-0.1.4/src/rate_limit.rs L133).
- Same cache key: `"rate_limit:" + hex(sha256(key)[:16])` (go rate.go L229-232; rust rate_limit.rs L246-249). Stored bucket value format not compared; assume counters reset at cutover.
- Go `TooManyAttemptsError.On(field, msg)` (turn a limit into a field validation error with `:seconds`) has no Rust equivalent found; build it with `invalid!` and `retry_after()`.
- Throttled queue jobs are released on both.

---

## 9. HTTP client

```go
res, err := httpclient.Token(tok).AcceptJSON().Timeout(5*time.Second).
    Retry(3, 100*time.Millisecond).Get(ctx, "https://api.example.com/users")
user, err := httpclient.GetJSON[User](ctx, url)
httpclient.JSON(v).Post(ctx, url); httpclient.Form(url.Values{..}).Post(ctx, url)
httpclient.Attach("file", httpclient.AttachFile(path).As("a.pdf").WithMime("application/pdf"))
httpclient.BaseURL("https://api.github.com").URLParameters("owner", "laravel")
httpclient.RetryWhen(func(err error, attempt int) bool {..}).TotalTimeout(d).EnsureSuccessful()
httpclient.Stream(ctx, method, url); httpclient.Events(body)
```

```rust
let res = client::get(url).token(tok).accept_json().timeout(5.seconds())
    .retry(3, Backoff::exponential(100.millis())).await?;
let user: User = client::get(url).await?.json::<User>()?;
client::post(url).json(&v).await?; client::post(url).form([("a","b")]).await?;
client::post(url).attach("file", Attachment::from_path(p).named("a.pdf").mime("application/pdf"))
client::base_url("https://api.github.com").url_parameters([("owner","laravel")])   // PendingRequest
.retry_when(|e, attempt| ..).total_timeout(d).ensure_successful()
```

| Go | Rust |
|---|---|
| `res.Status`, `res.Text()`, `res.JSON[T]()`, `res.Successful()` | `response.status()`, `text()`, `json::<T>()`, `successful()` |
| `*httpclient.ConnectionError` (`Timeout()`) | `Error::Connection` (`is_timeout`) |
| `*httpclient.StatusError` (`.Response`) | `Error::Status` |
| `*httpclient.DecodeError` | `Error::Decode`; also `Error::Invalid` |
| `QueryParam`, `Query(url.Values)`, `Body(b, ct)`, `BodyFile`, `Header`, `Headers(map)`, `Accept`, `BasicAuth` | `query([..])`, `body(b, ct)`, `body_file`, `header`, `headers([..])`, `accept`, `basic_auth` |
| `httpclienttest.New(client).Respond(pattern, resp)`, `httpclienttest.FailedConnection()` | `client::fake().with(pattern, resp)`, `client::failed_connection()` |

- Defaults the same: 30s timeout, 10s connect timeout.
- `User-Agent` differs: Go `Laravel-Go` (go:src/httpclient/client.go L98, L132); Rust `Laravel-Rust/<version>` (rust:crate/laravel-rust-client-0.1.4/src/service.rs L37). Upstreams that allowlist or log by UA notice.
- Error text differs: Go "httpclient: the request to URL returned 404 Not Found: body"; Rust "the HTTP request to URL returned 404 Not Found: body". Log alerts that match on it need updating.

---

## 10. URLs and signed URLs

```go
u, err := urls.Route(r, "users.show", "user", 7, "tab", "posts") // extra pairs -> query
u, err := urls.Route(r, "users.show", urls.Params{"user": 7})
u := urls.To(r, "/about")
s, err := urls.SignedRoute(r, "newsletter.unsubscribe", "user", 1)
s, err := urls.TemporarySignedRoute(r, "invoices.download", 30*time.Minute, "invoice", 42)
urls.TemporarySignedRouteUntil(r, name, t, ..)
route.Get(..).Middleware(middleware.ValidateSignature{Ignore: []string{"utm_source"}})
r.HasValidSignature()
errors.Is(err, urls.ErrExpired); errors.Is(err, urls.ErrInvalidSignature)
```

```rust
let u = route!(users::show, 7, tab = "posts")?;
let u = url::to("/about");
let s = url::signed_route(newsletter::unsubscribe, 1)?;
let s = url::temporary_signed_route(invoices::download, 30.minutes(), 42)?;   // duration or a moment
route.get(..).middleware(ValidateSignature::ignore(["utm_source", "utm_campaign"]));
laravel::abort_unless(request.has_valid_signature(), 403)?;
errors.render(|invalid: &InvalidSignature, _req, status| {
    (*invalid == InvalidSignature::Expired).then(|| (status, "This link has expired."))
});
```

- Signed URLs survive: both test suites verify the same Laravel-signed fixture `http://localhost/invoices/1?expires=2000000000&signature=f3721b4d...` (go:src/urls/signed_test.go L13-16; rust:crate/laravel-rust-http-0.1.4/src/routing/signed.rs L305-306). HMAC-SHA256 with `APP_KEY`, params `expires` and `signature`, `APP_SIGNED_URL_IGNORE` on both (rust:docs/urls.md L239-253). Links already emailed keep working as long as paths and `APP_URL` are unchanged.
- Failure = 403 on both. Asset helper: Go `view.VendorAsset`; Rust `url::vendor_asset("inspire", "inspire.css")`.

---

## Cheat-sheet rows

| Go | Rust |
|---|---|
| `func Web(route *routing.Router, cfg *config.Config)` | `pub fn web(route: &mut Router)` via `.with_routing(..)` |
| `laravel.Routes{Bare: ..}` | `routing.routes(..)` |
| `route.Match([]string{"GET","POST"}, "/x", h)` | `route.on(&[Method::GET, Method::POST], "/x", h)` |
| `{path...}` | `{*path}` |
| `r.PathValue("slug")` / `r.PathInt("id")` | `Params<String>` / `Params<u64>`, `request.route("slug")` |
| `.Where("id", routing.Number)` | typed `Params<u64>` |
| `.Name("users.show")` + `urls.Route(r, "users.show", "user", 7)` | `route!(users::show, 7)?` |
| `web.RedirectRoute("users.show", "user", 7)` | `redirect!(users::show, 7)` |
| `{{route "posts.show" "post" .Post.ID}}` | `{{ route("posts::show", post) }}` |
| `r.RouteIs("admin.*")` | `request.route_is(admin::show)` (no wildcard) |
| `model.FromRoute[models.Post](r, "post")` | handler arg `post: Post` / `request.model("post").await?` |
| `route.Prefix("/admin").Middleware(m).Group(fn)` | `route.prefix("/admin").middleware(m).group(\|route\| ..)` |
| `.Without(x{})` | `.without_middleware::<X>()` |
| `route.Resource("photos", routing.Resource{..})` | `resource!(photos)` |
| `route.Singleton("profile", ..)` | `resource!(profile).single()` |
| `route.Fallback(h)` | `route.fallback(h)` |
| `.Limits(web.Limits{Body: 10 << 20})` | `.middleware(LimitBody::megabytes(10))` |
| `.Timeout(2*time.Minute)` | `.middleware(Timeout::after(2.minutes()))` |
| `Handle(r *web.Request, next web.Next) *web.Response` | `#[middleware] async fn x(request: Request, next: Next) -> laravel::Result<Response>` |
| `m.Global.Append(x)` / `m.Web.Append(x)` | `middleware.append(x)` / `middleware.web(\|w\| w.append(x))` |
| `m.Remove(middleware.ConvertEmptyStrings{})` | `middleware.remove::<ConvertEmptyStringsToNull>()` |
| `middleware.ValidateCSRFToken{Except: ..}` | `PreventRequestForgery::new().except([..])` |
| `r.OnFinish(fn)` | (none; queue a job) |
| `r.Is("admin/*")` | `request.resembles("admin/*")` |
| `r.Header.Get(k)` -> `""` | `request.header(k)` -> `Option<&str>` |
| `r.ExpectsJSON()` | `request.wants_json()` (Accept only) |
| `r.Bind[T]()` | `request.parse::<T>()?` (`#[laravel::input]`) |
| `r.Query[T]()` | `Query<T>` / `request.query::<T>().await?` |
| `r.JSON[T]()` | `request.json()?` / `Json<T>` |
| `*web.Upload` | `Option<UploadedFile>` |
| `upload.Store(r, storage.Use("public"), "avatars")` | `file.store("avatars").disk("public").await?` |
| `web.JSON(v)` | `Json(v)` |
| `web.Created(v)` / `web.NoContent()` | `Created(v)` / `NoContent` |
| `.WithStatus(http.StatusAccepted)` | `.with_status(StatusCode::ACCEPTED)` / `(StatusCode::ACCEPTED, body)` |
| `cookie.New("t", "v", d)` | `Cookie::new("t", "v").max_age(d)` |
| `web.Back().WithInput()` | `Redirect::back().with_input(&request)` |
| `auth.RedirectIntended("/dashboard")` | `Redirect::intended(dashboard::show, ())` |
| `web.Download(p, name)` | `File::download(p).name(name)` |
| `web.StreamEvents(fn)` | `EventStream::channel(..)` |
| `web.Abort(404)` / `web.Abortf(409, ..)` | `laravel::abort!(404)` / `abort!(409, ..)` |
| `web.Fail(err)` | `?` |
| `StatusCode() int` method | `#[derive(Status)] #[status(409)]` |
| `web.Invalid("email", msg)` | `invalid!(email => msg)` |
| `web.Errors{Render: ..}` | `.with_errors(\|errors, _\| errors.render(..))` |
| `laravel.Report(ctx, err)` | `laravel::report(err)` |
| `Rules() validation.Rules` + `validation.For(f, rule.Field(..))` | `#[validate(..)]` on fields |
| `Authorize(r) error` (optional) | `#[validate(anyone \| authenticated \| authorize(..))]` (required) |
| `r.Validate[T]()` | `Valid<T>` / `request.validate::<T>().await?` |
| `r.ValidateIn[T]("login")` | `#[validate(anyone, form = "login")]` |
| `rule.Max(255)` (string) | `max_length(255)` |
| `rule.In(..)` | `one_of(..)` |
| `rule.DateFormat("02/01/2006")` | `date_format("%d/%m/%Y")` |
| `validation.Sometimes[T]` | `Sometimes<T>` |
| `r.Session().OldInput("email")` | `request.old::<String>("email")` |
| `{{csrfField}}` | `{{ csrf_field() }}` |
| `middleware.ThrottlePerMinute(60).WithBucket("x")` | `Throttle::per_minute(60).bucket("x")` |
| `.Globally()` / `.WithKey(k)` / `.WithLimits(l)` | `.global()` / `.by(k)` / `.and(l)` |
| `rate.Attempt(ctx, key, rate.PerMinute(5))` | `rate_limit::attempt(&key, Limit::per_minute(5)).await??` |
| `httpclient.Get(ctx, url)` | `client::get(url).await?` |
| `httpclient.GetJSON[T](ctx, url)` | `client::get(url).await?.json::<T>()?` |
| `httpclienttest.New(c).Respond(p, r)` | `client::fake().with(p, r)` |
| `urls.SignedRoute(r, name, ..)` | `url::signed_route(handler, ..)?` |
| `urls.TemporarySignedRoute(r, name, d, ..)` | `url::temporary_signed_route(handler, d, ..)?` |
| `middleware.ValidateSignature{Ignore: ..}` | `ValidateSignature::ignore([..])` |
| `urls.To(r, "/about")` | `url::to("/about")` |

## Compatibility rows

| item | Go->Rust | Rust->Go | evidence |
|---|---|---|---|
| URL paths, verbs, `_method` spoofing, HEAD on GET | same | same | go:docs/routing.md, rust:docs/routing.md |
| Route names in templates/redirects | lost: rewrite to handler refs | names must be invented | rust:docs/routing.md (`route!`) |
| Status codes 404/405/413/415/419/422/429/503 | same, except Rust adds 415 on `Json<T>` with wrong Content-Type | Go never sends 415 | rust:crate/laravel-rust-http-0.1.4/src/http/json.rs |
| JSON key order for maps | changes: Go random, Rust insertion order | changes | go:std/encoding/json/v2/arshal_default.go L866; laravel-rust-0.1.4/Cargo.toml L504-505 |
| Struct JSON field order | same (declaration order) | same | both encoders |
| Empty list encoding | Go nil slice `[]`; Rust `Option<Vec>` None `null` | Rust `Vec` `[]` = Go `[]` | go:std/encoding/json/v2/options.go |
| Whole-number floats | `1` becomes `1.0` | `1.0` becomes `1` | serde_json vs json/v2 |
| HTML characters in JSON | not escaped on both | same | `EscapeForHTML` false |
| 422 body (`message` text, `errors` map, dotted keys) | same bytes except top-level key order | same | go:src/web/error.go L185-203; rust invalid_input.rs L137-150 |
| Validation message wording | same (Laravel catalog) | same | go:src/validation/messages.go L124+; rust messages.rs |
| 500 body non-debug `{"message":"Server Error"}` | same | same | go:src/web/error.go L580-595; rust errors/mod.rs L417-450 |
| Debug error keys | `error`,`trace` become `error`,`file`,`line`,`causes` | reverse | same |
| Missing-model 404 message | `Not Found` becomes `No query results for model ...` | reverse | go:src/db/db.go L888-906; rust database model/mod.rs L328-360 |
| 403 auth message "This action is unauthorized." | same | same | validation request.rs L53, L90; go:docs/validation.md |
| `sessions` table schema | same | same | go:src/session/migration.go L26-31; rust:docs/session.md |
| Session payload (db/redis/file/cookie drivers) | DOES NOT survive: users logged out, CSRF/flash lost | same | go:src/session/session.go L59-66; rust session/mod.rs L116-389 |
| Session cookie name/lifetime/SameSite env | same | same | both session.md |
| `Secure` session cookie default | request-based becomes `APP_URL`-based | reverse | both session.md |
| Encrypted cookie values | survive (same HMAC-SHA1 prefix + crypt, same `APP_KEY`) | survive | go:src/cookie/cookie.go L70-99; rust cookie/mod.rs L193-216 |
| Set-Cookie value percent-encoding | not compared | not compared | cookie.go L101-130; mod.rs L102, L248 |
| CSRF token/headers/cookie names, 419 | same names; tokens lost with sessions | same | both csrf.md |
| Rate-limit cache key | same (`rate_limit:` + hex sha256[:16]) | same | go:src/rate/rate.go L229-232; rust rate_limit.rs L246-249 |
| Rate-limit bucket value | not compared; assume reset | same | |
| Rate-limit headers and "Too Many Attempts." | same | same | rate.go L120; rate_limit.rs L133 |
| Signed URLs (`expires`, `signature`, HMAC-SHA256) | survive (same fixture verified) | survive | go:src/urls/signed_test.go L13-16; rust routing/signed.rs L305-306 |
| HTTP client User-Agent | `Laravel-Go` becomes `Laravel-Rust/<v>` | reverse | go:src/httpclient/client.go L98; rust client service.rs L37 |
| HTTP client timeouts 30s / 10s connect | same | same | both http-client.md |

## NOT FOUND lists

NOT FOUND in Rust (present in Go):
- Route names: `.Name()`, name prefixes, `urls.Route` by name, `RouteIs` wildcard patterns, `route:list --name`, `route:list --method`.
- `.Where(..)` constraint helpers (`routing.Number`, `Alpha`, `UUID`, `ULID`, `In`, `Matches`).
- Startup check for ambiguous routes.
- `{{methodField}}` template helper.
- `r.OnFinish` (general after-response callbacks).
- `web.WrapMiddleware` for net/http middleware (Rust adapts tower layers instead).
- A `Size` validation rule.
- `TooManyAttemptsError.On(field, msg)`.
- `ExpectsJSON` semantics (true for every api route regardless of Accept).
- `web.Limits.Fields` counting JSON bodies and query strings (Rust documents the field limit for forms).
- Data argument on `route.View`.
- Request-based default for the session cookie `Secure` flag.

NOT FOUND in Go (present in Rust):
- Handler-identified routes: `route!`, `redirect!`, `Redirect::route(handler, ..)`.
- `resource!` options `.shallow()`, `.middleware_for(..)`, `.without_middleware_for::<T>(..)`.
- 415 Unsupported Media Type from the `Json<T>` extractor.
- Mandatory authorization on validated input (`anyone`/`authenticated`/`authorize(..)`).
- `File::delete_after_send()`.
- `Download::stream` / `Download::try_stream`.
- `rate_limit` nested `Result` (`??`) style; `Throttle::and(..)` composing limits on the middleware value.
- `errors.status::<T>(code)` to map an error type to a status in config.
- Health route answering 503 when boot failed.
- `request.route_as::<T>(..)` typed route param lookup returning 404.


---

# C. Data (database, queries, models, relationships, schema, migrations, factories, seeding, pagination, search, redis)

Headline answer to "can the ported app run against the existing production database unchanged?": **yes on PostgreSQL and MySQL/MariaDB**, provided migration names are kept identical and framework tables keep their default names. **On SQLite, mostly yes, but timestamp text format differs**, so rows written by the two frameworks sort and compare differently (section 6). Neither framework's framework-owned tables are compatible with a **PHP** Laravel database (timestamps instead of unix-int columns; section 5.3).

---

## 1. Connections and drivers

### 1.1 Configuration

| Concern | Go | Rust |
|---|---|---|
| Driver selection | `DATABASE_URL` scheme; driver package registered in bootstrap `Drivers: []db.Driver{postgres.Driver}` | Cargo features `database-postgres`, `database-mysql`, `database-sqlite`; URL scheme |
| Default connection name | `DB_CONNECTION` | `DB_CONNECTION` (via `Database::from_env(env)`) |
| Pool size | `DB_MAX_CONNECTIONS` (default 10) | `ConnectionConfig::new(url).max_connections(20)`; `acquire_timeout` default 30 s |
| Named connections | `cfg.Database.Connections map[string]config.Connection{URL, MaxConnections, TimePrecision, WriteURL, ReadHosts, Sticky}` | `database.add_connection("reporting", ConnectionConfig::new(url))` in `src/config/database.rs` `#[config::section]` |
| Time precision | `DB_TIME_PRECISION`, default microseconds (`go:src/config/database.go` L87) | `DB_TIME_PRECISION`, `.time_precision(0)` per connection |
| Session init SQL | `cfg.Database.Init` | `.initialize(sql)` |
| SQLite create-if-missing | file created if its directory exists: `DATABASE_URL=sqlite:storage/database.sqlite` | needs `?mode=rwc`: `sqlite://storage/app/database.sqlite?mode=rwc` |
| Replicas | `DB_READ_HOSTS`, `DB_WRITE_URL`, `DB_STICKY`; `db.Writer(r)`, `db.ReadFromWriter(r)`, `middleware.PreventStaleDatabaseReads{}` | `DB_READ_HOSTS`, `DB_WRITE_URL`, `DB_STICKY`; `Endpoint::hosts([...])`, `.read(..)`, `.sticky(true)`, `.use_write_connection()` |
| Runtime connections | `db.Open(db.Config{...}, postgres.Driver)` | `Inject<DatabaseManager>`: `add_connection`, `remove_connection`, `connect` |
| Scoped default | not found | `db::using_connection("tenant_42", async {..})` |

Evidence: `go:docs/database.md` (Configuration, Read and write connections), `rust:docs/database.md` (Configuration, Using multiple connections, Read and write connections).

The env var names for replicas are the same on both sides, so a deployment's env file carries over.

### 1.2 Session time zone and driver branching

Both store and read UTC. Go forces it per driver: Postgres session `timezone=UTC`, MySQL `loc=UTC` + `time_zone='+00:00'` + `parseTime`, SQLite `_timezone=UTC` (`go:src/db/` driver packages). Rust runs SQLx sessions in UTC and stores `laravel::time::Timestamp` as UTC (`rust:crate/laravel-rust-database-0.1.4/src/db/neutral/temporal.rs`).
Go `db.From(ctx).Dialect()` -> `db.Postgres`, `db.MySQL`, `db.MariaDB`, `db.SQLite`. Rust `connection.driver()` / `tx.driver()` -> `Driver::Postgres`, `MySql`, `MariaDb`, `Sqlite`. Evidence: `go:docs/migrations.md`, `rust:docs/database.md`.

---

## 2. Raw queries

### 2.1 Side by side

```go
users, err := db.Select[User](ctx, "SELECT * FROM users WHERE active = ? AND id IN (?)", true, db.In(ids))
user, err := db.SelectOne[User](ctx, "SELECT * FROM users WHERE id = ?", id) // *db.NotFoundError -> 404
res, err := db.Exec(ctx, "UPDATE users SET votes = votes + 1 WHERE id = ?", id) // sql.Result
_, err = db.Exec(ctx, "INSERT INTO users (name, email) VALUES ?", db.Rows(items, "name", "email"))
for u, err := range db.Cursor[User](ctx, "SELECT * FROM users") { ... }
```

```rust
let users = db::query!("SELECT * FROM users WHERE active = {active} AND id IN ({...ids})").select().await?;
let user = db::query!("SELECT * FROM users WHERE id = {id}").select_one().await?;   // Option
let n = db::query!("UPDATE users SET votes = votes + 1 WHERE id = {id}").update().await?; // count
db::query!("INSERT INTO users (name, email) VALUES {...users(name, email)}").insert().await?;
let total = db::query!("SELECT COUNT(*) FROM users").scalar::<i64>().await?;
```

| Concern | Go | Rust |
|---|---|---|
| Placeholders | `?` (rewritten to `$n` on Postgres) | `{var}` captures, `{...list}` spread, `{...rows(col, col)}` bulk |
| Typed rows | generic `T` struct, `db:"col"`, `db:"-"` | `#[derive(db::FromRow)]` + `select_as`/`select_one_as`, `#[db(rename = ..)]` |
| One row missing | `*db.NotFoundError` (404 via `db.IsNotFound`) | `Option`; `.or_abort(404)` |
| NULL into non-pointer/non-Option | error | decode error |
| Insert id | `InsertGetID` (builder) | `insert_returning_id()` (MySQL: no RETURNING, uses last insert id) |
| Streaming | `db.Cursor[T]` iterator | `.cursor()` / `cursor_as`, `.each(async \|row\| ..)` |
| Unprepared | `db.Unprepared` | `.unprepared()` |
| Multiple result sets | `db.SelectSets` | not found |

### 2.2 Value mapping

| Value | Go | Rust |
|---|---|---|
| JSON column | `db.JSON[T]{V: ..}`, `db.NewJSON`; API JSON encodes inner value | `#[derive(db::Json)]` / `#[db(json)]`; native JSON on PG/MySQL, text on SQLite |
| UUID | `uuid.UUID`, **bound as text on every driver** | `laravel::str::Uuid`, **native `uuid` on Postgres**, text elsewhere |
| ULID / IP | ULID string tag; `netip.Addr` as text | `Ulid`, `IpAddr` as text |
| Decimal | `numeric.Decimal` (JSON string, `go:src/numeric/numeric.go` L326) | decimal type serializes as JSON string |
| Date only | `date.Date` | `civil::Date` |
| Enum | string type | `#[derive(Enum)]` uses serde names |

UUID binding difference is harmless: same stored value in `uuid`, `char(36)` or `varchar` columns.

### 2.3 Errors

| Go | Rust |
|---|---|
| `db.IsNotFound(err)` | `Option::None` |
| `db.IsUniqueViolation(err)`; `db.FailureOf(err)` == `db.UniqueViolation`, `db.ForeignKeyViolation`, ... | `db::is_unique_violation(&e)`, `is_foreign_key_violation`, `is_check_violation`, `is_lost_connection` |

### 2.4 Transactions

| Concern | Go | Rust |
|---|---|---|
| Closure transaction | `db.Transaction(ctx, func(ctx context.Context) error {..})` | `db::transaction(async \|tx\| {..; Ok(())})` |
| With return value | `db.TransactionValue` | closure return value |
| Retry on deadlock | `db.TransactionWithAttempts` | `db::transaction_with_attempts(3, ..)` (closure must be `Clone`) |
| Nested | savepoint | savepoint |
| After commit | `db.AfterCommit` | `db::after_commit(async move \|\| ..)`; failure -> `AfterCommitError` |
| Escape the tx | `db.Outside` | `db::default_connection()?.outside_transaction()` |
| Manual | `db.From(ctx).Begin(ctx)` + `tx.Context(ctx)` | `db::begin()`, `.commit()`, `.rollback()`, drop = rollback; `transaction.scope(..)` to make untagged queries join |
| Concurrency inside tx | `db.Concurrent` | `task::spawn` queries fail inside a transaction |
| Ambient join | the tx rides on `ctx` | every query on the tx's connection inside the closure joins, even without `tx` |

Trap: Go's transaction is carried by `ctx`; a helper that receives the outer (non-tx) `ctx` runs outside the transaction. In Rust everything on that connection inside the closure joins implicitly, except spawned tasks (which error). Evidence: `go:docs/database.md` Transactions; `rust:docs/database.md` L~712-830.

---

## 3. Query builder

### 3.1 Side by side

```go
posts, err := db.Table("posts").
    WhereGt("votes", 100).
    WhereGroup(func(q *db.Query) *db.Query { return q.WhereEq("a", 1).OrWhereEq("b", 2) }).
    OrderByDesc("created_at").Limit(10).
    Get[Post](ctx)
n, err := db.Table("users").Count(ctx)
total, err := db.Table("orders").Sum[int64](ctx, "total") // 0 when empty
```

```rust
let posts = db::table("posts")
    .filter(col("votes").gt(100) & (col("a").eq(1) | col("b").eq(2)))
    .order_by(col("created_at").desc())
    .limit(10)
    .get().await?;
let n: u64 = db::table("users").count().await?;
let total = db::table("orders").sum("total").await?; // Option
```

### 3.2 Semantic traps

| Behaviour | Go | Rust |
|---|---|---|
| `LIKE` on Postgres | `Where(col, "like", v)` is case-sensitive; `WhereLike(col, pat, caseSensitive bool)` explicit | `like` compiles to `ILIKE` on Postgres (case-insensitive); `like_case_sensitive` for the other |
| OR precedence | `Where(a).OrWhere(b).Where(c)` = `a OR (b AND c)` (SQL precedence) | each `filter(..)` call is parenthesized and ANDed; build ORs with `\|` inside one expression |
| `Find(id)` miss | `*db.NotFoundError` (404) | `None` |
| `Sum` on empty | 0 | `None` |
| `Avg/Min/Max` | `*T` (nil when empty) | `Option` |
| `Count` type | int64 | `u64` |
| Empty NOT IN | n/a | `is_not_in([])` matches every row |
| `is_today` etc. | n/a | evaluated in UTC |
| Update/delete with joins/order/limit | errors | supported on model query update/delete |

Other renames: `WhereIn`->`is_in`, `WhereDistinctFrom`->`is_distinct_from`, `WhereRaw`/`SelectRaw`->`db::raw!`/`db::expr`, `WhereSub`/`SelectSub`->`db::sub`/`db::exists`, `When`->`when`/`when_some`, `InsertGetID`->`insert_get_id(values!{..}, "id")`, `InsertOrIgnore`->`insert_or_ignore`, `ChunkByID[T](ctx, 100, "id")`->`chunk_by_id::<T>(100, "id")`.

Evidence: `go:docs/queries.md`, `rust:docs/queries.md`.

---

## 4. Models

### 4.1 Definition

```go
type Post struct {
    ID        int64
    UserID    int64
    Title     string
    Meta      db.JSON[Meta]
    Secret    crypt.Encrypted `json:"-"`
    CreatedAt time.Time
    UpdatedAt time.Time
    User      *User     `model:"belongs_to" json:",omitzero"`
    Comments  []Comment `model:"has_many" json:",omitzero"`
}
func (Post) TableName() string { return "blog_posts" } // optional
```

```rust
#[model(table = "blog_posts")]
pub struct Post {
    #[key] pub id: i64,
    pub title: String,
    #[column("is_admin")] pub admin: bool,
    #[serde(skip)] pub secret: Encrypted<String>,
    pub created_at: Timestamp,
    pub updated_at: Timestamp,
    #[belongs_to] pub user: BelongsTo<User>,
    #[has_many] pub comments: HasMany<Comment>,
}
```

| Concern | Go | Rust |
|---|---|---|
| Table name | plural snake case, or `TableName()` | plural snake case, or `#[model(table = ..)]` |
| Column name | snake case, or `db:"col"` | snake case, or `#[column("..")]` |
| Primary key | `ID` | `#[key]` |
| UUID key | `uuid.UUID` gets v7; `db:",uuid"`/`db:",ulid"` on strings | `Uuid` gets v7, `Ulid` generated, `String` must be supplied |
| DB default on insert | `db:",default"` omits zero value | `#[default]` |
| Embedded value | `db:"refund,embed"` -> `refund_amount` | `#[embed]` / `#[embed(prefix = "refunded")]` + `db::Embed` |
| Connection | `db.Connection(r, ..)` at call site | `#[model(connection = ..)]` |
| Route key | `RouteKeyName()` | `#[model(route_key = ..)]` |
| Morph name | `MorphName()` | `#[model(morph = "..")]` |

### 4.2 Timestamps

Both auto-set `created_at`/`updated_at` on create and `updated_at` on update; both keep an explicit value. Both truncate to the connection time precision (default 6 digits) and store UTC. Schema `Timestamps()` creates **nullable** `created_at`/`updated_at` on both (`go:src/db/schema_blueprint.go` L415-419; `rust:docs/schema.md`).

### 4.3 Soft deletes

Only the schema column exists on both sides: Go `table.SoftDeletes()`, Rust `table.soft_deletes()` (nullable `deleted_at`). Neither has a model-level soft-delete trait, global scope, `withTrashed`, `restore` or `forceDelete`. A PHP app relying on `SoftDeletes` must add `WhereNull("deleted_at")` / `col("deleted_at").is_null()` by hand. (Grep of `go:docs/models.md`, `rust:docs/models.md` for `trashed`: no hits.)

### 4.4 Reads

| Go | Rust |
|---|---|
| `model.Query[Post]().WhereEq("user_id", id).Get(ctx)` (returns `[]`, never nil) | `Post::query().filter(Post::user_id.eq(id)).get().await?` |
| unknown column string panics | typed columns; unknown column is a compile error |
| clauses return new values (immutable) | builder by value |
| `model.Find[Post](ctx, id)` -> `*db.NotFoundError` (404) | `Post::find(id)` -> `Option`; `find_or_fail` -> 404 "No query results for model `Post` with the key `1`." |
| `First`, `Sole` (`MultipleRowsError`), `FindMany` | `first_where`, `first_or_fail`, `find_many` |
| `model.Keys`, `Pluck[T]`, `Value[T]` | `.keys()`, `pluck(Post::title)` |
| `Latest`/`Oldest`, `InOrderOf`, `OrderBySub` | `order_by`, `in_order_of` |
| `ChunkByID`, `LazyByID`, `Cursor` | `chunk_by_id`, cursor |
| `model.FromRoute` / `FromRouteBy` | route-bound model extractor with `route_key` |
| `model.Is(a, b)` | not found |
| model query `Select` allowed via builder | model queries cannot call `select` |

### 4.5 Writes and dirty tracking

```go
post, err := model.Create(ctx, models.Post{UserID: u.ID, Title: in.Title})
err = model.Update(ctx, &post, db.Values{"title": in.Title}) // only differing columns
err = model.Save(ctx, &post)                                  // all columns
err = model.Delete(ctx, &post)                                // NotFound if already gone
n, err := model.Destroy[Post](ctx, 1, 2, 3)
```

```rust
let post = create!(Post { user: &user, ..input }).await?;   // missing required column = compile error
update!(post { title: input.title }).await?;               // only changed columns
post.update_values(values! { "preferences->theme": "dark" }).await?;
post.delete().await?;                                      // consumes the model
Post::destroy([1, 2, 3]).await?;
```

| Behaviour | Go | Rust |
|---|---|---|
| Update with no change | no query, no hook, no event | nothing runs |
| Optional field in input | `validation.Sometimes` | `Sometimes<T>` |
| Write all columns | `model.Save` | not found (update! writes changed only) |
| Upsert | `Upsert(ctx, rows, []string{"sku"}, "name", "price")` | `upsert` on builder |
| First-or-create | `FirstOrCreate`, `UpdateOrCreate` (return created bool) | not found under these names in models.md |

### 4.6 Serialization and hidden fields

| Concern | Go | Rust |
|---|---|---|
| Hide a field | `json:"-"` | `#[serde(skip)]` |
| Secrets | `crypt.Encrypted` without `json:"-"` fails encoding at runtime | `PasswordHash`, `RememberToken`, `Encrypted<T>` without `#[serde(skip)]` fail to **compile** |
| Unloaded relation | `omitzero` on the field drops nil/empty | unloaded relationships skipped automatically |
| Key case | `json:"..."` tags (Go default: Field name, so add tags) | snake_case by default; `#[serde(rename_all = "camelCase")]` works |
| Timestamps | RFC 3339 Nano, `Z`, minimal fraction | jiff Display, `Z`, minimal fraction (e.g. `2005-08-07T23:19:49.123Z`) |
| Decimals | JSON string | JSON string |

Trap: a Go struct without `json` tags emits `"CreatedAt"`, `"UserID"`; a Rust model emits `"created_at"`, `"user_id"`. Port the Go tags verbatim into serde renames (or vice versa) to keep the API byte-compatible.

Evidence: `go:docs/models.md`, `rust:docs/models.md`.

---

## 5. Relationships

### 5.1 Declaration

| Kind | Go tag | Rust |
|---|---|---|
| belongs to | `model:"belongs_to"`, field `*User` | `#[belongs_to] BelongsTo<User>` or `BelongsTo<Option<User>>` |
| has many | `model:"has_many"`, `[]Comment` | `#[has_many] HasMany<Comment>` |
| has one | `model:"has_one"` | `HasOne<Option<T>>` |
| one of many | `model:"has_one,of_many=latest"` / `of_many=max:price` | `#[has_one(latest_of_many)]`, `#[has_one(of_many(Order::price, max))]` |
| many to many | `model:"belongs_to_many,table=..,parent_column=..,related_column=.."` | belongs-to-many attr (join table default alphabetical) |
| through | `model:"has_many_through,through=a.b"` | not verified |
| polymorphic | `model:"morph_to"`, `model:"morph_many,name=.."` | morph via `#[model(morph = "..")]` |

Join table default name is alphabetical singular (`post_tag`) on both. Morph type value defaults to the snake-case model name on both, so stored `*_type` strings are compatible.

### 5.2 Loading and ordering

```go
posts, err := model.Query[Post]().With("user", "comments.user").
    WithQuery("comments", func(q *model.Builder[Comment]) *model.Builder[Comment] { return q.Latest() }).
    WithCount("comments").OrderByCountDesc("comments").Get(ctx)
tags, err := model.Related[Tag](ctx, &post, "tags")
```

```rust
let posts = Post::query()
    .with((Post::user, Post::comments.with(Comment::user)))
    .order_by(Post::comments.count().desc())
    .get().await?;
let tags = post.tags().query().order_by(Tag::name).get().await?;
let users = User::query().has_where(User::posts, |q| q.filter(..)).get().await?;
```

| Behaviour | Go | Rust |
|---|---|---|
| Misspelled relation | runtime panic | compile error |
| Missing parent on eager load | `nil` pointer | `BelongsTo<User>` (non-Option) **errors**; use `BelongsTo<Option<User>>` |
| Default ORDER BY on eager loads | none | none |
| Constrained eager load | `WithQuery("posts", fn)` | `User::posts.query(\|q\| ..)` |

Order of eager-loaded children is undefined on both unless you order explicitly; do not rely on insertion order when comparing ported responses.

Evidence: `go:docs/model-relationships.md`, `go:src/model/load.go`; `rust:docs/model-relationships.md`, `rust:crate/laravel-rust-database-0.1.4/src/` relation module.

---

## 6. Column formats on the wire to the database

### 6.1 Schema type mapping (identical unless noted)

| Blueprint | Postgres | MySQL / MariaDB | SQLite |
|---|---|---|---|
| timestamp / dateTime | `timestamp(p) without time zone` | `datetime(p)` | `datetime` |
| boolean | `boolean` | `tinyint(1)` | `tinyint(1)` |
| json / jsonb | `json` / `jsonb` | `json` | `text` |
| uuid | `uuid` | `char(36)`; **MariaDB: Go `char(36)`, Rust native `uuid`** | `varchar` |
| ulid | `char(26)` | `char(26)` | `varchar` |
| string | `varchar(n)` | `varchar(n)` | `varchar` |
| decimal | `decimal(t, p)` | `decimal(t, p)` | `numeric` |
| enum | `varchar(255)` + check | `enum(...)` | `varchar` + check |
| increments / id | `serial` / `bigserial` | auto_increment | integer primary key |
| tinyText | **Go `varchar(255)`, Rust `text`** | `tinytext` | `text` |
| ipAddress | **Go `inet`, Rust `varchar(45)`** | `varchar(45)` | `varchar` |
| macAddress | **Go `macaddr`, Rust `varchar(17)`** | `varchar(17)` | `varchar` |
| vector | pgvector | Rust errors on MySQL | n/a |

Evidence: `go:src/db/schema_grammar.go` L555-760; `rust:crate/laravel-rust-database-0.1.4/src/db/schema/compile.rs` L766-910.

The DDL differences only matter for columns created **after** the port. Existing columns keep their types; both frameworks read and write `inet`/`macaddr`/`varchar` IP and MAC columns as text (Go binds `netip.Addr` as text; Rust binds `IpAddr` as text). A Go-created `inet` column read by Rust as `IpAddr` from text: not verified, test it.

### 6.2 Timestamp bytes per driver

| Driver | Go write | Rust write | Cross-read | Compare/sort mixed rows |
|---|---|---|---|---|
| Postgres | native `timestamp`, UTC, truncated to precision | same | yes | yes |
| MySQL/MariaDB | native `datetime(p)`, UTC session | same | yes | yes |
| SQLite | text `2006-01-02 15:04:05.999999999` (space, no zone, trailing zeros trimmed) | text `YYYY-MM-DDTHH:MM:SS[.fff\|.ffffff\|.fffffffff]+00:00` (`T`, offset, fraction in 3/6/9 groups) | yes, both parse both | **no** |

Evidence: Go `go:src/db/values.go` L97-107 (`bindTime`: `t.Truncate(d.precision)`; SQLite branch `t.UTC().Format("2006-01-02 15:04:05.999999999")`; comment says a zone suffix made equal times compare unequal), read layouts L262-280. Rust `rust:crate/laravel-rust-database-0.1.4/src/db/neutral/temporal.rs` L190-197 (Timestamp write), L182-188 (civil DateTime written with space, no zone), L248-330 (reads text with `T` or space and optional offset, INTEGER unix seconds, REAL julian day).

Consequences on SQLite after a cutover:

- `ORDER BY created_at` interleaves wrongly: at the same date, `'2026-12-02 ...'` (Go row) sorts before `'2026-12-02T...'` (Rust row) regardless of time, because `' '` (0x20) < `'T'` (0x54).
- `WHERE created_at > ?` with a Rust-bound value against Go-written rows (and vice versa) compares text, not time.
- Equality on a timestamp never matches across the two formats.
- Fix options: one-off `UPDATE t SET col = strftime(...)`-style rewrite into the new framework's format, or store civil `DateTime` in Rust (space format, no zone) for columns shared with Go-written history. Postgres/MySQL need nothing.

### 6.3 Other column formats

| Format | Go | Rust | Compatible |
|---|---|---|---|
| Boolean | bool -> native / `tinyint(1)` 0/1 | same | yes |
| JSON | `db.JSON[T]` marshals with encoding/json | serde_json | yes for values; object key order and float formatting may differ byte-wise (irrelevant to `json`/`jsonb` semantics, visible in SQLite `text` and MySQL string compare) |
| UUID | text everywhere | native on PG, text elsewhere | yes |
| ULID | text | text | yes |
| Decimal | `numeric.Decimal` | decimal type | yes |

---

## 7. Schema builder

```go
schema.Create(ctx, "posts", func(table *schema.Blueprint) {
    table.ID()
    table.ForeignID("user_id")
    table.String("title")
    table.Enum("status", "draft", "published")
    table.JSON("meta")
    table.Decimal("price", 8, 2)
    table.Timestamps()
    table.SoftDeletes()
    table.Index("user_id", "created_at")
    table.Foreign("order_number").References("orders", "number")
})
```

```rust
tx.schema().create("posts", |table| {
    table.id();
    table.foreign_id("user_id");
    table.string("title");
    table.enumeration("status", ["draft", "published"]);
    table.json("meta");
    table.decimal("price", 8, 2);
    table.timestamps();
    table.soft_deletes();
    table.index(["user_id", "created_at"]);
    table.foreign(["order_number"]).references("orders", ["number"]);
}).await?;
```

| Concern | Go | Rust |
|---|---|---|
| Column lists | variadic strings | arrays |
| Enum | `Enum(name, vals...)` | `enumeration(name, [..])` |
| Drop unique | `DropUnique("users_email_unique")` (index name only) | `drop_unique(["email"])` (columns or name) |
| Foreign by uuid | `Foreign("col").References(..)` | `foreign_uuid("team_uuid").references("teams").column("uuid")` |
| Change type with cast | `.Using("birthday::date")` (string) | `.using(db::raw!("birthday::date"))` |
| Raw default | `db.Raw("(current_date)")` | `db::raw!("current_date")` |
| Generated column | `StoredAs("price * quantity")` (string) | `stored_as(col("price") * col("quantity"))` |
| Online DDL lock | `.Lock(schema.LockNone)` | `.lock(Lock::None)` |
| FK checks off | `schema.WithoutForeignKeyConstraints(ctx, fn)` | `db::default_connection()?.schema().without_foreign_key_constraints(async \|_\| ..)` |
| Introspect | `schema.HasTable(ctx, t)`, `schema.HasColumn(ctx, t, c)` (`go:src/schema/schema.go` L90-101) | `tx.schema().has_table(t)`, `.has_column(t, c)` |
| Inspect SQL | not found | `to_sql()` |
| Vector extension | `schema.EnsureVectorExtension` | not found by this name |
| `ID()` | `BigIncrements("id")` unsigned | `id()` big increments |
| `ForeignID` | unsigned BigInteger | unsigned big integer |
| `Morphs(name)` | `{name}_type` string + `{name}_id` + index | `morphs` |
| Default time precision | connection precision (`go:src/db/schema_blueprint.go` L123-128) | connection precision |

Evidence: `go:docs/schema.md`, `rust:docs/schema.md`.

---

## 8. Migrations

### 8.1 Authoring and registration

```go
// database/migrations/2026_01_01_000000_create_posts_table.go
func createPostsTable(ctx context.Context) error {
    return schema.Create(ctx, "posts", func(table *schema.Blueprint) { ... })
}
// database/migrations/migrations.go
var All = []db.Migration{
    {Name: "0001_01_01_000001_create_cache_table", Run: cache.CreateTables},
    {Name: "2026_01_01_000000_create_posts_table", Run: createPostsTable},
    {Name: "2026_02_01_000000_backfill", Run: backfill, NoTransaction: true},
}
// bootstrap: Migrations: migrations.All, Schema: schema.Dumps
```

```rust
// database/migrations/2026_01_01_000000_create_posts_table.rs
pub async fn migrate(tx: &mut AnyTransaction<'_>) -> laravel::Result<()> { ... }
// non-transactional: take &AnyConnection instead
// bootstrap:
.with_migrations(laravel::db::migrations!("database/migrations"))
.with_schema(laravel::db::schema!("database/schema"))
// build.rs: println!("cargo::rerun-if-changed=database/migrations");
```

| Concern | Go | Rust |
|---|---|---|
| Name source | `Name` field (convention: filename sans `.go`) | filename sans `.rs` |
| Discovery | explicit slice | macro scans directory, **subdirectories not scanned** |
| Non-transactional | `NoTransaction: true` | signature takes `&AnyConnection` |
| Down / rollback | **none** (forward-only) | **none** (forward-only) |
| Commands | `migrate`, `migrate:status`, `migrate:fresh [--seed] [--seeder=]`, `--database`, `--force` | same set |
| Production prompt | `--force` needed when `APP_ENV` is production or unset | same |
| Concurrency lock | **yes**: PG advisory lock, MySQL named lock (needs >= 2 pool connections), SQLite write lock (`go:src/db/migrate.go` L78-81) | **no**: "does not acquire a distributed lock" (`rust:docs/migrations.md`) |
| Schema dump | `schema:dump [--prune] [--path] [--without-migration-data] [--schema-path] [--schema-only]` | same flags |
| Dump filename | `database/schema/<connection>-schema.sql`, default connection = `default-schema.sql` | named after the connection, e.g. `postgres-schema.sql` |

### 8.2 The `migrations` table (identical)

```sql
-- both sides
migrations (id increments, migration varchar, batch integer)
```

| | Go | Rust |
|---|---|---|
| Table name | const `migrationsTable = "migrations"` (`go:src/db/migrate.go` L71) | literal `migrations` (`rust:crate/laravel-rust-database-0.1.4/src/db/migrations.rs` L182-195) |
| Create | `Increments("id")`, `String("migration")`, `Integer("batch")` (L218-230) | same columns (L182-195) |
| Read | ran set by name | `SELECT migration, batch FROM migrations ORDER BY batch, migration` (L254) |
| Insert | `{"migration": name, "batch": batch}` (L182) | `INSERT INTO migrations (migration, batch) VALUES ...` (L303) |
| Order | pending by name | pending by name |
| Batch | max + 1 | max + 1 |

**History adoption:** Go -> Rust and Rust -> Go both work if every already-run migration exists in the new app under the **exact same name** (Rust filename stem == Go `Name`). A renamed migration re-runs and fails on `CREATE TABLE` of an existing table. Check `migrate:status` against the copied database before the first deploy.

Same applies to a PHP Laravel migrations table: column set matches PHP's `migrations(id, migration, batch)`, so a PHP history is adoptable as long as names match. PHP framework tables are a different matter (5.3 below).

Schema dumps: a dump made by one framework is a plain SQL file plus `migrations` rows; to reuse it, rename the file to the other framework's convention (`default-schema.sql` <-> `<connection>-schema.sql`).

---

## 9. Framework-owned tables

### 9.1 Registration

| Table set | Go migration helper | Rust macro |
|---|---|---|
| cache, cache_locks | `cache.CreateTables` (`go:src/cache/migration.go` L19) | `laravel::cache::tables!()` |
| jobs, failed_jobs, job_batches, job_batch_jobs | `queue.CreateTables` (`go:src/queue/migration.go` L20) | `laravel::queue::tables!()` |
| sessions | `session.CreateTable` (`go:src/session/migration.go` L19) | `laravel::session::table!()` |
| features | `feature.CreateTable` (`go:src/feature/migration.go` L19) | `laravel::feature::table!()` |
| workflow_runs, _steps, _waits, _resumes, _attributes | `workflow.CreateTables` (`go:src/workflow/migration.go` L14) | `laravel::workflow::tables!()` |

Rust macros: `rust:crate/laravel-rust-database-macros-0.1.4/src/tables.rs`.

### 9.2 Per-table verdict (Go <-> Rust, same database)

| Table | Columns (both) | Same DDL | Go -> Rust | Rust -> Go | Caveat |
|---|---|---|---|---|---|
| `migrations` | id, migration, batch | yes | yes | yes | names must match |
| `cache` | key string PK, value mediumText, expiration **timestamp** idx | yes | table yes | table yes | value payload is framework-serialized; flush cache at cutover |
| `cache_locks` | key PK, owner string, expiration timestamp idx | yes | yes | yes | let locks expire or clear |
| `jobs` | id, queue idx, payload longText, attempts int default 0, reserved_at timestamp null, available_at timestamp, created_at timestamp | yes | table yes | table yes | **payload format is framework-specific**: drain the queue before cutover |
| `failed_jobs` | id, job_id string(36) unique, connection, queue, payload longText, error longText, failed_at timestamp, idx(connection, queue, failed_at) | yes | rows readable | rows readable | retrying an old-framework payload fails; treat as archive |
| `job_batches` | id string(36) PK, name null, total_jobs, pending_jobs, failed_jobs, options longText, created_at, cancelled_at null, finished_at null | yes | yes | yes | finish batches before cutover |
| `job_batch_jobs` | batch_id(36), job_id(36), status(16), PK(batch_id, job_id) | yes | yes | yes | same |
| `sessions` | id string PK, user_id bigint null idx, ip_address string(45) null, user_agent text null, payload longText, last_activity **timestamp** idx | yes | table yes | table yes | payload and cookie encryption formats belong to section B; plan on logging everyone out |
| `features` | id, name, scope, value text, timestamps, unique(name, scope) | yes | yes | yes | `value` JSON encoding should match (bool/string); spot-check |
| `workflow_*` | identical | yes | yes | yes | in-flight runs reference handler names; drain first |
| password resets | **no table on either side**: tokens live in the cache under key `password_reset:web:<user id>` (`go:src/auth/passwords.go` L208, `rust:crate/laravel-rust-0.1.4/src/auth/passwords.rs` L290-291) | n/a | **no** | **no** | cache entry shape differs: Go `{"signature", "created"(int64)}` (L25-28), Rust `{"hash", "created"(ms u128)}` (L94-99); outstanding reset links die at cutover |

**Configured table names.** Go helpers read the configured names (`cfg.Cache.Table`, `LockTable`, `Queue.Connections["database"].Table`, `Failed.Table`, `Batches.Table`, `Batches.JobsTable`, `Session.Table`, `Features.Table`). Rust's table macros hard-code the default names, while Rust runtime config still lets you point at other names (`SESSION_TABLE`, `DB_FEATURE_TABLE`, cache `lock_table` default `cache_locks`). If a Go app renamed any framework table, the Rust app must either use the same runtime config **and** write its own migration (not the macro), or keep the defaults.

### 9.3 Not compatible with PHP Laravel

`cache.expiration`, `cache_locks.expiration`, `jobs.reserved_at/available_at/created_at`, `sessions.last_activity` are `timestamp` on both; PHP Laravel uses unix integers there. A PHP->Go/Rust port needs new framework tables.

---

## 10. Factories

```go
var User = factory.New(func(fake *factory.Faker) models.User {
    return models.User{Name: fake.Name(), Email: fake.Email(), Password: fake.Password()}
})
var Post = factory.New(func(fake *factory.Faker) models.Post { ... }).For("user", User)
users, err := User.Has("posts", 3, Post).CreateMany(ctx, 10)
```

```rust
#[factory(User)]
pub struct UserFactory;
impl UserFactory {
    fn definition(fake: &mut Faker) -> impl IntoCreate<User> { create!(User { name: fake.name(), .. }) }
}
let users = User::factory().count(10).has(User::posts, Post::factory().count(3)).create().await?;
let post = Post::factory().for_(Post::user, &user).create().await?;
```

| Behaviour | Go | Rust |
|---|---|---|
| Parent from factory | `For("user", User)` creates **one parent per model** | `for_(Post::user, User::factory())` creates **one shared parent** |
| Reuse existing | `Recycle` | `.recycle(&users)` |
| Children | `Has("posts", 3, Post)`, `HasOne`, `HasWith`, `Attach` | `.has(User::posts, Post::factory().count(3))` |
| Bulk insert | `InsertMany` | `.insert()` |
| No events | via `event.Muted(ctx)` | `.quietly()` |
| Sequence | `Sequence` | state closures |
| Callbacks | `AfterCreating` | not verified |
| Password | `fake.Password()` = bcrypt of "password" | not verified |
| In tests | `client.Create` / `CreateMany` / `Make` | `User::factory()..create()` |
| Override | struct literal in state | `create!(User::factory() { name: "Taylor" })` |

Evidence: `go:docs/factories.md`, `rust:docs/factories.md`.

---

## 11. Seeding

| Concern | Go | Rust |
|---|---|---|
| Declare | `var All = []laravel.Seeder{{Name: "users", Run: users}}` | `#[seeder(default, without_events)] pub async fn database() -> laravel::Result<()>` |
| `db:seed` with no args | runs **all** seeders in slice order | runs **only the default** seeder |
| Call another | `laravel.CallSeeder(ctx, "posts")` | call the function: `roles().await?` |
| Mute events | `WithoutEvents: true`, `event.Muted(ctx)` | `without_events` attr |
| Run-once per invocation | yes | yes (`rust:crate/laravel-rust-database-0.1.4/src/db/seeders.rs` L4) |
| Transaction | one transaction | one transaction (`seeders.rs` L176) |
| Production | `--force` | `--force` |

Trap: porting a Go seeder slice to Rust without a `default` seeder that calls the others means `db:seed` silently runs only one.

---

## 12. Pagination JSON

### 12.1 Shapes (identical key sets)

| Variant | Keys |
|---|---|
| Length-aware | current_page, data, first_page_url, from, last_page, last_page_url, links[{url,label,page,active}], next_page_url, path, per_page, prev_page_url, to, total |
| Simple | drops last_page, last_page_url, links, total; adds current_page_url |
| Cursor | data, path, per_page, next_cursor, next_page_url, prev_cursor, prev_page_url |

`from`/`to` are `null` on an empty page on both (Go `rangeOf`, Rust `range`). Gap (`...`) link entries have no `page` key on both.

Evidence: Go `go:src/pagination/pagination.go` L494-506 (length-aware), L649-658 (simple), `go:src/pagination/cursor.go` L269-275; Rust `rust:crate/laravel-rust-database-0.1.4/src/pagination/mod.rs` L555-610, `.../pagination/cursor.rs`. Note: the `"to": 30` in a Rust doc example is a doc slip, source computes the same as Go.

### 12.2 API

| Go | Rust |
|---|---|
| `query.Paginate(r, r.Page(15))` | `.paginate(15)` |
| `r.PageNamed("users", 15)` | `.page_name("users")` |
| explicit page | `.page(Some(n))`, `pagination::current_page()` |
| `pagination.New(items, total, page)` | `Paginator::new(items, total, 15, page)` |
| `PreviousPageURL()` returns `""` at the ends | URLs are `None` at the ends |
| cursor query without order pages by `id` | model cursor pagination defaults to primary key order |

### 12.3 Cursor token encoding

Both: URL-safe base64, no padding, of a JSON object with column values plus `_pointsToNextItems`. Value tagging differs:

| Value | Go | Rust |
|---|---|---|
| integer / string | plain JSON | plain JSON |
| timestamp | `{"time": "<RFC3339Nano>"}` | `{"timestamp": ..}` |
| bytes | `{"bytes": "<b64>"}` | not found |
| date / civil time / civil datetime | n/a | `{"date"}`, `{"time"}` (time of day), `{"datetime"}` |
| decimal / uuid / ulid | plain | `{"decimal"}`, `{"uuid"}`, `{"ulid"}` |

Trap: Go's `{"time": ..}` means an instant; Rust's `{"time": ..}` means a civil time of day. In-flight cursors over timestamp columns fail (or mis-decode) after cutover. Integer- and string-keyed cursors survive.

---

## 13. Search

| Concern | Go | Rust |
|---|---|---|
| Enable | register `Searchable: []any{models.Post{}}` | `search` Cargo feature; `#[model(searchable)]` + `impl Searchable for Post {}` |
| Field config | `search:"text,weight=3"`, `filterable`, `sortable`, `prefix`, `fulltext` | `#[search]`, `#[search(full_text \| prefix \| filterable \| sortable \| weight = 3)]` |
| Query | `search.Query[models.Post](terms).WhereEq(..).Get(r)`; `First` -> 404 | `Post::search(terms).filter(..)` |
| Index name | table name + prefix; override `SearchIndex()` | table name + prefix; `searchable(index = "..")` |
| Row filter | `SearchIndexed` | not verified |
| Builder | n/a | `db::search`, `similar_to` on query builder |

Shared env: `SEARCH_ENGINE` (`database`, `meilisearch`, `typesense`, `turbopuffer`, `discard`), `SEARCH_QUEUE`, `SEARCH_PREFIX`. Shared commands: `search:index`, `search:import`, `search:delete-index`.

Byte compatibility of documents in an external engine (field names, weight encoding) is not verified; run `search:delete-index` + `search:index` + `search:import` after cutover. The `database` engine uses the app tables directly.

Evidence: `go:docs/search.md`, `rust:docs/search.md`.

---

## 14. Redis

| Concern | Go | Rust |
|---|---|---|
| Client | go-redis | `redis` Cargo feature |
| Connections | `default`, `cache` | `default`, `cache` |
| Env | `REDIS_URL`, `REDIS_DB`, `REDIS_CACHE_DB` | same |
| Key prefix | none | none |
| Missing key | `redis.Nil` error | `redis::get` -> `Option` |
| Named connection | `redis.Connection(r, "reports")` (panics if unknown) | `redis::connection("reports")?` (Result) |
| Pipeline / tx | `Pipelined`, `TxPipelined` | `.pipeline(\|p\| ..)`, `.transaction(\|tx\| ..)` (returns tuple) |
| Scripts | `redis.NewScript(..).Run(..)` | `.eval(..).key(..)` |
| Pub/sub | `Publish`, `Subscribe` | `publish` serializes structs as JSON |
| Unix socket URL | `unix:///path` | `redis+unix:///path` |
| Connect timeout | 5 s | 1 s |
| Cluster | `Cluster: []string{..}` | `ConnectionConfig::cluster([..])` (no pub/sub or blocking commands) |

Raw keys/values the app writes itself are compatible (same DBs, no prefix). Values written by framework stores (cache entries, queue payloads, session blobs on redis drivers) belong to sections A/B; flush at cutover. `REDIS_URL` with `unix://` must be rewritten to `redis+unix://` for Rust.

Evidence: `go:docs/redis.md`, `rust:docs/redis.md`.

---

## Cheat-sheet rows

| Go | Rust |
|---|---|
| `db.Select[T](ctx, sql, args...)` | `db::query!("..{x}..").select_as::<T>().await?` |
| `db.SelectOne[T]` (404 on miss) | `.select_one()` (Option) + `.or_abort(404)` |
| `db.Exec(ctx, sql, args...)` | `.update()` / `.delete()` / `.statement()` |
| `db.Transaction(ctx, fn)` | `db::transaction(async \|tx\| ..)` |
| `model.Query[T]()` | `T::query()` |
| `model.Find[T](ctx, id)` | `T::find_or_fail(id)` |
| `model.Create(ctx, T{..})` | `create!(T { .. })` |
| `model.Update(ctx, &m, db.Values{..})` | `update!(m { .. })` |
| `model:"belongs_to"` `*User` | `#[belongs_to] BelongsTo<Option<User>>` |
| `model:"has_many"` `[]T` | `#[has_many] HasMany<T>` |
| `With("user", "comments.user")` | `.with((Post::user, Post::comments.with(Comment::user)))` |
| `schema.Create(ctx, "t", fn)` | `tx.schema().create("t", \|table\| ..)` |
| `db.Migration{Name, Run, NoTransaction}` | file `NAME.rs` with `migrate(tx)` / `migrate(&AnyConnection)` |
| `factory.New(fn)` | `#[factory(T)] struct TFactory` |
| `.For("user", User)` | `.for_(Post::user, ..)` |
| `[]laravel.Seeder{..}` | `#[seeder(default)] async fn` |
| `query.Paginate(r, r.Page(15))` | `.paginate(15)` |
| `redis.Default(r).Incr(r, k)` | `redis::incr(k, 1)` |

## Compatibility rows

| Item | Go->Rust | Rust->Go | Evidence |
|---|---|---|---|
| `migrations` table | yes if names identical | yes if names identical | `go:src/db/migrate.go` L71, L182, L218-230; `rust:crate/laravel-rust-database-0.1.4/src/db/migrations.rs` L182-195, L254, L303 |
| Concurrent `migrate` on deploy | lost: Rust takes no lock | gains Go's lock | `go:src/db/migrate.go` L78-81; `rust:docs/migrations.md` |
| Schema dump file | rename `default-schema.sql` -> `<conn>-schema.sql` | reverse | `go:docs/migrations.md`; `rust:docs/migrations.md` |
| cache / cache_locks tables | yes (flush entries) | yes (flush entries) | `go:src/cache/migration.go` L19; `rust:crate/laravel-rust-database-macros-0.1.4/src/tables.rs` |
| jobs / failed_jobs / batches | tables yes; drain queue first | same | `go:src/queue/migration.go` L20; `tables.rs` |
| sessions table | table yes; sessions invalidated | same | `go:src/session/migration.go` L19; `tables.rs` |
| features table | yes | yes | `go:src/feature/migration.go` L19; `tables.rs` |
| workflow tables | yes; drain runs | yes; drain runs | `go:src/workflow/migration.go` L14; `tables.rs` |
| Custom framework table names | Rust macros hard-code defaults; hand-write migration | Go reads config | Go helpers' cfg reads; `tables.rs` |
| Password reset links | broken (cache entry `signature` vs `hash`) | broken | `go:src/auth/passwords.go` L25-28, L208; `rust:crate/laravel-rust-0.1.4/src/auth/passwords.rs` L94-99, L290-291 |
| Timestamps Postgres/MySQL | yes | yes | `go:src/db/values.go` L97-107; `temporal.rs` |
| Timestamps SQLite | readable; ordering/compare break on mixed rows | same | `go:src/db/values.go` L97-107, L262-280; `temporal.rs` L182-197, L248-330 |
| Time precision | same default (6) | same | `go:src/config/database.go` L87; `rust:docs/database.md` |
| Booleans | yes | yes | `schema_grammar.go`; `compile.rs` |
| JSON columns | yes | yes | `go:docs/database.md`; `rust:docs/database.md` |
| UUID columns | yes (text vs native bind, same value) | yes | `go:docs/database.md`; `rust:docs/database.md` |
| New Postgres `ipAddress`/`macAddress`/`tinyText` columns | DDL differs (`varchar` vs `inet`/`macaddr`) | reverse | `schema_grammar.go` L555-760; `compile.rs` L766-910 |
| New MariaDB uuid column | Rust creates native `uuid` | Go creates `char(36)` | same |
| Morph `*_type` values | yes (snake-case default) | yes | `go:docs/model-relationships.md`; `rust:docs/model-relationships.md` |
| Pagination JSON | identical key sets | identical | `pagination.go` L494-506, L649-658, `cursor.go` L269-275; `rust: pagination/mod.rs` L555-610 |
| Cursor tokens (int/string keys) | yes | yes | `cursor.go`; `cursor.rs` |
| Cursor tokens (timestamp keys) | no (`time` vs `timestamp` tag) | no | `cursor.go`; `cursor.rs` |
| API JSON key case | Go untagged fields are PascalCase; Rust snake_case | add tags/renames | `go:docs/models.md`; `rust:docs/models.md` |
| Timestamps in API JSON | same RFC 3339 `Z` minimal fraction | same | `RFC3339Nano`; jiff Display |
| Decimals in API JSON | string both | string both | `go:src/numeric/numeric.go` L326 |
| External search index | re-index | re-index | not verified |
| Redis keys (app-owned) | yes | yes | `go:docs/redis.md`; `rust:docs/redis.md` |
| Redis unix URL | `unix://` -> `redis+unix://` | reverse | same |

## NOT FOUND lists

NOT FOUND in Rust (present in Go):
- Migration lock (advisory / named / write lock) during `migrate`.
- Configurable framework table names in the table macros (Go helpers honor `cfg.*.Table`).
- `db.SelectSets` (multiple result sets).
- `db.Concurrent` inside a transaction (Rust: spawned queries fail).
- `model.Save` (write all columns), `FirstOrCreate`, `UpdateOrCreate`, `Replicate`, `Refresh`/`Fresh`, `Increment`/`Decrement` on models, `model.Is`.
- Model lifecycle hook methods (`Creating`, `Updating`, `Deleting`).
- `Sole` with `MultipleRowsError`.
- Cursor value tag `{"bytes": ..}`.
- `schema.EnsureVectorExtension`; Postgres `inet`/`macaddr` column types.
- Subdirectory scanning of `database/migrations/`.

NOT FOUND in Go (present in Rust):
- `db::using_connection` (scoped default connection) and `DatabaseManager::add_connection/remove_connection/connect` at runtime.
- `.unprepared()` aside, `scalar::<T>()` shortcut; `insert_returning_id`, `*_returning_as`.
- `db::union`, `insert_using`, `for_page`, `alias`, `db::any`/`db::all`, `is_today`, `similar_to`.
- Update/delete with `order_by`/`limit` on model queries (Go errors).
- `to_sql()` schema inspection; `foreign_uuid(..).references(..).column(..)`.
- Compile-time checks: missing required column in `create!`, unknown relation, secrets not `#[serde(skip)]`.
- Factory `.quietly()`; seeder `default` selection (Go runs all).
- Cursor value tags for `date`, civil `time`, `datetime`, `decimal`, `uuid`, `ulid`.
- `db::is_check_violation`, `db::is_lost_connection` as named helpers.

NOT FOUND on either side:
- Model-level soft deletes (`withTrashed`, `restore`, `forceDelete`, global scope); only the `deleted_at` schema column.
- Down migrations / `migrate:rollback` / `migrate:reset` / `migrate:refresh`.
- A `password_reset_tokens` table (both keep reset tokens in the cache).
- Default ORDER BY on eager-loaded relations.


---

# D. Auth, IO and async: authentication, authorization, passwords, verification, social login, hashing, encryption, mail, notifications, Slack, SMS, filesystem, cache, queues, events, scheduling, tasks, broadcasting, websockets, workflows, feature flags

Both doc trees have the same file per topic (`authentication.md` ... `feature-flags.md`). Most prose is shared; the code and the wire details are not.

---

## 0. Cutover verdict (same APP_KEY, same database)

| Item | Survives Go->Rust? | Survives Rust->Go? | Why (short) |
|---|---|---|---|
| Logged-in sessions (cookie or database driver) | NO | NO | Session payload shape differs; auth key/ID type differ (section 1.3) |
| Remember-me cookie `remember_web` | NO (for integer IDs) | NO | Same cookie crypto, same JSON keys, but Go writes `"id":"42"` (string), Rust writes `"id":42` (typed `U::Id`) |
| API tokens you store yourself (e.g. SHA-256 in `users.api_token`) | YES | YES | Neither framework owns a token format; both docs use hex SHA-256 of the bearer token |
| Password hashes (`users.password`) | YES | YES | Both bcrypt, both write `$2y$`, both accept `$2y$/$2b$/$2a$`, same 72-byte limit, `BCRYPT_ROUNDS` default 12 |
| Encrypted columns / `crypt` payloads | YES (strings) / YES if JSON shape matches (structs) | same | Byte-identical payload format (base64 JSON `{iv,value,mac,tag}`, HMAC-SHA256 hex MAC, same ciphers, same `APP_PREVIOUS_KEYS`) |
| Cached values (`cache` table / Redis) | YES if prefix + JSON shape match | same | Same tables/columns, same `<slug>_cache_` prefix rule, JSON values on both; struct field names and time formats must match |
| Password-reset links already emailed | NO | NO | Same cache key `password_reset:web:<id>`, different JSON field (`signature` vs `hash`) |
| Email-verification links already emailed | likely YES | likely YES | Same `{id}/{hash}` (sha1 hex of email) + signed URL HMAC-SHA256 over raw APP_KEY string; route path must be kept |
| In-flight user jobs (`jobs` table / Redis / SQS) | ONLY with explicit, matching job names and field names | same | Envelope is the same (version 1, same keys, same tables, same Redis keys). Default job names and default field names differ |
| In-flight framework jobs (queued mail, SMS, Slack, broadcast, notification, workflow advance) | NO | NO | Go names `laravel.mail.deliver`; Rust names `laravel.mail.deliver.v1` etc.; data shapes differ |
| In-flight queued listeners | NO (by default) | NO | Go queues a separate job type; Rust queues the event itself under the listener's path |
| Workflow runs in progress | tables YES; resuming NOT verified | same | Identical 5 tables and step kinds; workflow names default differently; advance job name differs |
| Feature flag values (`features` table) | YES with the same flag names | YES | Same table, same scope keys `User|42`, `__laravel_global`, `__laravel_null` |
| Schedule overlap locks | NO (brief overlap risk) | NO | Same `framework/schedule-<sha256>` prefix, different hash inputs |
| Stored files (local / s3 disks) | YES | YES | Same disk roots `storage/app/private`, `storage/app/public` |

Plan: expect every user to be logged out once (sessions + remember cookies), drain queues before switching (or name every job/listener explicitly on both sides), and set `CACHE_PREFIX` explicitly.

---

## 1. Authentication

### 1.1 User type and guard registration

Go (`models/user.go`, `bootstrap/app.go`):
```go
type User struct {
	ID              int64      `json:"id"`
	Email           string     `json:"email"`
	EmailVerifiedAt *time.Time `json:"email_verified_at"`
	Password        string     `json:"-"`
	RememberToken   *string    `json:"-"`
}
// fields read BY NAME: ID, Password, RememberToken
Middleware: func(m *laravel.Middleware, cfg *config.Config) {
	m.Web.Append(auth.Session[models.User]{})            // after StartSession
	// m.Web.Append(auth.Session[models.User]{Username: "username"})
},
```
Rust (`src/models/user.rs`, `src/app.rs`):
```rust
#[model]
#[derive(Authenticatable)]          // reads id, password, remember_token
pub struct User {
    pub id: i64,
    pub email: String,
    pub email_verified_at: Option<Timestamp>,
    #[serde(skip)] pub password: PasswordHash,                 // not Serialize: must skip
    #[serde(skip)] pub remember_token: Option<RememberToken>,
}
Application::configure().with_auth(|auth, _| { auth.session::<model::Users<User>>(); })
// username column: #[auth(username)] on the field
```
Evidence: `go:docs/authentication.md` L39-109, `rust:docs/authentication.md` L39-99.

- Go hides secrets with `json:"-"`; Rust forces it at compile time (`PasswordHash`, `RememberToken`, `Encrypted<T>` do not implement `Serialize`).
- Custom user lookup: Go embeds `auth.ModelUsers[User]` and overrides `Find` / `FindForLogin`, registered with `Users: []laravel.UserProvider{laravel.Users[models.User](models.Users{})}` (`go:docs/authentication.md` L116-153). Rust implements the provider for `auth.session::<P>()`; the docs suggest middleware for suspended accounts instead (`rust:docs/authentication.md` L101).
- Auth pages: Go uses route names `login`, `dashboard`/`home`, `password.reset`, `verification.notice`, `verification.verify` (`go:docs/authentication.md` L158-174). Rust uses attributes `#[laravel::auth::page(login|home|reset_password|verification_notice|verify_email)]` on handlers (`rust:docs/authentication.md` L108-127).

### 1.2 Login, logout, current user

| Go | Rust |
|---|---|
| `auth.Attempt(r, email, pw, remember) error` | `auth.attempt(&email, &pw).remember(b).await?` (returns the user) |
| `auth.Validate[models.User](r, email, pw) (*User, error)` (nil = bad creds) | `auth.validate(&email, &pw).await? -> Option<User>` |
| `auth.Login(r, &user, remember)` | `auth.login(&user).remember(true).await?` |
| `auth.Logout(r)` | `auth.logout().await?` |
| `auth.UpdatePassword(r, pw)` (hashes, logs out other devices) | `auth.update_password(&pw).await?` |
| `auth.CheckPassword(r, pw) bool`, rule `auth.CurrentPassword` | `#[validate(current_password)]` |
| `r.User[models.User]()` (nil for guest) | extractor `Authenticated<User>` (derefs to `User`) |
| `auth.User[models.User](ctx)` | `auth.user().await? -> Option<User>`; `request.user().await?` with type annotation |
| `auth.Check(ctx) bool`, `auth.ID(ctx) string` (`""` for guest) | `auth.check().await?`, `auth.id().await? -> Option<Id>`, `request.authenticated().await?` |
| `auth.RedirectIntendedRoute("dashboard")`, `auth.RedirectIntended("/dashboard")` | `Redirect::intended(dashboard::show, ())` |
| middleware `auth.Authenticate{}`, `auth.RedirectIfAuthenticated{}` | `Authenticate`, `RedirectIfAuthenticated` |
| `auth.ErrUnauthenticated` ("Unauthenticated.") | `Unauthenticated` error ("Unauthenticated.") |

Evidence: `go:src/auth/guard.go` L521-572, `go:src/auth/auth.go` L69-113, `go:src/auth/middleware.go` L127-136, `rust:docs/authentication.md` L135-345, `rust:crate/laravel-rust-http-0.1.4/src/auth/middleware.rs` L47.

Semantic notes:
- Go loads the session user before the handler (DB error fails the request in middleware; `r.User` cannot fail). Rust loads lazily and caches per request, so `auth.user().await?` is fallible.
- Wrong credentials: both return a validation error "These credentials do not match our records." on the username field, `422` for JSON (`go:src/auth/guard.go` L35, `rust:docs/authentication.md` L165).
- Both rehash on login when `BCRYPT_ROUNDS` changed.
- No logged-in user in jobs/commands: Go has `auth.WithUser(ctx, &user)` so `auth.User`/`auth.Authorize` work in a job (`go:src/auth/auth.go` L177). Rust has no equivalent; call the policy on the model (`user.can(...)`, `user.authorize(...)`).

### 1.3 Session and remember-cookie wire format (why sessions do NOT survive)

| Piece | Go | Rust |
|---|---|---|
| User in session | two dot keys: `_auth.web.id` (string) and `_auth.web.fingerprint` -> `{"_auth":{"web":{"id":"42","fingerprint":"<hex>"}}}` | one key `_auth.web` = `Stored{id: U::Id, fingerprint}` -> `{"_auth":{"web":{"id":42,"fingerprint":"<hex>"}}}` |
| Session store payload | `{"token","data":{...},"flash_new","flash_old","previous_url"}` | flat Laravel attributes `{"_token", "_flash":{"new","old"}, "_previous":{"url"}, ...}` |
| Cookie driver value | `{"id","session":{...payload...},"expires"}` | `{"id","data":{...attributes...},"expires"}` |
| `remember_web` cookie plaintext | `{"id":"42","token":"..","fingerprint":".."}` | `{"id":42,"token":"..","fingerprint":".."}` |
| Fingerprint | hex HMAC-SHA256(current raw key, password hash) | same (`hmac::sign(key, [hash])`) |
| Cookie encryption | `crypt` payload of `hex(HMAC-SHA1(key, name+"v2"))+"|"+value` | same |
| Session ID | 40 alphanumerics | 40 alphanumerics |
| Intended URL key | `url.intended` | `url.intended` |

Evidence: `go:src/session/session.go` L56-67, `go:src/middleware/session.go` L126-130, `go:src/auth/guard.go` L28-35, L148-153, L405-411, L431-439, L465-495, `go:src/cookie/cookie.go` L68-98; `rust:crate/laravel-rust-http-0.1.4/src/auth/mod.rs` L159, L259, L609; `.../auth/guard.rs` L30, L216-230, L647-725, L836-842; `.../session/mod.rs` L116, L321, L516; `.../session/middleware.rs` L51-57, L268-287; `.../cookie/mod.rs` L194-215; `rust:crate/laravel-rust-core-0.1.4/src/crypt/hmac.rs`.

Result: the encrypted cookies decrypt on both sides (same crypto), but the decoded session is unreadable (shape) and the remember cookie fails `serde`/`json.Unmarshal` on the `id` type, so the user is treated as a guest and the cookie is forgotten. Nothing breaks; everyone logs in again. A `String` `Id` in Rust would match Go's remember cookie, but the session payload still would not.

### 1.4 Stateless auth (API tokens) and optional auth on public routes

Go:
```go
func User(r *web.Request) (*models.User, error) {
	token := r.BearerToken()
	if token == "" { return nil, nil }
	sum := sha256.Sum256([]byte(token))
	user, err := model.Query[models.User]().Where("api_token", "=", hex.EncodeToString(sum[:])).First(r)
	return auth.Found(&user, err)           // not-found -> nil, nil
}
route.Middleware(auth.Via(apitokens.User)).Get("/me", users.Me)
```
Rust:
```rust
#[singleton]
pub struct ApiTokens;
impl RequestGuard for ApiTokens {
    type User = User;
    async fn user(&self, request: &Request) -> laravel::Result<Option<User>> {
        let Some(token) = request.bearer_token() else { return Ok(None) };
        User::first_where(User::api_token.eq(hex::encode(Sha256::digest(token)))).await
    }
}
route.middleware(Authenticate::via::<ApiTokens>()).group(|route| { route.get("/me", users::me); });
```
Evidence: `go:docs/authentication.md` L621-670, `go:src/auth/middleware.go` L80-118, `rust:docs/authentication.md` L475-527.

- Both guards are required-only: nil/`None` -> `401` (JSON) or login redirect. Neither has an "optional" mode.
- Optional auth (public route that still sees the viewer): both real ports wrote their own middleware. Go port stores the user under its own context key (`go:port/api/auth.go` L18-63, `ResolveUser`); `auth.WithUser(ctx, &user)` is the framework hook if you want `auth.User`/`auth.Can` to work. Rust port inserts `CurrentUser(user)` into `request.extensions_mut()` and reads it with `request.extension::<CurrentUser>()` (`rust:port/src/http/auth.rs` L40-70).
- Go needs `crypto/sha256` + `encoding/hex` (stdlib); Rust needs `cargo add sha2 hex`.
- Login/logout/update_password on session-less routes: Go returns an error ("needs a session"), Rust a server error.

### 1.5 Testing auth

| Go | Rust |
|---|---|
| `client.ActingAs(&user).Get("/dashboard")` | `app.get("/dashboard").acting_as(&user).await` |
| client keeps cookies automatically | `.with_cookies_from(&response)` |
| factory user password is `password` | `create!(User::factory() { password: "password" })` |
| (n/a) | `assert_authenticated()`, `assert_authenticated_as(&user)`, `assert_guest()` |

Evidence: `go:docs/authentication.md` L673-717, `rust:docs/authentication.md` L530-583.

---

## 2. Authorization

Go: an ability is a function `func(user *U) error` returned by a constructor; Rust: a `#[policy]` impl with methods.

Go (`policies/posts.go`):
```go
func UpdatePost(post *models.Post) auth.Ability[models.User] {
	return func(user *models.User) error {
		if user.ID != post.UserID { return auth.Deny("You do not own this post.") }
		return nil
	}
}
func ViewPost(post *models.Post) auth.GuestAbility[models.User] { // user may be nil
	return func(user *models.User) error { return auth.Allow(post.Published || user != nil && user.ID == post.UserID) }
}
if err := auth.Authorize(r, policies.UpdatePost(&post)); err != nil { return web.Fail(err) }
canDelete, err := auth.Can(r, policies.DeletePost(&post))
```
Rust (`src/policies/post.rs`):
```rust
#[policy]
impl PostPolicy {
    fn before(user: &User, ability: &str) -> Option<bool> { user.is_admin.then_some(true) }
    pub fn update(user: &User, post: &Post) -> Access {
        if user.id == post.user_id { Access::allow() } else { Access::deny("You do not own this post.") }
    }
    pub fn view(user: Option<&User>, post: &Post) -> bool { post.published || user.is_some_and(|u| u.id == post.user_id) }
}
user.authorize(PostPolicy::update, &post).await?;
let can_delete = user.can(PostPolicy::delete, &post).await?;
```

| Go | Rust |
|---|---|
| `auth.Allow(bool)` | return `bool`, or `Access::allow()` |
| `auth.Deny("msg")` | `Access::deny("msg")` |
| `auth.DenyAsNotFound()` | `Access::deny_as_not_found()` |
| `auth.DenyWithStatus(401)` | `Access::deny_with_status(401)` |
| `auth.Ability[U]` / `auth.GuestAbility[U]` (nil user) | method taking `&User` / `Option<&User>` |
| admin bypass: wrap abilities (`orAdmin(...)`) | `fn before(user, ability) -> Option<bool>` hook |
| DB-querying ability: constructor takes `ctx`, returns `error` | `pub async fn ... -> laravel::Result<Access>` |
| extra args: constructor args `policies.MovePost(&post, &cat)` | tuple `user.authorize(PostPolicy::move_to, (&post, &cat))` |
| no record: `policies.CreatePost()` | `user.authorize(PostPolicy::create, ())` |
| `auth.Authorize(ctx, ability)`, `auth.Can(ctx, ability)` | `user.authorize/can`, `auth.authorize`, `request.authorize/can` |
| `auth.Allows(&user, ability)`, `auth.AuthorizeFor(&user, ability)`, or call `ability(&user)` | `user.can(..)`, `team.authorize(..)` (`impl Authorizable for Team {}`) |
| form `func (UpdatePost) Authorize(r) error` | `#[validate(authorize(PostPolicy::update, route("post")))]` |
| view `{{if can (updatePost .Post)}}` | pass `can` data into Jinja: `{% if can.update %}` |

Evidence: `go:src/auth/policy.go` L76-142, `go:docs/authorization.md` L33-490, `rust:docs/authorization.md` L32-520, `rust:crate/laravel-rust-http-0.1.4/src/auth/policy.rs` L10.

- Default denial on both: `403` "This action is unauthorized." (`go:src/auth/policy.go` L76, `rust:.../auth/policy.rs` L10). JSON body key `message` on both (test examples assert `message`).
- Guest hitting a non-guest ability: Go returns unauthenticated; Rust `Option<&User>` must be declared to allow guests.

---

## 3. Passwords (reset links) and email verification

| Go | Rust |
|---|---|
| `auth.SendResetLink[models.User](r, email)` | `passwords.send_reset_link(&email).await?` (extractor `Passwords<User>`) |
| `auth.SendResetLinkWith(r, email, func(ctx, user, link) error { return mail.To(user).Queue(ctx, ..) })` | `passwords.send_reset_link_with(&email, async \|user, token\| { .. })` |
| `auth.ValidateResetToken[models.User](r, email, token)` | `passwords.validate(&email, &token).await?` |
| `auth.ResetPassword[models.User](r, email, token, pw) (*User, error)` | `passwords.reset(&email, &token, &pw).await? -> User` |
| `auth.SendVerificationLink(r, &user)` | `verification.send_link(&user).await?` (extractor `EmailVerification<User>`) |
| `auth.VerifyEmail[models.User](r)` | `verification.verify().await?` |
| `auth.ErrInvalidVerificationLink` (403) | `InvalidVerificationLink` / `InvalidSignature` (403) |
| `auth.RequireVerifiedEmail{}` | `RequireVerifiedEmail` |
| `user.EmailVerifiedAt != nil` | `#[derive(MustVerifyEmail)]`, `user.has_verified_email()` |
| test: `emails.Queued[auth.ResetPasswordEmail]()` | `mail::fake()` ... |

Evidence: `go:docs/passwords.md`, `go:docs/verification.md`, `rust:docs/passwords.md`, `rust:docs/verification.md`.

Wire:
- Reset token cache entry: same key `password_reset:web:<id>`, same signed value `token + "\n" + email`, same HMAC-SHA256 hex, 60-minute lifetime, 60-second resend window. Field names differ: Go `{"signature","created"}`, Rust `{"hash","created"}`. Outstanding reset links break across the switch. (`go:src/auth/passwords.go` L23-27, L94, L200-208; `rust:crate/laravel-rust-0.1.4/src/auth/passwords.rs` L26-29, L93-100, L207, L291, L323)
- Verification link: `{id}` + `{hash}` = hex SHA-1 of the email on both, 60-minute temporary signed route (`go:src/auth/verification.go` L34, L167; `rust:.../auth/verification.rs` L152-157, L230). Signed URLs: both HMAC-SHA256 hex keyed with the raw `APP_KEY` string (`go:src/urls/signed.go` L130, L203-208; `rust:crate/laravel-rust-http-0.1.4/src/routing/signed.rs` L132-140, L235-238). Keep the same route path (Go docs use `/email/verify/{id}/{hash}`, Rust docs `/verify-email/{id}/{hash}`); links already sent only work if the path matches. Not tested end to end.

## 4. Social login

| Go | Rust |
|---|---|
| `social.Redirect(r, social.Provider(r.PathValue("provider")))` | `social::redirect(provider)` with `Params(provider): Params<Provider>` |
| `social.User(r, provider) (*social.Profile, error)` | `social::user(provider).await? -> social::User` |
| `social.ErrInvalidState` (403), `*social.ProviderError` (502) | `Error::InvalidState` (403), `Error::Provider` (502) |
| `client.FakeSocial(..)` | `social::fake()` |
| `Provider *social.Provider` field | `provider: Option<Provider>` |

Same env (`GOOGLE_CLIENT_ID`, `..._REDIRECT_URI`, `GITHUB_URL`), same migration (`password` nullable, `provider`, `provider_id`, unique pair), same stored provider strings `google`/`github`/`microsoft` (`go:src/auth/social/social.go` L56, `rust:.../auth/social/mod.rs` L84-92). OAuth state lives in the session, so a login started before the switch fails with invalid state.

---

## 5. Hashing

| Go | Rust |
|---|---|
| `hash.Make(ctx, pw) (string, error)` | `hash::make(&pw).await? -> PasswordHash` (runs on `spawn_blocking`) |
| `hash.Check(pw, hashed) bool` (no ctx) | `hash::check(&pw, &hash).await -> bool` |
| `hash.NeedsRehash(ctx, hashed)` | `hash::needs_rehash(&hash)` |
| `hasher.CheckLogin(pw, hashed)` (`""` = no user) | `hash::check_login(&pw, Option<&PasswordHash>)` |
| rule `hash.Password` on a `string` field | field type `laravel::hash::Password` + `#[validate(password)]` |
| `hash.ErrTooLong` (422, "The password may not be longer than 72 bytes.") | same message, `MAX_PASSWORD_BYTES = 72` |
| `hash.Hasher{Rounds: n}`, `MinRounds`/`MaxRounds` | `valid_rounds(n)` 4..=31 |

Evidence: `go:src/hash/hash.go` L22-24, L42-59, L106-205; `rust:crate/laravel-rust-core-0.1.4/src/hash/mod.rs` L13-33, L58-162, L173, L185.

- Both write `$2y$` (Go rewrites Go's `$2a$`), both verify `$2y$/$2b$/$2a$`, both treat a non-`$2y$` hash as needing rehash. `BCRYPT_ROUNDS=12` default on both.
- Rust `create!(User { password: &form.password })` hashes for you; Go must call `hash.Make` before `model.Create`.

## 6. Encryption

| Go | Rust |
|---|---|
| `crypt.EncryptString(ctx, s) (string, error)` | `crypt::encrypt_string(s)?` |
| `crypt.DecryptString(ctx, p)` | `crypt::decrypt_string(&p)?` |
| `crypt.Encrypt(ctx, v)` / `crypt.Decrypt[T](ctx, p)` (JSON) | `crypt::encrypt(v)?` / `crypt::decrypt::<T>(&p)?` (JSON) |
| `crypt.New(key, crypt.AES256CBC, prev...)` | `Encrypter::new(key, Cipher::Aes256Cbc)?` |
| `crypt.GenerateKey(cipher)` | `Encrypter::generate_key(cipher)` |
| `crypt.ErrInvalidPayload / ErrInvalidMAC / ErrDecrypt / ErrMissingKey` | `DecryptError::InvalidPayload / InvalidMac / Failed`, `KeyError::Missing` |
| column `*crypt.Encrypted[string]` + `json:"-"` | `Option<Encrypted<String>>` + `#[serde(skip)]` |
| `crypt.NewEncrypted(v)`, `.Value`, `.UsesPreviousKey()` | deref to value, `into_inner()`, `uses_previous_key()` |

Wire (identical): base64(JSON `{"iv","value","mac","tag"}`), CBC tag `""` + MAC = hex HMAC-SHA256(key, iv_b64 + value_b64); GCM 12-byte IV, 16-byte tag, mac `""`; key `base64:` prefix accepted; `APP_CIPHER` default `aes-256-cbc`; `APP_PREVIOUS_KEYS` comma list tried in order. Evidence: `go:src/crypt/crypt.go` L53-69, L179-194, L334-458; `rust:crate/laravel-rust-core-0.1.4/src/crypt/mod.rs` L106-160, L327-464, L572-585; `rust:crate/laravel-rust-core-0.1.4/src/config/app.rs` L37-40; `go:src/config/config.go` L290-291.

Traps:
- `Encrypt(value)` / `Encrypted[T]` for non-strings encrypts JSON. Go JSON uses Go field names unless tagged (`OrderID`), Rust uses serde names (`order_id`). Match them or decryption "succeeds" and then fails to decode (`go:src/crypt/encrypted.go` Decrypt error "the value decrypted, but it isn't the JSON of a ...").
- Go `Encrypted` errors on `MarshalJSON` at runtime; Rust refuses at compile time.
- Rust `Encrypted` loading outside an app context panics; Go needs the connection's encrypter (any ctx with the app).

---

## 7. Mail, notifications, Slack, SMS

### 7.1 Mail

| Go | Rust |
|---|---|
| mailable: struct with `Build() mail.Message` | `#[derive(Mailable)] #[mail(subject = "..", view = "..")]` or `impl Mailable { fn build(&self) -> laravel::Result<Message> }` |
| `mail.To(user).Send(ctx, m)` | `mail::to(&user).send(m).await?` |
| `mail.To(user).Queue(ctx, m)` | `mail::to(&user).queue(m).await?` |
| `mail.Queue(ctx, m)` (recipient inside `Build`) | `mail::queue(m).await?` (`#[mail(to)]` field) |
| `mail.Use("ses")` | `mail::mailer("ses")` |
| `.CC(..).BCC(..)`, `.OnConnection(..).OnQueue(..).Delay(..)` | `.cc(..).bcc(..)`, `.on_connection(..).on_queue(..).delay(..)` |
| `mail.Addr("a@b", "Name")`, `func (u User) MailAddress() mail.Address` | `("a@b", "Name")`, `impl From<&User> for Address` |
| `mail.AttachData(b, name)`, `AttachFile`, `AttachURL` | `#[mail(attach)]` field |
| `mail.Render(r, m)` | `mail::render(m)` |
| (none) | `send_background(m)?` |

Evidence: `go:docs/mail.md`, `rust:docs/mail.md`. Queued mail in Go is rendered first and stored encrypted (`go:src/mail/queue.go` doc on `Queue`).

### 7.2 Notifications

Go: `func (n InvoicePaid) Messages(user *models.User) (notification.Messages, error)` returning `{Mail: ..., Channels: []any{sms.Text{..}, slack.Message{..}}}`. Rust: `#[notification] impl InvoicePaid { fn mail(&self, user: &User) -> impl Mailable; fn sms(..) -> String; fn slack(..) -> laravel::Result<Message> }`.
Routing: Go methods `MailAddress()`, `SMSNumber() string`, `SlackRoute() slack.Route`; Rust traits `ReceivesMail::mail_address -> Option<Address>`, `ReceivesSms::sms_number -> Option<PhoneNumber>`, `ReceivesSlack::slack_route -> Option<Route>`. Sending: `notification::to(&user).queue(n).await?` / `.send(n)`. Evidence: `go:docs/notifications.md` L28-236, `rust:docs/notifications.md` L27-216.

### 7.3 Slack and SMS

| Go | Rust |
|---|---|
| `slack.Message{Text: slack.Markdownf(..), Blocks: []slack.Block{slack.Section{..}, slack.Actions{..}}}` | `Message::new(..).section(Section::new(..).field(..)).actions([Button::link(..)])` |
| `slack.Route{Channel: id}`, `{Webhook: url}`, `{Channel, Token}` | `Route::channel(id)` ... |
| `slack.Mention`, `slack.Link`, `slack.Date` | `slack::mention`, `slack::link`, `slack::date`, `slack::markdown!` |
| `slack.AuthorizeURL(r, state, scopes...)`, `slack.Install(r, code)` | `slack::authorize_url(..)`, `slack::install(&code).await?` |
| interactive actions (job `laravel.slack.action`) | `#[slack::action(name = "refund", queue = "slack", tries = 3)]` |
| `sms.To(n).Send(ctx, text)`, `.From(..)`, `sms.Use("alerts")` | `sms::to(n).send(text).await?`, `Message::new(..).from(..)`, `.sender("alerts")` |
| `sms.Normalize(phone)` | `PhoneNumber::new(..)` |

Evidence: `go:docs/slack.md`, `go:docs/sms.md`, `rust:docs/slack.md`, `rust:docs/sms.md`. Same env (`SLACK_CLIENT_ID`, `SMS_SENDER`, `SMS_FROM`).

### 7.4 Framework job names (queued mail/notification/SMS/broadcast)

| Purpose | Go job name | Rust job name |
|---|---|---|
| queued mail | `laravel.mail.deliver` (`go:src/mailers.go` L68) | `laravel.mail.deliver.v1` |
| queued notification | `laravel.notification.deliver` (`go:src/notifications.go` L30) | per channel: channel `NAME` (`rust:crate/laravel-rust-notifications-0.1.4/src/notification.rs` L228, L396) |
| SMS | `laravel.sms.deliver` (`go:src/texts.go` L30) | `laravel.sms.deliver.v1` (`.../sms/pending.rs` L285) |
| Slack | `laravel.slack.action` | `laravel.slack.deliver.v1` |
| broadcast | `laravel.broadcast.deliver` (`go:src/broadcasting.go` L75) | `laravel.broadcast.deliver.v1` (`rust:crate/laravel-rust-events-0.1.4/src/broadcast.rs` L223) |
| workflow advance | `laravel.workflow.advance` (`go:src/workflow/advance.go` L370) | `laravel.workflow.advance.v1` |
| search sync | `laravel.search.sync` | `laravel.search.sync` |

Rust names found with `grep -rho '"laravel\.[a-z_.0-9]*"'` over the rust crates. Drain these queues before switching.

---

## 8. Filesystem

| Go | Rust |
|---|---|
| `storage.Put(r, path, []byte)` | `storage::put(path, contents).await?` |
| `storage.Use("s3").Put(..)` | `storage::disk("s3")?.put(..)` |
| `storage.Get(r, p) ([]byte, error)` | `storage::get(p).await?` |
| `storage.JSON[T](r, p)` | `storage::json::<T>(p).await?` |
| `storage.GetWithLimit(ctx, p, n)`, `storage.ReadStream(ctx, p)` | `storage::get_with_limit(p, n)`, `storage::read_stream(p)` |
| `storage.Exists(r, p)` | `storage::exists(p).await?` |
| `storage.Use("public").URL(r, p)`, `storage.TemporaryURL(r, p, d)` | same names on disk / module |
| `web.DiskDownload(storage.From(r), p, name)` | handler returning a download |
| `cfg.Filesystems.Disks["x"] = config.LocalDisk{Root: ..}` | `filesystems.add_disk("x", LocalDisk::new(..))` |
| invalid path -> error matching `fs.ErrInvalid` | `storage::InvalidPath` |

Same disks and roots (`local` = `storage/app/private`, `public` = `storage/app/public`), same `FILESYSTEM_DISK`/`AWS_*` env. Evidence: `go:docs/filesystem.md` L37-38, L205; `rust:docs/filesystem.md` L36-37, L201. Local temporary URLs are signed URLs (section 3), so links minted just before the switch should keep working if the route path matches (not tested).

---

## 9. Cache

| Go | Rust |
|---|---|
| `cache.Get[T](ctx, k) (T, bool, error)` | `cache::get::<T>(k).await? -> Option<T>` |
| `cache.Put(ctx, k, v, ttl)` | `cache::put(k, v, ttl).await?` |
| `cache.Add`, `cache.Has`, `cache.Pull[T]`, `cache.Many[T]`, `cache.PutMany`, `cache.Touch` | `cache::add/has/pull/many/put_many/touch` |
| `cache.Remember(ctx, k, ttl, func(ctx) (T, error))` | `cache::remember(k, ttl, async \|\| ..)` |
| `cache.Flexible(ctx, k, fresh, stale, fn)` | `cache::flexible(k, fresh, stale, async \|\| ..)` |
| `cache.Increment(ctx, k, by) (int64, bool, error)` (negative to decrement) | `cache::increment(k, by) -> Option<i64>`, `cache::decrement` |
| `cache.IncrementOrAdd(ctx, k, by, ttl)` | `cache::increment_or_add(k, by, ttl)` |
| `cache.Forget`, `cache.Flush`, `cache.Memo(r)` | `cache::forget`, `cache::flush`, `cache::memo()?` |
| `cache.Named(ctx, "database")` | `cache::store("database")?` |
| `cache.Lock(ctx, name, ttl)`, `cache.RestoreLock(ctx, name, owner)` | `cache::lock(name, ttl)?`, `cache::restore_lock(name, &owner)?` |
| migration `cache.CreateTables` | `laravel::cache::tables!()` |

Evidence: `go:src/cache/context.go` L32-205, `go:docs/cache.md`, `rust:docs/cache.md`.

Wire:
- Prefix: `CACHE_PREFIX`, else `slug(APP_NAME) + "_cache_"` on both (`go:src/config/config.go` L316, L428-442; `rust:crate/laravel-rust-core-0.1.4/src/config/cache.rs` L78-81, L451-453). Go's slug is its own (ASCII letters/digits joined by `_`); Rust uses `slug_with("_")` (`.../config/app.rs` L160-164). Set `CACHE_PREFIX` explicitly so the two cannot diverge.
- Values: JSON on both (`go:src/cache/cache.go` L1, L514, L538; `rust:crate/laravel-rust-cache-0.1.4/src/cache/repository.rs` L689, L711).
- Database store: tables `cache` (`key`,`value`,`expiration` timestamp) and `cache_locks` (`key`,`owner`,`expiration`) on both (`go:src/cache/database.go` L13-19, L89, L181; `rust:crate/laravel-rust-0.1.4/src/cache/database.rs` L93-99, L149-170).
- Flexible metadata key `laravel:flexible:created:<key>` (Unix ms) on both (`go:src/cache/cache.go` L466; `rust:.../repository.rs` L896).
- Typed values: Go `time.Time` encodes RFC 3339; Rust `Timestamp` serde format; Go struct fields without `json` tags encode as `PascalCase`. Same key with a different shape is a cache miss in Go (`ok=false` or error) and a decode error in Rust. `cache::get` of a `None` vs Go zero value: Go returns `(zero, false, nil)` on miss.

---

## 10. Queues and jobs

### 10.1 Defining and dispatching

Go (`jobs/process_podcast.go`):
```go
type ProcessPodcast struct {
	Podcast models.Podcast `json:"podcast" queue:"model"`
}
func (ProcessPodcast) JobName() string { return "podcasts.process" }
func (ProcessPodcast) JobOptions() queue.Options { return queue.Options{Queue: "podcasts", Tries: 3} }
func (j ProcessPodcast) Handle(ctx context.Context) error { /* ... */ return nil }
// jobs.All = []any{ProcessPodcast{}}   (registration is required)
id, err := queue.Dispatch(r, jobs.ProcessPodcast{Podcast: podcast})
_, err = queue.OnConnection("redis").OnQueue("podcasts").Delay(10*time.Minute).Dispatch(r, job)
```
Rust (`src/jobs/process_podcast.rs`):
```rust
#[derive(Queueable)]
pub struct ProcessPodcast { pub podcast: Podcast }
#[job(name = "podcasts.process", queue = "podcasts", tries = 3)]
impl ProcessPodcast {
    async fn handle(self) -> laravel::Result<()> { Ok(()) }
}   // discovered automatically
let id = ProcessPodcast { podcast }.dispatch().await?;
ProcessPodcast { podcast }.dispatch().on_connection("redis").on_queue("podcasts").delay(10.minutes()).await?;
```

| Go | Rust |
|---|---|
| `queue.Dispatch(ctx, job) (queue.JobID, error)` | `job.dispatch().await? -> JobId` |
| `queue.DelayUntil(t)` | `.delay(timestamp)` |
| sync: `QUEUE_CONNECTION=sync` | `job.dispatch_sync().await?` |
| bulk | `queue::bulk(jobs).on_queue(..).await?` |
| `queue:"model"` tag; `*M` / `[]M` | plain model field; `Option<M>` / `Vec<M>` |
| `queue.Options{FailWhenMissingModels: true}` | `#[job(fail_when_missing_models)]` |
| `queue.Options{RetryFor, MaxErrors, DebounceFor, MaxWait}` | `#[job(retry_for = .., max_errors = .., debounce_for = .., max_wait = ..)]` |
| `queue.AttemptOf(ctx).ID()` | `attempt.id()` (`&Attempt` arg) |
| services: `services.From(ctx)` | `Inject<T>`, `Section<T>` args to `handle` |
| new field from old jobs: zero value | needs `#[serde(default)]`, rename needs `#[serde(alias = "..")]` |
| `queue.CreateTables(ctx)` | `laravel::queue::tables!()` |

Evidence: `go:docs/queues.md` L244-470, `rust:docs/queues.md` L319-545.

### 10.2 Can a job queued by Go be run by Rust? (payload compatibility)

Envelope, same on both: `{"version":1,"id","job","data","dispatched_at" (Unix seconds),"debounce_id"?,"chain"?,"batch"?,"group"?,"deduplication_id"?,"trace"?,"context"?,"hidden_context"?}`. Rust adds optional `display_name`. Evidence: `go:src/queue/payload.go` L16-36, `go:src/queue/job.go` L142; `rust:crate/laravel-rust-queue-0.1.4/src/queue/payload.rs` L20-56, L139-145 (rejects `version != 1`).

Storage, same on both: `jobs` (`id, queue, payload, attempts, reserved_at, available_at, created_at`), `failed_jobs`, `job_batches`, `job_batch_jobs` (`go:src/queue/migration.go` L33-80, `rust:docs/queues.md` L108-188); Redis keys `queues:{name}`, `:delayed`, `:reserved`, `:payloads`, `:attempts`, `:notify` (`go:src/queue/redisqueue/redisqueue.go` L12-17, L345; `rust:crate/laravel-rust-queue-0.1.4/src/queue/redis.rs` L8-13).

Model fields: both store only the key in place of the model (`go:src/queue/models.go` L58-158; `rust:.../queue/queueable.rs` L354-361).

What differs, and must be pinned for a job to cross:
1. `job` name. Go default `app/jobs.ProcessPodcast` (`go:src/queue/job.go` L229-230, L356-360); Rust default module path `app::jobs::ProcessPodcast` (`rust:docs/queues.md` L417-428). Give every job the same explicit name: Go `JobName()`, Rust `#[job(name = "..")]`.
2. `data` field names. Go default is the Go field name (`PodcastID`), Rust serde default is `podcast_id`. Add `json:"podcast_id"` tags in Go or `#[serde(rename = "PodcastID")]` in Rust.
3. Value encodings inside `data`: Go `time.Time` vs Rust `Timestamp`, Go `time.Duration` (int nanoseconds) vs Rust spans, nil slices (`encoding/json/v2` writes `[]`).
4. `context` / `hidden_context`: produced by different log-context systems; an unknown shape fails the job in Go ("the context of the job .. couldn't be read", `go:src/queue/payload.go` restore).
5. Framework jobs never cross (section 7.4). Queued listeners never cross by default (section 11).

Answer: yes for plain user jobs whose name and fields are pinned identically and whose payload has no `context`; otherwise drain the queue first.

---

## 11. Events and listeners

Go:
```go
type OrderPlaced struct { OrderID int64; Email string; Total int64 }
func SendReceipt(ctx context.Context, e events.OrderPlaced) error { ... }
var All = []laravel.Listener{laravel.Listen(SendReceipt), laravel.ListenQueued(QueueReceipt)}
err := event.Dispatch(ctx, events.OrderPlaced{...})
laravel.Background(ctx, func(ctx context.Context) error { return event.Dispatch(ctx, placed) })
// queued: QueueReceipt(e) builds a job SendReceipt{...} with Handle; stored under "app/listeners.SendReceipt"
```
Rust:
```rust
#[derive(Event, Queueable)]
pub struct OrderPlaced { pub order_id: i64, pub email: String, pub total: i64 }
#[listener]                 // discovered: app.events().discover(env!("CARGO_CRATE_NAME"))
pub async fn send_receipt(event: Event<OrderPlaced>) -> laravel::Result<()> { Ok(()) }
#[listener(queued, queue = "emails", tries = 3, backoff = 1.minutes())]
pub async fn send_receipt_later(event: Event<OrderPlaced>) -> laravel::Result<()> { Ok(()) }
OrderPlaced { .. }.dispatch().await?;
OrderPlaced { .. }.dispatch_background()?;
```
Evidence: `go:docs/events.md` L211-324, `rust:docs/events.md`, `rust:crate/laravel-rust-events-0.1.4/src/event/queued.rs` L30-45.

- Listener by interface (Go `func(ctx, e Auditable) error`) has no Rust equivalent shown; listen per event type.
- Queued listener data: Go stores the job you build from the event; Rust stores the event (must be `Queueable`) under the listener's path or `name = ".."`. `ShouldQueue()` -> `fn should_queue(event: &E) -> bool`.
- Both defer dispatch inside a DB transaction until commit.

## 12. Scheduling

| Go | Rust |
|---|---|
| `func Schedule(ctx, s *schedule.Schedule)` | `#[schedule::tasks] fn schedule(schedule: &mut Schedule, config: &Config)` |
| `s.Call("name", fn).Daily()` (name required) | `schedule.call(fn).daily()` (name from fn) |
| `s.Command("emails:send --force").DailyAt("08:00")` | `schedule.command("emails:send --force").daily_at("08:00")` |
| `s.Command("backup:run --disk", arg)` | `.command("backup:run --disk").args([arg])` |
| `s.Exec("node", "scripts/report.js")` | `schedule.exec("node").args(["scripts/report.js"])` |
| `s.Shell("..")`, `s.Job(job).OnQueue(..)` | `schedule.shell(..)`, `schedule.job(job).on_queue(..)` |
| `.WeeklyOn(time.Monday, "08:00")` | `.weekly_on(Weekday::Monday, "08:00")` |
| `.Skip(func(ctx) (bool, error))` | `.skip(async \|\| bool)`, `.when(async \|\| ..)` |
| `.WithoutOverlapping()`, `.OnOneRunner()`, `s.UseCache(cache.Named(ctx, "database"))` | `.without_overlapping()`, `.on_one_runner()` (Go name), `schedule.use_cache("database")` |
| `.Before(fn)`, `.OnSuccess(func(ctx, schedule.Result) error)` | hooks (see docs) |

All times in UTC on both. Interrupt key `laravel:schedule-interrupt` on both. Overlap lock `framework/schedule-<sha256>` on both, but hashed from different fields (`go:src/schedule/task.go` L326-342 vs `rust:crate/laravel-rust-schedule-0.1.4/src/schedule/task.rs` L555-571), so a lock held by a Go run does not block the Rust run during the switch.

## 13. Concurrency and tasks

| Go (`task`) | Rust (`laravel::task`) |
|---|---|
| `task.Run(r, f1, f2)` (each writes its own result) | `task::try_join!(a, b)?` |
| `task.Both(r, f1, f2) (A, B, error)` | `task::try_join!` |
| `task.First(r, ..)` | `task::select! { .. }` |
| `task.Map(..)`, `task.Each(r, items, 5, fn)` | `task::map(items, 5, async \|x\| ..)` |
| `task.Timeout(r, 3*time.Second, fn)`, `*task.TimeoutError` | `task::timeout(3.seconds(), fut).await??` |
| `task.Sleep(ctx, d)` | `task::sleep(d).await` |
| `task.Go(r, fn)` future, `task.NewGroup(r)` | `task::spawn(async { .. })` |
| `laravel.Background(ctx, fn)` | `task::background(async move { .. })` |
| (none) | `task::spawn_blocking(..)` |
| ticks: `laravel.Options{Ticks: []laravel.Tick{{.., When: func(host laravel.Host) bool}}}` | `.with_ticks(\|ticks, _\| ..)` |
| test: `client.Tick("name")` | `app.tick("name").await?` |

Evidence: `go:docs/tasks.md`, `rust:docs/tasks.md`. Go panics in task funcs become `500` errors; Rust tasks propagate context and span.

## 14. Broadcasting and websockets

Go:
```go
type OrderShipped struct {
	OrderID        int64  `json:"order_id"`
	TrackingNumber string `json:"tracking_number"`
	InternalNote   string `json:"-"`
}
func (e OrderShipped) BroadcastOn() []broadcast.Channel {
	return []broadcast.Channel{broadcast.Private(fmt.Sprintf("orders.%d", e.OrderID))}
}
// optional: BroadcastWith() any, BroadcastAs() string, BroadcastWhen() bool
func Channels(channel *routing.Channels) { channel.Private("orders.{order}", order) }
```
Rust:
```rust
#[derive(Event)]
#[event(broadcast(private = "orders.{order_id}"))]
pub struct OrderShipped { pub order_id: i64, pub tracking_number: String, #[event(skip)] pub internal_note: String }
// or impl Broadcast { broadcast_on, broadcast_with, broadcast_when }; name = "order.shipped"
pub fn routes(channel: &mut Channels) { channel.private("orders.{order}", order); }
async fn order(order: Order, user: Authenticated<User>) -> bool { order.user_id == user.id }
```
Evidence: `go:docs/broadcasting.md` L166-207, `rust:docs/broadcasting.md` L117-194.

- Both: default event name = type name (`OrderShipped`), channel auth at `POST /broadcasting/auth`, Pusher protocol, same Echo frontend code (`useEcho`), same `REVERB_*` env. Rust needs Cargo features `reverb` (and `redis`/`sqs` for those drivers).
- Payload keys: Go untagged fields broadcast as `OrderID`; Rust as `order_id` (rename with `#[event(rename = "..")]`). The frontend reads these keys, so pin them.
- Presence member: Go returns `(bool, error)` / member data; Rust returns `Option<Member>` via `Member::new(id_string, json!(..))`.
- Reverb server config: Go `config.NewReverbApp(id, key, secret)` appended to `cfg.Reverb.Apps`; Rust `App::new(..)` pushed onto `reverb.apps` in a `#[config::section]` (`go:docs/websockets.md`, `rust:docs/websockets.md`).

## 15. Workflows

| Go | Rust |
|---|---|
| struct with `Handle(run *workflow.Run) error` (or `(T, error)`) | `#[derive(Queueable)]` + `#[workflow] impl { async fn handle(self, run: &Run) -> laravel::Result<..> }` |
| `run.Do("name", fn)`, `run.Step("name", fn) (T, error)` | `run.step("name", fut).await?` |
| `run.Sleep(3 * 24 * time.Hour)` | `run.sleep(3.days()).await?` |
| register `Workflows: workflows.All` | discovered |
| `WorkflowName() string` | `#[workflow(name = "orders.checkout")]` |
| `workflow.CreateTables(ctx)` | `laravel::workflow::tables!()` |
| `app.WorkflowStore("dynamodb", ..)` | store trait (see docs) |

Tables identical (`workflow_runs`, `workflow_steps`, `workflow_waits`, `workflow_resumes`, `workflow_attributes`, same columns and indexes) and step kinds `step`/`sleep`/`wait` identical (`go:src/workflow/migration.go` L15-91, `go:src/workflow/store.go` L273-277; `rust:docs/workflows.md` migration, `rust:crate/laravel-rust-workflow-0.1.4/src/workflow/store.rs` L287-301). Default workflow name differs (`app/workflows.Checkout` vs module path; `go:docs/workflows.md` L241, `rust:docs/workflows.md` L213), and the advance job name differs (section 7.4). Resuming a Go run from Rust is not verified; finish or cancel runs before the switch unless you test it.

## 16. Feature flags

Go:
```go
var NewAPI = feature.Define("new_api", func(ctx context.Context, user *models.User) (bool, error) {
	return user.IsStaff || lottery.Odds(1, 100).Draw(ctx), nil
})
// laravel.Options{Features: features.All}
active, err := feature.For(user).Active(r, features.NewAPI)
color, err := feature.For(user).Value(r, features.PurchaseButton)
func (u *User) FeatureScope() string { return feature.KeyOf("User", u.ID) }
```
Rust:
```rust
#[flag]                                   // name = fn name "new_api"
pub fn new_api(user: &User) -> bool { user.is_staff || Lottery::odds(1, 100).draw() }
if user.features().active(features::new_api).await? { .. }
let color = user.features().value(features::purchase_button).await?;   // Option<T>
impl HasFeatures for Team { fn feature_key(&self) -> ScopeKey { ScopeKey::new("Team", self.id) } }
```
Evidence: `go:docs/feature-flags.md` L93-201, `rust:docs/feature-flags.md`.

- Stored names: Go stores the `Define` string; Rust the fn name or `#[flag(name = "..")]`. Keep names identical.
- Table `features` (`id, name, scope, value, timestamps`, unique `name+scope`) both; scope keys `Kind|id` (`go:src/feature/feature.go` L49-51; `rust:crate/laravel-rust-feature-0.1.4/src/feature/mod.rs` L587-588), global `__laravel_global` (`feature.go` L66-67; `mod.rs` L548), guest `__laravel_null` (`feature.go` L72). Rust's default model scope uses the short type name (`mod.rs` L552).
- Rust flag fns are sync or async and take only the scope (plus injected args); Go takes `ctx`.
- Rich values: Go string type `ButtonColor` with `""` for "none"; Rust `Option<enum>` with `#[serde(rename_all = "kebab-case")]`. Stored JSON must match to share values.

---

## Cheat-sheet rows

| Go | Rust |
|---|---|
| `m.Web.Append(auth.Session[models.User]{})` | `.with_auth(\|auth, _\| { auth.session::<model::Users<User>>(); })` |
| `auth.Session[User]{Username: "username"}` | `#[auth(username)]` on the field |
| `route.Get(..).Name("login")` | `#[laravel::auth::page(login)]` |
| `auth.Attempt(r, e, p, remember)` | `auth.attempt(&e, &p).remember(b).await?` |
| `auth.Login(r, &u, false)` | `auth.login(&u).await?` |
| `auth.Logout(r)` | `auth.logout().await?` |
| `r.User[models.User]()` | `user: Authenticated<User>` |
| `auth.User[models.User](ctx)` | `auth.user().await?` |
| `auth.Via(guardFn)` | `Authenticate::via::<G>()` with `impl RequestGuard for G` |
| `auth.Found(&u, err)` | `User::first_where(..).await` (returns `Option`) |
| `auth.WithUser(ctx, &u)` | (none; use `u.can(..)`) |
| `auth.Authorize(r, policies.UpdatePost(&p))` | `user.authorize(PostPolicy::update, &p).await?` |
| `auth.Can(r, ability)` | `user.can(Policy::m, &x).await?` |
| `auth.Deny("msg")` | `Access::deny("msg")` |
| `auth.SendResetLink[User](r, email)` | `passwords.send_reset_link(&email).await?` |
| `auth.ResetPassword[User](r, e, t, p)` | `passwords.reset(&e, &t, &p).await?` |
| `auth.VerifyEmail[User](r)` | `verification.verify().await?` |
| `social.User(r, provider)` | `social::user(provider).await?` |
| `hash.Make(r, pw)` | `hash::make(&pw).await?` |
| `hash.Check(pw, h)` | `hash::check(&pw, &h).await` |
| `crypt.EncryptString(r, s)` | `crypt::encrypt_string(s)?` |
| `crypt.Decrypt[T](r, p)` | `crypt::decrypt::<T>(&p)?` |
| `*crypt.Encrypted[string]` `json:"-"` | `Option<Encrypted<String>>` `#[serde(skip)]` |
| `mail.To(u).Queue(r, m)` | `mail::to(&u).queue(m).await?` |
| `mail.Use("ses")` | `mail::mailer("ses")` |
| `notification.Messages{Mail: .., Channels: ..}` | `#[notification] impl { fn mail(..); fn sms(..); fn slack(..) }` |
| `sms.To(n).Send(ctx, text)` | `sms::to(n).send(text).await?` |
| `storage.Put(r, p, b)` | `storage::put(p, b).await?` |
| `storage.Use("s3")` | `storage::disk("s3")?` |
| `cache.Get[T](r, k)` -> `(v, ok, err)` | `cache::get::<T>(k).await?` -> `Option<T>` |
| `cache.Remember(r, k, ttl, fn)` | `cache::remember(k, ttl, async \|\| ..).await?` |
| `cache.Named(r, "db")` | `cache::store("db")?` |
| `cache.Lock(r, n, ttl)` | `cache::lock(n, ttl)?` |
| `queue.Dispatch(r, job)` | `job.dispatch().await?` |
| `func (J) JobName() string` | `#[job(name = "..")]` |
| `queue:"model"` | plain model field |
| `jobs.All = []any{J{}}` | (auto-discovered) |
| `event.Dispatch(ctx, e)` | `e.dispatch().await?` |
| `laravel.Listen(fn)` / `laravel.ListenQueued(fn)` | `#[listener]` / `#[listener(queued)]` |
| `laravel.Background(ctx, fn)` | `task::background(async move { .. })` |
| `s.Call("name", fn).Daily()` | `schedule.call(fn).daily()` |
| `task.Run(r, f1, f2)` | `task::try_join!(a, b)?` |
| `task.Timeout(r, d, fn)` | `task::timeout(d, fut).await??` |
| `BroadcastOn() []broadcast.Channel` | `#[event(broadcast(private = "orders.{order_id}"))]` |
| `channel.Private("orders.{order}", fn)` | `channel.private("orders.{order}", fn)` |
| `run.Step("n", fn)` / `run.Do("n", fn)` | `run.step("n", fut).await?` |
| `feature.Define("n", fn)` | `#[flag(name = "n")] fn ..` |
| `feature.For(u).Active(r, F)` | `u.features().active(features::f).await?` |

## Compatibility rows (what survives the cutover)

| item | Go->Rust | Rust->Go | evidence |
|---|---|---|---|
| `APP_KEY` / `APP_PREVIOUS_KEYS` / `APP_CIPHER` parsing (`base64:` prefix) | same | same | go:src/crypt/crypt.go L179-194, go:src/config/config.go L290-291; rust:crate/laravel-rust-core-0.1.4/src/crypt/mod.rs L141-160, .../config/app.rs L37-40 |
| `crypt` payload bytes (CBC + GCM) | decrypts | decrypts | go:src/crypt/crypt.go L334-458; rust:.../crypt/mod.rs L327-464 |
| Encrypted string columns | readable | readable | go:src/crypt/encrypted.go; rust:crate/laravel-rust-database-0.1.4/src/crypt/encrypted.rs |
| Encrypted JSON columns | readable only if field names/time formats match | same | same files |
| Encrypted cookie values (`hmac_sha1(name+"v2")|` prefix) | decrypt | decrypt | go:src/cookie/cookie.go L68-98; rust:crate/laravel-rust-http-0.1.4/src/cookie/mod.rs L194-215 |
| Session (cookie or `sessions` table) | NOT readable: everyone logged out | NOT readable | go:src/session/session.go L59-67, go:src/middleware/session.go L126-130; rust:.../session/middleware.rs L51-57, L268-287 |
| User key inside session | `_auth.web.id` string vs `_auth.web` `{id: i64}` | mismatch | go:src/session/session.go L56; rust:.../auth/mod.rs L609 |
| `remember_web` cookie | NOT accepted (id string vs number) | NOT accepted | go:src/auth/guard.go L148-153; rust:.../auth/guard.rs L216-230, L344-349 |
| Password-change fingerprint | same algorithm | same | go:src/auth/guard.go L465-495; rust:.../auth/guard.rs L836-842 |
| `users.password` bcrypt hashes | valid, no rehash at same rounds | valid | go:src/hash/hash.go L151-205; rust:crate/laravel-rust-core-0.1.4/src/hash/mod.rs L58-162 |
| `users.remember_token` column | readable; tokens only used via cookie (lost) | same | go:src/auth/guard.go L232-238; rust:.../auth/guard.rs L667-673 |
| Self-made API token hashes (SHA-256 hex) | same | same | go:docs/authentication.md L625-651; rust:docs/authentication.md L479-505 |
| Password reset tokens in cache | NOT valid (`signature` vs `hash`) | NOT valid | go:src/auth/passwords.go L23-27; rust:crate/laravel-rust-0.1.4/src/auth/passwords.rs L93-100 |
| Email verification links | valid if route path matches (not tested) | same | go:src/auth/verification.go L34, L167; rust:.../auth/verification.rs L152-157, L230; go:src/urls/signed.go L130, L203; rust:.../routing/signed.rs L132-140 |
| Social provider column values | same strings | same | go:src/auth/social/social.go L56; rust:.../auth/social/mod.rs L84-92 |
| Cache key prefix | same rule; set `CACHE_PREFIX` | same | go:src/config/config.go L316; rust:.../config/cache.rs L78-81 |
| Cache tables `cache`, `cache_locks` | same | same | go:src/cache/database.go L13-19; rust:crate/laravel-rust-0.1.4/src/cache/database.rs L93-170 |
| Cache values (JSON) | readable if shapes match | same | go:src/cache/cache.go L514-538; rust:crate/laravel-rust-cache-0.1.4/src/cache/repository.rs L689-711 |
| Flexible-cache created key | same | same | go:src/cache/cache.go L466; rust:.../repository.rs L896 |
| Queue tables / Redis key layout | same | same | go:src/queue/migration.go L33-80, go:src/queue/redisqueue/redisqueue.go L12-17; rust:docs/queues.md L108-188, rust:crate/laravel-rust-queue-0.1.4/src/queue/redis.rs L8-13 |
| Job envelope (version 1) | same keys | same | go:src/queue/payload.go L16-36; rust:.../queue/payload.rs L20-56 |
| User job names | different defaults; pin with `JobName`/`#[job(name)]` | same | go:src/queue/job.go L229, L356-360; rust:docs/queues.md L417-428 |
| User job `data` field names | `PodcastID` vs `podcast_id` by default | same | go:docs/queues.md L385-402; rust:docs/queues.md L430-438 |
| Framework jobs (mail, SMS, broadcast, notification, workflow advance) | NOT runnable (name `.v1` suffix etc.) | NOT runnable | go:src/mailers.go L68, go:src/texts.go L30, go:src/broadcasting.go L75, go:src/workflow/advance.go L370; rust names via grep (section 7.4) |
| Queued listeners | NOT runnable | NOT runnable | go:docs/events.md L211-277; rust:crate/laravel-rust-events-0.1.4/src/event/queued.rs L30-45 |
| Failed jobs table rows | readable as rows; retry hits the same name/data issues | same | go:src/queue/migration.go L46-55 |
| Schedule overlap lock key | different hash: no mutual exclusion during switch | same | go:src/schedule/task.go L326-342; rust:crate/laravel-rust-schedule-0.1.4/src/schedule/task.rs L555-571 |
| Workflow tables and step kinds | same | same | go:src/workflow/migration.go L15-91, store.go L273-277; rust:.../workflow/store.rs L287-301 |
| Workflow run `workflow` name | different defaults; pin | same | go:docs/workflows.md L241; rust:docs/workflows.md L213 |
| `features` table and scope keys | same | same | go:src/feature/feature.go L49-72; rust:crate/laravel-rust-feature-0.1.4/src/feature/mod.rs L548-588 |
| Broadcast channel names, auth endpoint, default event name | same | same | go:docs/broadcasting.md L200-207; rust:docs/broadcasting.md L130-194 |
| Broadcast payload keys | match only with tags/renames | same | go:docs/broadcasting.md (json tags); rust:docs/broadcasting.md L144 |
| Disk roots `storage/app/private`, `storage/app/public` | same | same | go:docs/filesystem.md L37-38; rust:docs/filesystem.md L36-37 |

## NOT FOUND lists

NOT FOUND in Rust (present in Go):
- `auth.WithUser(ctx, &user)` (log a user into a job/listener context).
- `auth.Allows(&user, ability)` / `auth.AuthorizeFor` as free functions (use `user.can` / `.authorize` on an `Authorizable` value).
- `auth.ModelUsers[U]` embedding to override single queries (Rust: implement the provider).
- `auth.CheckPassword(r, pw)` as a free function (Rust: `current_password` rule).
- Listener on an interface type (`laravel.Listen(func(ctx, e Auditable) error)`).
- `task.Both`, `task.Each`, `task.NewGroup` as named helpers (use `try_join!`, `map`, `spawn`).
- `mail.AttachURL`; `sms.Normalize` free function.
- Go-style `laravel.slack.action` framework job name.

NOT FOUND in Go (present in Rust):
- `PasswordHash`, `RememberToken`, `Password` newtypes (compile-time redaction).
- Policy `before` hook; `Access` value type; `Option<&User>` guest param (Go uses `GuestAbility`).
- `#[validate(authorize(..))]` attribute on inputs.
- `#[derive(MustVerifyEmail)]`, `has_verified_email()`.
- `request.authenticated()` (bool without type).
- `cache::decrement` (Go uses a negative `Increment`).
- `task::spawn_blocking`; `mail::to(..).send_background(..)`; `event.dispatch_background()`.
- `#[event(broadcast(..))]` declarative channels and `#[event(rename/skip)]`.
- Auto-discovery of jobs, listeners, workflows, flags (Go needs `jobs.All`, `listeners.All`, `workflows.All`, `features.All`).
- Renameable reset/verification pages via attributes rather than route names.


---

# E. Frontend (Inertia, views, templates, head, Vite), testing, strings

The two doc trees are near-identical in structure: same `docs/documentation.md` TOC except Go adds `services.md`, `vite.md`; Rust adds `container.md`, `prelude.md` (diff of link lists). `docs/images/` holds the same two files on both sides (`mail-order-shipped.webp`, `slack-invoice-paid.webp`, byte-identical via `cmp`), used by mail/slack docs only; nothing frontend-related.

---

## 1. Inertia

### 1.1 Protocol version and frontend packages

Both target Inertia **v3**: both `inertia.md` link `https://inertiajs.com/docs/v3`; both skeleton `package.json` pin `@inertiajs/react ^3.8.0` and `@inertiajs/vite ^3.8.0`, React 19, Tailwind 4, `laravel-vite-plugin ^3.2.0`, Vite+ (`vp dev`/`vp build`, `vite-plus 1.8.0`).
Evidence: `go:app/package.json`, `rust:appP/package.json`, `go:docs/inertia.md` L83, `rust:docs/inertia.md` (Introduction NOTE).

Wire headers are the same set on both sides: `X-Inertia`, `X-Inertia-Version`, `X-Inertia-Location`, `X-Inertia-Redirect`, `X-Inertia-Partial-Component`, `X-Inertia-Partial-Data`, `X-Inertia-Partial-Except`, `X-Inertia-Reset`, `X-Inertia-Error-Bag`, `X-Inertia-Infinite-Scroll-Merge-Intent`, `X-Inertia-Except-Once-Props` (+ `Purpose` in Rust). Both add `Vary: X-Inertia` and convert 302->303 after PUT/PATCH/DELETE.
Evidence: `go:src/inertia/*.go` (grep `X-Inertia`), `rust:crate/inertia-laravel-rust-0.1.1/src/header.rs`, `.../protocol.rs`.

### 1.2 Page object JSON

| Key | Go (`go:src/inertia/page.go` L36-49, `resolve.go` L33-44) | Rust (`rust:crate/inertia-laravel-rust-0.1.1/src/page.rs` L15-78, camelCase serde) |
|---|---|---|
| `component`, `props`, `url`, `version` | always | always |
| `flash` | `omitempty` | skipped if empty map |
| `encryptHistory`, `clearHistory`, `preserveFragment`, `preserveBigIntegers` | `omitzero` bools | skipped if false |
| `sharedProps`, `mergeProps`, `prependProps`, `deepMergeProps`, `matchPropsOn`, `deferredProps` (group->names), `rescuedProps`, `onceProps` (`{prop, expiresAt}`), `scrollProps` (`pageName, previousPage, nextPage, currentPage, reset`), `liveProps` (`listeners`, `throttle`) | inline `metadata` | flattened `Metadata` |

- `errors` prop: always shared (`Always`), Go `go:src/inertia/inertia.go` L160 `Props{"errors": Always(validationErrors(r, m.AllErrors))}`; Rust `rust:crate/inertia-laravel-rust-0.1.1/src/response.rs` L213-216 (`props::always(... config.all_errors)`). Default shape: field -> first message string; `AllErrors`/`all_errors(true)` -> field -> list.
- `head` prop: both send the page's head tags as a prop named `head` for Inertia's `serverHead: true`. Go hard-codes `const headProp = "head"` and errors if a page/shared prop is named `head` or `head.*` (`go:src/inertia/inertia.go` L256-266). Rust default `inertia_prop: "head"`, renameable via `head.inertia_prop("_head")` (`rust:crate/laravel-rust-http-0.1.4/src/head/config.rs` L19-72), guarded by `guard_head_prop` (`.../src/inertia/mod.rs` L787-801). Partial reloads omit `head` on both (`go:docs/head.md` L86, `rust:docs/head.md` L73).
- Error page props: `error: {status, message}` + shared props (Go `inertia.go` L239; Rust `rust:docs/inertia.md` "Error pages").
- Initial HTML body: identical markup on both, `<script data-page="{id}" type="application/json">{json}</script><div id="{id}"></div>` (`go:src/inertia/page.go` L269, `rust:crate/inertia-laravel-rust-0.1.1/src/response.rs` L305).

### 1.3 Rendering

Go (`handlers/posts/posts.go`):
```go
func Show(r *web.Request) *web.Response {
	post, err := model.FromRoute[models.Post](r, "post")
	if err != nil {
		return web.Fail(err)
	}
	return inertia.Render("Posts/Show", inertia.Props{"post": post, "auth.permissions": []string{"users.edit"}})
}
// typed: struct with json tags + Component() string -> inertia.RenderPage(ShowUserPage{...})
// no handler: route.Inertia("/about", "About")
```
Rust (`src/http/handlers/posts.rs`):
```rust
pub async fn show(post: Post) -> Page {
    inertia::render("Posts/Show", props! { post, can_edit => true, "auth.permissions" => ["edit"] })
}
// typed: any #[derive(Serialize)] struct as 2nd arg; no props: inertia::render("Dashboard", ())
// no handler: route.inertia("/about", "About")
```

Prop helpers:

| Go (`go:docs/inertia.md` "Lazy and other props") | Rust (`rust:docs/inertia.md`, `rust:crate/inertia-laravel-rust-0.1.1/src/props/mod.rs`) |
|---|---|
| `inertia.Defer(fn, "group").Rescue()` | `inertia::defer(async move \|\| ..).group("g").rescue()` |
| `inertia.Lazy(fn)` (plain func in Props is lazy too) | `inertia::lazy(async \|\| ..)`, `inertia::try_lazy` |
| `inertia.Optional(fn)` | `inertia::optional(..)` |
| `inertia.Always(v)` | `inertia::always(v)` |
| `inertia.Merge(v).Prepend().MatchOn("id").AppendAt("data")`, `inertia.DeepMerge(v)` | `inertia::merge(v)` + `.prepend()`, `.match_on()`, `.append_at()`, `.prepend_at()` (`props/prop.rs` L195-214), `inertia::deep_merge(v)` |
| `inertia.Once(v).Until(time.Time)` | `inertia::once(..).until(7.days()).fresh_if(cond)` |
| `inertia.Scroll(fn)` | `inertia::scroll(paginator)`, `inertia::scroll_with(async \|\| ..)` |
| `inertia.Live(...)`/`LiveOn` | `inertia::live(value, listeners)` |
| (n/a) | `inertia::null()`, `.when(cond, \|p\| ..)` |

Prop functions: Go `func(context.Context) (T, error)` (a query's `.Get` fits); Rust async closures returning a value or `laravel::Result`.

### 1.4 Middleware / shared props / root view / versioning

Go (`bootstrap/app.go`):
```go
m.Web.Append(inertia.Middleware{
	Share:          share,            // func(r *web.Request) (inertia.Props, error)
	ErrorPage:      "Error",
	RootView:       "layouts.inertia",
	Version:        func(r *web.Request) string { return os.Getenv("RELEASE") },
	EncryptHistory: true,
	AllErrors:      true,
	RootID:         "app",
	PreserveBigIntegers: true,
})
func share(r *web.Request) (inertia.Props, error) {
	return inertia.Props{"name": config.From(r).App.Name, "auth.user": models.CurrentUser(r)}, nil
}
```
Rust (`src/http/middleware/` + registration in `src/app.rs`):
```rust
pub struct HandleInertiaRequests;
impl inertia::Middleware for HandleInertiaRequests {
    async fn share(&self, request: &Request) -> laravel::Result<Props> {
        let user: Option<User> = request.user().await?;
        Ok(props! { name => laravel::config().app.name.clone(), auth => json!({ "user": user }) })
    }
    fn error_page(&self) -> Option<&str> { Some("Error") }
    fn root_view(&self, page: &RootPage<'_>) -> laravel::Result<Html> { page.view("layouts.inertia").render() }
    fn version(&self) -> Option<String> { Some(env!("CARGO_PKG_VERSION").to_owned()) }
    fn configure(&self, config: inertia::Config) -> inertia::Config { config.encrypt_history(true) }
}
// src/app.rs
.with_middleware(|middleware, _| { middleware.web(|web| { web.append(inertia::middleware(HandleInertiaRequests)); }); })
```
Default asset version on both: hash of the Vite build manifest.

Root view `resources/views/app.html` (both default):

| Slot | Go (`html/template`, data is `inertia.Root`) | Rust (MiniJinja) |
|---|---|---|
| mount element | `{{.Body}}` | `{{ inertia }}` |
| head tags (+SSR head) | `{{.Head}}` | `{{ inertia_head }}` (`laravel-rust-http-0.1.4/src/head/mod.rs` L515 `inertia_head(keyed, ssr)`) |
| component name | `{{.Component}}` | `{{ page.component }}` |
| props/url/version | `{{.Props}}`, `{{.URL}}`, `{{.Version}}` | `{{ page }}` object |
| root-only data | `inertia.ViewData(r, "theme", "dark")` -> `{{.Data.theme}}` | `.with_view_data("theme", "dark")` -> template var |
| Vite | `{{viteReactRefresh}}` `{{vite "resources/js/app.tsx" (print "resources/js/pages/" .Component ".tsx")}}` | `{{ vite_react_refresh() }}` `{{ vite("resources/js/app.tsx", "resources/js/pages/" ~ page.component ~ ".tsx") }}` |

Evidence: `go:app/resources/views/app.html`, `rust:appP/resources/views/app.html`, `go:docs/inertia.md` L133-175, `rust:docs/inertia.md` L115-150.

### 1.5 Flash, validation errors, redirects, errors, history, SSR

| Concern | Go | Rust |
|---|---|---|
| Flash (page `flash` field) | `inertia.Flash(r, "toast", "User created!")` then `web.Back()` | `inertia::flash("toast", "User created!")?` then `Redirect::back()`; or `inertia::render(..).flash(k, v)`; or extractor `inertia: Inertia` -> `inertia.flash(k, v).back()` |
| Validation -> `errors` | `r.Validate` + `web.Fail(err)`; manual `web.Invalid("name", "msg")` | `Valid<T>` / `request.validate::<T>().await?`; manual `invalid!(name => "msg")` |
| External redirect | `inertia.Location(url)` (returns `*web.Response`) | `inertia::location(url)` (returns `laravel::Result<HttpResponse>`) |
| Custom error page | error type with `Respond(r) *web.Response` returning `inertia.Render(...).WithStatus(402)` | `with_errors(...).status::<E>(402).render(\|e, request, status\| request.inertia()?.render(...))` |
| 419 -> back | `Errors: web.Errors{Respond: finishError}` | `errors.respond(\|response, _e, request\| ...)` |
| History encryption | `EncryptHistory: true` / `inertia.EncryptHistory(r)` / `inertia.ClearHistory(r)` | `config.encrypt_history(true)` / `.encrypt_history(true)` on render / `inertia::clear_history()?` |
| SSR | `INERTIA_SSR=true`, `INERTIA_SSR_URL` (default `http://127.0.0.1:13714`, `go:src/config/config.go` L327-328) | `INERTIA_SSR=true` only (`laravel-rust-core-0.1.4/src/config/inertia.rs`); gateway hard-defaults to `http://127.0.0.1:13714` (`inertia-laravel-rust-0.1.1/src/ssr.rs` L76-79) |
| SSR build/run | `npm run build:ssr`, `node bootstrap/ssr/app.js` | same |

### 1.6 Pages directory

Both: `resources/js/pages/<Component>.tsx`, lowercase `pages`; component names are case-sensitive path segments (`Users/Show` -> `resources/js/pages/Users/Show.tsx`). Skeletons ship `pages/Error.tsx` + `pages/Welcome.tsx` (Go); `pages/Error.tsx` + `pages/status.tsx` (Rust port, lowercase file name, component `"status"`). `resources/js/app.tsx` is identical in intent: `createInertiaApp({ serverHead: true, progress: {...} })` (Rust adds a dev-only `laravel:restarted` -> `router.reload()` listener).
Evidence: `go:app/resources/js/`, `rust:appP/resources/js/`.

### 1.7 Testing Inertia pages

Go (`tests/feature/*_test.go`):
```go
client.Get("/users/1").AssertOK().AssertInertia("Users/Show").
	AssertProp("user.name", "Taylor").AssertPropMissing("user.password").
	AssertDeferred("stats").AssertFlash("toast", "Saved")
client.Get("/posts").AssertInertiaMatches(func(props *webtest.JSON) {
	props.Count("posts", 2).First("posts", func(p *webtest.JSON) { p.Equals("title", "Hello").Etc() })
})
link := client.Get("/events/7").Prop[string]("inviteLink")
page.ReloadOnly("reviews"); page.ReloadExcept("reviews"); page.LoadDeferredProps(); page.LoadDeferredGroups("sidebar")
```
Rust (`tests/*.rs`):
```rust
app.get("/users/1").await.assert_inertia()
    .component("Users/Show").has("user").equals("user.name", "Taylor").missing("user.password")
    .deferred("default", &["stats"]).flash("toast", "Saved");
page.reload_only(&["reviews"]).await; page.reload_except(&["reviews"]).await;
page.load_deferred_props().await; page.load_deferred_groups(&["sidebar"]).await;
```
Component file existence check: both check `resources/js/pages/<name>.{tsx,jsx,ts,js,vue,svelte}` only when the `pages` dir exists (`go:src/webtest/inertia.go` L61-92; `rust:crate/inertia-laravel-rust-0.1.1/src/testing.rs` L60, `rust:crate/laravel-rust-0.1.4/src/testing/response.rs` L1208-1262).

**Asymmetries (Inertia):**
- **Go only**: `inertia.RenderPage(T)` with `Component() string` method on the props struct (go:docs/inertia.md L230). Rust passes the component name separately even for typed structs.
- **Go only**: `INERTIA_SSR_URL` env (go:src/config/config.go L328). NOT FOUND in Rust config (rust:crate/laravel-rust-core-0.1.4/src/config/inertia.rs has only `ssr`).
- **Go only (documented)**: `AllErrors`, `RootID`, `PreserveBigIntegers` / `inertia.PreserveBigIntegers(r)`. Rust has `all_errors`, `root_id`, `preserve_big_integers`, `expose_shared_prop_keys` on `inertia::Config` (rust:crate/inertia-laravel-rust-0.1.1/src/config.rs L96-143) but NOT documented in rust:docs.
- **Rust only**: `head` prop name configurable (`inertia_prop`); Go fixed `head` (go:src/inertia/inertia.go L256).
- **Rust only**: `Inertia` extractor (`inertia.flash(..).back()`), `request.inertia()` for error renderers, `inertia::null()`, `.when()`, `try_lazy`, `.fresh_if`.
- **differs**: shared props are a struct field func (`Share`) in Go vs trait method on `HandleInertiaRequests` in Rust; registration `m.Web.Append(inertia.Middleware{...})` vs `web.append(inertia::middleware(HandleInertiaRequests))`.
- **differs**: prop key casing is verbatim on both, but Rust's idiom produces snake_case (`can_edit`) unless you write `canEdit => can_edit`; Go keys are string literals so camelCase is natural (rust:docs/inertia.md "Props").
- **differs**: Go nil-pointer prop -> `null`, absent map key -> omitted; Rust `None` -> `null`, false `if` block in `props!` -> omitted.
- **differs**: Inertia test API: Go asserts live on `*webtest.Response` (`AssertInertia(name)`), Rust on a builder from `.assert_inertia()` then `.component(name)`. Go `AssertDeferred(props...)`/`AssertDeferredIn(group, ...)` vs Rust `deferred(group, &[..])`.

---

## 2. Views, templates, head

### 2.1 Engines

| | Go | Rust |
|---|---|---|
| Engine | Go `html/template` (contextual escaping) (`go:docs/views.md` L21) | MiniJinja / Jinja syntax (`rust:docs/views.md` L22, L287-290) |
| Render | `web.View("greeting", "James")`, data read as `.`; no data `nil` | `view("greeting", data! { name => "James" })`; no data `()` |
| Route-only | `route.View("/about", "about", nil)` | `route.view("/about", "about")` |
| Layouts | `{{block "content" .}}{{end}}` | `{% extends %}` / `{% block content %}{% endblock %}` |
| Shipping | views embedded in binary: `//go:embed views` in `resources/resources.go`, passed as `Views: resources.Views` (`go:app/resources/resources.go`, `go:docs/views.md` L335-339) | read from `resources/views` at runtime; deploy the dir with the binary (`rust:docs/views.md` L258-263); packages use `laravel::embed!` |
| Package views | `app.Views("inspire", files)` | `app.views().namespace("billing", laravel::embed!("resources/views"))` |
| Custom helpers | `ViewFuncs` in `bootstrap/app.go` (`go:docs/templates.md` "Functions of your own") | custom filters/functions (`rust:docs/templates.md` "Custom filters and functions"); other engines via `laravel::view::Engine` |

Template helpers: Go `vite`, `viteReactRefresh`, `viteAsset`, `head`, `csrfField`, `csrfToken` (`go:docs/templates.md`, `go:docs/vite.md`). Rust `vite()`, `vite_react_refresh()`, `head()`, `csrf_field()`, `csp_nonce()`, `old()`, `error()`, `session()`, `route()`, `url()`, `vendor_asset()` (`rust:docs/templates.md`).

### 2.2 Head metadata

Go:
```go
head.Merge(r, head.Head{Title: post.Title, Description: post.Summary})
// defaults: laravel.Options{Head: head.Config{Defaults: head.Head{Canonical: head.CurrentURL(), Type: "website"}}}
// exact title: head.Head{Title: "...", TitleTemplate: "%s"}
// in views: {{head}} or {{head "Users"}}
```
Rust:
```rust
head::merge(Head::new().title(&product.name).description(&product.summary));
// defaults: Application::configure().with_head(|head, config| { head.defaults(Head::new().canonical().og_type(OgType::Website)); })
// exact title: Head::new().exact_title("...")
// in views: {{ head() }}
```
Head testing: Go `AssertTitle`, `AssertMeta`, `AssertMetaMissing`, `AssertLink`, `AssertLinkMissing`, `AssertSchema` on the response (`go:src/webtest/head.go`); Rust `.assert_head().title().meta().link().schema().has().missing()` (`rust:docs/head.md` L366-395).

**Asymmetries (views/head):**
- **differs**: template syntax is not portable: Go `{{.Field}}`, `{{range}}`, `{{block}}` vs Jinja `{{ field }}`, `{% for %}`, `{% extends %}`. Every `.html` view must be rewritten.
- **differs**: Go embeds views in the binary (prod), Rust reads from disk at runtime (rust:docs/views.md L262).
- **Go only**: `viteAsset` helper (go:docs/vite.md "In views"); NOT FOUND in Rust templates (rust:crate/laravel-rust-http-0.1.4/src/view/jinja.rs registers only `vite`, `vite_react_refresh`).
- **Go only**: dedicated `vite.md` doc (CSP, SRI, env vars, "Vite in tests"); Rust covers Vite inside `templates.md` "Assets with Vite" (+ `laravel-vite-rust-0.1.1` crate).
- **Go only**: `AssertMetaMissing`, `AssertLinkMissing` named variants; Rust uses generic `missing(key)`.
- **Rust only**: `csp_nonce()` / `view::use_csp_nonce` documented in templates (rust:docs/templates.md L496-525); Go covers CSP in go:docs/vite.md "Content Security Policy".
- **differs**: Go view tests have `AssertRenders(view, data)` (go:docs/views.md L398); NOT FOUND in Rust views.md.

---

## 3. Testing

### 3.1 Booting the app per test

Go (`tests/tests.go`, tests in `tests/feature/*_test.go`, package `feature_test`):
```go
func New(t testing.TB, with ...laraveltest.Option) *laraveltest.Client {
	with = append([]laraveltest.Option{
		laraveltest.Env(map[string]string{"APP_ENV": "testing", "CACHE_STORE": "memory", "QUEUE_CONNECTION": "sync", /*...*/}),
		laraveltest.RefreshDatabase,
	}, with...)
	return laraveltest.New(t, bootstrap.Options(), with...)
}
func TestTheWelcomePageRenders(t *testing.T) {
	client := tests.New(t)
	client.Get("/").AssertOK().AssertInertia("Welcome")
}
```
Rust (`src/testing.rs`, tests in `tests/*.rs`):
```rust
pub fn configure() -> ApplicationBuilder {
    crate::configure().for_testing(env!("CARGO_MANIFEST_DIR"))
        .with_envs([("APP_ENV", "testing"), ("CACHE_STORE", "memory"), ("QUEUE_CONNECTION", "sync") /*...*/])
        .refresh_database()
}
#[laravel::test]
async fn the_application_returns_a_successful_response(app: Application) {
    app.get("/").await.assert_ok();
}
#[laravel::test(app = app_in_euros)]  // custom builder fn
```
Env override sets are the same list on both (`APP_ENV, APP_DEBUG, BCRYPT_ROUNDS=4, BROADCAST_CONNECTION=discard, CACHE_STORE/FEATURE_STORE/SESSION_DRIVER/WORKFLOW_STORE=memory, INERTIA_SSR=false, MAIL_MAILER=log, OTEL_SDK_DISABLED, QUEUE_CONNECTION=sync, SMS_SENDER=log`; apps add `SEARCH_ENGINE=database`). Both read `.env.testing` instead of `.env` when present, then apply overrides; both fill a fresh `APP_KEY` if missing.
Evidence: `go:app/tests/tests.go`, `go:docs/testing.md` L144-180; `rust:appP/src/testing.rs`, `rust:app3/src/testing.rs`, `rust:docs/testing.md` L111-170. `#[laravel::test]` macro: `rust:crate/laravel-rust-macros-0.1.4/src/lib.rs` L107.

Running: Go `go test ./...`, `go test ./tests/feature -run Invitations`, `-v`, `-race`. Rust `cargo test`, `cargo test invitations`, `cargo nextest run`, `-- --nocapture`.

### 3.2 RefreshDatabase

Same model on both: numbered per-runner copies of the test DB (`laravel_test_1`, ...) created on PostgreSQL/MySQL (user needs CREATE DATABASE), kept between runs, rebuilt when code/migrations change (schema dump loaded first), each test in a never-committed transaction (app transactions become savepoints).
- Go: copy per **test package**; SQLite -> fresh in-memory DB per client (`go:docs/testing.md` "Refreshing the database").
- Rust: copy per **test**; rebuild triggered by app code change only, not test changes (`touch src/app.rs && cargo test`) (`rust:docs/testing.md` L746-777). SQLite in-memory: NOT FOUND in Rust testing.md.

Seeding: Go `client.Seed("posts")`, `laraveltest.SeedOnce("roles")`; Rust `app.seed(seeders::posts).await`, builder `.seed_once(crate::seeders::roles)`, builder `.seed(..)`. Factories: Go `client.Create(factories.User)`, `client.CreateMany(3, factories.Post.For("user", user))`; Rust `User::factory().create().await?`, `create!(User { .. }).await?`.
DB assertions: Go `client.AssertDatabaseHas("posts", db.Values{...})`, `AssertDatabaseMissing/Count/Empty`, `AssertModelExists/Missing`, `client.OnConnection("reporting")`; Rust `app.assert_database_has("posts", json!({...})).await`, `..._missing/_count/_empty`, `assert_model_exists/_missing`, `.connection("reporting")`.

### 3.3 Requests, auth, bearer tokens

| | Go (`*laraveltest.Client` / `*webtest.Client`, `go:src/webtest/webtest.go`) | Rust (`Application` test traits, returns awaitable builder -> `TestResponse`) |
|---|---|---|
| GET | `client.Get("/posts")` | `app.get("/posts").await` |
| Form | `client.Post("/x", url.Values{...})` | `app.post("/x").form([("k","v")]).await` |
| JSON | `client.PostJSON("/api/x", body)`, `GetJSON`, `PutJSON`, `PatchJSON`, `DeleteJSON` | `app.post("/api/x").json(json!({..})).await` |
| Raw body | `client.PostBody(path, ct, bytes)` | `.header("content-type", ..).body(..)` |
| Upload | `client.Upload(path, fields, webtest.FakeFile(...))` | `.attach("avatar", Attachment::from_path(..))` |
| Header | `client.WithHeader(k, v)` (returns client) | `.header(k, v)` (per request) |
| Bearer | `client.WithToken("t")` | `.token("t")` |
| IP | `client.WithIP("203.0.113.7")` (default `192.0.2.1`) | `.with_ip([203,0,113,7])` (default `127.0.0.1`) |
| Acting as | `client.ActingAs(&user).Get(..)` | `app.get(..).acting_as(&user).await` |
| Auth asserts | `AssertAuthenticated()`, `AssertAuthenticatedAs(&u)`, `AssertGuest()` | `assert_authenticated()`, `assert_authenticated_as(&u)`, `assert_guest()` |
| Named routes | `client.Route(...)`, `SignedRoute`, `TemporarySignedRoute` | `route!(posts::index)?` |

The Rust API port (`rust:app3/tests/users.rs`) sends JWTs with `.header("authorization", header(&user))` from `tests/support/mod.rs` rather than `.token()`.

### 3.4 JSON assertions

| Go (`go:src/webtest/json.go`, `fluent.go`) | Rust (`rust:docs/testing.md` L551-670) |
|---|---|
| `AssertJSON(want)` | `assert_json(json!(..))` |
| `AssertExactJSON`, `AssertSimilarJSON` | `assert_exact_json`, `assert_similar_json` |
| `AssertJSONPath(path, want)` | `assert_json_path(path, v)` |
| `AssertJSONPathWhere(path, func(T) bool)` | `assert_json_path_where(path, \|v: T\| ..)` |
| `AssertJSONMissingPath(path)` | `assert_json_missing_path(path)` |
| `AssertJSONCount(path, n)` (`""` = root) | `assert_json_count(n)` / `assert_json_count_at(path, n)` |
| `AssertJSONFragment`, `AssertJSONMissing` | `assert_json_fragment`, `assert_json_missing` |
| `AssertJSONStructure`, `AssertExactJSONStructure` | `assert_json_structure`, `assert_exact_json_structure` |
| `AssertJSONMatches(func(j *webtest.JSON))` with `Has/HasAny/Missing/Equals/Where/Contains/Count/CountBetween/Scope/First/Each/Etc` | `assert_json_matches(\|json\| ..)` with `has/has_any/missing/equals/satisfies/contains/has_count/has_count_in/scope/first/each/etc` |
| `res.JSON[T]()` (generic method), `res.Cookie(name)` | `response.json()` (serde `Value`), `.text()`, `.status()`, `.header()`, `.cookie()` |

Status helpers mirror Laravel names (`AssertOK`/`assert_ok`, `AssertCreated`, `AssertNoContent`, `AssertUnauthorized`, `AssertForbidden`, `AssertNotFound`, `AssertUnprocessable`, ...). Validation: Go `AssertInvalid`/`AssertValid`/`AssertInvalidMessage` family; Rust `assert_invalid(&[..])`, `assert_valid`, `assert_invalid_messages`, `assert_invalid_in`. Errors: Go `AssertError(sentinel)`, `AssertErrorWhere(func(*E) bool)`, `AssertReported/NotReported/NothingReported`; Rust `assert_error::<E>()`, `assert_error_where(|e: &E| ..)`, `assert_reported::<E>()`, etc.

### 3.5 Fakes

Go: `fake := <pkg>test.New(client)`, one per kind per client, asserts are generic methods `fake.AssertSent[T]()`. Rust: `let mail = mail::fake();` guard active until dropped (never `let _ =`), asserts `mail.assert_sent::<T>()`.

| Subsystem | Go | Rust | Notes |
|---|---|---|---|
| Events | `eventtest.New` - `AssertDispatched[E](match...)`, `AssertDispatchedTimes`, `AssertNotDispatched`, `AssertNothingDispatched` | `event::fake()` - `assert_dispatched`, `_times`, `_where`, `assert_not_dispatched(_where)`, `assert_nothing_dispatched` | |
| Queue | `queuetest.New` - `AssertPushed/PushedTimes/NotPushed/NothingPushed/PushedWithoutChain/Chained/Batched/BatchCount/NothingBatched/BatchCancelled`, plus attempt asserts `AssertReleased/ReleasedAfter/Deleted/Failed/FailedWith/Succeeded` | `queue::fake()` - `assert_pushed(_times/_where)`, `assert_not_pushed(_where)`, `assert_nothing_pushed`, `assert_pushed_without_chain`, `assert_chained`, `assert_batched`, `assert_batch_count`, `assert_nothing_batched` | job-attempt asserts and `BatchCancelled` Go only |
| Mail | `mailtest.New` - `AssertSent/SentTimes/NotSent/NothingSent/Queued/QueuedTimes` | `mail::fake()` - `assert_sent(_times/_where)`, `assert_not_sent`, `assert_nothing_sent`, `assert_queued(_times/_where)` | |
| Notifications | `notificationtest.New` - `AssertSent/SentTo/SentTimes/NotSent/NotSentTo/NothingSent` | `notification::fake()` - same + `_where`, `assert_sent_to_where` | |
| HTTP client | `httpclienttest.New` - `Respond`, `PreventStrayRequests`, `AllowStrayRequests`, `AssertSent/SentCount/NotSent/NothingSent` | `client::fake().with("api.github.com/*", json!(..))` - `assert_sent`, `assert_sent_count`, `assert_not_sent`, `assert_nothing_sent` | |
| Broadcast | `broadcasttest.New` - `AssertBroadcasted(Times)/NotBroadcasted/NothingBroadcasted` | `broadcast::fake()` - same + `_where` | |
| SMS | `smstest.New` - `AssertSent/SentTimes/Queued/QueuedTimes/NothingSent` | `sms::fake()` - `assert_sent_times/_where`, `assert_queued_times/_where`, `assert_nothing_sent` | no plain `assert_sent`/`assert_queued` in Rust |
| Slack | `slacktest.New` - `AssertSent/SentTimes/NothingSent` | NOT FOUND (Rust slack.md tests via `notification::fake()`) | |
| Process | `processtest.New` - `AssertRan/RanTimes/RanWhere/RanInOrder/NotRan/NothingRan`, `PreventStrayProcesses` | `process::fake()` - `assert_ran(_times/_where/_in_order)`, `assert_not_ran`, `assert_nothing_ran` | |
| Workflow | `workflowtest.New(client, workflowtest.Only/Except)` - `AssertStarted/StartedTimes/NotStarted/NothingStarted` | `workflow::fake()` - `assert_started(_times/_where)`, `assert_nothing_started` | no `assert_not_started` in Rust |
| Storage | `laraveltest.FakeDisk("public")` option | `storage::fake("public")` | |
| Feature flags | `feature.Fake(client.Context(), features.NewAPI, true)` | `feature::fake(Feature, value)`, `feature::fake_using` | |
| Social login | `client.FakeSocial(...)` | `social::fake().with(..)` | |
| Service swap | mutate `services.From(client.Context()).Billing = fake` | `app.swap(Stripe::fake())` / `app.swap_as` (container) | |

Evidence: Go `go:src/<pkg>test/*.go` (`^func (f *Fake) Assert*`), `go:docs/testing.md` "Fakes"; Rust `rust:crate/laravel-rust-{events,queue,notifications,client,schedule,workflow,http,feature}-0.1.4/src/**/fake.rs` (`pub fn assert_*`), `rust:docs/testing.md` L880-1008.

### 3.6 Time

Go: `client.Travel(25*time.Hour)`, `TravelTo(t)`, `Now()`, `Freeze()`, `FreezeSecond()`, `TravelBack()`; app code reads `date.Now(ctx)` (`go:src/laraveltest/clock.go`). Rust: `app.travel(25.hours())`, `travel_to(time)`, `freeze_time()`, `freeze_second()`, `travel_back()`; app code reads `laravel::now()` (`rust:docs/testing.md` L1010-1037). Per-test isolated clock on both.

### 3.7 Calling code directly / console

Go: pass `client.Context()` (or `client.ActingAs(&u).Context()`) to functions; `client.Command("posts:prune --days=30", laraveltest.Answer(q, a)).AssertSuccessful()`. Rust: test body runs inside the app context, `app.resolve::<T>().await`; `app.command("x").await.assert_successful()`, prompts via `expects_question`/`expects_confirmation`.

**Asymmetries (testing):**
- **differs**: Go test = plain `func TestX(t *testing.T)` + `tests.New(t)`; Rust = `#[laravel::test]` with `app: Application` param; a param-less Rust test is a unit test with no app (rust:docs/testing.md L57-70).
- **differs**: Go per-test env override `tests.New(t, laraveltest.Env(...))`; Rust needs a builder fn named in `#[laravel::test(app = f)]`.
- **differs**: Go headers/token set on a derived client (sticky); Rust per-request builder methods.
- **differs**: Go fakes bound to a client (`<pkg>test.New(client)`); Rust fakes are drop guards scoped to the test task.
- **differs**: DB copy granularity per package (Go) vs per test (Rust).
- **Go only**: `slacktest`, queue job-attempt asserts (`AssertReleased`, `AssertFailed`, ...), `client.Attempt`, `AssertRenders`, `client.NewBrowser()`, `WithoutRedirects`, `From(page)`, `AssertNotStarted` for workflows, SQLite in-memory test DB.
- **Rust only**: `_where` closure variants on most fakes; `app.swap`/`swap_as` container swapping; `cargo nextest` support; builder-level `.seed(..)`.

---

## 4. Strings (and numbers)

Go: package functions `str.X(s, ...)` in `go:src/str/`; numbers in `go:src/number/`. Rust: extension trait `laravel::str::Str` on `&str`/`String` (in prelude), `"s".x(...)`; randoms are free fns `laravel::str::random` etc. (`rust:crate/laravel-rust-core-0.1.4/src/str/mod.rs`).

```go
slug := str.Slug("My First Post")
table := str.Plural(str.Snake("BlogPost"))
preview := str.Limit(body, 20)
excerpt, ok := str.Excerpt(body, q, 40)
id := str.UUID7() // string
```
```rust
use laravel::prelude::*; // or laravel::str::Str
let slug = "My First Post".slug();
let table = "BlogPost".snake().plural();
let preview = body.limit(20);
let excerpt: Option<String> = body.excerpt(q, 40);
let id: Uuid = laravel::str::uuid7(); // typed
```

| Go | Rust |
|---|---|
| `str.Snake/Kebab/Studly/Camel/Title/Headline` | `.snake()/.kebab()/.studly()/.camel()/.title()/.headline()` |
| `str.UpperFirst/LowerFirst/SplitUpper` | `.upper_first()/.lower_first()/.split_upper()` |
| `str.Slug(s)`, `str.SlugWith(s, "_")`, `str.ASCII(s)` | `.slug()`, `.slug_with("_")`, `.ascii()` |
| `str.Plural(s, count...)`, `str.Singular(s)` | `.plural()`, `.singular()` |
| `str.After/AfterLast/Before/BeforeLast/Between/BetweenFirst/Take` | `.after/.after_last/.before/.before_last/.between/.between_first/.take` (borrowed `&str`) |
| `strings.TrimPrefix/TrimSuffix` | `.chop_start()/.chop_end()` |
| `str.Start/Finish/ReplaceLast/ReplaceStart/ReplaceEnd` | `.start/.finish/.replace_last/.replace_start/.replace_end` |
| `str.Swap(s, map[string]string{...})` | `.swap(&[("a","b")])` |
| `str.Limit/LimitWith/Words/WordsWith/WordWrap/WordCount` | `.limit/.limit_with/.words/.words_with/.word_wrap/.word_count` |
| `str.Excerpt(s, p, r)` -> `(string, bool)` | `.excerpt(p, r)` -> `Option<String>` |
| `str.PadStart/PadEnd/PadBoth` | `.pad_start/.pad_end/.pad_both` |
| `str.Mask(s, '*', 0, -4)` (start, length; negatives) | `.mask('*', ..12)` (char range) |
| `str.Squish/Deduplicate/Digits/Resembles` | `.squish/.deduplicate/.digits/.resembles` |
| `str.Random(40)`, `str.Password(16)` | `str::random(40)`, `str::password(16)` |
| `str.UUID()/UUID7()/ULID()` -> `string` | `str::uuid()/uuid7()/ulid()` -> `Uuid`/`Ulid` |
| `number.Format/Abbreviate/FileSize/Percentage/Ordinal/Cents/Currency` | NOT FOUND in Rust |

**Asymmetries (strings):**
- **differs**: free functions vs trait methods; arg order flips (`str.Limit(s, 9)` -> `s.limit(9)`).
- **differs**: `Excerpt` returns `(string, bool)` vs `Option`; `Mask` takes (index, length) vs a range.
- **differs**: UUID/ULID are `string` in Go (models with string PK do not auto-generate, set `ID: str.UUID7()`); typed `Uuid`/`Ulid` in Rust with auto-generation on model create (rust:docs/strings.md "Random strings").
- **Go only**: `str.Plural(word, count)` count form; `number` package (go:docs/strings.md "Numbers", "Money"). Rust docs title is "Strings" (no numbers section); grep for `abbreviate|file_size|ordinal|cents|currency` across `laravel-rust-*/src` finds nothing.
- **Rust only**: `chop_start`/`chop_end` (Go points to `strings.TrimPrefix/TrimSuffix`).

---

## Cheat-sheet rows

| Go construct | Rust construct |
|---|---|
| `inertia.Render("Users/Show", inertia.Props{"user": u})` | `inertia::render("Users/Show", props! { user })` |
| `inertia.Render("Dashboard")` | `inertia::render("Dashboard", ())` |
| `inertia.RenderPage(ShowUserPage{...})` | `inertia::render("Users/Show", ShowProps { .. })` |
| `route.Inertia("/about", "About")` | `route.inertia("/about", "About")` |
| `m.Web.Append(inertia.Middleware{Share: share, ErrorPage: "Error"})` | `web.append(inertia::middleware(HandleInertiaRequests))` + `impl inertia::Middleware` |
| `Share func(r) (inertia.Props, error)` | `async fn share(&self, request: &Request) -> laravel::Result<Props>` |
| `inertia.Defer(q.Get, "g").Rescue()` | `inertia::defer(async move \|\| ..).group("g").rescue()` |
| `inertia.Lazy(fn)` / `Optional` / `Always` / `Merge` / `Once` / `Scroll` | `inertia::lazy` / `optional` / `always` / `merge` / `once` / `scroll_with` |
| `inertia.Flash(r, "toast", "Saved")` | `inertia::flash("toast", "Saved")?` |
| `inertia.Location(url)` | `inertia::location(url)` |
| `inertia.ViewData(r, "theme", "dark")` | `.with_view_data("theme", "dark")` |
| `inertia.EncryptHistory(r)` / `inertia.ClearHistory(r)` | `.encrypt_history(true)` / `inertia::clear_history()?` |
| `web.Invalid("name", "msg")` | `invalid!(name => "msg")` |
| `{{.Body}}` / `{{.Head}}` / `.Component` | `{{ inertia }}` / `{{ inertia_head }}` / `page.component` |
| `{{vite "a.tsx"}}` / `{{viteReactRefresh}}` | `{{ vite("a.tsx") }}` / `{{ vite_react_refresh() }}` |
| `web.View("greeting", data)` | `view("greeting", data! { .. })` |
| `head.Merge(r, head.Head{Title: t})` / `{{head}}` | `head::merge(Head::new().title(t))` / `{{ head() }}` |
| `tests.New(t)` (`tests/tests.go`) | `#[laravel::test] async fn x(app: Application)` (`src/testing.rs`) |
| `laraveltest.RefreshDatabase` | `.refresh_database()` |
| `tests.New(t, laraveltest.Env(map[string]string{..}))` | `#[laravel::test(app = f)]` with `configure().with_env(..).create()` |
| `client.Get(p).AssertOK()` | `app.get(p).await.assert_ok()` |
| `client.PostJSON(p, body)` | `app.post(p).json(json!(..)).await` |
| `client.WithToken("t")` | `.token("t")` |
| `client.ActingAs(&u).Get(p)` | `app.get(p).acting_as(&u).await` |
| `AssertJSONPath("data.0.name", "T")` | `assert_json_path("data.0.name", "T")` |
| `AssertJSONMatches(func(j *webtest.JSON){ j.Equals(..).Etc() })` | `assert_json_matches(\|j\| j.equals(..).etc())` |
| `AssertInertia("X").AssertProp("a.b", v)` | `assert_inertia().component("X").equals("a.b", v)` |
| `mailtest.New(client)` ... `AssertSent[M]()` | `let mail = mail::fake();` ... `mail.assert_sent::<M>()` |
| `client.Travel(25 * time.Hour)` / `Freeze()` | `app.travel(25.hours())` / `freeze_time()` |
| `client.AssertDatabaseHas("t", db.Values{..})` | `app.assert_database_has("t", json!({..})).await` |
| `client.Create(factories.User)` | `User::factory().create().await?` |
| `go test ./...` | `cargo test` |
| `str.Slug(s)` / `str.Limit(s, 20)` | `s.slug()` / `s.limit(20)` |
| `str.UUID7()` (string) | `laravel::str::uuid7()` (`Uuid`) |

## Compatibility rows (Inertia frontend reuse)

| item | Go->Rust | Rust->Go | evidence |
|---|---|---|---|
| Inertia client version (v3, `@inertiajs/react ^3.8.0`) | same | same | go:app/package.json, rust:appP/package.json |
| `resources/js/pages/**` location and lookup | reusable unchanged | reusable unchanged | go:docs/inertia.md L224, rust:docs/inertia.md L180 |
| `resources/js/app.tsx` (`createInertiaApp({ serverHead: true })`) | reusable (Rust adds optional `laravel:restarted` reload hook) | reusable (drop hook or keep; harmless) | go:app/resources/js/app.tsx, rust:appP/resources/js/app.tsx |
| `vite.config.ts` (laravel + inertia + react + tailwind plugins) | reusable; Rust adds `target/**` ignores, `refresh: ['resources/views/**']` | reusable; Go lists `resources/css/app.css` as extra input | go:app/vite.config.ts, rust:appP/vite.config.ts |
| Page object keys (`component, props, url, version, flash, *Props metadata, encryptHistory, clearHistory, preserveFragment`) | identical | identical | go:src/inertia/page.go L36-49, resolve.go L33-44; rust:crate/inertia-laravel-rust-0.1.1/src/page.rs |
| `data-page` script + mount div markup | identical | identical | go:src/inertia/page.go L269, rust:crate/inertia-laravel-rust-0.1.1/src/response.rs L305 |
| `errors` prop shape (first message string per field) | same | same | go:src/inertia/inertia.go L160, rust:.../response.rs L213 |
| `flash` read via `usePage().flash` | same | same | go:docs/inertia.md "Flash data", rust:docs/inertia.md "Flash data" |
| `head` prop for `serverHead` | same name by default | same unless Rust renamed via `inertia_prop` | go:src/inertia/inertia.go L256, rust:crate/laravel-rust-http-0.1.4/src/head/config.rs L28 |
| `Error` page component props (`error.status`, `error.message`) | same | same | go:docs/inertia.md "Error pages", rust:docs/inertia.md "Error pages" |
| Prop names/casing | only if handlers emit same keys; Go string keys vs Rust idents (snake_case unless `camelKey => var`) | Rust snake_case keys must be kept verbatim in Go maps/json tags | rust:docs/inertia.md "Props", go:docs/inertia.md "Props" |
| Serialized model JSON (field names, hidden fields) | depends on `json` tags vs serde attrs; must match | same | go:docs/inertia.md (`json:"-"`), rust:docs/inertia.md (`#[serde(skip)]`) |
| Root view `resources/views/app.html` | NOT reusable: rewrite Go template -> Jinja (`{{.Body}}`->`{{ inertia }}` etc.) | NOT reusable: reverse rewrite | go:app/resources/views/app.html, rust:appP/resources/views/app.html |
| SSR bundle (`npm run build:ssr`, `node bootstrap/ssr/app.js`, port 13714) | same; `INERTIA_SSR_URL` not supported in Rust | same | go:src/config/config.go L328, rust:crate/inertia-laravel-rust-0.1.1/src/ssr.rs L79 |
| Asset versioning (manifest hash default) | same | same | both inertia.md "Asset versioning" |
| Big integers (`preserveBigIntegers`) | Rust config method exists, undocumented | available | go:docs/inertia.md "Props", rust:crate/inertia-laravel-rust-0.1.1/src/config.rs L137 |
| Test page-file check extensions (`tsx,jsx,ts,js,vue,svelte`) | same | same | go:src/webtest/inertia.go L61, rust:crate/inertia-laravel-rust-0.1.1/src/testing.rs L60 |

Verdict: the JS frontend (`resources/js`, `resources/css`, `package.json`, `vite.config.ts`) runs unchanged across the port as long as the server emits the same prop keys and model JSON. Server-side templates (`resources/views/*.html`) must be rewritten between `html/template` and Jinja.

## NOT FOUND lists

NOT FOUND in Rust (present in Go):
- `INERTIA_SSR_URL` env / configurable SSR URL in config (only the `HttpGateway` default).
- `inertia.RenderPage` with a `Component()` method on the props type.
- `viteAsset` template helper; standalone `vite.md` doc (Vite covered in templates.md).
- `number` package (Format, Abbreviate, FileSize, Percentage, Ordinal, Cents, Currency).
- `str.Plural(word, count)` count overload.
- Slack-specific fake (`slacktest`).
- Queue job-attempt assertions (`AssertReleased`, `AssertReleasedAfter`, `AssertDeleted`, `AssertFailed`, `AssertFailedWith`, `AssertSucceeded`), `AssertBatchCancelled`.
- Workflow `AssertNotStarted`; SMS plain `AssertSent`/`AssertQueued` (only `_times`/`_where`).
- `AssertRenders(view, data)` view assertion.
- SQLite in-memory test database note in testing.md.
- Docs for `all_errors`, `root_id`, `preserve_big_integers` (exist in source `inertia::Config`, not in docs).

NOT FOUND in Go (present in Rust):
- Renameable Inertia `head` prop (`head.inertia_prop(..)`).
- `Inertia` handler extractor (`inertia.flash(..).back()`), `request.inertia()` in error renderers.
- `inertia::null()`, `.when(cond, ..)`, `try_lazy`, `once(..).fresh_if(..)`.
- `#[laravel::test]` attribute / param-less unit test mode (Go uses plain `testing`).
- `_where` closure variants on event/queue/mail/notification/broadcast/process/workflow fakes (Go uses optional `match ...func(E) bool` args on some, e.g. `AssertDispatched[E](match...)`).
- Container `app.swap` / `swap_as` (Go mutates `services.From(ctx)` fields instead).
- `chop_start` / `chop_end` string helpers.
- Runtime-pluggable view engines (`laravel::view::Engine`) and `csp_nonce()` documented in templates.md (Go documents CSP in vite.md).
- `container.md`, `prelude.md` docs.
