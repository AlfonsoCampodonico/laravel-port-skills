# Laravel PHP → Laravel for Go: concept map

Reference for porting Laravel PHP apps to Laravel for Go. Built from framework commit `e149f59` ("Add local PostgreSQL guidance to installation guide"), module `go.laravel.com v0.1.0`, all 68 files in `docs/`, the source, and the app skeleton (`go 1.27`, `require go.laravel.com v0.1.0`). Treat this as an index: confirm details in the installed version's docs (`.agents/skills/writing-laravel-go-apps/scripts/docs-path.sh` in the app prints `go list -m -f '{{.Dir}}/docs' go.laravel.com`). Every Go name below is copied from the docs or source; anything absent is marked **NOT FOUND in docs** (or "source only: <path>"). When in doubt, open the doc named in each section header.

Conventions: `php` block = Laravel idiom, `go` block = framework equivalent. **Files** = where code lives in the Go app. **Gotchas** = deliberate differences.

## Global truths (read first)

Also read "Addenda from the Go trial port" at the end of this file: facts a real port needed that the sections below miss.

- **Module & imports.** App module is always `app` (`app/models`, `app/handlers/posts`). Framework root package is imported as `laravel "go.laravel.com"`; subsystems are `go.laravel.com/{web,routing,model,db,schema,validation,validation/rule,auth,inertia,queue,event,mail,cache,...}`. Go 1.27 is required: the API uses generic methods (`r.Validate[T]()`, `model.FromRoute[T](r, "p")`, `auth.User[T](ctx)`, `Get[T]`).
- **Handlers.** `func(r *web.Request) *web.Response`. No error return: wrap with `return web.Fail(err)`. `*web.Request` embeds `*http.Request` and is itself a `context.Context`; pass `r` wherever a `ctx` is wanted.
- **No facades, no container.** Request-scoped access is via ctx: `config.From(r)`, `services.From(ctx)` (`laravel.ServicesOf[*Services](ctx)`), `auth.User[T](ctx)`, `r.Session()`. App-wide dependencies are one plain `Services` struct built by `services.New(env, app)`. No `make`/`bind`/`singleton`, no auto-wiring, no method injection.
- **Errors, not exceptions.** Every DB/cache/queue/mail call takes `ctx` first and returns `error`. HTTP errors are values: `web.Abort(status)`, `web.Abortf`, `web.Invalid`, `auth.ErrUnauthenticated`; `web.Fail(err)` renders them.
- **Explicit registration, no discovery.** Jobs (`jobs.All`), listeners (`listeners.All`, `laravel.Listen(fn)`), commands (`commands.All`), seeders, migrations (`migrations.All`), features and morph types are listed in Go slices wired in `bootstrap/app.go`. An unregistered job fails at dispatch; an unregistered listener is silently never called.
- **Config.** No `config/*.php`, no `config('a.b')`. Typed `*config.Config` (from env + `Options.Configure`), read via `config.From(ctx)`.
- **Routing.** Named routes exist but are opt-in: `.Name("users.show")` (resources auto-name). Model binding is explicit in the handler (`model.FromRoute[T](r, "post")`). Middleware are struct values with fields, not string aliases.
- **Validation.** No FormRequest class: the input struct is the request, with a `Rules()` method using `validation.For` + `rule.Field(&f.X, ...)`; `r.Validate[T]()` binds and validates. Messages and the 422 body match Laravel's English wording and shape.
- **Models.** Plain structs with an `ID` field; generic query functions under `go.laravel.com/model`. No `$fillable`/`$guarded`, accessors/mutators, global scopes, observers, or model-level soft deletes.
- **Migrations are forward-only** (`db.Migration{Name, Run}`; no `down`, no `migrate:rollback`). The `migrations` table is identical to PHP's.
- **Generators:** only `make:command`, `make:job`, `make:migration`.
- **Wire formats differ from PHP** for sessions, cache values, queue payloads, framework tables and remember cookies. Encryption (`APP_KEY` payloads), cookie encryption, bcrypt hashes, validation messages, and 401/403/422 JSON bodies are compatible. See [Parity traps](#parity-traps).

## Table of contents

- **[Core](#part-core)**
  - [Project structure & bootstrapping](#project-structure--bootstrapping--docs-structuremd-installationmd-lifecyclemd)
  - [Request lifecycle](#request-lifecycle--docs-lifecyclemd)
  - [Configuration & environment](#configuration--environment--docs-configurationmd-deploymentmd-installationmd)
  - [Services / container / DI](#services--container--di--docs-servicesmd-structuremd-configurationmd)
  - [context.Context usage & context values](#contextcontext-usage--context-values--docs-contextmd-tasksmd)
  - [Packages / service providers](#packages--service-providers--docs-packagesmd-lifecyclemd)
  - [Console commands](#console-commands--docs-consolemd-structuremd)
  - [Processes](#processes--docs-processesmd)
  - [Tasks / concurrency](#tasks--concurrency--docs-tasksmd-contextmd)
  - [Lottery](#lottery--docs-lotterymd)
  - [Strings & numbers helpers](#strings--numbers-helpers--docs-stringsmd)
  - [Dates & time](#dates--time--docs-timemd)
  - [URL generation](#url-generation--docs-urlsmd)
  - [Head / meta](#head--meta--docs-headmd)
  - [Maintenance mode](#maintenance-mode--docs-not-found-in-docs-source-maintenancego-middlewaremaintenancego-internalmaintenance)
  - [Development workflow](#development-workflow--docs-developmentmd-installationmd)
  - [Deployment](#deployment--docs-deploymentmd-installationmd)
  - [Documentation index](#documentation-index--docs-documentationmd-developmentmd)
- **[HTTP](#part-http)**
  - [Routing](#routing--docs-routingmd)
  - [Handlers (controllers)](#handlers-controllers--docs-handlersmd)
  - [Middleware](#middleware--docs-middlewaremd)
  - [Requests](#requests--docs-requestsmd)
  - [Validation & FormRequest](#validation--formrequest--docs-validationmd)
  - [Responses](#responses--docs-responsesmd)
  - [Errors / exception handler](#errors--exception-handler--docs-errorsmd)
  - [Pagination](#pagination--docs-paginationmd)
- **[HTTP: views, session, security, observability](#part-http-views-session-security-observability)**
  - [Views & templates](#views--templates--docs-viewsmd-templatesmd)
  - [Root view app.html](#root-view-apphtml--docs-inertiamd-headmd-vitemd-skeleton-resourcesviewsapphtml)
  - [Inertia](#inertia--docs-inertiamd-source-inertiago-webtestinertiago)
  - [Vite](#vite--docs-vitemd-source-vitevitego-skeleton-viteconfigts-packagejson)
  - [Session & flash](#session--flash--docs-sessionmd-source-sessiongo-middlewaresessiongo)
  - [Cookies](#cookies--docs-cookiesmd-source-cookiecookiego-middlewarecookiesgo)
  - [CSRF](#csrf--docs-csrfmd-source-middlewarecsrfgo)
  - [Rate limiting](#rate-limiting--docs-rate-limitingmd-source-middlewarethrottlego-rateratego)
  - [Logging](#logging--docs-loggingmd-source-configloggo-logloggo)
  - [Tracing](#tracing--docs-tracingmd-source-tracingtracinggo)
- **[Data](#part-data)**
  - [Models: definition, naming, keys, timestamps](#models-definition-naming-keys-timestamps--docs-modelsmd-databasemd)
  - [Casts (JSON, enums, dates, decimals, encrypted)](#casts-json-enums-dates-decimals-encrypted--docs-modelsmd-databasemd-encryptionmd)
  - [Mass assignment ($fillable / $guarded)](#mass-assignment-fillable--guarded--docs-modelsmd)
  - [Retrieving models](#retrieving-models--docs-modelsmd)
  - [Scopes (local / global)](#scopes-local--global--docs-modelsmd-model-relationshipsmd-searchmd)
  - [Accessors / mutators](#accessors--mutators--docs-modelsmd)
  - [Soft deletes](#soft-deletes--docs-schemamd)
  - [Model events / observers / hooks](#model-events--observers--hooks--docs-modelsmd-eventsmd)
  - [Serialization (hidden / visible / appends)](#serialization-hidden--visible--appends--docs-modelsmd-model-relationshipsmd)
  - [Route model binding](#route-model-binding--docs-modelsmd-model-relationshipsmd)
  - [Relationships: declaring (1:1, 1:n, belongs-to, m:n, through)](#relationships-declaring-11-1n-belongs-to-mn-through--docs-model-relationshipsmd)
  - [Polymorphic relationships (morphTo / morphMany / morphToMany)](#polymorphic-relationships-morphto--morphmany--morphtomany--docs-model-relationshipsmd-factoriesmd)
  - [Eager loading, counts, whereHas](#eager-loading-counts-wherehas--docs-model-relationshipsmd)
  - [Related writes (create via relation, associate, attach/detach/sync)](#related-writes-create-via-relation-associate-attachdetachsync--docs-model-relationshipsmd)
  - [Database: connections, raw queries, transactions](#database-connections-raw-queries-transactions--docs-databasemd)
  - [Query builder](#query-builder--docs-queriesmd)
  - [Migrations](#migrations--docs-migrationsmd)
  - [Schema builder](#schema-builder--docs-schemamd)
  - [Seeders](#seeders--docs-seedingmd)
  - [Factories](#factories--docs-factoriesmd)
  - [Search (Scout)](#search-scout--docs-searchmd)
  - [Testing (data, HTTP client, auth, time)](#testing-data-http-client-auth-time--docs-testingmd-factoriesmd)
- **[Auth & I/O](#part-auth--io)**
  - [Authentication](#authentication--docs-authenticationmd)
  - [Authorization](#authorization--docs-authorizationmd)
  - [Password reset](#password-reset--docs-passwordsmd)
  - [Email verification](#email-verification--docs-verificationmd)
  - [Social login](#social-login--docs-social-loginmd)
  - [Hashing](#hashing--docs-hashingmd)
  - [Encryption](#encryption--docs-encryptionmd)
  - [Cache](#cache--docs-cachemd)
  - [Redis](#redis--docs-redismd)
  - [Feature flags](#feature-flags--docs-feature-flagsmd)
  - [File storage](#file-storage--docs-filesystemmd)
  - [HTTP client](#http-client--docs-http-clientmd)
- **[Async & messaging](#part-async--messaging)**
  - [Queues: config & drivers](#queues-config--drivers--docs-queuesmd)
  - [Queues: defining & dispatching jobs](#queues-defining--dispatching-jobs--docs-queuesmd)
  - [Queues: inside a job](#queues-inside-a-job--docs-queuesmd)
  - [Queues: chains & batches](#queues-chains--batches--docs-queuesmd)
  - [Queues: workers & failed jobs](#queues-workers--failed-jobs--docs-queuesmd)
  - [Queues: testing](#queues-testing--docs-queuesmd)
  - [Workflows](#workflows--docs-workflowsmd)
  - [Events & listeners](#events--listeners--docs-eventsmd)
  - [Broadcasting](#broadcasting--docs-broadcastingmd)
  - [WebSockets / Reverb server](#websockets--reverb-server--docs-websocketsmd)
  - [Notifications](#notifications--docs-notificationsmd)
  - [Mail](#mail--docs-mailmd)
  - [SMS](#sms--docs-smsmd)
  - [Slack](#slack--docs-slackmd)
  - [Task scheduling](#task-scheduling--docs-schedulingmd)
- **[Parity traps](#parity-traps)**
  - [Parity notes (HTTP)](#parity-notes-http)
  - [Parity notes (views/session)](#parity-notes-viewssession)
  - [Parity notes (data)](#parity-notes-data)
  - [Parity notes (auth/IO)](#parity-notes-authio)
  - [Parity notes (async)](#parity-notes-async)
- **[Not available / no direct equivalent](#not-available--no-direct-equivalent)**
  - [Not available (core)](#not-available-core)
  - [Not available (HTTP-1)](#not-available-http-1)
  - [Not available (HTTP-2)](#not-available-http-2)
  - [Not available (data)](#not-available-data)
  - [Not available (auth/IO)](#not-available-authio)
  - [Not available (async)](#not-available-async)
- **[Go-only features](#go-only-features)**
  - [Go-only (core)](#go-only-core)
  - [Go-only (HTTP-1)](#go-only-http-1)
  - [Go-only (HTTP-2)](#go-only-http-2)
  - [Go-only (data)](#go-only-data)
  - [Go-only (auth/IO)](#go-only-authio)
  - [Go-only (async)](#go-only-async)
- **[Commands](#commands)**
- **[Skeleton contents to strip before porting](#skeleton-contents-to-strip-before-porting)**

---

# Part: Core

## Project structure & bootstrapping  (docs: structure.md, installation.md, lifecycle.md)
```php
// bootstrap/app.php
return Application::configure(basePath: dirname(__DIR__))->withRouting(web: ..., api: ..., health: '/up')->create();
```
```go
// main.go
package main

import (
	laravel "go.laravel.com"

	"app/bootstrap"
)

func main() {
	laravel.Run(bootstrap.Options())
}
```
```go
// bootstrap/app.go (skeleton, verbatim shape)
func Options() laravel.Options {
	return laravel.Options{
		Routes: laravel.Routes{
			Web:      routes.Web,      // func(route *routing.Router, cfg *config.Config)
			API:      routes.API,      // prefixed /api, stateless group
			Channels: routes.Channels, // func(channel *routing.Channels)
			Health:   "/up",
		},
		Middleware: func(m *laravel.Middleware, cfg *config.Config) {
			m.Web.Append(auth.Session[models.User]{})
			m.Web.Append(inertia.Middleware{Share: share, ErrorPage: "Error"})
		},
		Views:      resources.Views,          // embed.FS of resources/views
		Drivers:    []db.Driver{postgres.Driver}, // go.laravel.com/db/postgres | db/sqlite | db/mysql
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
- `laravel.Options` fields (source: laravel.go `type Options struct`): `Config *config.Config`, `Configure func(cfg *config.Config, env *config.Env)`, `Env *config.Env`, `Packages []laravel.Package`, `Routes laravel.Routes`, `Middleware func(m *laravel.Middleware, cfg *config.Config)`, `Users`, `Views fs.FS`, `ViewFuncs func(ctx) template.FuncMap`, `Errors web.Errors`, `Password rule.PasswordRule`, `Head head.Config`, `Logger *slog.Logger`, `LogHandler`, `Drivers []db.Driver`, `QueryListener`, `Cache`, `CacheStores`, `SessionStores`, `Migrations []db.Migration`, `Schema fs.FS`, `Seeders []laravel.Seeder`, `Commands []laravel.Command`, `DB`, `Morphs []any`, `Searchable`, `SearchEngines`, `SearchEmbedder`, `Listeners`, `Features`, `FeatureStore`, `Mailers`, `SlackActions`, `Jobs []any`, `Workflows []any`, `WorkflowStore`, `Register func(app *laravel.Registrar) error`, `Services func(env *config.Env, app *laravel.App) any`, `QueueConnections`, `NotificationChannels`, `SocialProviders`, `HTTP func(*httpclient.Client) *httpclient.Client`, `Lottery lottery.Results`, `Ticks []laravel.Tick`, `Schedule func(ctx context.Context, s *schedule.Schedule)`, `TracerProvider`.
- `laravel.Routes` fields: `Web`, `API`, `APIPrefix`, `Bare`, `Health`, `Channels`.
- Lower-level: `laravel.New(options) (*laravel.App, error)`, `app.Run(ctx)`, `app.Context(ctx)` (attach app to a ctx), `app.Config()`, `app.Routes()`, `app.Close()`, `laravel.Migrations(options)`.

**Files:** `main.go`; `bootstrap/app.go` (`Options`, `share`); `routes/{web,api,channels}.go`; `handlers/<resource>/` (e.g. `handlers/welcome`); `models/`; `services/services.go`; `commands/{commands,schedule,inspire}.go`; `jobs/jobs.go`; `events/`, `listeners/listeners.go`; `database/{migrations,seeders,factories,schema}/`; `resources/{js/pages,views,css,images}/`, `resources/resources.go` (`Views` embed); `public/`; `storage/{app/public,app/private,framework,logs}`; `tests/tests.go`, `tests/feature/*_test.go`. Suggested extra root packages: `features/`, `mails/`, `notifications/`, `policies/`, domain packages like `billing/`.
**Gotchas:**
- Go module is always named `app`: imports are `app/models`, `app/services`. Framework is `laravel "go.laravel.com"` (alias needed; package name differs from path).
- No auto-discovery: Laravel "doesn't look through your directories". Jobs, listeners, commands, feature flags must be listed (`jobs.All`, `listeners.All`, `commands.All`, `Features`). Forgotten job = dispatch error; forgotten listener = silently never called.
- No `app/Http/Middleware` dir: put middleware in the feature package (`billing.Subscribed`); a package named `middleware` collides with `go.laravel.com/middleware`.
- No `config/*.php` files in a new app; settings come from env + `Configure`.
- No global state: app lives in each request/job/command context; tests can build many apps in parallel.
- `services` must be its own package (bootstrap imports handlers/jobs; a job importing bootstrap = import cycle).

## Request lifecycle  (docs: lifecycle.md)
```php
// public/index.php -> Kernel -> global middleware -> router -> route middleware -> controller -> response
```
```go
// Startup order (laravel.New): config from env/.env -> Options.Configure -> Packages' Register
// -> Options.Register -> default middleware -> Options.Middleware -> routes -> checks -> services.New
// laravel.Run then: sets slog default, exports .env into os env, runs command (default "serve")
func Show(r *web.Request) *web.Response { return web.Text("ok") } // handler signature
```
Request path: HTTP kernel wraps `*http.Request` in `*web.Request` (trusted-proxy `X-Forwarded-*`, request ID, trailing slash dropped, app put in context) -> health route answered (before middleware) -> global middleware (security headers, trusted hosts, CORS, trim strings, method spoofing, maintenance) -> router (405 / `public/` file / fallback / 404) -> route timeout starts -> group middleware (`web`: cookies, session, CSRF, + app's `auth.Session`, `inertia.Middleware`; `api`: empty) -> route middleware -> body read -> handler returns `*web.Response` -> middleware unwind -> write -> `r.OnFinish` funcs -> request log line.

**Files:** `bootstrap/app.go` (`Configure`, `Register`, `Middleware`, `Services`, `Errors`).
**Gotchas:**
- Handlers return `*web.Response`; errors go through `web.Fail(err)` (rendered like a panic would be). Middleware signature `func(r *web.Request, next web.Next) *web.Response`.
- Startup validation: invalid env var or duplicate routes stops the app and lists every problem at once before serving.
- Shutdown on SIGTERM/Ctrl+C: stop accepting, close event streams, wait up to `SERVER_SHUTDOWN_TIMEOUT` (20s) for requests, ticks, background work; then `RunOnShutdown` ticks. Requests still running at the deadline get ctx cancelled + `503`.
- No service providers in app code: use `Configure`/`Register`/`Middleware`/`Services` options (applied after every package).

## Configuration & environment  (docs: configuration.md, deployment.md, installation.md)
```php
config('app.name'); app()->environment('local'); env('STRIPE_KEY');
```
```go
name := config.From(r).App.Name           // r or any app ctx
if config.From(ctx).App.Env == config.Local || config.From(ctx).App.Env == config.Staging { /* ... */ }

// bootstrap/app.go — PHP config/*.php equivalent for non-env settings
func configure(cfg *config.Config, env *config.Env) {
	cfg.Database.Connections = map[string]config.Connection{
		"reporting": {URL: env.String("REPORTING_DATABASE_URL", "")},
	}
	cfg.Session.Lifetime = 2 * time.Hour
	cfg.Session.Lottery = lottery.Odds(1, 50)
}
// laravel.Options{Configure: configure}

// *config.Env readers (also passed to services.New and Registrar.Env())
lifetime := env.Int("SESSION_LIFETIME", 120)
domain := env.String("SESSION_DOMAIN", "")
on := env.Bool("FEATURE_X", false)
key := env.Require("STRIPE_KEY")          // startup error if missing
roles := env.List("ADMIN_ROLES")          // comma-split
timeout := env.Value("REPORTING_TIMEOUT", 10*time.Second, time.ParseDuration)

// routes/middleware funcs get cfg as 2nd arg (no ctx at build time)
func Web(route *routing.Router, cfg *config.Config) {
	if cfg.App.Env == config.Local { route.Get("/mail-preview", mailpreview.Show) }
}

// paths
config.From(ctx).App.StoragePath("app", "invoices", "1234.pdf")
config.From(ctx).App.PublicPath("images", "logo.svg")

// per-test override
client := tests.New(t, laraveltest.Env(map[string]string{"APP_NAME": "Bookings"}))
```
Custom (app-own) settings: NOT on `config.Config`. Read them in `services.New(env *config.Env, app *laravel.App)` and store on the `Services` struct (see Services section); read with `services.From(ctx).Stripe.Key`.

Env vars (docs table + skeleton `.env.example`): `APP_NAME` (Laravel), `APP_ENV` (production default; constants `config.Local|Testing|Staging|Production`), `APP_DEBUG` (false), `APP_URL` (http://localhost), `APP_KEY`, `APP_BASE_PATH`, `APP_SIGNED_URL_IGNORE`, `SERVER_HOST` (127.0.0.1), `SERVER_PORT` (8000), `SERVER_SHUTDOWN_TIMEOUT` (20), `SERVER_MAX_CONNECTIONS` (8192, 0=off), `DATABASE_URL` (e.g. `postgres://postgres@127.0.0.1/laravel`, `sqlite:storage/database.sqlite`, `sqlite::memory:`), `DB_WRITE_URL`, `DB_READ_HOSTS`, `DB_STICKY`, `DB_TIME_PRECISION`, `SESSION_DRIVER` (cookie; skeleton: database), `SESSION_LIFETIME` (120), `SESSION_CONNECTION`, `SESSION_TABLE`, `SESSION_ENCRYPT`, `SESSION_DOMAIN`, `CACHE_STORE` (memory; skeleton: database), `DB_CACHE_CONNECTION`, `DB_CACHE_TABLE`, `DB_CACHE_LOCK_CONNECTION`, `DB_CACHE_LOCK_TABLE`, `FILESYSTEM_DISK` (local), `LOG_LEVEL` (info), `LOG_CHANNEL` (stderr|stdout|daily, comma list), `MAIL_MAILER` (log), `MAIL_FROM_ADDRESS`, `MAIL_FROM_NAME`, `RESEND_API_KEY`, `QUEUE_CONNECTION` (database if DATABASE_URL else sync; `cloud` on Laravel Cloud), `DB_QUEUE_*`, `REDIS_QUEUE*`, `SQS_PREFIX|QUEUE|SUFFIX`, `REDIS_URL` (redis://127.0.0.1:6379), `REDIS_DB`, `REDIS_CACHE_DB`, `INERTIA_SSR` (false), `BCRYPT_ROUNDS` (12), `BROADCAST_CONNECTION`, `REVERB_*`, `AWS_*`, `SMS_SENDER`, `SMS_FROM`, `TELNYX_*`, `SLACK_BOT_TOKEN`, `SLACK_SIGNING_SECRET`, `OTEL_*`, `FEATURE_STORE`, `SEARCH_ENGINE`, `WORKFLOW_STORE`.

**Files:** `.env`, `.env.example` (`.env.testing` used by tests if present); `bootstrap/app.go` (`Configure`); `services/services.go` (own settings); `tests/tests.go` (test overrides).
**Gotchas:**
- Typed `config.Config` struct: misspelled key = compile error. No `config('a.b.c')` string lookup — NOT FOUND in docs.
- Config is shared and read-only after build; never mutate it in a handler (`config.Set` NOT FOUND).
- No `config:cache`; NOT FOUND. `.env` copied into process env at start (so `os.Getenv` SDKs work); host env wins over `.env`.
- `.env` syntax: double quotes for spaces, `${NAME}` interpolation, single quotes keep `$` literal.
- Invalid values (`APP_DEBUG=maybe`, `SERVER_PORT=http`, bad `env.Int`) refuse startup and list all problems.
- Don't fail `services.New` on a missing secret (empty fallback; error at call time) — `key:generate` must run on a fresh clone.
- No app-wide timezone setting (`app.timezone` NOT FOUND); server location, usually UTC.
- `config.From(context.Background())` panics: must pass `r`, job/command `ctx`, or `client.Context()`.

## Services / container / DI  (docs: services.md, structure.md, configuration.md)
```php
$this->app->singleton(BillingClient::class, fn () => new BillingClient(config('services.stripe.key')));
app(BillingClient::class)->charge(2000);  // or constructor injection
```
```go
// services/services.go
package services

import (
	"context"

	laravel "go.laravel.com"
	"go.laravel.com/config"

	"app/billing"
)

type Services struct {
	Billing  *billing.Client
	Geocoder geo.Geocoder          // interface field when you need fakes
	GitHub   *httpclient.Client    // reusable client template
}

func New(env *config.Env, app *laravel.App) Services {
	tax := tax.NewCalculator(env.String("TAX_API_KEY", ""))
	return Services{
		Billing: billing.NewClient(env.String("STRIPE_KEY", ""), env.String("BILLING_CURRENCY", "usd"), tax),
		GitHub:  httpclient.BaseURL("https://api.github.com").Token(env.String("GITHUB_TOKEN", "")).AcceptJSON().EnsureSuccessful(),
	}
}

func From(ctx context.Context) *Services {
	return laravel.ServicesOf[*Services](ctx)
}
// bootstrap: Services: laravel.BuildServices(services.New)
// handler:   services.From(r).Billing.Charge(r, 2000)
// job/cmd:   services.From(ctx).Billing.Charge(ctx, j.AmountCents)
// test swap: services.From(client.Context()).Geocoder = &fakeGeocoder{}
```
**Files:** `services/services.go` (only `Services`, `New`, `From`); each integration in its own root package (`billing/client.go`, `geo/geocoder.go`, `search/client.go`); stateless domain logic as plain funcs `orders.Place(ctx, ...)`.
**Gotchas:**
- No IoC container, no auto-wiring, no `app()->make`, no `bind`/`singleton`/contextual binding, no facades: NOT FOUND in docs. One explicit struct built once; dependencies passed by constructor args in `New`.
- `laravel.ServicesOf[T](ctx)` looks up by type (generics); two registrations of the same type refuse startup.
- Built-in subsystems (db, cache, mail, storage, queue) are NOT on Services: use their packages with ctx (`db.Table`, `cache.Put(ctx, ...)`, `mail.To`).
- Shared across all goroutines: services must be concurrency-safe (`sync.Mutex`/atomics, `go test -race`). Never store per-request values (user, locale) in fields.
- Import flow is one-way: `bootstrap -> handlers/jobs/commands -> domain -> services -> integrations`; integrations must not import `services`.
- No "scoped"/request singletons on the container: use `laravel.Once` / `context.WithValue` (see Context section).

## context.Context usage & context values  (docs: context.md, tasks.md)
```php
Context::add('tenant', $tenant); once(fn () => User::count()); dispatch(fn () => ...)->afterResponse();
app()->terminating(fn () => ...);
```
```go
// first param of your own funcs: ctx context.Context (NOT *web.Request)
func (u *User) ProfileURL(ctx context.Context) (string, error) {
	return urls.Route(ctx, "users.show", "user", u.ID)
}

// log context (Laravel Context::add equivalent for logs; jobs inherit)
next(r.WithContext(log.With(r, "tenant", tenant)))
slog.InfoContext(ctx, "Order placed.", "order", order.ID)
v, ok := log.Value(ctx, "tenant"); ctx = log.Without(ctx, "tenant"); log.Attrs(r)
ctx = log.WithHidden(ctx, "impersonator", admin.ID)          // carried to jobs, not logged
id, ok := log.Hidden[int64](ctx, "impersonator"); log.WithoutHidden(...)

// request-scoped value: private key + accessor
type contextKey struct{}
ctx := context.WithValue(r.Context(), contextKey{}, team); return next(r.WithContext(ctx))
func FromContext(ctx context.Context) (models.Team, bool) { t, ok := ctx.Value(contextKey{}).(models.Team); return t, ok }

// once() equivalent: per request/job attempt/command
var UserCount = laravel.Once(func(ctx context.Context) (int, error) { return model.Query[User]().Count(ctx) })
var FindUser  = laravel.OnceFor(func(ctx context.Context, id int64) (User, error) { return model.Find[User](ctx, id) })

// after response
r.OnFinish(func() { os.Remove(path) })                       // quick cleanup; ctx already ended
r.Background(func(ctx context.Context) error { return webhooks.OrderShipped(ctx, order.ID) })
laravel.Background(ctx, func(ctx context.Context) error { ... }) // from command/job/schedule

// cancellation
if err := r.Err(); err != nil { return web.Fail(err) }
```
**Files:** any package; middleware that adds values lives in the feature package (`tenants.Identify`, `teams.Resolve`).
**Gotchas:**
- `r` IS a `context.Context` (`r` == `r.Context()`); pass `r` to every query/HTTP call. Passing `context.Background()`/`t.Context()` to Laravel funcs panics with an explanatory message; use `app.Context(ctx)` in your own `main`.
- Commands, jobs, scheduled tasks have no logged-in user; pass the user as a job model field.
- Ctx is cancelled when client leaves, route timeout, shutdown deadline, or after response sent. Timeout/shutdown -> `503`; cancelled queries return errors that Laravel doesn't report.
- A bare `go` goroutine with `r` fails after response and a panic kills the process: use `r.Background`/`laravel.Background`/`task.*`.
- `Once` caches errors too (not panics/ctx errors); shared pointer/slice/map results must not be mutated. `OnceFor` key must be comparable.
- Background work in a transaction starts after commit, discarded on rollback; not a queue (no retry, lost on crash).

## Packages / service providers  (docs: packages.md, lifecycle.md)
```php
class InspireServiceProvider extends ServiceProvider { public function boot() { $this->loadRoutesFrom(...); $this->loadViewsFrom(..., 'inspire'); } }
// composer require example/inspire (auto-discovered)
```
```go
package inspire

type Quotes struct{ configure []func(cfg *Config); all []string }

func New(configure ...func(cfg *Config)) *Quotes { return &Quotes{configure: configure} }

func (q *Quotes) Register(app *laravel.Registrar) error {
	env := app.Env()
	cfg := Config{Header: env.Bool("INSPIRE_HEADER", true)}
	for _, change := range q.configure { change(&cfg) }
	app.Services(q)
	app.Web(func(route *routing.Router, cfg *config.Config) {
		route.Get("/inspire", q.Show).Name("inspire")
	})
	app.Middleware(func(m *laravel.Middleware) { m.Web.Append(AddInspiration{Quotes: q}) })
	files, err := fs.Sub(views, "views") // //go:embed views
	if err != nil { return err }
	app.Views("inspire", files)          // render web.View("inspire::quote", data)
	app.Assets("inspire", publicFS)      // served at /vendor/inspire/...
	app.Migrations(migrations.All...)
	app.Seeders(laravel.Seeder{Name: "billing:plans", Run: seedPlans})
	app.Commands(&ListQuotes{quotes: q})
	app.Jobs(SendDailyQuote{})
	app.Schedule(func(ctx context.Context, s *schedule.Schedule) { s.Job(SendDailyQuote{}).DailyAt("08:00") })
	return nil // non-nil error stops the app at startup
}

func From(ctx context.Context) *Quotes { return laravel.ServicesOf[*Quotes](ctx) }
// app: Packages: []laravel.Package{inspire.New()}
```
- Registrar methods: `Env`, `Config`, `Services`, `Web`, `API`, `Bare`, `Channels`, `Middleware`, `Views`, `ViewFuncs`, `Assets`, `Migrations`, `Seeders`, `Commands`, `Jobs`, `Workflows`, `Schedule`, `Listeners`, `Ticks`, `Features`, `Errors`, `LogHandler`, `CacheStore`, `SessionStore`, `FeatureStore`, `WorkflowStore`, `Mailer`, `QueueConnection`, `NotificationChannels`, `SlackActions`, `SearchEngine`, `SocialProvider`.

**Files:** separate Go module (`go mod init github.com/example/inspire`; `go get go.laravel.com`); app: `go get` + list in `bootstrap/app.go` `Packages`; local dev via `go work init . ../inspire`. Override views at `resources/views/vendor/inspire/*.html`, assets at `public/vendor/inspire/`.
**Gotchas:**
- No auto-discovery (no `extra.laravel.providers`): must list in `Packages`. Registered in list order; app options always applied after all packages (app can `m.Remove(inspire.AddInspiration{})`).
- No `register()`/`boot()` split; one `Register(*laravel.Registrar) error`. May be called more than once on the same value: assign, don't append.
- No `mergeConfigFrom`/`publishes` config: package reads its own env in `Register` + functional options to `New`.
- `vendor:publish <namespace> <view>` copies views only (`laravel vendor:publish inspire quote`). Publishing config/migrations: NOT FOUND in docs.
- Error types can expose `StatusCode() int`; `app.Errors(web.Errors{Ignore, DontFlash, Render})`.
- Package tests: `laraveltest.New(t, laravel.Options{Packages: ...}, with...)`; startup-check tests call `laravel.New(laravel.Options{Config: laraveltest.Config(), Env: config.NewEnv(nil), ...})`.

## Console commands  (docs: console.md, structure.md)
```php
protected $signature = 'posts:publish {id*} {--force} {--days=30}';
public function handle() { $this->info('Done'); $this->table([...], $rows); $this->ask('Name?'); }
```
```go
package commands

type PublishPosts struct {
	force bool
	days  int
}

func (*PublishPosts) Name() string        { return "posts:publish" }
func (*PublishPosts) Description() string { return "Publish draft posts" }
func (*PublishPosts) Aliases() []string   { return []string{"publish"} }          // optional

func (p *PublishPosts) Flags(flags *flag.FlagSet) {                                // options (stdlib flag)
	flags.BoolVar(&p.force, "force", false, "Publish posts that are already published again")
	flags.IntVar(&p.days, "days", 30, "Delete drafts older than this many `days`")
}

func (*PublishPosts) Arguments() []laravel.Argument {                              // positional args
	return []laravel.Argument{{Name: "ID", Description: "The IDs", Required: true, Many: true}}
}

func (p *PublishPosts) Run(ctx context.Context, c *console.Console) error {
	n, err := db.Table("posts").WhereIn("id", c.Args).Update(ctx, db.Values{"published_at": date.Now(ctx)})
	if err != nil { return err }       // prints, reports, exit 1
	c.Successf("Published %d posts.", n)
	return nil                          // exit 0; console.Exit(3) for custom status
}
// register: commands/commands.go  var All = []laravel.Command{&PublishPosts{}}
```
- Output (`*console.Console`): `Info`, `Step`, `Success`, `Warn`, `Error`, `Line`, `NewLine`, `Note(title, body)`, `Table(headers, rows)`, `Paint(console.Success|Warning|Error|Info|Accent|Muted, s)`, `Markup("<fg=red;bg=..;options=bold>..</>")`, `console.Escape`, `Verbose`/`VeryVerbose`/`Debug`, every method has `...f` variant; `c.Verbosity >= console.Verbose`; `c.Stdout()`, `c.Stderr()`.
- Prompts (take ctx): `Ask`, `Secret`, `Confirm(ctx, q, default)`, `Choice`, `MultiChoice`, `Select`/`MultiSelect` with `console.Item[T]{Value, Label, Hint}`; options `console.Required()`, `Default`, `Defaults`, `Validate(func(string) error)`, `Placeholder`, `Hint`, `Suggest`, `SuggestFunc`, `Multiline()`, `Searchable()`.
- Progress: `c.Progress(n, msg)` -> `Advance`, `Message`, `Hint`, `Finish`/`Cancel`/`Fail`; `c.Spinner(msg)`; `c.ProgressEach(msg, slice, fn)`; `c.Spin(msg, fn)`; `c.ProgressGroup`.
- Optional methods: `Signals() []os.Signal` (`console.ShutdownSignals()`, read `c.Signals` chan), `LongRunning() bool`, `WithTicks() bool`.
- Test: `client.Command("posts:prune --days=30").AssertSuccessful().AssertErrorOutputContains(...)`, `CommandArgs([]string{...})`, `laraveltest.Answer(q, a)`, `laraveltest.Signal(os.Interrupt)`, `AssertOutputContains`, `AssertExitCode`, `AssertFailed`, `AssertNoOutput`.
- Generators that exist (source: builtin.go; `make_command.go`, `make_job.go`, `migrate.go`): `make:command <NAME>` (writes `commands/<snake>.go`, appends to `commands.All`), `make:job <NAME|pkg.Type>` (writes `jobs/` or `<pkg>/`, appends to `jobs.All`), `make:migration <NAME>` (flags `--create=<table>`, `--table=<table>`). Every other `make:*` (model, controller, request, middleware, event, listener, mail, notification, policy, factory, seeder, test, resource, enum...) NOT FOUND in docs or source.
- Built-in commands (source: builtin.go, queue_commands.go, schedule_commands.go, maintenance.go): `help`, `list`, `serve` (`--host`, `--port`), `reverb:start`, `down`, `up`, `route:list` (`--json`, `--path`, `--name`, `--handler`, `--method`, `--middleware`), `key:generate` (`--show`), `cache:clear`, `cache:prune`, `migrate` (`--force`, `--database`, `--seed`, `--seeder`, `--schema-path`, `--schema-only`), `migrate:fresh`, `migrate:status`, `schema:dump` (`--prune`, `--path`, ...), `db:seed`, `make:migration`, `make:command`, `make:job`, `vendor:publish`, `feature:purge`, `search:import|flush|index|delete-index`, `queue:work|clear|restart|failed|retry|forget|flush|retry-batch|prune-batches`, `schedule:run|work|list|clear-cache|interrupt`, `workflow:list|show|cancel|retry|recover|prune`.

**Files:** `commands/<name>.go`, `commands/commands.go` (`All`), `commands/schedule.go` (`Schedule`).
**Gotchas:**
- No signature DSL: options are a stdlib `flag.FlagSet` bound to struct fields; args via `Arguments()` + `c.Args []string` (strings; convert yourself). Reserved: `-q -v -vv -vvv -n -h`.
- No `$this->argument()`/`option()`; no `Artisan::call()` from code — NOT FOUND in docs.
- Exit codes: nil=0, error=1 (printed + reported), usage=2, `console.Exit(n)`, ctx cancel by signal=130.
- Messages -> stderr, results (`Line`, `Table`) -> stdout.
- Duplicate name/alias with a built-in or another app command refuses startup; app command overrides a package's same name.
- No `migrate:rollback`/`down` migrations listed (forward-only per skill docs); only `migrate`, `migrate:fresh`, `migrate:status`.
- Commands do real work in tests (e.g. `key:generate` without `--show` writes `.env`).

## Processes  (docs: processes.md)
```php
$result = Process::path('scripts')->timeout(120)->env(['X' => 'y'])->run(['bash', 'import.sh']); $result->output();
Process::fake(['git *' => Process::result('a1b2')]);
```
```go
res, err := process.Run(r, "git", "log", "-1", "--format=%h %s") // no shell; res.Output, res.ErrorOutput, res.ExitCode
_, err = process.EnsureSuccessful().Run(ctx, "git", "pull")       // *process.ExitError on non-zero
res, err = process.Shell(r, "cat storage/logs/*.log | grep -c ERROR")
importer := process.Dir("scripts").Timeout(2*time.Minute).IdleTimeout(30*time.Second).
	Env("IMPORT_PATH", "storage/imports").UnsetEnv("AWS_SECRET_ACCESS_KEY").Input("a\nb\n")
res, err = importer.Run(ctx, "bash", "import.sh", "users")
process.WithoutInheritingEnv().Env("PATH", "/usr/bin:/bin").Run(ctx, "node", "render.js")
process.Stdout(c.Stdout()).Stderr(c.Stderr()).Quietly().Run(ctx, "npm", "run", "build")
running, err := process.Timeout(0).Start(ctx, "bash", "import.sh") // StartShell for shell
for chunk := range running.Chunks(ctx) { /* ... */ }
ok := running.WaitUntil(readyCtx, func(chunk string) bool { return strings.Contains(chunk, "Listening") })
res, err = running.Wait(); res, err = running.Stop(10 * time.Second); running.Signal(syscall.SIGUSR2); running.PID(); <-running.Done()

// tests
processes := processtest.New(client).
	Respond("git rev-parse *", processtest.Result{Output: "a1b2c3\n"}).
	Respond("ls *", processtest.NewSequence(processtest.Result{}, processtest.Result{})).
	Respond("ffmpeg *", processtest.TimedOut(processtest.Result{})).
	Respond("convert *", processtest.FailedToStart(exec.ErrNotFound)).
	PreventStrayProcesses()
processes.AssertRan("git pull"); processes.AssertRanTimes(...); processes.AssertNotRan(...); processes.AssertRanInOrder(...)
processes.AssertNothingRan(); processes.AssertRanWhere(func(cmd *process.Command) bool { ... }); processes.Ran()
```
**Gotchas:**
- Every call takes ctx first; process is killed when ctx ends.
- Default timeout 60s (Laravel PHP: 60s too); `Timeout(0)` removes it. Errors: `*process.StartError` (`errors.Is(err, exec.ErrNotFound)`), `*process.ExitError` (`.Result`), `*process.TimeoutError` (`.Result`, `.Idle`), wrapped ctx error.
- Non-zero exit is not an error unless `EnsureSuccessful`. Runners are immutable templates (each option returns a new runner).
- Default working dir = app base path. No `Process::pool`/`concurrently`: use `task.Run` (NOT FOUND as process API).
- Scheduler `Exec`/`Shell` tasks bypass `process`, so fakes don't cover them. Unmatched process in fake = empty success unless `PreventStrayProcesses` (`process.ErrNotFaked`). `processtest.AnswerFunc`, `WhenEmpty` available.

## Tasks / concurrency  (docs: tasks.md, context.md)
```php
[$users, $orders] = Concurrency::run([fn () => User::count(), fn () => Order::count()]);
defer(fn () => ...);
```
```go
var users, orders int
err := task.Run(r,
	func(ctx context.Context) (err error) { users, err = db.Table("users").Count(ctx); return err },
	func(ctx context.Context) (err error) { orders, err = db.Table("orders").Count(ctx); return err },
)
u, o, err := task.Both(r, fnA, fnB)
g := task.NewGroup(r); g.Go(func(ctx context.Context) error { ... }); err = g.Wait()
res, err := task.First(r, fnA, fnB)                           // race; first return wins (even error)
out, err := task.Map(r, items, 5, func(ctx context.Context, it string) (R, error) { ... }) // ordered, bounded
err = task.Each(r, emails, 5, func(ctx context.Context, e string) error { ... })
res, err = task.Timeout(r, 3*time.Second, fn)                 // *task.TimeoutError -> 504
if _, ok := errors.AsType[*task.TimeoutError](err); ok { /* fallback */ }
err = task.Sleep(ctx, 500*time.Millisecond)
t := task.Go(r, db.Table("orders").Count); n, err := t.Wait()

// Ticks: per-process interval work (bootstrap/app.go)
Ticks: []laravel.Tick{{Name: "flush-view-counts", Every: 10 * time.Second,
	When: func(host laravel.Host) bool { return host.IsServer() }, Run: flushViewCounts,
	RunOnShutdown: true, Immediately: false, Jitter: 0}},
host, ok := laravel.CurrentHost(ctx) // host.IsServer(), IsWorker(), IsCommand(), host.Queues, host.Connection, host.Command
err := client.Tick("flush-view-counts") // tests
```
**Gotchas:**
- Mostly Go-only (Laravel's `Concurrency` facade is closest). Pass each function's own `ctx`, never `r`. First error cancels siblings. Panics become errors (500), unlike bare goroutines.
- Inside a transaction (incl. `RefreshDatabase` tests), task queries take turns on the tx connection.
- `task.Go` errors are not reported automatically; its ctx ends with the request; shutdown doesn't wait for it (use `r.Background`).
- Ticks run in `serve`, `queue:work`, and long-running commands with `WithTicks()`; not in scheduler/tests. Every process runs every tick (use scheduler for once-per-cluster).
- `defer()` helper equivalent: `r.Background` / `r.OnFinish`.

## Lottery  (docs: lottery.md)
```php
Lottery::odds(1, 20)->winner(fn () => ...)->choose();  Lottery::alwaysWin();
```
```go
show := lottery.Odds(1, 20).Draw(r) // bool
cfg.Session.Lottery = lottery.Odds(1, 50) // in Configure
client := tests.New(t, laraveltest.Lottery(lottery.AlwaysWin)) // AlwaysLose, lottery.Fix(true, false)
```
**Gotchas:** `Draw` needs ctx (test-controllable per app). No `winner`/`loser` callbacks — NOT FOUND; branch on the bool. `Fix` sequences are app-wide (session middleware may consume draws first). Per-user sticky draws: use a feature flag.

## Strings & numbers helpers  (docs: strings.md)
```php
Str::slug('My First Post'); Str::plural('post', $n); Str::limit($s, 20); Number::abbreviate(1250000); Str::uuid();
```
```go
import ("go.laravel.com/str"; "go.laravel.com/number")
str.Slug("My First Post"); str.SlugWith(s, "_"); str.Headline("first_name"); str.Plural(str.Snake("BlogPost"))
str.Plural("comment", len(comments)); str.Singular("people")
str.Limit(s, 20); str.LimitWith(s, 9, " →"); str.Words(s, 3); str.WordsWith(s, 3, " >>>")
excerpt, ok := str.Excerpt(body, q, 40)
str.Mask("4242424242424242", '*', 0, -4); str.PadStart("42", 5, '0')
str.Random(40); str.Password(16); str.UUID(); str.UUID7(); str.ULID()
number.Format(1234.567, 2); number.Abbreviate(1_250_000); number.FileSize(1536); number.Percentage(87.25, 1)
number.Ordinal(22); number.Cents(199950, "USD"); number.Currency(19.5, "EUR")
number.Currency(invoice.Total.Round(2).Float64(), "USD") // numeric.Decimal
```
- `str` full list: `ASCII After AfterLast Before BeforeLast Between BetweenFirst Camel Deduplicate Digits Excerpt Finish Headline Kebab Limit LimitWith LowerFirst Mask PadBoth PadEnd PadStart Password Plural Random ReplaceEnd ReplaceLast ReplaceStart Resembles Singular Slug SlugWith Snake SplitUpper Squish Start Studly Swap Take Title ULID UUID UUID7 UpperFirst WordCount WordWrap Words WordsWith`.
- `number`: `Abbreviate Cents Currency FileSize Format Ordinal Percentage` (generic over numeric types). `numeric` (source: numeric/): `numeric.Decimal` with `New`, `FromInt`, `Parse`, `MustParse`, methods `Add Sub Mul Div Round Cmp Equal Abs Neg Sign Scale IsZero String Float64`.
**Gotchas:**
- Plain functions, no fluent `Str::of()`/`Stringable` — NOT FOUND. Use stdlib for upper/lower (`strings.ToUpper`), contains/startsWith (`strings.Contains/HasPrefix`), replace (`strings.ReplaceAll`), `Str::is` -> `str.Resembles` (case-sensitive, `*` glob), regex -> `regexp`.
- Lengths count Unicode chars. Slug keeps accents unless `str.ASCII` first. `Before/After` return whole string if search missing (use `strings.Cut` to know).
- `number` is English-only formatting; `number.Format` locale arg NOT FOUND. Money: store cents (int) or `numeric.Decimal`; round Decimal before `Float64()`.
- IDs are `string`; models with string PKs must set `ID: str.UUID7()` before `model.Create`.

## Dates & time  (docs: time.md)
```php
now()->addMonth(); $date->diffForHumans(); Carbon::parse('2026-10-05'); $user->created_at->isPast(); Carbon::setTestNow(...)
```
```go
now := date.Now(r)                         // time.Time from app clock (NOT time.Now)
today := date.Today(r); local := date.TodayIn(r, chicago) // date.Date
date.AddMonths(sub.StartedAt, 1); date.AddYears(t, 1)     // clamps to month end; time.AddDate overflows
date.StartOfDay(t); date.EndOfDay(t); date.StartOfWeek(t); date.FirstOfMonth(t); date.LastOfMonth(t)
date.IsPast(r, t); date.IsFuture(r, t); date.IsToday(r, t); date.IsTomorrow(r, t); date.IsYesterday(r, t)
date.IsWeekend(t); date.IsWeekday(t); date.IsSameDay(a, b); date.IsBetween(t, start, end)
date.DiffInDays(a, b); date.DiffInMonths(a, b); finished.Sub(started) // time.Duration
date.ForHumans(r, t); date.CompactForHumans(r, t); date.DurationForHumans(d)
d, err := date.Parse("2026-10-05"); date.Of(t.In(chicago)); d.In(chicago)
d.AddDays(-3); d.AddMonths(1); d.Before(today); d == today; today.DaysUntil(d); d.Format("January 2, 2006"); d.ForHumans(r)
t, err := time.Parse(time.RFC3339, s); time.ParseInLocation(layout, s, loc)
client.Travel(31 * 24 * time.Hour) // tests; TravelTo, Freeze in testing.md
```
**Gotchas:**
- No Carbon: stdlib `time.Time`/`time.Duration` + `date` helpers; layouts use reference date `2006-01-02 15:04:05`, not `Y-m-d`.
- `date.Today(ctx) date.Date` and `date.TodayIn(ctx, loc) date.Date` both take ctx (source: date/now.go; docs prose omits the arg).
- No app timezone; convert with `t.In(loc)`. IANA tzdata embedded. Compare with `Equal`, not `==` (for `time.Time`); `date.Date` compares with `==`.
- Nullable columns = pointers (`*time.Time`, `*date.Date`). Times stored at microsecond precision (`DB_TIME_PRECISION`).
- Templates: `{{date "Jan 2" .CreatedAt}}`, `{{forHumans .CreatedAt}}`.
- Durations everywhere (`10*time.Minute`), no int seconds/minutes; `Until` variants take `time.Time` (`queue.DelayUntil`, `urls.TemporarySignedRouteUntil`).

## URL generation  (docs: urls.md)
```php
route('users.show', ['user' => 1]); url('/about'); URL::signedRoute('unsubscribe', ['user' => 1]);
URL::temporarySignedRoute('invoices.download', now()->addMinutes(30), ['invoice' => 42]); $request->hasValidSignature();
```
```go
link, err := urls.Route(r, "users.show", "user", 1)                  // pairs; extras -> query string
link, err = urls.Route(r, "users.index", urls.Params{"page": 2})     // dynamic map
link, err = urls.Route(r, "users.show", "account", "acme", "user", 42) // domain params explicit
link, err = urls.Route(r, "posts.comments.index", "post", &post)       // model -> ID / RouteKeyName / {post:slug}
abs := urls.To(r, "/about")
asset := view.VendorAsset(r, "inspire", "inspire.css")
signed, err := urls.SignedRoute(r, "unsubscribe", "user", 1)
tmp, err := urls.TemporarySignedRoute(r, "invoices.download", 30*time.Minute, "invoice", 42)
until, err := urls.TemporarySignedRouteUntil(r, "invoices.pay", invoice.DueAt, "invoice", invoice.ID)
route.Get("/unsubscribe/{user}", newsletter.Unsubscribe).Name("unsubscribe").
	Middleware(middleware.ValidateSignature{Ignore: []string{"utm_source"}})
if !r.HasValidSignature() { return web.Abort(http.StatusForbidden) }
errors.Is(err, urls.ErrExpired); errors.Is(err, urls.ErrInvalidSignature)
r.FullURL(); r.URL.Path; r.Session().PreviousURL()
return web.RedirectRoute(...) // redirect by name
```
- Template: `{{route "users.show" "user" .ID}}`, `{{vendorAsset "inspire" "inspire.css"}}`.
- Source only (urls/urls.go): `urls.Has(ctx, name) bool`, `urls.TemporarySignedURL(ctx, path, lifetime, url.Values)`, `urls.TemporarySignedURLUntil`, `urls.Verify(ctx, *url.URL, ignore...)`.
**Gotchas:**
- Every func takes ctx; outside a request uses `APP_URL` (set it in prod). `urls.Route` returns `(string, error)`; unknown name/missing param = error (`web.Fail` -> 500).
- Custom param types need `String()`; other values formatted via `fmt.Sprint`.
- Signing needs `APP_KEY`; `signature`/`expires` reserved. Signature covers URL only (read signed values from `r.PathValue`/`r.Query`). Behind TLS LB, configure trusted proxies or signatures fail. Global ignore: `APP_SIGNED_URL_IGNORE`.
- `url()->current()/previous()` -> `r.FullURL()` / `r.Session().PreviousURL()`. `asset()` for Vite: see vite.md (not core). `action()` (URL to controller) NOT FOUND.

## Head / meta  (docs: head.md)
```php
// no core equivalent; typically <title>{{ $title }}</title> in Blade or Inertia <Head>
```
```go
head.Merge(r, head.Head{Title: post.Title, Description: post.Summary, Type: "article",
	Images: []head.Image{{URL: post.ImageURL, Alt: post.ImageAlt, Width: 1200, Height: 630}},
	Robots: "noindex, nofollow", Meta: map[string]string{"article:author": post.Author},
	Links: []head.Link{{Rel: "alternate", Href: "/fr/posts", Hreflang: "fr"}},
	Schemas: []head.Schema{jsonld.Product{Name: p.Name, Offers: &jsonld.Offer{Price: p.Price, Currency: "USD", Availability: jsonld.InStock}}},
})
head.Merge(r, head.Paginated(posts))
// bootstrap/app.go
Head: head.Config{
	Defaults: head.Head{Description: "...", Canonical: head.CurrentURL(), Type: "website", SiteName: "Laravel",
		TwitterCard: "summary_large_image", TitleTemplate: "%s | Laravel News",
		ThemeColors: []head.ThemeColor{{Color: "#111827", Media: head.Dark}},
		Icons: []head.Icon{{Href: "/favicon.svg", Type: "image/svg+xml"}, head.AppleTouchIcon("/apple-touch-icon.png", "180x180")},
		Manifest: "/site.webmanifest", Preconnect: []string{"https://fonts.bunny.net"},
		Preloads: []head.Preload{{Href: "/fonts/inter.woff2", As: "font", Type: "font/woff2"}},
		Feeds: []head.Feed{head.Atom("/feed.atom", "Atom")}},
	Errors: func(status int) head.Head { return head.Head{Robots: "noindex, follow"} },
},
// routes: route.View("/contact", "contact", nil).WithHead(head.Head{Title: "Contact Us"}); route.Prefix("/admin").WithHead(...)
// views: {{head}} / {{head "Users"}}; Inertia root view: {{.Head}} + serverHead: true in app.tsx
```
**Gotchas:** Go-only feature (server-rendered SEO head for views and Inertia). Layer precedence: app name < `head.Config.Defaults` < group/route `WithHead` < `head.Merge` calls (in order) < view title < error metadata. `Images` replace lower layers; `Schemas` append; `Meta`/`Links`/etc. merge by key. `head.CanonicalURL("/posts/1")`, `head.CurrentURL("page")`, `head.ErrorPage(r, status)` in custom error Render, `head.RSS`. Empty JSON-LD value = 500. Tests: `AssertTitle`, `AssertMeta`, `AssertMetaMissing`, `AssertLink`, `AssertLinkMissing`, `AssertSchema`.

## Maintenance mode  (docs: NOT FOUND in docs; source: maintenance.go, middleware/maintenance.go, internal/maintenance)
```php
php artisan down --secret=abc --retry=60 --render=errors::503; php artisan up; app()->isDownForMaintenance();
```
```shell
laravel down --secret=abc --retry=60 --refresh=15 --status=503 --redirect=/ --render=<view> --with-secret
laravel up
```
```go
if laravel.IsDownForMaintenance(ctx) { return nil } // source only: maintenance.go
// global middleware (added by default, laravel.go): middleware.PreventRequestsDuringMaintenance{Except: []string{"webhooks/*"}}
```
**Gotchas:** Undocumented in guides (source only). File-based: down file at `storage/framework/down` (internal/maintenance `Path`), read on every request so works across processes on one host only (not multi-server; no cache-driver mode found). Secret path sets 12h bypass cookie (Laravel Classic-compatible). `--render` prerenders a view at `down` time.

## Development workflow  (docs: development.md, installation.md)
```php
composer run dev   // php artisan serve + queue:listen + vite
```
```shell
laravel dev                 # server + queue worker + Vite; rebuild/restart on .go, go.mod, go.sum, .env
npm run dev:server          # nodemon -> go run .
npm run dev:queue           # nodemon -> go run . queue:work
npm run dev:vite            # vp dev
laravel reverb:start        # websockets, separate terminal
go test ./...  ;  go test -count=1 ./...  ;  go test ./tests/feature -run TestPosts
gofmt -w .  ;  go vet ./...  ;  npm run types:check  ;  npm run check  ;  npm run check:fix
```
**Files:** `AGENTS.md`, `CLAUDE.md` (imports `@AGENTS.md`), `.agents/skills/` (7 skills: `writing-laravel-go-apps`, `database-and-models`, `validation-and-input`, `auth-and-authorization`, `queues-and-workflows`, `testing-laravel-go-apps`, `inertia-frontend`), `package.json` scripts.
**Gotchas:** Compiled language: every change rebuilds; `laravel <cmd>` compiles first and only shows compiler output on failure. Tests need PostgreSQL by default (`tests.New` uses `laraveltest.RefreshDatabase`). Go caches passing tests: use `-count=1` after env changes. Frontend is Vite Plus (`vp`), Inertia v3 + React + TS + Tailwind 4.

## Deployment  (docs: deployment.md, installation.md)
```php
php artisan config:cache && php artisan migrate --force   // + php-fpm/nginx, Horizon/supervisor
```
```shell
npm run build                 # or npm run build:ssr + INERTIA_SSR=true + node bootstrap/ssr/app.js
GOOS=linux GOARCH=amd64 go build -o app .
./app                         # serve (default command)
./app migrate --force
./app queue:work              # under process manager; ./app queue:restart after deploy
* * * * * cd /path/to/app && ./app schedule:run >> /dev/null 2>&1
./app schedule:interrupt      # after replacing binary if sub-minute tasks
./app key:generate --show
```
```go
// bootstrap/app.go behind a load balancer
Middleware: func(m *laravel.Middleware, cfg *config.Config) { m.Proxies = []string{"10.0.0.0/8"} },
```
**Files:** binary embeds Go code, migrations, seeders, views; ship next to it `public/` (incl. `public/build/`), `storage/`, `bootstrap/ssr/` (SSR only). Start from app dir or set `APP_BASE_PATH`.
**Gotchas:** Single static binary, no PHP-FPM/web server needed. Default listen `127.0.0.1:8000`: set `SERVER_HOST=0.0.0.0` in containers. `SERVER_SHUTDOWN_TIMEOUT` slightly below process-manager kill timeout. `SERVER_MAX_CONNECTIONS` default 8192. Health `/up` answered before middleware. `migrate` holds a DB lock (safe concurrent). Laravel Cloud: no `SERVER_HOST/PORT` or proxy config needed; build cmds `npm ci && npm run build` + `go build -o app .`; deploy cmd `./app migrate --force`; `QUEUE_CONNECTION=cloud`; Scheduler toggle; `OnOneRunner` + shared `CACHE_STORE` for multi-instance. `config:cache`/`route:cache`/`optimize` NOT FOUND (not needed; compiled).

## Documentation index  (docs: documentation.md, development.md)
```shell
.agents/skills/writing-laravel-go-apps/scripts/docs-path.sh   # = go list -m -f '{{.Dir}}/docs' go.laravel.com
```
Sections & files (`<docs>/<file>.md`): Getting Started: installation, development, configuration, structure, deployment. Architecture: lifecycle, services, context. Basics: routing, handlers, middleware, requests, validation, responses, urls, session, cookies, csrf, errors, logging, tracing. Frontend: inertia, views, templates, head, vite. Digging Deeper: broadcasting, cache, tasks, console, events, feature-flags, filesystem, http-client, packages, processes, queues, rate-limiting, scheduling, websockets, workflows. Database: database, queries, pagination, schema, migrations, seeding, redis. Models: models, model-relationships, factories, search. Security: authentication, authorization, verification, encryption, hashing, passwords, social-login. Communication: mail, notifications, slack, sms. Utilities: time, lottery, strings. Testing: testing.
**Gotchas:** Docs ship inside the `go.laravel.com` module for the exact version in `go.mod`; read them instead of guessing. No docs pages for: maintenance mode, collections, helpers, localization, contracts/facades, container, Blade components, Sail/Valet/Homestead/Octane/Horizon/Telescope/Pulse/Pint/Dusk/Cashier/Scout-as-name (search.md exists)/Socialite-as-name (social-login.md exists)/Sanctum/Passport/Fortify/Precognition/Prompts-as-name (console.md covers prompts).

# Part: HTTP

## Routing  (docs: routing.md)

```php
Route::get('/greeting', fn () => 'Hello World');
Route::get('/users/{user}', [UserController::class, 'show']);
```
```go
// routes/web.go
package routes

import (
	"go.laravel.com/config"
	"go.laravel.com/routing"
	"go.laravel.com/web"

	"app/handlers/users"
)

func Web(route *routing.Router, cfg *config.Config) {
	route.Get("/greeting", func(r *web.Request) *web.Response { return web.Text("Hello World") })
	route.Get("/users/{user}", users.Show) // also Post/Put/Patch/Delete/Options; Get also answers HEAD
}
```
```php
Route::match(['get','post'], '/search', ...); Route::any('/webhooks/stripe', ...);
Route::redirect('/here', '/there'); Route::permanentRedirect(...); Route::view('/about', 'about'); Route::inertia('/pricing', 'Pricing');
```
```go
route.Match([]string{http.MethodGet, http.MethodPost}, "/search", search.Show)
route.Any("/webhooks/stripe", webhooks.Stripe)
route.Redirect("/here", "/there")                                                      // 302
route.PermanentRedirect("/blog/{slug...}", "https://blog.example.com/{slug...}")      // 301, params carried over
route.View("/about", "about", nil)                                                     // view name + data
route.Inertia("/pricing", "Pricing")
route.Handle("/metrics", promhttp.Handler())                                           // std http.Handler, all methods
route.Handle("POST /webhooks/stripe", webhook)                                         // method-prefixed ServeMux pattern
```
```php
// bootstrap/app.php ->withRouting(web:, api:, apiPrefix: 'api/v1', health: '/up')
```
```go
// bootstrap/app.go
func Options() laravel.Options {
	return laravel.Options{
		Routes: laravel.Routes{
			Web:       routes.Web,      // "web" group: cookies, session, CSRF
			API:       routes.API,      // "api" group (empty), "/api" prefix, errors always JSON
			APIPrefix: "/api/v1",       // optional
			Bare:      routes.Webhooks, // no group, no prefix, no session/CSRF
			Channels:  routes.Channels, // broadcasting (skeleton)
			Health:    "/up",           // "" = no health route
		},
	}
}
// conditional routes: func Web(route *routing.Router, cfg *config.Config) { if cfg.App.Env == config.Local { ... } }
```

### Route parameters / constraints
```php
Route::get('/archive/{year?}/{month?}', ...)->where('year', '[0-9]+');
Route::get('/files/{path}', ...)->where('path', '.*'); Route::pattern('id', '[0-9]+');
```
```go
route.Get("/posts/{post}/comments/{comment}", comments.Show)
post, err := r.PathInt("post")   // int64; error -> web.Fail(err) = 404
id := r.PathValue("comment")     // string (net/http); "" when absent/optional-missing
route.Get("/archive/{year?}/{month?}", archive.Show)       // optional: only at end of path
route.Get("/files/{path...}", files.Show)                  // wildcard: rest of path incl. slashes, last segment only
route.Get("/users/{user}", users.Show).Where("user", routing.Number)
route.Get("/c/{category}", c.Show).Where("category", routing.In("movies", "songs"))
route.Get("/posts/{slug}", p.Show).Where("slug", routing.Matches(`[a-z0-9-]+`)) // whole-match regex
admin := route.Prefix("/admin").Where("id", routing.Number)                       // group-wide (Route::pattern-ish)
// constraints: routing.Number, Alpha, AlphaNumeric, UUID, ULID, In(...), Matches(pattern); any func(string) bool
```

### Route-model binding
```php
public function show(Post $post) {}   // Route::get('/blog/{post:slug}')
```
```go
post, err := model.FromRoute[models.Post](r, "post") // value, not pointer; missing/invalid -> error that 404s
if err != nil { return web.Fail(err) }
route.Get("/blog/{post:slug}", posts.Show)            // FromRoute looks up by slug column
// model's own key: RouteKeyName (models.md). Works in middleware and Rules(r) too.
```

### Named routes / URL generation
```php
route('users.show', 7); redirect()->route('users.show', $user);
```
```go
route.Get("/users/{user}", users.Show).Name("users.show")
link, err := urls.Route(r, "users.show", "user", 7)          // "go.laravel.com/urls"; name/value PAIRS
link, err := urls.Route(r, "comments.show", "post", &post, "comment", &comment) // model -> route key
return web.RedirectRoute("users.show", "user", 7)
// template: {{route "posts.show" "post" .Post.ID}}
```

### Groups / prefix / middleware / domain / head
```php
Route::prefix('admin')->name('admin.')->middleware('auth')->group(fn () => ...);
Route::domain('{account}.example.com')->group(...); ->withoutMiddleware(...)
```
```go
admin := route.Prefix("/admin").Name("admin.").Middleware(auth.Authenticate{}) // returns NEW *routing.Router
admin.Get("/users", adminusers.Index).Name("users.index")                       // admin.users.index
admin.Get("/status", status.Show).Without(auth.Authenticate{})
route.Prefix("/admin").Middleware(auth.Authenticate{}).Group(func(route *routing.Router) { route.Get("/", dashboard.Show) })
route.Domain("{account}.example.com").Group(func(route *routing.Router) { route.Get("/users/{user}", users.Show) })
// handler: r.PathValue("account"); urls.Route(r, "users.show", "account", "acme", "user", 42)
admin.Get("/dashboard", d.Show).WithHead(head.Head{Title: "Dashboard"}) // "go.laravel.com/head"
route.Post("/videos", v.Store).Limits(web.Limits{Uploads: 512 << 20})   // Body, Uploads, Fields, Files; web.NoLimit
route.Post("/reports", rep.Store).Timeout(2 * time.Minute)              // default 30s -> 503; 0 = none
```

### Resource routes
```php
Route::resource('photos', PhotoController::class)->only(['index','show']);
Route::resource('photos.comments', ...); Route::singleton('profile', ...);
```
```go
route.Resource("photos", routing.Resource{
	Index: photos.Index, Create: photos.Create, Store: photos.Store, Show: photos.Show,
	Edit: photos.Edit, Update: photos.Update, Destroy: photos.Destroy, // unset field = no route (= only/except)
	Parameter: "slug",                                                 // optional; default singular, "-"->"_" (blog-posts -> {blog_post})
})
route.Prefix("/photos/{photo}").Name("photos.").Resource("comments", routing.Resource{Index: comments.Index}) // nested
route.Singleton("profile", routing.Singleton{Show: profile.Show, Edit: profile.Edit, Update: profile.Update}) // no Index
// per-action middleware: register some actions on route.Middleware(X{}) and the rest on another router
```

### Fallback / spoofing / current route / CORS / health
```php
Route::fallback(...); @method('DELETE'); $request->route()->getName(); $request->routeIs('admin.*')
```
```go
route.Fallback(func(*web.Request) *web.Response { return web.Abort(http.StatusNotFound) }) // skeleton default
// view: {{methodField "DELETE"}} {{csrfField}}   (SpoofMethods: _method must precede file inputs)
cur := r.Route()      // web.Route{Name, URI, Domain, Methods, Handler, Middleware, ...}; empty in global middleware
if r.RouteIs("admin.*") { }
m.Replace(middleware.HandleCORS{Paths: []string{"api/*"}, AllowedOrigins: []string{"https://app.example.com"},
	AllowedOriginPatterns: []*regexp.Regexp{...}, AllowCredentials: true, MaxAge: time.Hour}) // in Middleware option
```
- **Files:** `routes/web.go` (`func Web`), `routes/api.go` (`func API`), optional `routes/webhooks.go` (Bare), `bootstrap/app.go` (`laravel.Routes`), handlers in `handlers/<pkg>/<pkg>.go`.
- **Gotchas:**
  - Route funcs take `(route *routing.Router, cfg *config.Config)`; group methods (`Prefix/Name/Middleware/Domain/Without/WithHead/Where/Limits/Timeout`) return a derived router; the original is unchanged.
  - Route names are strings and opt-in via `.Name(...)` (NOT auto-derived from handler), except `Resource`/`Singleton` which auto-name `photos.index` etc. Params to `urls.Route`/`web.RedirectRoute` are name/value pairs, not positional.
  - Param must fill a whole segment (`/users/user-{id}` invalid). Wildcard syntax `{path...}` not `{path}`+`where('.*')`. Optional `{x?}` only at end.
  - Most-specific route wins regardless of registration order; ambiguous pairs fail app start with file:line.
  - Constraint failure = 404 before middleware runs.
  - No implicit binding: call `model.FromRoute[T](r, "param")` explicitly in each handler.
  - `Fallback` only covers paths under its group's prefix; `public/` files served before fallback.
  - Only one `_method`: PUT/PATCH/DELETE honored; `X-HTTP-Method-Override` header and `?_method=` also accepted on POST.
  - Health route answers before any middleware.
- **NOT FOUND:** `Route::pattern` (use `route.Where` on a router), `Route::bind`/custom resolvers, `->withTrashed()`, `->missing()`, `->scopeBindings()`, `Route::controller()`, `apiResource` (just omit Create/Edit), `->shallow()`, resource `->names()`/`->parameters()` maps (only `Parameter`), `Route::current()` facade — NOT FOUND in docs. Source only: `(*Router).JSON()` forces JSON errors for a group (routing/router.go), `(*Router).Static(dir)` (routing/router.go), `Lookup`/`Routes`/`Handler` on Router (routing/table.go), `(*Router).Assets`/`AssetHash` (routing/assets.go).

## Handlers (controllers)  (docs: handlers.md)

```php
class PostController { public function store(StorePostRequest $request) { ...; return redirect()->route('posts.show', $post); } }
```
```go
// handlers/posts/posts.go
package posts

import (
	"go.laravel.com/inertia"
	"go.laravel.com/model"
	"go.laravel.com/validation"
	"go.laravel.com/validation/rule"
	"go.laravel.com/web"

	"app/models"
)

type NewPost struct {
	Title string `json:"title"`
	Body  string `json:"body"`
}

func (f *NewPost) Rules() validation.Rules {
	return validation.For(f, rule.Field(&f.Title, rule.Required, rule.Max(255)), rule.Field(&f.Body, rule.Required))
}

func Index(r *web.Request) *web.Response {
	posts, err := model.Query[models.Post]().Latest("created_at").Get(r)
	if err != nil { return web.Fail(err) }
	return inertia.Render("Posts/Index", inertia.Props{"posts": posts})
}

func Store(r *web.Request) *web.Response {
	form, err := r.Validate[NewPost]()
	if err != nil { return web.Fail(err) } // invalid -> back with errors / 422 JSON
	post := models.Post{Title: form.Title, Body: form.Body}
	if err := model.Create(r, &post); err != nil { return web.Fail(err) }
	return web.RedirectRoute("posts.show", "post", &post)
}
```
Common calls: `model.FromRoute[T](r, "p")`, `r.User[models.User]()` (*User or nil), `r.Validate[T]()`, `r.Query[T]()`, `r.PathValue`, `r.Session()`, `services.From(r)` (app services, `app/services`).
- **Files:** `handlers/<feature>/<feature>.go` (package per feature, e.g. `handlers/posts`); services in `services/services.go`.
- **Gotchas:**
  - ONE signature: `type Handler func(r *Request) *Response` — no `error` return; convert errors with `return web.Fail(err)`. No controller classes, no constructor DI: dependencies via `services.From(r)` (or `services.From(ctx)` below handlers).
  - `*web.Request` embeds `*http.Request` AND is a `context.Context`: pass `r` to every query/HTTP call (`Get(r)`, `model.Create(r, ...)`).
  - Resource convention = exported funcs `Index, Create, Store, Show, Edit, Update, Destroy` in the package, wired via `routing.Resource{...}`.
  - Body is read BEFORE the handler (malformed/too large fails first); prefer `r.Validate`/`r.Bind` over `r.FormValue` or decoding `r.Body`.
  - `route.Handle` (std handler) leaves body unread; `route.Post` would pre-read it.
  - Generic methods (`r.Validate[T]()`) need the Go version in the framework's go.mod (`go 1.27`).
- **NOT FOUND:** invokable controllers (any func is a handler), controller middleware / `HasMiddleware`, method injection of arbitrary services — NOT FOUND in docs.

## Middleware  (docs: middleware.md)

```php
public function handle(Request $request, Closure $next): Response { if (! $request->user()->subscribed()) return redirect('/pricing'); return $next($request); }
```
```go
package billing

type Subscribed struct{}

func (Subscribed) Handle(r *web.Request, next web.Next) *web.Response {
	user := r.User[models.User]()
	ok, err := store.HasSubscription(r, user.ID)
	if err != nil { return web.Fail(err) }
	if !ok { return web.Redirect("/pricing") }
	res := next(r)                         // always a finished response (errors already rendered)
	res.Header.Set("X-Thing", "1")         // after-middleware
	return res
}

// parameters = struct fields: billing.Plan{Name: "team"}
type Plan struct{ Name string }

// func middleware
func noIndex(r *web.Request, next web.Next) *web.Response { return next(r).WithHeader("X-Robots-Tag", "noindex") }
route.Get("/preview", preview.Show).Middleware(web.MiddlewareFunc(noIndex))
```
```php
->withMiddleware(fn ($m) => $m->append(X::class)->web(append: [...])->api(append: [...]))
```
```go
// bootstrap/app.go
Middleware: func(m *laravel.Middleware, cfg *config.Config) {
	m.Global.Append(metrics.Timing{})  // also Prepend
	m.Web.Append(auth.Session[models.User]{}) // skeleton
	m.API.Append(apikeys.Required{})
	m.Replace(middleware.ValidateCSRFToken{Except: []string{"webhooks/*"}})
	m.Replace(middleware.TrimStrings{Except: []string{"profile.bio"}})
	m.Remove(middleware.ConvertEmptyStrings{})
	m.Proxies = []string{"10.0.0.0/8"}       // or "*"
	m.Replace(middleware.TrustHosts{Hosts: []string{"example.com", "*.example.com"}})
	m.Global.Append(web.WrapMiddleware(secure.New(opts).Handler)) // std func(http.Handler) http.Handler
},
route.Get("/b", h).Middleware(auth.Authenticate{}, auth.RequireVerifiedEmail{}) // order = listed
route.Prefix("/webhooks").Without(middleware.ValidateCSRFToken{})
route.Post("/messages", m.Store).Middleware(middleware.ThrottlePerMinute(60)) // also PerSecond/PerHour/PerDay/ThrottlePer(n, d)
route.Get("/plans", p.Index).Middleware(middleware.CacheHeaders{Public: true, MaxAge: time.Hour, ETag: true})
func subscribers() []web.Middleware { return []web.Middleware{auth.Authenticate{}, billing.Subscribed{}} } // "group" = slice
```
Defaults (`go.laravel.com/middleware`), in order: trusted proxies, `SecurityHeaders` (global; X-Frame-Options SAMEORIGIN, X-Content-Type-Options nosniff), `TrustHosts`, `HandleCORS`, `SpoofMethods`, `TrimStrings`, `ConvertEmptyStrings` (global); `EncryptCookies`, `StartSession`, `ValidateCSRFToken` (web). `api` group empty.
- **Files:** middleware live in the feature package (e.g. `billing/`), registered in `bootstrap/app.go` `Middleware` option or on routes.
- **Gotchas:**
  - Middleware = any type with `Handle(r *web.Request, next web.Next) *web.Response` (`web.Middleware` interface). No string aliases (`'auth'`, `'throttle:60,1'`): pass values (`auth.Authenticate{}`, `middleware.ThrottlePerMinute(60)`).
  - Params are struct fields, not `:a,b` strings. `Without` matches by TYPE (any `Name`); funcs must be re-wrapped identically (`Without(web.MiddlewareFunc(noIndex))`).
  - Order: global -> web/api group -> outer group -> inner group -> route. Global runs before routing: no `r.Route()`, session, or user; `Without` can't exclude global (use `m.Remove`). Append to `m.Web` AFTER `auth.Session` line.
  - Don't read body (`r.Bind`) in global middleware (bypasses route limits); use `r.Transform(func(key string, value any) any)`.
  - Terminable middleware -> `r.OnFinish(func())` (runs after response sent, ctx already cancelled).
  - `next` error responses already rendered: inspect `res.Status`.
- **NOT FOUND:** `terminate()` method, middleware priority list (`$middlewarePriority`), named aliases, `withoutMiddleware` on global stack per route — NOT FOUND in docs.

## Requests  (docs: requests.md)

```php
$request->input('name'); $request->query('q'); $request->header('User-Agent'); $request->ip(); $request->file('avatar'); $request->bearerToken();
```
```go
type newUser struct {
	Name  string   `json:"name"`
	Roles []string `json:"roles"`
	Age   int      `json:"age"`
}
input, err := r.Bind[newUser]()      // body only (JSON / urlencoded / multipart); r.BindInto(&dst)
filters := ProductFilters{Page: 1}
err := r.QueryInto(&filters)         // query only, lenient; r.Query[T]() (Rules w/ Required -> 400)
items, err := r.JSON[[]item]()       // any JSON shape (top-level array); r.JSONInto(&dst); 400 on bad JSON
raw, err := io.ReadAll(r.Body)       // raw bytes preserved (empty for multipart)
r.URL.Query().Get("q")               // raw single query value
r.Header.Get("User-Agent"); r.Header.Values("Accept"); r.BearerToken()
r.IP(); r.Host; r.Hostname(); r.IsSecure(); r.FullURL(); r.Root(); r.URL.Path; r.Method
r.FullURLWithQuery(url.Values{"sort": {"name"}}); r.FullURLWithoutQuery("page")
r.Is("admin/*"); r.Accepts("text/csv"); r.Prefers("text/html", "text/markdown"); r.ExpectsJSON(); r.IsPrefetch()
theme := cmp.Or(r.CookieValue("theme"), "light"); c, err := r.Cookie("theme")
email, ok := r.Session().OldInput("email")
type UpdateAvatar struct {
	Avatar *web.Upload   `json:"avatar"` // nil when absent
	Photos []*web.Upload `json:"photos"`
}
f.Avatar.Name; f.Avatar.Size; f.Avatar.ContentType(); f.Avatar.Extension(); f.Avatar.Open(); f.Avatar.Path()
path, err := f.Avatar.Store(r, storage.Use("public"), "avatars"); f.Avatar.StoreAs(r, disk, "avatars", "p.png")
```
- **Files:** input structs live next to handlers in `handlers/<feature>/`.
- **Gotchas:**
  - No untyped bag: declare a struct with `json` tags for every field you read; query string never bleeds into body binding.
  - Nested form keys `address[city]`, `items[0][sku]` bind into nested structs/slices; checkbox `on` -> `bool`.
  - Type mismatch (`age=abc`) -> `*web.InputError` ("The age field must be an integer."), handled like validation failure.
  - TrimStrings/ConvertEmptyStrings run on query AND body: blank -> nil/missing.
  - `r.Query` drops bad optional params silently (keeps zero / starting value).
  - File type from content sniffing; `Name` untrusted; uploads are temp files deleted after response.
  - Behind LB, `r.IP()` / scheme wrong until `m.Proxies` set (auto-trusted on Laravel Cloud).
- **NOT FOUND:** `$request->input()/all()/only()/except()/has()/filled()/missing()/merge()/boolean()/date()/enum()` (use structs), `$request->file()` direct accessor, `$request->fullUrlIs()`, `$request->userAgent()`, `hasFile()` — NOT FOUND in docs. Source only: `r.IsAJAX()`, `r.IsJSON()`, `r.WantsJSON()`, `r.PeekBody(n)`, `r.ParseInput()`, `r.RouteField(param)`, `r.ID()` (web/request.go etc.).

## Validation & FormRequest  (docs: validation.md)

```php
class StorePostRequest extends FormRequest {
  public function authorize() { return $this->user()->isAdmin; }
  public function rules() { return ['title' => 'required|max:255|unique:posts', 'excerpt' => 'nullable|max:500']; }
}
$validated = $request->validate([...]);
```
```go
type StorePost struct {
	Title   string                     `json:"title"`
	Excerpt *string                    `json:"excerpt"`                  // nullable: nil when blank
	Bio     validation.Sometimes[*string] `json:"bio"`                   // sometimes: .Present/.Value/.Get()
	Email   string                     `json:"email" transform:"lowercase"` // or "uppercase"
}

func (StorePost) Authorize(r *web.Request) error { // optional; runs BEFORE binding
	user := r.User[models.User]()
	return auth.Allow(user != nil && user.IsAdmin) // 403 "This action is unauthorized."; auth.Deny("msg"); auth.Authenticated(r); auth.Authorize(r, policies.UpdatePost(&post))
}

func (f *StorePost) Rules() validation.Rules { // or Rules(r *web.Request) (validation.Rules, error)
	return validation.For(f,
		rule.Field(&f.Title, rule.Bail, rule.Required, rule.Max(255), model.Unique[models.Post]()),
		rule.Field(&f.Excerpt, rule.Max(500)),
		rule.Field(&f.Email, rule.Required.Message("Please enter your :attribute."), rule.Email).Label("email address"),
	)
}

form, err := r.Validate[StorePost]()          // r.ValidateInto(&form), r.ValidateIn[T]("login"), r.ValidateInInto(bag, &dst)
if err != nil { return web.Fail(err) }
```
```php
'address' => 'required_if:delivery,ship'; 'items.*.qty' => 'required|integer|between:1,99'; 'tags.*' => 'distinct'
$validator->after(fn ($v) => $v->errors()->add('starts_on', '...'));
```
```go
rule.Field(&f.Address, rule.When(f.Delivery == "ship", rule.Required))        // all *_if/_unless/_with -> plain Go bool
type Checkout struct { Shipping Address `json:"shipping"`; Billing *Address `json:"billing"`; Items []OrderItem `json:"items"` }
func (a *Address) Rules() validation.Rules { ... }                              // nested structs/slices validated by their own Rules -> "shipping.city", "items.2.quantity"
rule.Field(&f.Tags, rule.Max(10), rule.Each(rule.Required, rule.Max(50), rule.Distinct).Label("tag"))
// after-hook equivalents, in the handler after r.Validate:
return web.Invalid("starts_on", "The room is already booked.")
var invalid validation.Errors; invalid.Add("items.0.quantity", "Only 3 left."); return web.InvalidErrors(invalid)
// custom handling: if invalid, ok := errors.AsType[*web.InputError](err); ok { return web.Redirect("/cart").WithErrors(invalid).WithInput() }
// custom rule
type Slug struct{}
func (Slug) Validate(ctx context.Context, field validation.Field) error {
	if field.String() == "" { return field.Fail("The :attribute field must be a slug.") }
	return nil
}
rule.Field(&f.Username, rule.Func(func(ctx context.Context, field validation.Field) error { return nil }))
rule.Message(rules.Slug{}, "Choose a valid :attribute.")    // override custom rule message
// Implicit() bool { return true } -> also runs on missing/blank; &validation.Failure{Rule, Message, Replace}
// without a request: failed, err := validation.Validate(ctx, &user /*, rule.Field(...)... */)
```
Available rules (`go.laravel.com/validation/rule`): text/choice `Min Max In NotIn Confirmed Same(&f.X) Different(&f.X) Alpha AlphaNum AlphaDash ASCII Lowercase Uppercase StartsWith EndsWith DoesntStartWith DoesntEndWith Digits DigitsBetween MinDigits MaxDigits String`; numbers `Between Size GT GTE LT LTE (field pointers only) Decimal DecimalBetween MultipleOf Numeric Integer Boolean`; dates `Date DateTime DateFormat Timezone After AfterOrEqual Before BeforeOrEqual DateEquals AfterToday TodayOrAfter BeforeToday TodayOrBefore`; formats `Email URL URLSchemes UUID UUIDVersion ULID IP IPv4 IPv6 MACAddress HexColor JSON Base64 Regex NotRegex`; presence `Required Filled Present Missing Prohibited Accepted Declined`; db `model.Unique[T](col?) model.Exists[T](col?) rule.Unique(table,col) rule.Exists(table,col)` + `.Ignore(x) .Where(col,v) .WhereGroup(fn) .IgnoreCase()`; passwords `rule.Password(.Min .Max .Letters() .MixedCase() .Numbers() .Symbols() .Message)`, `hash.Password`, `auth.CurrentPassword`; files `File Image Mimes Extensions Min Max (KB)`; lists `Each Distinct Contains DoesntContain List AllowedKeys RequiredKeys`; control `Bail When Func Message Field(...).Label/.Invalid`.
Placeholders: `:attribute :Attribute :ATTRIBUTE :min :max :size :value :digits :decimal :other :date :values :format :unexpected :index :position`.
- **Files:** form structs + `Rules`/`Authorize` methods in the handler's package (`handlers/<feature>/`); reusable rules in e.g. `rules/` package; app password policy `laravel.Options{Password: rule.Password.Min(8)...}` in `bootstrap/app.go`.
- **Gotchas:**
  - No FormRequest class: the struct IS the request; rules reference `&f.Field` (compile-checked), key = `json` tag. Go type is an implicit rule (`int` -> "must be an integer", `date.Date`, `time.Time` RFC3339, `netip.Addr`, `numeric.Decimal` for money).
  - `Rules` runs AFTER binding, so it can read `f.X` for conditions; `Authorize` runs BEFORE binding.
  - Nullable = pointer; "sometimes" = `validation.Sometimes[T]` (PATCH semantics); `Sometimes[int]` + `null` fails as required.
  - Copy validated fields into models explicitly (no `$request->validated()` mass assignment into the model struct).
  - Presence rule failure stops the field's later rules (`Prohibited` excepted); `Bail` for others.
  - `Min/Max/Size/Between` measure by Go type: chars (string), value (number), count (slice/map), KB (upload).
  - `GT/GTE/LT/LTE` take field pointers only; comparisons fail when other field missing.
  - Regex = Go RE2, no delimiters, unanchored, no lookaround/backrefs.
  - DB rule columns checked against model struct: typo panics.
  - Error bag via `r.ValidateIn` or hidden `_form` input.
  - Custom rule non-`Fail` error = hard error to error handler (not a field error).
- **NOT FOUND:** pipe-string rules (`'required|max:255'`), `Validator::make`, `$validator->after()` / `withValidator` / `passedValidation` / `prepareForValidation` (use handler checks / `transform` tag / `r.Transform`), lang files `lang/en/validation.php` & `attributes()` (use `.Label`/`.Message`), `required_if/_unless/_with/_without/accepted_if/declined_if/prohibited_if/missing_if/exclude*` as rules (use `rule.When`), `Rule::enum` (use `rule.In` with constants), `nullable`/`array`/`sometimes` as rules (types), `dimensions`, `active_url`, `mimetypes` (merged into `Mimes`), `in_array`, `prohibits`, `any_of`, `Password::uncompromised` — NOT FOUND in docs (several messages exist in validation/messages.go but no rule constructors in validation/rule/).

## Responses  (docs: responses.md)

```php
return response()->json($data, 201); return redirect()->back()->withErrors([...])->withInput()->with('status', 'Saved');
return response()->download($path, 'name.pdf'); return response()->stream(...);
```
```go
web.Text("Hello"); web.HTML(trusted); web.View("about", map[string]any{"Company": "Laravel"})
web.JSON(v)                       // structs by json tags; json:"-" hidden
web.Created(post).WithHeader("Location", link); web.NoContent()
web.Text("queued").WithStatus(http.StatusAccepted)
res.WithHeader("Cache-Control", "no-store"); res.Header.Add("Link", next)
web.Back().WithCookie(cookie.Forever("theme", "dark")); web.Back().WithoutCookie("theme")
web.Redirect("/home"); web.Back(); web.RedirectRoute("posts.show", "post", &post).WithQuery(url.Values{"tab": {"comments"}}).WithFragment("reply")
web.Back().With("status", "Profile saved.")
web.Back().WithError("coupon", "That coupon has expired.").WithInput(); res.WithErrors(inputErr)
auth.RedirectIntended("/home"); auth.RedirectIntendedRoute("dashboard")
web.Redirect("/login").WithStatus(http.StatusSeeOther)
web.Download("storage/reports/q3.pdf", "Q3 Report.pdf"); web.File(path)
web.DiskDownload(storage.From(r), "invoices/x.pdf", "invoice.pdf"); web.DiskFile(disk, path)
web.Attachment("users.csv", reader)                          // io.Reader download
web.Stream(func(w io.Writer) error { ... })                  // text/plain default
web.StreamDownload("posts.csv", func(w io.Writer) error { ... })
web.StreamJSON(model.Query[models.User]().LazyByID(r, 500))  // JSON array
web.JSONStream[models.User]{Items: it, Key: "users"}.Response()
web.StreamEvents(func(send func(web.Event) error) error { return send(web.Event{Name: "x", Data: v}) })
web.Events(seq); web.EventStream{Events: seq, End: &web.Event{...}, WithoutEndEvent: true}.Response(); web.Partial{View: "posts.row", Data: post}
r.OnFinish(func() { os.Remove(path) })
// "API Resource" equivalent: map to a response struct / paginator.Map, or a func returning *web.Response
func Accepted(value any) *web.Response { return web.JSON(value).WithStatus(http.StatusAccepted) }
```
- **Files:** handlers; shared response helpers in your own package (e.g. `responses/`).
- **Gotchas:**
  - Every response is `*web.Response` (`Status int`, `Header http.Header`, `Body []byte`), mutable and chainable; different branches may return different kinds.
  - `WithHeader` REPLACES same-name header; use `res.Header.Add` to append.
  - Flash helpers (`With`, `WithInput`, `WithError(s)`) only work on `web`-group routes (session).
  - Inertia turns 302 into 303 after PUT/PATCH/DELETE automatically.
  - Relative file paths resolve against app base path; missing file = 404. Never build paths from `r.PathValue`.
  - Streams: status/headers already sent when your func runs, errors can't become error pages; mutate session BEFORE returning stream; route timeout doesn't cover the stream.
  - SSE ends with `update` event `</stream>`; keep-alive comment every 15s.
- **NOT FOUND:** `JsonResource` / `ResourceCollection` / `->additional()` / `whenLoaded` (API Resources), `response()->macro`, `Response::macro`, `redirect()->away()` (use `web.Redirect(url)`), `redirect()->action()`, `response()->noContent()` naming (is `web.NoContent`), `->withHeaders([...])` bulk — NOT FOUND in docs. Source only: `(*Response).Then(func(r *web.Request, res *web.Response) error)`, `(*Response).Cause()`, `(*Response).Cookies()` (web/response.go).

## Errors / exception handler  (docs: errors.md)

```php
abort(403); abort(409, 'Taken'); throw new PaymentDeclined($reason);
->withExceptions(fn ($e) => $e->report(...)->render(...)->dontReport(...)->dontFlash([...]))
```
```go
return web.Abort(http.StatusForbidden)                            // reason phrase message
return web.Abortf(http.StatusConflict, "The name %q is taken.", n)
return web.Abort(http.StatusServiceUnavailable).WithHeader("Retry-After", "60")
// below the handler (returns error, not response):
return web.Errorf(http.StatusConflict, "Ticket #%d is already resolved.", id)
return &web.Error{Status: 429, Message: "Slow down.", Header: http.Header{"Retry-After": {"60"}}, Err: cause}
return web.Fail(&web.Error{Status: http.StatusServiceUnavailable, Err: err}) // status for a library error
// custom error types
type DeclinedError struct{ Reason string }
func (e *DeclinedError) Error() string   { return "The card was declined: " + e.Reason }
func (e *DeclinedError) StatusCode() int { return http.StatusPaymentRequired } // optional; else 500
// renderable exception -> web.Responder
func (subscriptionRequired) Respond(r *web.Request) *web.Response { return web.RedirectRoute("billing.plans") }
// context
return web.Fail(fmt.Errorf("loading post %s: %w", r.PathValue("post"), err)) // keeps 404, message hides context
r.Report(err)                      // report & continue (skips 4xx); laravel.Report(ctx, err) outside handlers
// bootstrap/app.go
Errors: web.Errors{
	Ignore:    func(err error) bool { return errors.Is(err, search.ErrUnavailable) }, // dontReport
	Report:    func(ctx context.Context, err error) { if r, ok := ctx.(*web.Request); ok { _ = r.Route().Name } },
	Render:    func(r *web.Request, err error) *web.Response { return nil },        // nil = default; set WithStatus yourself
	Respond:   func(r *web.Request, res *web.Response, err error) *web.Response { return res.WithHeader("Cache-Control", "no-store") },
	DontFlash: []string{"ssn", "card.number"},
},
web.StatusOf(err); web.PublicMessage(r, err)
```
- **Files:** error types in their domain package (e.g. `billing/errors.go`); handler config in `bootstrap/app.go` (`Errors` option); views `resources/views/errors/404.html`, `errors/4xx.html`, `errors/5xx.html` (data: `web.ErrorPage{Status, Title, Message}`); Inertia: `inertia.Middleware{ErrorPage: "Error"}`.
- **Gotchas:**
  - No exceptions: errors are values; only handlers/middleware turn them into responses via `web.Fail`. Status comes from `StatusCode() int` anywhere in the `%w` chain; `Header() http.Header` method adds headers.
  - 5xx = "failure" (logged + `Report` hook, message hidden as "Server Error" unless `APP_DEBUG=true`); others = expected, not reported. `web.Abort`/`Abortf`/`web.Error` without `Err` are never reported, even 503.
  - JSON chosen when `r.ExpectsJSON()` (api routes, Accept prefers JSON, or AJAX accepting `*/*`).
  - Panics recovered as `*web.PanicError` -> 500; panics in your own goroutines kill the process (use `r.Background`).
  - Render runs for every error incl. unmatched-route 404, before an error's own `Respond`.
  - Log lines carry `location` (file:line of `web.Fail`) and Go `type`.
- **NOT FOUND:** `report()`/`render()` methods on the error type (use `StatusCode`/`Respond`), `$this->reportable`/`renderable` per-type registries (single `Report`/`Render` funcs + type switch / `errors.AsType`), `throttle` for reported exceptions, `context()` method, `ShouldntReport` interface, `abort_if`/`abort_unless` helpers — NOT FOUND in docs.

## Pagination  (docs: pagination.md)

```php
User::orderBy('name')->paginate(15); ->simplePaginate(15); ->cursorPaginate(15); ->withQueryString(); ->appends([...]); new LengthAwarePaginator(...)
```
```go
subs, err := db.Table("subscribers").OrderBy("email").Paginate[Subscriber](r, r.Page(15)) // *pagination.Paginator[Subscriber]
posts, err := model.Query[models.Post]().Latest("published_at").Paginate(r, r.Page(15))  // models: no type arg
s, err := q.SimplePaginate(r, r.Page(15))   // *pagination.SimplePaginator[T], no count query
c, err := q.Latest("created_at").Latest("id").CursorPaginate(r, r.Page(15)) // *pagination.CursorPaginator[T]
return web.JSON(posts.WithQueryString())    // also Appends(url.Values{...}), WithPath("/admin/users"), OnEachSide(1)
summaries := posts.Map(func(p models.Post) PostSummary { return PostSummary{ID: p.ID} })
users, _ := q.Paginate(r, r.PageNamed("users", 15))   // custom param name
page := r.Page(15); page.Number = body.Page            // page from elsewhere; pagination.ParseCursor(text) -> page.Cursor
q.Paginate(ctx, pagination.Page{Number: 2, Size: 15})  // no request
pagination.New(items, total, page); page.Offset()      // manual LengthAwarePaginator
// view: {{template "pagination::links" .}} / {{template "pagination::simple" .}}; range .Links (.URL .Label .Page .Active)
// inertia: inertia.Scroll(func(ctx context.Context) (any, error) { return q.CursorPaginate(ctx, r.Page(15)) })
```
Methods: all `Items() PerPage() HasMorePages() PreviousPageURL() NextPageURL() Map(fn) WithQueryString() Appends(v) WithPath(p)`; offset `CurrentPage() URL(n)`; `Paginator` adds `Total() LastPage() Links() OnEachSide(n)`; cursor adds `PreviousCursor() NextCursor() OnFirstPage()`.
- **Files:** handlers; publish views with `laravel vendor:publish pagination` -> `resources/views/vendor/pagination/link.html`.
- **Gotchas:**
  - Page size is fixed by the handler (`r.Page(15)`); `?per_page=` is NOT read. Non-numeric `page` -> page 1; unparsable cursor -> first page; page capped at 4,294,967,295.
  - Default URLs drop other query params; call `WithQueryString()`/`Appends` (they return NEW paginators).
  - `Paginate[T]` on `db.Table` needs the row type in brackets; model queries don't.
  - Cursor pagination: order by unique column combo; no NULLs; query without order pages by `id`.
  - `PreviousPageURL()/NextPageURL()` return `""` (not null) in Go; JSON emits `null`.
- **NOT FOUND:** `$paginator->through()` (use `Map`), `fragment()`, `setPageName()` (use `r.PageNamed`), `Paginator::useBootstrap()`, `links('view-name')` custom view arg, `perPage` from request — NOT FOUND in docs.

# Part: HTTP: views, session, security, observability

## Views & templates  (docs: views.md, templates.md)

Blade is gone. Views are Go `html/template` files (`.html`, plus `.txt` for mail text parts) under `resources/views`, with Laravel's helper functions added to every template. Escaping depends on context: HTML text, attributes, URLs, `<script>` bodies and `style` are each escaped their own way.

```php
return view('users.index', ['title' => 'Users', 'users' => $users]);
View::share('team', $team); view()->exists('plans.'.$slug); view('x', $d)->render(); view('x')->fragment('form');
```
```go
import ("go.laravel.com/view"; "go.laravel.com/web")
type IndexPage struct { Title string; Users []models.User }          // exported fields only
return web.View("users.index", IndexPage{Title: "Users", Users: users}) // view reads `.`
return web.View("about", nil)
route.View("/about", "about", nil)                                     // routes/web.go, no handler
if !view.Exists(r, "plans."+plan.Slug) { name = "plans.default" }
html, err := view.Render(r, "reports.summary", data)                   // []byte; jobs/commands pass ctx
return next(view.Share(r, "team", team))                               // middleware; view reads {{shared "team"}}
return web.View("posts.create", form.Title).Fragment("form").WithErrors(invalid).WithStatus(422)
```
Blade → template cheat sheet (all names from templates.md / `view/view.go` `Funcs`):

| Blade | Go template |
|---|---|
| `{{ $title }}` / `{!! $html !!}` | `{{.Title}}` / pass a `template.HTML` field from the handler (no raw-output syntax) |
| `{{-- c --}}` | `{{/* c */}}` (HTML comments are stripped too) |
| `@if/@elseif/@else`, `@unless` | `{{if}}…{{else if}}…{{else}}…{{end}}`, `{{if not .X}}` |
| `==`, `&&`, `\|\|`, `!` | `eq ne lt le gt ge`, `and or not` (prefix functions; no arithmetic, use `sum` or the handler) |
| `@isset($x)` / `$x ?? 'd'` / `@empty` | `{{with .X}}…{{else}}…{{end}}` / `{{.X \| default "d"}}` |
| `@foreach`, `@forelse/@empty`, `$loop->index/first` | `{{range $i, $u := .Users}}…{{else}}…{{end}}`, `{{if eq $i 0}}`; `{{break}}` `{{continue}}` |
| `@extends('layout')` + `@section('content')` / `@yield` | page: `{{template "layout" .}}` + `{{define "content"}}…{{end}}`; layout: `{{block "content" .}}default{{end}}` |
| `@parent` | NOT FOUND (a page's block replaces the default entirely; move shared markup into an included view) |
| `@include('posts.card', ['compact'=>true])` | `{{template "posts.card" (dict "Post" . "Compact" true)}}` (name must be a literal) |
| `<x-card title="Orders">slot</x-card>` | `{{template "components.card" (dict "Title" "Orders" "Content" (render "orders" .))}}` + `{{define "orders"}}…{{end}}` |
| `$attributes->merge(['class'=>'btn'])` | `{{merge .Attrs (dict "type" "button" "class" "btn")}}` |
| `@csrf`, `@method('PUT')`, `csrf_token()` | `{{csrfField}}`, `{{methodField "PUT"}}`, `{{csrfToken}}` |
| `@error('title') {{ $message }} @enderror`, `$errors->all()`, `old('title', $book->title)` | `{{with error "title"}}{{.}}{{end}}`, `{{range errors}}{{range .Messages}}…{{end}}{{end}}`, `{{old "title" .Book.Title}}`; bag: `{{error "email" "login"}}` |
| `@selected(...)`, `@checked(...)` | `{{if selected "rating" $r $.Book.Rating}} selected{{end}}`, `{{if checked "tags" . $.Post.Tags}} checked{{end}}` |
| `@auth/@guest`, `auth()->user()->name`, `@can('update', $post)` | `{{if auth}}`/`{{if guest}}`, `{{with user}}{{.Name}}{{end}}`, `{{if can (updatePost .)}}` (policy wrapper added in `ViewFuncs`) |
| `route('posts.show', $id)`, `url('/about')`, `asset('x')` | `{{route "posts.show" "post" .ID}}` (extra params become the query string), `{{url "/about"}}`, `asset()` NOT FOUND (use `/x` or `viteAsset`) |
| `session('status')` | `{{with session "status"}}…{{end}}` |
| `@json($chart)` | in a `<script>`: `{{.Chart}}` (already JS-encoded); in an attribute: `x-data="{{json .Chart}}"` |
| `@verbatim {{ x }} @endverbatim` | ``{{`{{ x }}`}}`` |
| `config('app.name')`, `app()->environment('production')` | `{{config.App.Name}}`, `{{if eq config.App.Env "production"}}` |
| `Str::limit`, `number_format`, `$date->format()`, `diffForHumans()` | `limit`/`cents` via `ViewFuncs` (`str.Limit`, `number.Cents[int64]`); built-in `date "Jan 2, 15:04" .At`, `forHumans`, `compactForHumans`, `round 2`, `upper lower title`, list helpers `join first last sort reverse unique pluck groupBy batch sum min max seq list dict` |
| `@dump($x)` / `@dd` | `{{dump .X}}` (debug mode only) / no `dd` |
| `@push('scripts')` / `@stack` / `@once` / `@php` | NOT FOUND (use a `block`; put logic in the handler or `ViewFuncs`) |
| `__('Welcome')`, `@lang` | NOT FOUND (no translation helper in the docs or the `Funcs` map) |
| `{{ $paginator->links() }}` | `{{template "pagination::links" .Posts}}` |
| `View::composer` | NOT FOUND (use `view.Share` in middleware or `ViewFuncs`) |

```go
// bootstrap/app.go (laravel.Options)
Views: resources.Views,                                   // resources/resources.go: //go:embed views; fs.Sub(files,"views")
ViewFuncs: func(ctx context.Context) template.FuncMap {   // read ctx inside the funcs, not before returning the map
	return template.FuncMap{"statusLabel": orders.StatusLabel, "limit": str.Limit}
},
// package views: app.Views("inspire", files) in Register → "inspire::quote"; override at resources/views/vendor/inspire/quote.html
```
- **Files:** `resources/views/**/*.html`; dot names (`admin/profile.html` = `admin.profile`); components by convention in `resources/views/components/`; embed in `resources/resources.go`; custom functions in `ViewFuncs` (`bootstrap/app.go`).
- **Gotchas:**
  - A view gets one value (`.`). Pass a struct (the compiler checks it) or a `map[string]any` (a misspelled key renders nothing). Only exported (capitalised) fields and methods are visible, so a PHP `$user->name` becomes `.Name` on the Go struct. Inside `range`/`with`, `.` changes; reach the root with `$`.
  - Reading a missing struct field, or going through a nil pointer, fails the render with a 500 at request time. Parse errors and unknown functions stop the app at startup. A nil pointer printed on its own shows `<nil>`, so use `default`.
  - Comparing different types (`eq 1 "1"`) is a render error. Custom funcs taking `string` reject named string types ("wrong type for value"), so take `any`.
  - A slice prints as Go's `[a b]` format, so `join` it.
  - Blocks are per page: Laravel parses each view with its includes, so `define "content"` doesn't leak across pages. Dots are path separators, so keep them out of file names.
  - Request-scoped helpers (`csrfField csrfToken old selected checked error errors session auth guest can cannot head`) fail in views rendered from jobs, commands or mail. Give those views a layout that calls none of them.
  - `csrfField`, `old` and the rest render nothing on routes outside the `web` group.
  - In debug mode views are read from disk and hot-reloaded. Otherwise the embedded `Views` FS is parsed once at startup.
  - `AssertViewHas` paths read data passed to `web.View` only, not data from `view.Share`.

## Root view app.html  (docs: inertia.md, head.md, vite.md; skeleton resources/views/app.html)

```php
{{-- resources/views/app.blade.php --}}
@viteReactRefresh @vite(['resources/js/app.tsx', "resources/js/pages/{$page['component']}.tsx"]) @inertiaHead … @inertia
```
```html
<!-- skeleton resources/views/app.html (verbatim structure) -->
<head>
    <meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <link rel="icon" href="/favicon.ico">
    <link rel="preconnect" href="https://fonts.bunny.net">
    <link rel="stylesheet" href="https://fonts.bunny.net/css?family=instrument-sans:400,500,600|instrument-serif:400,400i">
    {{viteReactRefresh}}
    {{vite "resources/js/app.tsx" (print "resources/js/pages/" .Component ".tsx")}}
    {{.Head}}
</head>
<body class="antialiased">{{.Body}}</body>
```

| PHP (`app.blade.php`) | Go (`resources/views/app.html`, data is `inertia.Root`) |
|---|---|
| `@viteReactRefresh` | `{{viteReactRefresh}}` (must precede `vite`; writes a script only while the dev server runs) |
| `@vite([... "resources/js/pages/{$page['component']}.tsx"])` | `{{vite "resources/js/app.tsx" (print "resources/js/pages/" .Component ".tsx")}}` |
| `@inertiaHead` / `<x-inertia::head>` | `{{.Head}}`: `head.Merge` metadata plus SSR head tags |
| `@inertia` / `<x-inertia::app>` | `{{.Body}}`: `<script data-page="app" type="application/json">…</script><div id="app"></div>`, or the SSR body |
| `<title inertia>{{ config('app.name') }}</title>` | drop it; titles come from `head` defaults / `head.Merge` (head.md) |
| `$page['props']['x']`, `$page['url']` | `{{.Props.x}}`, `{{.URL}}`, `{{.Version}}`, `{{.SSR}}` |
| `->withViewData('theme','dark')` → `{{ $theme }}` | `inertia.ViewData(r, "theme", "dark")` → `{{.Data.theme}}` (full loads only) |
| `@class(['dark' => $appearance == 'dark'])` (HandleAppearance middleware + `View::share`) | middleware `next(view.Share(r, "appearance", v))` → `{{if eq (shared "appearance") "dark"}}dark{{end}}`, or per-handler `inertia.ViewData`. Exclude the cookie from encryption: `m.Replace(middleware.EncryptCookies{Except: []string{"appearance", "sidebar_state"}})` (cookie names from the PHP starter kit, not the Go docs) |
| `@routes` (Ziggy) | NOT FOUND (no route-to-JS export in the docs) |
| `@fonts`, `Vite::useCspNonce()` / `@nonce` | plain `<link>` tags; `vite.WithCSPNonce` + `{{cspNonce}}` |
| `<meta name="csrf-token" content="{{ csrf_token() }}">` | `<meta name="csrf-token" content="{{csrfToken}}">` (optional: the Inertia/Axios clients use the XSRF-TOKEN cookie) |

- **Files:** `resources/views/app.html`; another root view via `inertia.Middleware{RootView: "layouts.inertia"}`; mount id via `RootID` (default `app`) to match `createInertiaApp({id})`.
- **Gotchas:**
  - `.Head` already contains the title and meta. Calling `{{head}}` in the root view as well duplicates them.
  - The skeleton's `resources/js/app.tsx` is just `createInertiaApp({serverHead: true, progress: {...}})`, with no `resolve` and no `title` callback; the `@inertiajs/vite` plugin finds pages. Remove the PHP `title: (t) => \`${t} - App\`` callback and replace `resolvePageComponent` with the skeleton's setup.
  - Keep PHP's lowercase `resources/js/pages`. A PHP app with `Pages/` must rename the folder (see Inertia testing below).

## Inertia  (docs: inertia.md; source inertia/*.go, webtest/inertia.go)

```php
return Inertia::render('Users/Show', ['user' => $user, 'posts' => Inertia::defer(fn () => $q->get())]);
class HandleInertiaRequests extends Middleware { public function share(Request $r): array {...} public function version(Request $r) {...} protected $rootView = 'app'; }
```
```go
import ("go.laravel.com/inertia"; "go.laravel.com/web")
return inertia.Render("Users/Show", inertia.Props{"user": user, "canEdit": true, "auth.permissions": []string{"users.edit"}})
return inertia.Render("Dashboard")                                   // props optional
return inertia.RenderPage(ShowUserPage{...})                         // struct w/ json tags + Component() string (inertia.Page)
route.Inertia("/about", "About")                                     // routes/web.go
// bootstrap/app.go — replaces HandleInertiaRequests
m.Web.Append(auth.Session[models.User]{})
m.Web.Append(inertia.Middleware{Share: share, ErrorPage: "Error", RootView: "", RootID: "",
	Version: func(r *web.Request) string { return os.Getenv("RELEASE") },
	EncryptHistory: false, AllErrors: false, PreserveBigIntegers: false})
func share(r *web.Request) (inertia.Props, error) {
	return inertia.Props{"name": config.From(r).App.Name, "auth.user": models.CurrentUser(r),
		"status": r.Session().Get("status"),
		"cartCount": inertia.Lazy(func(context.Context) (int, error) { c, _ := r.Session().Value[[]string]("cart"); return len(c), nil })}, nil
}
```
| PHP | Go |
|---|---|
| `fn () => …` / `Inertia::lazy` (old) | plain `func(context.Context) (any, error)` (`inertia.Func`) or `inertia.Lazy(fn)` (typed `T`) |
| `Inertia::optional(fn)` (`<WhenVisible>`) | `inertia.Optional(fn)` |
| `Inertia::always($v)` | `inertia.Always(v)` |
| `Inertia::defer(fn, 'group')` | `inertia.Defer(fn, "group")`, plus `.Rescue()` (report the error and omit the prop) |
| `Inertia::merge($v)->prepend()->matchOn('id')`, `deepMerge` | `inertia.Merge(v).Prepend().MatchOn("id")`, `.AppendAt("data")`, `.PrependAt(..)`, `inertia.DeepMerge(v)` / `.DeepMerge()` |
| `Inertia::once(fn)->until($t)->as('k')->fresh()` | `inertia.Once(v).Until(t).As("k").Fresh()` |
| `Inertia::scroll($paginator)` | `inertia.Scroll(paginatorOrFunc)` (the value must implement ScrollMetadata, e.g. a cursor paginator) |
| `Inertia::flash('toast', 'x')` / `->flash()` | `inertia.Flash(r, "toast", "x")`, then `web.Back()` or `inertia.Render` (goes to `page.flash`) |
| `Inertia::location($url)` | `inertia.Location(url)` (409 + `X-Inertia-Location` for visits, 302 otherwise) |
| `Inertia::encryptHistory()` / `clearHistory()` | `inertia.EncryptHistory(r)` / `inertia.ClearHistory(r)` (call on logout) |
| `->withViewData()` | `inertia.ViewData(r, k, v)` |
| `Inertia::share('k', $v)` outside middleware | NOT FOUND (only `Middleware.Share`) |
| `withoutSsr`, `preserveFragment` | source only: `inertia.WithoutSSR(r)`, `inertia.PreserveFragment(r)` (inertia/page.go) |
| live/broadcast props | `.Live(event)`, `.LiveOn(broadcast.Private("orders"), events.X{})`, `.Throttle(5*time.Second)`, `inertia.Live(v, event)`; event `BroadcastProps() any` pushes values (client ≥ 3.11) |

- **Protocol emitted: Inertia v3** (package doc: "server side of the Inertia v3 protocol").
  - A full visit writes `<script data-page="app" type="application/json">{page}</script><div id="app"></div>` (`inertia/page.go` `rootView`), never the v1/v2 `<div id="app" data-page="…">`. JSON is HTML-escaped and deterministic.
  - A v1/v2 client (`@inertiajs/react` < 3) renders a blank page, so upgrade it. The skeleton pins `^3.8.0`; live props need `^3.11.0`.
  - The page object has `component props url version` plus `clearHistory encryptHistory preserveFragment preserveBigIntegers flash` and metadata such as deferredProps.
- **Headers:** `X-Inertia`, `X-Inertia-Version`, `X-Inertia-Partial-Component`, `X-Inertia-Partial-Data`, `X-Inertia-Partial-Except`, `X-Inertia-Reset`, `X-Inertia-Error-Bag`, `X-Inertia-Except-Once-Props`, `X-Inertia-Infinite-Scroll-Merge-Intent`, `X-Inertia-Location`, `X-Inertia-Redirect` (`inertia/resolve.go`). Adds `Vary: X-Inertia`. `r.IsPrefetch()` skips side effects.
- **Redirects:**
  - On PUT/PATCH/DELETE/QUERY visits, 302 becomes 303.
  - A redirect to a URL containing `#` becomes 409 + `X-Inertia-Redirect`.
  - An asset version mismatch on a GET visit returns 409 + `X-Inertia-Location` + `X-Inertia-Version` before the handler runs, and the session is reflashed.
  - Inertia flash data survives further redirects until a page renders it.
- **Validation:** `web.Fail(err)` from `r.Validate[...]()` (or `web.Invalid("name", "msg")`) redirects back. The always-present `errors` prop holds each field's first message (`AllErrors: true` gives slices). Named bags are supported via `X-Inertia-Error-Bag`.
- **Errors:** `ErrorPage: "Error"` renders `resources/js/pages/Error.tsx` with shared props + `error: {status, message}`; the message is the reason phrase, except on 403 where it's the error's message. JSON requests and 5xx in debug mode bypass it. Add `route.Fallback(func(*web.Request) *web.Response { return web.Abort(http.StatusNotFound) })` so 404s use it. A per-error page is the error type's `Respond(r *web.Request) *web.Response` method.
- **419 (CSRF) → redirect back:** in `Errors: web.Errors{Respond: finishError}`, check `res.Status == 419 && r.Header.Get("X-Inertia") != ""` → `web.Back().WithStatus(http.StatusSeeOther).With("status", "...")`.
- **Version:** default `vite.From(r).ManifestHash()` (a hash of the manifest). Override with `Version`.
- **SSR:** `INERTIA_SSR=true`, `INERTIA_SSR_URL` (default `http://127.0.0.1:13714`, POST `/render`). In dev it uses the Vite hot server's `/__inertia_ssr`. Build with `npm run build:ssr`, run with `node bootstrap/ssr/app.js` (`npm run ssr`). 5 s timeout; on failure it reports and renders client-side.
- **Testing (`webtest`):** `AssertInertia(c)`, `AssertProp(path, want)`, `AssertPropMissing`, `AssertDeferred(...)`, `AssertFlash`, `AssertFlashMissing`, `AssertInertiaMatches(func(props *webtest.JSON){...Scope/First/Each/Etc})`, `AssertTitle`, `AssertMeta`, `Prop[T](path)`, `Flash[T]`, `ReloadOnly`, `ReloadExcept`, `Reload`, `LoadDeferredProps`, `LoadDeferredGroups`.
  - `AssertInertia` checks that a page file exists in **lowercase `<App.BasePath>/resources/js/pages`** with one of the extensions `.tsx .jsx .ts .js .vue .svelte`. **If that dir doesn't exist the check is silently skipped** (`webtest/inertia.go`). On case-insensitive macOS a `Pages/` dir passes locally and the check is skipped on Linux CI, so rename it to `pages`.
- **Files:** pages `resources/js/pages/**`, error page `resources/js/pages/Error.tsx`, middleware config + `share` in `bootstrap/app.go`, root `resources/views/app.html`.
- **Gotchas:**
  - Prop functions run after the handler returns, with the request ctx. Capture values, not loop variables.
  - `Share` runs before the handler. Wrap anything the handler mutates (session cart, user after login) in `inertia.Lazy`, and always redirect after login/logout.
  - A page prop replaces a shared prop of the same name. Dotted keys merge (`"auth.can"` into shared `"auth"`).
  - **A prop named `head` (or `head.*`) is an error**: it's reserved for server head tags (`guardHead`), so rename PHP props called `head`.
  - Keys are literal (no camelCase conversion). An omitted key ≠ nil (nil sends `null`).
  - `inertia.Render` outside the web group (no middleware) gives a 500. `ViewData`/`EncryptHistory`/`WithoutSSR` panic there.
  - `web.Redirect(..).With("toast", ..)` is session flash → read it via `share` as a prop, NOT `page.flash`. Only `inertia.Flash` fills `usePage().flash`.
  - `inertia.Flash` panics if the value can't be encoded as JSON.
  - Big ints over 2^53−1 lose precision unless `PreserveBigIntegers`.
  - Outside debug the manifest is read once, so restart after `npm run build`.

## Vite  (docs: vite.md; source vite/vite.go; skeleton vite.config.ts, package.json)

```php
@vite(['resources/css/app.css', 'resources/js/app.tsx']) / Vite::asset('resources/images/logo.png') / npm run dev
```
```go
// views: {{viteReactRefresh}} {{vite "resources/css/app.css" "resources/js/app.tsx"}} <img src="{{viteAsset "resources/images/logo.png"}}">
import "go.laravel.com/vite"
res := next(r.WithContext(vite.WithCSPNonce(r.Context(), rand.Text())))   // CSP middleware; vite.CSPNonce(r); {{cspNonce}}
v := vite.From(ctx); v.HotURL(); v.ManifestHash(); v.Asset(path); v.Tags(ctx, entries...)   // source: vite/vite.go
```
- **Files:**
  - `vite.config.ts` uses `laravel({input: ['resources/css/app.css','resources/js/app.tsx'], refresh: false, detectTls: false})`, `inertia()` (`@inertiajs/vite`), `react()`, `tailwindcss()`, imported from **`vite-plus`** (`defineConfig, lazyPlugins`).
  - Build output goes to `public/build`; the manifest is `public/build/.vite/manifest.json` (or `public/build/manifest.json`); the dev server URL is written to `public/hot`.
  - Static assets used from views are listed in the plugin's `assets: ['resources/images/**', …]` option.
- **"Vite Plus":** yes.
  - `package.json` overrides `vite` with `npm:@voidzero-dev/vite-plus-core@8.3.8001` and adds `vite-plus` 1.8.0.
  - Scripts: `dev:vite` = `vp dev`, `build` = `vp build`, `build:ssr` = `vp build && vp build --ssr`, `check` = `vp check` (lint + format, configured in `vite.config.ts` `lint`/`fmt`), `types:check` = `tsc --noEmit`.
  - `npm run dev` runs server (`go run .` via nodemon), queue (`go run . queue:work`) and vite together. The docs also name `laravel dev`.
- **Gotchas:**
  - Port the PHP `vite.config.ts` plugin list onto the vite-plus config rather than copying it wholesale. `refresh: false` is deliberate: Laravel reloads the page itself when a view is saved.
  - With no build and no dev server, `vite` writes an HTML comment and logs a warning (tests pass without assets). A `viteAsset` path missing from a real build fails the render.
  - The manifest is cached outside debug mode.
  - `VITE_*` env vars come from `.env` into `import.meta.env`, as in PHP.
  - SRI needs `vite-plugin-manifest-sri`.

## Session & flash  (docs: session.md; source session/*.go, middleware/session.go)

```php
$request->session()->get('theme', 'light'); session(['k'=>'v']); session()->flash('status','Saved'); ->with('status','Saved')
session()->pull('coupon'); ->forget(); ->flush(); ->regenerate(); ->invalidate(); ->reflash(); ->keep(['a']); ->now();
```
```go
theme, ok := r.Session().Value[string]("theme")          // typed; ok=false if missing OR wrong type
v := r.Session().Get("status")                            // raw JSON-decoded any (numbers → float64, structs → map)
r.Session().Has("settings"); r.Session().Exists("settings"); r.Session().All()
coupon, ok := r.Session().Pull[string]("coupon")
r.Session().Put("settings.theme", "dark")                 // dot paths build nested JSON
r.Session().Flash("status", "Post published!"); r.Session().Now("k", v); r.Session().Reflash(); r.Session().Keep("status", "error")
r.Session().Forget("coupon"); r.Session().Flush()         // Flush keeps the CSRF token
r.Session().Regenerate(); r.Session().Invalidate()        // both rotate the CSRF token
return web.Redirect("/posts").With("status", "Post published!")   // .WithInput() flashes old input
if r.HasSession() { ... }                                 // r.Session() PANICS on api routes
// source only (session/session.go): Token(), RegenerateToken(), PreviousURL(), OldInput(k), Errors(bag), ErrorBags(), ID()
```
```ini
SESSION_DRIVER=database   # database | redis | file | cookie (default when unset) | memory (tests)
SESSION_LIFETIME=120  SESSION_ENCRYPT=false  SESSION_COOKIE= SESSION_DOMAIN= SESSION_SECURE_COOKIE= SESSION_SAME_SITE=lax SESSION_EXPIRE_ON_CLOSE=false
SESSION_CONNECTION= SESSION_TABLE=sessions  # also read: SESSION_PATH (/), SESSION_HTTP_ONLY (true) — config/config.go
```
```go
func createSessionsTable(ctx context.Context) error { return session.CreateTable(ctx) }   // migration
cfg.Session.Lottery = lottery.Odds(1, 50)                // Configure func; default 2/100
app.SessionStore("memcached", &sessions.MemcachedStore{...})   // Register; implement session.Store{Read,Write,Destroy}
// optional: session.GarbageCollector, session.UserSessions
```
- **Files:** `database/migrations/*_create_sessions_table.go`, custom stores registered in `bootstrap/app.go` `Register`.
- **Gotchas:**
  - The session is saved before a `web.Stream` body runs.
  - The cookie driver has a 4 KB limit, which fails the request in debug mode and tests.
  - Each test gets a fresh `memory` driver. Seed it with `client.WithSession(map[string]any{...})` and check with `AssertSessionHas`, `AssertSessionMissing`, `AssertSessionPresent`.
  - `session()->increment/decrement/push/remember/missing` are NOT FOUND, so write them as `Value` + `Put`.
  - `auth.Logout` already calls `Invalidate`.
  - The cookie driver can't revoke a session server-side.
  - Redis sessions use the `default` connection (or `SESSION_CONNECTION`) and key `<CACHE prefix>+id` (`redis/session.go`, `laravel.go` passes `cfg.Cache.Prefix`).

## Cookies  (docs: cookies.md; source cookie/cookie.go, middleware/cookies.go)

```php
$request->cookie('theme'); response('Saved')->cookie('theme','dark',$minutes); Cookie::queue(...); Cookie::forget('tour'); cookie()->forever()
```
```go
import ("go.laravel.com/cookie"; "go.laravel.com/middleware")
if c, err := r.Cookie("theme"); err == nil { theme = c.Value }   // http.ErrNoCookie if absent OR tampered
theme := cmp.Or(r.CookieValue("theme"), "light")                  // source only: web/request.go
return web.Text("Saved").WithCookie(cookie.New("theme", "dark", 30*24*time.Hour))   // any response type
cookie.Session("embed", "1"); cookie.Forever("consent", "accepted") /* 400 days */; cookie.Forget("tour")
return web.Text("Dismissed").WithoutCookie("tour")
m.Replace(middleware.EncryptCookies{Except: []string{"theme"}})   // bootstrap/app.go Middleware
```
- **Gotchas:**
  - `Cookie::queue` is NOT FOUND, so attach the cookie to the returned response (middleware may add to `next`'s response).
  - Cookies are `*http.Cookie`. Set `SameSite`, `Secure`, `HttpOnly`, `Path`, `Domain`, `Expires` as fields. Path/Domain/Secure/SameSite are inherited from the session config.
  - All `cookie.*` constructors are `HttpOnly`. Clear it for JS-readable cookies (and add them to `Except`).
  - The lifetime is a `time.Duration`, not minutes.
  - Cookies are encrypted only in the `web` group. Global middleware and api routes send plaintext.
  - Values are percent-encoded on the way out (`cookie.Escape`).
  - Test helpers: `client.WithCookie`, `AssertCookie`, `AssertCookieExpired` (plain values).

## CSRF  (docs: csrf.md; source middleware/csrf.go)

```php
@csrf  /  $middleware->validateCsrfTokens(except: ['stripe/*'])  /  ->withoutMiddleware(VerifyCsrfToken::class)
```
```go
{{csrfField}}   {{csrfToken}}                                       // field name _token
m.Replace(middleware.ValidateCSRFToken{Except: []string{"stripe/*", "webhooks/*"}})
route.Post("/stripe/webhook", webhooks.Stripe).Without(middleware.ValidateCSRFToken{})
m.Replace(middleware.ValidateCSRFToken{AllowSameSite: true})        // sibling subdomains
// source only: ValidateCSRFToken{OriginOnly: true} → Sec-Fetch-Site only, 403 "Origin mismatch." otherwise
```
- **Token sources (in order):** body `_token`, header `X-CSRF-TOKEN`, header `X-XSRF-TOKEN` (decrypted as the `XSRF-TOKEN` cookie value when that cookie is encrypted). Failure returns **419** "CSRF token mismatch.".
- **Gotchas:**
  - `Sec-Fetch-Site: same-origin` passes without any token, so tests that POST without a token but with that header pass.
  - GET/HEAD/OPTIONS are never checked.
  - Every web response re-sets the `XSRF-TOKEN` cookie: not HttpOnly, session lifetime, value = the session token after the handler ran.
  - The token rotates on `Regenerate`/`Invalidate` (login/logout), so read the meta tag per request.
  - It must run inside `StartSession`. The web group order is `EncryptCookies` → `StartSession` → `ValidateCSRFToken` (`laravel.go` `newMiddleware`). CSRF runs before `inertia.Middleware`, so a 419 skips Inertia's 302→303.

## Rate limiting  (docs: rate-limiting.md; source middleware/throttle.go, rate/rate.go)

```php
RateLimiter::for('api', fn ($r) => Limit::perMinute(60)->by($r->user()?->id ?: $r->ip()));  ->middleware('throttle:api')
RateLimiter::attempt($key, 5, fn..); tooManyAttempts(); hit(); clear(); availableIn()
```
```go
import ("go.laravel.com/middleware"; "go.laravel.com/rate")
route.Post("/messages", messages.Store).Middleware(middleware.ThrottlePerMinute(60))
middleware.ThrottlePerSecond/PerHour/PerDay(n); middleware.ThrottlePer(100, 5*time.Minute)
middleware.ThrottlePerMinute(60).WithBucket("uploads").WithKey("team:42").WithLimits(rate.PerDay(100)).Globally()
m.API.Append(middleware.ThrottlePerMinute(60))                    // whole api group
route.Get("/status", status.Show).Without(middleware.Throttle{})
// struct form: middleware.Throttle{Limit, And, Bucket, By, Global}; per-request limit = your own middleware calling .Handle(r, next)
q, err := rate.Attempt(r, fmt.Sprintf("messages:%d", id), rate.PerMinute(5), rate.PerDay(100))  // rate.Quota{Limit,Remaining}
rate.Check(ctx, key, limit); rate.Hit(ctx, key, limit); rate.Clear(ctx, key)
tooMany.On("email", "Try again in :seconds seconds.")              // → *web.InputError (redirect back)
```
- **Headers:**
  - Every throttled response: `X-RateLimit-Limit`, `X-RateLimit-Remaining`.
  - 429: `Retry-After` (seconds, ≥1), `X-RateLimit-Limit`, `X-RateLimit-Remaining: 0`, `X-RateLimit-Reset` (unix).
  - The 429 body is `{"message":"Too Many Attempts."}` for JSON requests, else the error page. Customise it in `Errors: web.Errors{Render: ...}` with `errors.AsType[*rate.TooManyAttemptsError]` and `RetryAfter`.
- **Gotchas:**
  - Named limiters (`RateLimiter::for`, `throttle:api` strings) are NOT FOUND. Replace each named limiter with a `Throttle` value or a middleware type.
  - The algorithm is a **token bucket** (steady refill), not PHP's fixed window. Tests asserting "resets after 60 s" may differ.
  - Throttles with the same limit share a client's counter across routes unless they use `WithBucket`.
  - The client key is the user ID (session or `auth.Via` guard, so put the throttle after `auth.Via`), else `r.IP()`.
  - Uses the default cache store. `discard` throttles nothing, `memory` is per-process.
  - In jobs, returning the `*rate.TooManyAttemptsError` releases the job (needs `RetryFor`).
  - Tests: `AssertTooManyRequests`, `client.Travel(d)`, `WithIP` (default `192.0.2.1`).

## Logging  (docs: logging.md; source config/log.go, log/log.go)

```php
Log::info('Order placed.', ['order' => $id]); Log::withContext(['tenant' => $t]); Context::add('tenant', $t); Log::channel('slack')
```
```go
import ("log/slog"; "go.laravel.com/log")
slog.InfoContext(r, "Order placed.", "order", order.ID, "total", order.Total)   // always the *Context variants
slog.InfoContext(r, "Order placed.", slog.Group("customer", "id", u.ID))
return next(r.WithContext(log.With(r, "tenant", tenant)))    // like Context::add / withContext
log.WithHidden(ctx, "k", v); log.Hidden[T](ctx, "k"); log.Attrs(ctx); log.Without(ctx, keys...)
r.ID() / web.RequestID(ctx)                                  // X-Request-Id (preserved if inbound)
r.Report(err) / laravel.Report(ctx, err)                     // report() equivalent
// bootstrap/app.go: LogHandler: func(next slog.Handler, env *config.Env) (slog.Handler, error) {...}; Logger: slog.New(web.LogHandler(h))
```
```ini
LOG_CHANNEL=stderr        # stderr | stdout | daily | laravel-cloud-socket, comma-separated
LOG_LEVEL=info,app/orders=debug,sms=warning   LOG_FORMAT=text|json
LOG_DAILY_LEVEL LOG_STDERR_LEVEL LOG_STDOUT_LEVEL LOG_DAILY_FORMAT LOG_STDERR_FORMAT LOG_STDOUT_FORMAT LOG_DAILY_DAYS=14
```
- **Gotchas:**
  - **PHP's `LOG_CHANNEL=stack` / `single` / `slack` are invalid and fail at startup** (config error "isn't a list of the log channels…"). Set `stderr` or `stderr,daily`.
  - `LOG_STACK` isn't read.
  - Levels are debug/info/warning/error. PHP `notice` maps to info, and `critical`/`alert`/`emergency` map to error (`config/log.go`).
  - Daily files are `storage/logs/laravel-YYYY-MM-DD.log`.
  - In JSON lines, `log.With` values sit under `context`. With tracing on, lines also carry `trace_id`/`span_id`.
  - Only 5xx are logged as errors. Request lines are `info` locally and `debug` elsewhere (`LOG_LEVEL=info,web=debug` re-enables them).
  - `slog.Info` without ctx loses the request tags.
  - Sentry goes through `LogHandler` + the `Errors.Report` hook.

## Tracing  (docs: tracing.md; source tracing/tracing.go)

```php
// no core equivalent (OpenTelemetry PHP SDK / Nightwatch)
```
```go
import "go.laravel.com/tracing"
ctx, span := tracing.Start(ctx, "PopularPosts", "user.id", user.ID)   // slog-style pairs, slog.Attr, or attribute.KeyValue
defer span.End()                                                       // tracing.Span = trace.Span: SetAttributes, SetStatus(codes.Error, ..)
// main.go: options.TracerProvider = sdktrace.NewTracerProvider(sdktrace.WithBatcher(exporter)); laravel.Run(options)
```
```ini
OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318   # /v1/traces appended; OTEL_EXPORTER_OTLP_TRACES_ENDPOINT for full URL
OTEL_SERVICE_NAME=storefront  OTEL_EXPORTER_OTLP_HEADERS=  OTEL_RESOURCE_ATTRIBUTES=  OTEL_SDK_DISABLED=  OTEL_TRACES_SAMPLER=parentbased_traceidratio OTEL_TRACES_SAMPLER_ARG=0.1
```
- **Gotchas:**
  - With no endpoint, nothing is recorded (zero cost).
  - Spans come automatically for requests (except health), commands, jobs, tasks, ticks, workflows, HTTP client, DB queries and transactions, cache, Redis, mail and SMS. They contain only data you pass via ctx, so `context.Background()` is untraced.
  - SQL literals are exported as `?` and query values as `REDACTED`.
  - W3C `traceparent` propagates in and out, through queued jobs, and via `TRACEPARENT`/`TRACESTATE` env vars.
  - A `TracerProvider` set in `main.go` reads `OTEL_*` from the process env only, not `.env`.

# Part: Data

## Models: definition, naming, keys, timestamps  (docs: models.md, database.md)
```php
class Post extends Model { protected $table = 'posts'; public $incrementing = true; use HasUuids; }
```
```go
// models/post.go
package models

import "time"

type Post struct {
	ID          int64      `json:"id"`
	UserID      int64      `json:"user_id"`
	Title       string     `json:"title"`
	Body        *string    `json:"body"`                 // nullable column = pointer
	Votes       int64      `json:"votes" db:",default"`  // zero value => omitted from INSERT, DB default applies
	Admin       bool       `json:"admin" db:"is_admin"`  // column override
	Notes       string     `json:"-" db:"-"`             // not a column
	PublishedAt *time.Time `json:"published_at"`
	CreatedAt   time.Time  `json:"created_at"`
	UpdatedAt   time.Time  `json:"updated_at"`
}

func (Post) TableName() string { return "articles" } // only when not snake_case plural of the type
```
- Keys: `ID` field. `int64`/`int32` = DB-assigned. `uuid.UUID` (stdlib `uuid` package) = v7 generated by `Create`/`FirstOrCreate`/`InsertMany`/`Upsert` when zero (`db:",default"` lets the DB assign). `string` + `db:",uuid"` = v7 UUID string; `string` + `db:",ulid"` = 26-char ULID. Plain `string`/custom key must be set before create.
- Field types: ints, floats, `numeric.Decimal` (go.laravel.com/numeric), `bool`, `string`/string enums, `[]byte`, `time.Time`, `date.Date` (go.laravel.com/date), `uuid.UUID`, `netip.Addr`, `db.JSON[T]`, `db.Vector`, `crypt.Encrypted[T]`, any `driver.Valuer`+`sql.Scanner`, any `MarshalText`/`UnmarshalText` type. Embedded anonymous structs (shared `Timestamps` struct) map as if declared inline.
- Timestamps: if `CreatedAt`/`UpdatedAt` exist (`time.Time` or `*time.Time`), `model.Create` sets both, every model write and model-query `Update`/`Increment`/`Decrement` sets `updated_at`. A preset value is kept on create (imports). Raw `db.Table` writes set nothing.

**Files:** `models/<model>.go`, one model per file, package `models`; import as `app/models`.
**Gotchas:**
- No base struct, no methods required. Table = type name snake_case plural (`BlogPost` → `blog_posts`, `Category` → `categories`); column = field snake_case: `GitHubToken` → `git_hub_token`, `UserID` → `user_id`. Acronym-in-word fields need an explicit `db:"github_token"` tag.
- `db` and `json` tags are independent; a JSON-returned model needs both where names differ.
- `db:",default"` never writes `false`/`""`/`0`; use a pointer (`*bool`) when you must write the zero value over a DB default.
- A model query reads `select *`; a struct field with no matching column is an error (`db: subscribers has no column ...`), a NULL into a non-pointer field is an error. Extra DB columns are ignored.
- No `$primaryKey`/`$keyType`/`$incrementing` knobs: the key is always the field named `ID` (source: model/reflected.go `KeyField`). A PHP table whose PK isn't `id` needs `db:"<col>"` on `ID` (inferred from column-tag rules; not shown in docs for keys).
- `$connection` per model: NOT FOUND; pass `db.Connection(ctx, "name")` as the context instead.

## Casts (JSON, enums, dates, decimals, encrypted)  (docs: models.md, database.md, encryption.md)
```php
protected $casts = ['prefs' => 'array', 'plan' => Plan::class, 'due_on' => 'date', 'total' => 'decimal:2', 'token' => 'encrypted'];
```
```go
type Plan string
const ( Free Plan = "free"; Pro Plan = "pro" )

type Preferences struct {
	Theme         string `json:"theme"`
	Notifications bool   `json:"notifications"`
}

type User struct {
	ID          int64                    `json:"id"`
	Plan        Plan                     `json:"plan"`        // string type = enum, no methods needed
	Preferences db.JSON[Preferences]     `json:"preferences"` // value in .V; *db.JSON[T] if nullable
	DueOn       *date.Date               `json:"due_on"`
	Total       numeric.Decimal          `json:"total"`       // JSON-encodes as a string "149.99"
	Token       *crypt.Encrypted[string] `json:"-" db:"token"` // plain value in .Value
	Total2      Money                    `json:"total2" db:",embed"` // struct over columns total2_amount, total2_currency
}
// write one JSON key in SQL, then read the column back:
err := model.Update(r, &user, db.Values{"preferences->theme": "dark"})
user.Token = new(crypt.NewEncrypted(token))
```
**Files:** model file; migration uses `table.JSON`, `table.Decimal(name, total, places)`, `table.Date`, `table.Text` for encrypted columns.
**Gotchas:**
- Cast = Go type. No `$casts` array, no `AsCollection`/`AsArrayObject`, no custom cast classes: write a type with `Value()`/`Scan()`.
- `crypt.Encrypted[T]` refuses `json.Marshal` (fails the whole response) unless the field is tagged `json:"-"`. Wire format is `{"iv","value","mac","tag"}` base64 JSON, "shared with Laravel's other implementations" (source: crypt/crypt.go `payload`); `Encrypted[string]` encrypts raw string, other `T` JSON-encode first. Same `APP_KEY` is required to read PHP-written ciphertext (verify with a real row; PHP `encrypt()` default serializes, the `encrypted` cast does not).
- `date.Date` marshals as `"2026-01-01"`. `numeric.Decimal` must be compared with `Cmp`/`Equal`, never `==`. On SQLite decimals are floats (~15 digits).
- JSON comparisons must use the document's type: on SQLite `WhereEq("options->size", "3")` doesn't match `{"size": 3}`.
- `datetime:Y-m-d` style serialization formats: NOT FOUND (format manually in a response struct).

## Mass assignment ($fillable / $guarded)  (docs: models.md)
```php
protected $fillable = ['title','body']; Post::create($request->validated());
```
```go
type StorePost struct {
	Title string `json:"title"`
	Body  string `json:"body"`
}
func (f *StorePost) Rules() validation.Rules {
	return validation.For(f, rule.Field(&f.Title, rule.Required, rule.Max(255)), rule.Field(&f.Body, rule.Required))
}
form, err := r.Validate[StorePost]()
post := models.Post{Title: form.Title, Body: &form.Body} // the struct literal IS the fillable list
err = model.Create(r, &post)
// PATCH semantics: validation.Sometimes[T] fields go straight into db.Values; absent keys are skipped
err = model.Update(r, user, db.Values{"name": form.Name, "bio": form.Bio})
```
**Gotchas:** `$fillable`/`$guarded`/`forceFill` NOT FOUND (no attribute bag exists). Never `r.Validate[models.Post]()` (lets the request set every column). `db.Values` keys are checked against model columns (panic on typo).

## Retrieving models  (docs: models.md)
```php
Post::find($id); Post::where('votes','>',100)->latest('published_at')->first(); Post::firstOrCreate([...],[...]); Post::chunkById(100, fn...); Post::cursor();
```
```go
post, err := model.Find[models.Post](r, id)                       // *db.NotFoundError → 404 via web.Fail
posts, err := model.Query[models.Post]().WhereGt("votes", 100).WhereNotNull("published_at").Latest("published_at").Get(r)
post, err = model.Query[models.Post]().WhereEq("slug", slug).Sole(r)     // + *db.MultipleRowsError
posts, err = model.Query[models.Post]().OrderBy("title").FindMany(r, ids) // skips missing ids
titles, err := model.Query[models.Post]().Pluck[string](r, "title")      // generic METHOD (Go 1.27)
n, err := model.Query[models.Post]().Count(r)                           // int
avg, err := model.Query[models.Post]().Avg[*float64](r, "votes")         // pointer for possible NULL
tag, created, err := model.FirstOrCreate[models.Tag](r, db.Values{"slug": s}, db.Values{"name": n}) // nil second set allowed
tag, created, err = model.UpdateOrCreate[models.Tag](r, db.Values{"slug": s}, db.Values{"name": n})
for posts, err := range q.ChunkByID(ctx, 100) { ... }   // also ChunkByIDDesc, LazyByID, LazyByIDDesc, Chunk (offset)
for post, err := range q.Cursor(ctx) { ... }            // no eager loads, holds a connection
ids := model.Keys(users)                                // []any of IDs
same := model.Is(comment.User, post.User)               // compares IDs only
err = model.Refresh(r, &post); fresh, err := model.Fresh(r, &post)
```
**Files:** handlers/jobs/commands; every call takes a `context.Context` (`r` in handlers, `ctx` elsewhere, `client.Context()` in tests).
**Gotchas:**
- Builder is immutable (each clause returns a new value); nothing runs until a ctx-taking terminal (`Get`, `First`, `Find`, `Sole`, `Count`, `Exists`, `Sum[V]`, `Pluck[V]`, `Value[V]`, `Paginate`...).
- Column names are validated against the model when the clause is added → panic `model: Post has no column "vots"`. Never pass request input as a column name.
- `db.IsNotFound(err)` matches `*db.NotFoundError` and `sql.ErrNoRows`. `findOrFail` = `Find` (already 404s). `firstOrNew`, `findOr`, `firstOr`, `firstWhere`: NOT FOUND.
- `Sum` returns 0 on no rows; `Avg/Min/Max` need a pointer type arg.
- `Get` on no rows returns an empty non-nil slice (`[]` in JSON).
- `FirstOrCreate` race: needs a unique index on the lookup columns; then the losing insert returns the winner's row.

## Scopes (local / global)  (docs: models.md, model-relationships.md, search.md)
```php
public function scopePopular($q) { $q->where('votes','>',100); }  Post::popular()->get();  static::addGlobalScope(...)
```
```go
// models/post.go
func Popular(q *model.Builder[Post]) *model.Builder[Post] { return q.Where("votes", ">", 100) }
func By(userID int64) func(*model.Builder[Post]) *model.Builder[Post] {
	return func(q *model.Builder[Post]) *model.Builder[Post] { return q.Where("user_id", "=", userID) }
}
posts, err := model.Query[models.Post]().Scope(models.Popular).Scope(models.By(u.ID)).Get(r)
q := model.Query[models.Post]().When(search != "", func(q *model.Builder[models.Post]) *model.Builder[models.Post] { return q.WhereLike("title", "%"+search+"%", false) })
```
**Gotchas:** global scopes (`addGlobalScope`, `withoutGlobalScope`) NOT FOUND (grep in model/ = 0). Closest: relationship `scope=MethodName` tag option (method on the related type, `func (Post) Published(q *model.Builder[Post]) *model.Builder[Post]`), and `SearchIndexed` for search only. Port global scopes as an explicit `.Scope(...)` at every call site (or a package-level `func posts() *model.Builder[Post]` constructor).

## Accessors / mutators  (docs: models.md)
```php
protected function fullName(): Attribute { return Attribute::make(get: fn() => ...); }  protected $appends = ['full_name'];
```
```go
func (u User) FullName() string { return u.First + " " + u.Last } // plain method; NOT serialized
func (a *Article) Creating(ctx context.Context) error { a.Slug = slug(a.Title); return nil }          // "set" mutator on insert
func (a *Article) Updating(ctx context.Context, values db.Values) error {                          // ... and on update
	if t, ok := values["title"].(string); ok { values["slug"] = slug(t) }
	return nil
}
```
**Gotchas:** `Attribute::make`, `get*Attribute`/`set*Attribute`, `$appends`: NOT FOUND. A computed JSON field = a response struct (or a `db:"-"` field you fill before returning). Write-side normalization = `Creating`/`Updating` hooks (they see only the columns being written in `values`, and the model holds the OLD values during `Updating`).

## Soft deletes  (docs: schema.md)
```php
use SoftDeletes; $table->softDeletes(); Post::withTrashed(); $post->restore(); $post->forceDelete();
```
```go
table.SoftDeletes()      // nullable deleted_at timestamp only
table.DropSoftDeletes()
```
**Gotchas:** model-level soft deletes NOT FOUND (no `SoftDeletes` trait equivalent, no `withTrashed`/`onlyTrashed`/`restore`/`forceDelete`/`trashed()`/`AssertSoftDeleted`; grep model/ db/ = only the Blueprint helpers, db/schema_blueprint.go:421). Port: `DeletedAt *time.Time` field + a `NotTrashed` scope applied everywhere (incl. relationship `scope=` options) + `model.Update(ctx, &m, db.Values{"deleted_at": date.Now(ctx)})`; `model.Delete` is a hard delete.

## Model events / observers / hooks  (docs: models.md, events.md)
```php
protected static function booted() { static::creating(fn($p) => ...); }  User::observe(UserObserver::class);  Post::withoutEvents(fn...)
```
```go
func (a *Article) Creating(ctx context.Context) error { ... }               // before INSERT, may mutate, error aborts
func (a *Article) Updating(ctx context.Context, values db.Values) error {...} // before UPDATE, may edit values
func (a *Article) Deleting(ctx context.Context) error { ... }               // before DELETE
// listeners/send_welcome_email.go
func SendWelcomeEmail(ctx context.Context, e model.Created[models.User]) error { _ = e.Model.Email; return nil }
func NotifyOld(ctx context.Context, e model.Updated[models.User]) error {
	if change, ok := e.Changed("email"); ok { _ = change.Old.(string) }  // model.Change{Column, Old, New}
	return nil
}
// listeners/listeners.go
var All = []laravel.Listener{ laravel.Listen(SendWelcomeEmail) }
err := model.CreateMany(event.Muted(ctx), users) // withoutEvents; hooks still run
```
**Files:** hooks on the model's pointer type in `models/<model>.go`; listeners in `listeners/`, registered in `listeners.All`.
**Gotchas:**
- Only `Creating`/`Updating`/`Deleting` hooks and `model.Created`/`Updated`/`Deleted` events. `saving`/`saved`/`retrieved`/`restoring`/`replicating`/`forceDeleting`: NOT FOUND. Observer classes: NOT FOUND (one listener per event type).
- Hook + write share one transaction (hook's `ctx` carries it). Events fire after commit (inside a transaction they wait for commit; dropped on rollback); `laravel.ListenAtDispatch` runs during the write.
- Query `Update`/`Delete`, `model.Upsert`, `model.InsertMany` run NO hooks and NO events. `model.Update` with no changed values runs no query, no hook, no event, and leaves `updated_at`.
- A hook error passed to `web.Fail` is a 500 unless the error has a `StatusCode` method or you map it.

## Serialization (hidden / visible / appends)  (docs: models.md, model-relationships.md)
```php
protected $hidden = ['password','remember_token']; return $user; // toArray/toJson
```
```go
type User struct {
	ID            int64     `json:"id"`
	Password      string    `json:"-"`
	RememberToken *string   `json:"-"`
	Posts         []Post    `json:"posts,omitzero" model:"has_many"`     // only when loaded
	PostsCount    *int      `json:"posts_count,omitzero" model:"count"`  // only when counted
	CreatedAt     time.Time `json:"created_at"`
}
return web.JSON(user)
```
**Gotchas:** `encoding/json/v2` rules (`web/response.go:5`): nil slices encode as `[]`, nil pointers and maps as `null`. `$hidden` = `json:"-"`; `$visible`/`makeVisible`/`makeHidden`/`$appends`/`toArray`: NOT FOUND → declare a response struct (`PublicProfile{ID, Name}`). Without `omitzero` an unloaded relationship encodes as `null`; a loaded empty has_many encodes `[]`. `morph_to` encodes the parent without a type field. Join rows nest under the `model:"join"` field's json name (Laravel uses `pivot`, so name it `json:"pivot"` for parity). Timestamp format: see Parity notes.

## Route model binding  (docs: models.md, model-relationships.md)
```php
Route::get('/posts/{post}', fn (Post $post) => ...);  Route::get('/blog/{post:slug}', ...);  ->scopeBindings()
```
```go
route.Get("/posts/{post}", posts.Show).Name("posts.show")
route.Get("/blog/{post:slug}", posts.Show).Name("blog.show")       // column from the route
post, err := model.FromRoute[models.Post](r, "post")                // 404 on missing row OR unparsable key
post, err = model.FromRouteBy[models.Post](r, "post", "slug")
post, err = model.Query[models.Post]().Scope(models.Published).FromRoute(r, "post") // constrained binding
post, err = model.Related[models.Post](&user, "posts").FromRoute(r, "post")         // scoped (nested) binding
func (Post) RouteKeyName() string { return "slug" }                 // getRouteKeyName; also used by web.RedirectRoute(..., &post)
```
**Gotchas:** binding is explicit in each handler (no implicit injection). `model.FromRoute` takes any `model.Request` (`context.Context` + `PathValue`). `withTrashed()` binding, `missing()` callbacks: NOT FOUND. Use `model.FromRoute` rather than `model.Find(r, r.PathValue(...))` so `/posts/hello` is a 404, not a 500 (Postgres rejects text for int).

## Relationships: declaring (1:1, 1:n, belongs-to, m:n, through)  (docs: model-relationships.md)
```php
hasOne(Profile::class); hasMany(Post::class); belongsTo(User::class); belongsToMany(Role::class)->withPivot('level')->withTimestamps(); hasManyThrough(Deployment::class, Environment::class); latestOfMany()
```
```go
type User struct {
	ID          int64      `json:"id"`
	Profile     *Profile   `json:"profile,omitzero" model:"has_one"`
	Posts       []Post     `json:"posts,omitzero" model:"has_many"`
	Authored    []Post     `json:"authored,omitzero" model:"has_many,foreign_key=author_email,local_key=email"`
	Published   []Post     `json:"published,omitzero" model:"has_many,scope=Published"`
	LatestOrder *Order     `json:"latest_order,omitzero" model:"has_one,of_many=latest"` // oldest | max:placed_at | min:price
	Roles       []UserRole `json:"roles,omitzero" model:"belongs_to_many,table=role_user,parent_column=user_id,related_column=role_id"`
}
type Post struct {
	ID       int64  `json:"id"`
	UserID   int64  `json:"user_id"`
	EditorID *int64 `json:"editor_id"`
	User     *User  `json:"user,omitzero" model:"belongs_to"`
	Editor   *User  `json:"editor,omitzero" model:"belongs_to"`  // nullable FK → pointer key field
	Author   *User  `json:"author,omitzero" model:"belongs_to,foreign_key=author_email,owner_key=email"`
}
// pivot data (withPivot / withTimestamps):
type Membership struct { Level string `json:"level"`; CreatedAt time.Time `json:"created_at"`; UpdatedAt time.Time `json:"updated_at"` }
type UserRole struct { Role; Join Membership `json:"join" model:"join"` }   // role.Join.Level, role.Role for writes
// through:
Deployments []Deployment `json:"deployments,omitzero" model:"has_many_through,through=environments.deployments"`
CarOwner    *Owner       `json:"car_owner,omitzero" model:"has_one_through,through=car.owner"`
```
**Gotchas:**
- Relationship name = field name snake_case (`BlogPosts` → `"blog_posts"`); misspelling panics with the valid list.
- Defaults match Eloquent: has_* FK = `<owner_type_snake>_id`; belongs_to FK = `<relation_name>_id`; pivot table = both type names snake, alphabetical, `_`-joined (`post_tag`).
- Pivot timestamps are written only when the element type declares a join struct with `CreatedAt`/`UpdatedAt`.
- Through relationships are read-only and take no key options (keys come from the two named relationships).
- `scope=` method must have signature `func (Related) Name(*model.Builder[Related]) *model.Builder[Related]`; checked at first use (panic).
- `withDefault()`, `chaperone()`, `inverse`: NOT FOUND.

## Polymorphic relationships (morphTo / morphMany / morphToMany)  (docs: model-relationships.md, factories.md)
```php
public function commentable() { return $this->morphTo(); }  $this->morphMany(Comment::class, 'commentable');  morphToMany(Tag::class,'taggable');  Relation::enforceMorphMap([...])
```
```go
type Commentable interface{ commentable() }        // unexported method seals the set
type Comment struct {
	ID              int64       `json:"id"`
	CommentableType string      `json:"commentable_type"`
	CommentableID   int64       `json:"commentable_id"`
	Commentable     Commentable `json:"commentable,omitzero" model:"morph_to"`
}
func (*Post) commentable() {}
func (Video) MorphName() string { return "clip" }   // stored type value
// Post:
Comments []Comment `json:"comments,omitzero" model:"morph_many,name=commentable"`
Image    *Image    `json:"image,omitzero" model:"morph_one,name=imageable"`
Tags     []Tag     `json:"tags,omitzero" model:"morph_to_many,name=taggable"`    // table taggables, column tag_id
// Tag:
Posts []Post `json:"posts,omitzero" model:"morphed_by_many,name=taggable"`
// bootstrap/app.go
laravel.Options{ Morphs: []any{models.Post{}, models.Video{}} }
parent, err := model.FindMorph[models.Commentable](r, c.CommentableType, c.CommentableID)
q := model.Query[models.Comment]().WhereBelongsTo("commentable", &post)
name := model.MorphName[models.Video]()
```
**Gotchas:**
- DATA PARITY: default stored type is the Go type name snake_case (`post`, `blog_post`), not PHP's FQCN `App\Models\Post`. Existing rows need `func (Post) MorphName() string { return "App\\Models\\Post" }` (or whatever the PHP morph map used) on EVERY morph target, or a data migration.
- Every `morph_to` target must be listed in `Options.Morphs`; an unknown type value fails the read. `morph_to_many`/`morphed_by_many` need neither the interface nor `Morphs`.
- `With("commentable.user")` panics: use one `WithQuery("commentable", func(q *model.Builder[models.Post]) ...)` per parent type. `WithCount("commentable")` panics.
- Load type switch: `switch p := c.Commentable.(type) { case *models.Post: ... }` (pointers).

## Eager loading, counts, whereHas  (docs: model-relationships.md)
```php
Post::with(['user','comments.user'])->withCount('comments')->whereHas('comments', fn($q)=>...)->get();  $user->load('posts'); $user->loadMissing('posts');
```
```go
posts, err := model.Query[models.Post]().With("user", "comments.user").WithCount("comments").Get(r)
users, err := model.Query[models.User]().
	WithQuery("posts", func(q *model.Builder[models.Post]) *model.Builder[models.Post] { return q.Latest("published_at").Limit(3) }). // limit is PER parent
	WithCountQuery("comments", func(q *model.Builder[models.Comment]) *model.Builder[models.Comment] { return q.Where("approved", "=", true) }).
	WithSum("posts", "votes").WithMax("posts", "published_at").WithExists("posts").
	Has("posts").HasCount("posts", ">=", 3).
	WhereHas("posts", func(q *model.Builder[models.Post]) *model.Builder[models.Post] { return q.Where("votes", ">", 10) }).
	WhereRelationEq("posts.tags", "name", "go").DoesntHave("banned").OrderByCountDesc("posts").Get(r)
err = model.Load(r, &user, "posts.comments", "profile")   // LoadMany, LoadQuery, LoadManyQuery, LoadMissing, LoadManyMissing
err = model.LoadCount(r, &user, "posts")                  // LoadSum/LoadAvg/LoadMin/LoadMax/LoadExists(ctx, &m, rel[, col])
drafts, err := model.Related[models.Post](user, "posts").WhereNull("published_at").Get(r) // $user->posts()->...
```
- Aggregate target fields must exist on the model: `CommentsCount *int \`model:"count"\``, `PostsVotes *int64 \`model:"sum=posts.votes"\``, `avg=`, `min=`, `max=`, `HasPosts *bool \`model:"exists=posts"\`` (missing field → panic naming the tag).
**Gotchas:** NO lazy loading ever: `post.User.Name` without `With("user")` panics (nil deref); ranging an unloaded `[]Comment` silently yields nothing. Also: `OrWhere` on a `model.Related` query escapes the parent constraint; wrap in `WhereGroup`. `withWhereHas`, `$with` default eager loads, `preventLazyLoading`: NOT FOUND (not needed / not available).

## Related writes (create via relation, associate, attach/detach/sync)  (docs: model-relationships.md)
```php
$post->comments()->create([...]); $post->user()->associate($u); $post->tags()->attach($ids, ['pinned'=>true]); ->sync($ids); ->syncWithoutDetaching($ids); ->toggle($ids); ->updateExistingPivot($id, [...])
```
```go
err := model.CreateRelated(r, &post, "comments", &comment)          // sets post_id (and morph type)
err = model.CreateManyRelated(r, &post, "tags", tags)               // m:n: inserts rows + join rows in one tx
model.Associate(&post, "user", r.User[models.User]())               // no error, no query; then model.Create/Save
err = model.Attach(r, &post, "tags", tag1, tag2)                    // models or IDs; duplicate → unique-index error
err = model.AttachWith(r, &user, "roles", map[int64]db.Values{role.ID: {"level": "admin"}})
n, err := model.Detach(r, &post, "tags", tag)                       // (int64, error)
changes, err := model.Sync(r, &post, "tags", form.TagIDs)           // model.Changes{Attached, Detached, Updated}
changes, err = model.SyncWith(r, &user, "roles", map[int64]db.Values{...})
changes, err = model.Toggle(r, &post, "tags", []int64{a, b})
err = model.UpdateJoinRow(r, &user, "roles", role.ID, db.Values{"level": "member"})
```
**Gotchas:** `syncWithoutDetaching` NOT FOUND: `Attach` only the IDs missing from `model.Related[models.Tag](&post, "tags").Pluck[int64](ctx, "id")`. `dissociate()`: NOT FOUND (set FK field to nil + `model.Save`). `push()`/`saveMany`: NOT FOUND (`CreateManyRelated`). Through relationships can't be written. Writes through a `scope=`-filtered relationship don't set the scope's columns. `Attach` doesn't dedupe.

## Database: connections, raw queries, transactions  (docs: database.md)
```php
DB::select('select * from users where id = ?', [$id]); DB::transaction(fn() => ...); DB::connection('reporting')->...; DB::afterCommit(...)
```
```go
// bootstrap/app.go
laravel.Options{ Drivers: []db.Driver{postgres.Driver} } // go.laravel.com/db/postgres | db/mysql (mysql.Driver: MySQL+MariaDB) | db/sqlite (sqlite.Driver, pure Go)
users, err := db.Select[models.User](ctx, "select * from users where role in (?)", db.In(roles))
u, err := db.SelectOne[userSummary](r, "select id, name from users where id = ?", id) // *db.NotFoundError
res, err := db.Exec(ctx, "insert into users (name, email) values ?", db.Rows(users, "name", "email"))
for s, err := range db.Cursor[Subscriber](ctx, "select * from subscribers order by id") { ... }
err = db.Transaction(ctx, func(ctx context.Context) error { /* pass THIS ctx */ return nil })
order, err := db.TransactionValue(r, func(ctx context.Context) (models.Order, error) { ... })
err = db.TransactionWithAttempts(ctx, 3, fn)            // retries deadlock/lock timeout
err = db.AfterCommit(ctx, func(ctx context.Context) error { ... })
reporting := db.Connection(r, "reporting")              // context for a named connection
if db.From(ctx).Dialect() == db.Postgres { ... }        // db.Postgres, db.MySQL, db.MariaDB, db.SQLite
if db.IsUniqueViolation(err) { return web.Invalid("email", "taken") }  // db.FailureOf(err) == db.ForeignKeyViolation ...
```
**Files:** `.env` `DATABASE_URL=postgres://...|mysql://...|mariadb://...|sqlite:storage/database.sqlite`; named connections in `bootstrap/app.go` `configure(cfg *config.Config, env *config.Env)` → `cfg.Database.Connections = map[string]config.Connection{...}`; `DB_CONNECTION`, `DB_MAX_CONNECTIONS` (default 10), `DB_TIME_PRECISION` (default 6), `DB_READ_HOSTS`, `DB_WRITE_URL`, `DB_STICKY`.
**Gotchas:**
- One `DATABASE_URL`, not `DB_HOST/DB_PORT/DB_DATABASE/...` (PHP .env keys must be folded into a URL; percent-encode passwords). `mariadb://` scheme for MariaDB.
- Context is the connection AND the transaction: a write given `r` instead of the closure's `ctx` runs OUTSIDE the transaction. Nested `db.Transaction` = savepoint. Goroutines need `db.Concurrent(ctx)`; post-rollback writes need `db.Outside(ctx)`; queries inside a `db.Cursor` loop in a tx fail with `db.ErrCursorOpen`.
- `?` placeholders everywhere (Postgres renumbered to `$n`); raw `*db.DB` `ExecContext`/`QueryContext` use driver-native placeholders and `sql.ErrNoRows`.
- Every `time.Time` is written in UTC and read in UTC. Named `:bindings`: NOT FOUND.
- SQLite: foreign keys turned ON automatically; single writer.
- Query logging: `LOG_LEVEL=debug`; listener: `Options.QueryListener func(ctx context.Context, q db.ExecutedQuery)`.

## Query builder  (docs: queries.md)
```php
DB::table('posts')->join('users','users.id','=','posts.user_id')->whereIn('id',$ids)->where('title','like',"%$q%")->orderByDesc('votes')->lockForUpdate()->get();
DB::table('flights')->upsert($rows, ['departure','destination'], ['price']);
```
```go
type row struct { ID int64; Email string; Refunded *int64 }
rows, err := db.Table("orders as o").
	Join("users as u", "u.id", "=", "o.user_id").
	LeftJoin("refunds as r", "r.order_id", "=", "o.id").  // JoinOn/LeftJoinOn(table, func(q *db.Query) *db.Query), JoinSub, CrossJoin
	Select("o.id", "u.email", "r.amount as refunded").    // SelectRaw, SelectSub, Distinct
	WhereIn("o.id", ids).WhereLike("u.email", "%@laravel.com", false).
	OrderByDesc("o.id").Limit(10).Get[row](ctx)
votes, err := db.Table("posts").WhereEq("user_id", 42).Sum[int64](ctx, "votes")
n, err := db.Table("users").Count(ctx)   // CountDistinct, Exists, Avg/Min/Max[V], Value[V], Pluck[V], First[T], Find[T], Sole[T]
id, err := db.Table("posts").InsertGetID(r, db.Values{"title": t, "created_at": now, "updated_at": now})
_, err = db.Table("flights").Upsert(ctx, []db.Values{{...}}, []string{"departure", "destination"}, []string{"price"})
_, err = db.Table("page_views").UpsertSet(ctx, rows, []string{"path"}, db.Values{"views": db.Raw("page_views.views + ?", db.Excluded("views"))})
_, err = db.Table("users").WhereEq("id", 1).Update(ctx, db.Values{"votes": db.Raw("votes + ?", 1)})
bal, err := db.Table("accounts").WhereEq("id", id).LockForUpdate().Value[int64](ctx, "balance") // SharedLock, SkipLocked, NoWait
_, err = model.Upsert(ctx, products, []string{"sku"}, "name", "price")   // model variant, sets timestamps, no hooks
```
**Gotchas:**
- `Get[T]`, `Sum[V]` etc. are generic methods; the type is mandatory (`Get[Post](r)`).
- `Where(col, op, val)`: only `=`, `<>`/`!=`, `<`, `<=`, `>`, `>=`, `like`, `not like`; others fail at run time → `WhereRaw`.
- `like` is case-sensitive on Postgres; `WhereLike(col, pattern, caseSensitive bool)` normalizes, but does NOT escape `%`/`_` in the pattern (source: db/query.go:791). Escape user input yourself.
- `WhereIn` with an empty slice = no rows; `db.In([]T{})` in raw SQL = error.
- Update/Delete with joins/order/limit = error (use `WhereIn("id", subquery)`). Query-builder writes never set timestamps.
- `Truncate` fails on FK-referenced tables on Postgres/MySQL. `whereFullText` needs `table.FullText(...)`; no SQLite full-text. MySQL full-text can't see uncommitted (test) rows.
- `chunkById` = `ChunkByID[T](ctx, size, "id")` on `db.Query` (column arg) vs `ChunkByID(ctx, size)` on `model.Builder`.
- `ToSQL(ctx)` = `toSql()`. `dd()`/`dump()`: NOT FOUND. `whereAny/whereAll`: NOT FOUND (use `WhereGroup`).

## Migrations  (docs: migrations.md)
```php
return new class extends Migration { public function up() { Schema::create('posts', ...); } public function down() { Schema::drop('posts'); } };
```
```go
// database/migrations/2026_11_10_120000_create_posts_table.go
package migrations

import ("context"; "go.laravel.com/schema")

func createPostsTable(ctx context.Context) error {
	return schema.Create(ctx, "posts", func(table *schema.Blueprint) {
		table.ID()
		table.ForeignID("user_id").Constrained().CascadeOnDelete()
		table.String("title")
		table.Timestamps()
	})
}
// database/migrations/migrations.go
var All = []db.Migration{
	{Name: "2026_11_10_120000_create_posts_table", Run: createPostsTable},
	{Name: "2026_11_10_160000_index_posts_slug", Run: indexPostsSlug, NoTransaction: true},
}
// bootstrap/app.go: laravel.Options{ Migrations: migrations.All, Schema: schema.Dumps }
```
CLI: `laravel make:migration create_posts_table [--create=posts|--table=posts]`, `migrate [--force] [--database name] [--seed|--seeder x] [--schema-path f] [--schema-only]`, `migrate:fresh`, `migrate:status`, `schema:dump [--prune] [--database] [--path] [--without-migration-data]`; on servers `./app migrate --force`.
**Files:** `database/migrations/*.go` + `migrations.go` (`All`), `database/schema/<connection>-schema.sql` embedded by `database/schema/schema.go` (`//go:embed *`, `var Dumps embed.FS`).
**Gotchas:**
- FORWARD-ONLY: no `down`, no `migrate:rollback`/`reset`/`refresh`. Port `down()` bodies nowhere (or into a new forward migration when needed).
- A migration runs only if listed in `All`; identity = `Name` string (keep the PHP filename without `.php` to honor PHP history). Run order = name sort, not list order. Duplicate names refuse to run.
- Each migration + its `migrations` row run in one transaction (`ctx`); MySQL DDL auto-commits, so one table change per migration there. `NoTransaction: true` for `Online()` Postgres index builds; must be idempotent.
- `migrate:fresh` drops ALL tables (and Postgres types/functions/sequences), including ones no migration created.
- `migrate` holds a DB lock (Postgres advisory lock `0x6c61726176656c`) so concurrent deploys run each migration once.
- Squash: `schema:dump` needs `pg_dump`/`psql`, `mysqldump`/`mysql`, or `sqlite3` CLIs on the machine. A PHP `database/schema/*-schema.sql` is named per connection (`pgsql-schema.sql`, `mysql-schema.sql`); Go expects `default-schema.sql` (or `<DB_CONNECTION>-schema.sql`).

## Schema builder  (docs: schema.md)
```php
$table->id(); $table->foreignId('user_id')->constrained()->cascadeOnDelete(); $table->string('email')->unique(); $table->decimal('price', 8, 2)->default(0); $table->json('meta')->nullable(); $table->index(['a','b']);
```
```go
return schema.Create(ctx, "products", func(table *schema.Blueprint) {
	table.ID()
	table.ForeignID("user_id").Nullable().References("users").NullOnDelete() // modifiers BEFORE Constrained/References
	table.String("sku").Length(64).Unique()
	table.Decimal("price", 8, 2).Default(0)
	table.Enum("status", "draft", "published").Default("draft")
	table.JSON("meta").Nullable()
	table.Date("booked_on").Default(db.Raw("(current_date)"))
	table.Integer("total").StoredAs("price * quantity")
	table.Morphs("commentable")              // UUIDMorphs, ULIDMorphs, Nullable*Morphs
	table.Timestamps(); table.SoftDeletes(); table.RememberToken()
	table.Index("user_id", "created_at")     // Unique, Primary, FullText, SpatialIndex, VectorIndex → *Index (.Name, .Algorithm, .Language, .Online, .Lock)
	table.Check("products_price_check", "price >= 0")
})
err = schema.Alter(ctx, "users", func(t *schema.Blueprint) { t.String("name").Length(100).Nullable().Change(); t.RenameColumn("bio", "about"); t.DropColumn("legacy") })
err = schema.Rename(ctx, "a", "b"); err = schema.Drop(ctx, "t"); err = schema.DropIfExists(ctx, "t")
has, err := schema.HasColumn(ctx, "users", "email") // HasTable, HasColumns, HasIndex, HasUnique, HasView, Tables, Columns, Indexes, ForeignKeys, Types
err = schema.WithoutForeignKeyConstraints(ctx, func(ctx context.Context) error { ... })
```
Column methods: `ID`, `Increments/BigIncrements/MediumIncrements/SmallIncrements/TinyIncrements`, `Integer/BigInteger/MediumInteger/SmallInteger/TinyInteger`, `Float`, `Double`, `Decimal`, `Boolean`, `Char`, `String`, `TinyText/Text/MediumText/LongText`, `Enum`, `Set`, `JSON`, `JSONB`, `Date`, `Time`, `TimeTZ`, `DateTime`, `Timestamp`, `Year`, `Binary`, `UUID`, `ULID`, `ForeignID/ForeignUUID/ForeignULID`, `IPAddress`, `MACAddress`, `Geometry`, `Geography`, `Vector(name, dims)`. Modifiers: `Nullable`, `Default`, `UseCurrent`, `UseCurrentOnUpdate`, `StoredAs`, `VirtualAs`, `Unsigned`, `AutoIncrement`, `StartingValue`, `Length`, `Precision`, `Comment`, `Charset`, `Collation`, `After`/`First`, `Invisible`, `Instant`, `Lock(schema.LockNone|LockShared)`, `Primary/Unique/Index/FullText/SpatialIndex`, `Change`, `Using` (pg cast). FK actions: `CascadeOnDelete/Update`, `RestrictOnDelete/Update`, `NullOnDelete/Update`, `NoActionOnDelete/Update`, `Deferrable`. Drops: `DropColumn`, `DropTimestamps`, `DropSoftDeletes`, `DropRememberToken`, `DropMorphs`, `DropPrimary`, `DropUnique`, `DropIndex`, `DropFullText`, `DropSpatialIndex`, `DropVectorIndex`, `DropForeign`, `DropConstrainedForeignID`, `DropCheck`, `RenameIndex`.
Framework tables (pass as `Run` directly or call from a migration): `cache.CreateTables` (cache, cache_locks), `queue.CreateTables` (jobs, failed_jobs, job_batches, job_batch_jobs), `session.CreateTable` (sessions), `feature.CreateTable` (features), `workflow.CreateTables` (5 `workflow_*`).
**Gotchas:**
- Each `schema.*` call executes immediately and returns `error`: check each one.
- `String` = varchar(255) via `.Length(n)` (no `string('x', 64)` second arg). `Decimal(name, total, places)` has no defaults.
- `Timestamp`/`DateTime` = Postgres `timestamp(6) without time zone`, MySQL `datetime(6)`, SQLite `datetime` (source: db/schema_grammar.go:690). `timestampTz`/`timestampsTz`/`dateTimeTz`/`softDeletesTz`, `morphs` with custom index name, `foreignIdFor`, `uuid('id')->primary()` helper `uuid()` w/o name, `rememberToken` length param: NOT FOUND (`TimeTZ` exists only for time-of-day).
- Index name `{table}_{columns}_{kind}`, FK `{table}_{columns}_foreign` (same as PHP). Renaming a table keeps old index/FK names.
- SQLite alter/drop/FK changes rebuild the table automatically. Postgres `VirtualAs` needs PG 18+.
- `password_reset_tokens` table helper: NOT FOUND; reset tokens live in the cache (source: auth/passwords.go:94, key `password_reset:web:<id>`).

## Seeders  (docs: seeding.md)
```php
class DatabaseSeeder extends Seeder { public function run() { $this->call(UserSeeder::class); User::factory(10)->create(); } }
```
```go
// database/seeders/seeders.go
var All = []laravel.Seeder{
	{Name: "users", Run: users},
	{Name: "roles", Run: roles, WithoutEvents: true},
}
func users(ctx context.Context) error {
	if err := laravel.CallSeeder(ctx, "roles"); err != nil { return err } // runs at most once per db:seed
	_, err := factories.User.Has("posts", 5, factories.Post).CreateMany(ctx, 10)
	return err
}
// bootstrap/app.go: laravel.Options{ Seeders: seeders.All }
```
CLI: `laravel db:seed [name] [--database x] [--force]`, `migrate:fresh --seed | --seeder posts`.
**Gotchas:** the whole `db:seed` run is ONE transaction (a failure rolls back everything; MySQL DDL/TRUNCATE commits early). Seeders run in list order; package seeders first. Idempotent seeders: `model.FirstOrCreate`, `UpdateOrCreate`, `Upsert`, `InsertOrIgnore`. Model events fire unless `WithoutEvents` or `event.Muted(ctx)`; hooks always run. `search.Muted(ctx)` skips only search sync.

## Factories  (docs: factories.md)
```php
User::factory()->unverified()->has(Post::factory()->count(3))->create(['name' => 'Taylor']); Post::factory()->for($user)->make(); ->sequence(...); ->recycle($user); ->afterCreating(...)
```
```go
// database/factories/post.go
package factories

var Post = factory.New(func(fake *factory.Faker) models.Post {
	return models.Post{Title: fake.Sentence()}
}).For("user", User)                                       // parent created per post unless caller supplies one

func Published(fake *factory.Faker, p *models.Post) { p.PublishedAt = new(fake.Now().AddDate(0, 0, -1)) } // state
func Titled(t string) func(*factory.Faker, *models.Post) { return func(_ *factory.Faker, p *models.Post) { p.Title = t } }
var PublishedPost = Post.State(Published)
var Admin = User.AfterCreating(func(ctx context.Context, u *models.User) error { ... })

// in seeders (ctx + error):
u, err := factories.User.Create(ctx, func(u *models.User) { u.Name = "Taylor" })
us, err := factories.User.Has("posts", 3, factories.Post).CreateMany(ctx, 10)
err = factories.Comment.Recycle(users, posts).InsertMany(ctx, 10_000)   // batched, no hooks/events/AfterCreating
// in tests (no error, fails the test):
user := client.Create(factories.User.HasOne("profile", factories.Profile))
posts := client.CreateMany(3, factories.Post.For("user", user).Sequence(func(_ *factory.Faker, p *models.Post, i int) { ... }))
post := client.Create(factories.Post.HasWith("tags", 2, factories.Tag, func(i int) db.Values { return db.Values{"pinned": i == 0} }))
posts = client.CreateMany(5, factories.Post.Attach("tags", tags[0], tags[1]))  // AttachWith(rel, map[K]db.Values)
draft := client.Make(factories.Post)                                         // not inserted, no parents
```
Faker (`*factory.Faker`): `Name`, `FirstName`, `LastName`, `UserName`, `Email`, `Word`, `Words(n)`, `Slug`, `Sentence`, `Paragraph`, `Paragraphs(n)`, `Number(min,max)`, `Decimal(min,max,places)`, `Float`, `Boolean(pct)`, `Pick(...)`, `Past(d)`, `Future(d)`, `Between`, `PastDate`, `FutureDate`, `DateBetween`, `Company`, `StreetAddress`, `City`, `State`, `PostalCode`, `Country`, `CountryCode`, `PhoneNumber`, `URL`, `IPv4`, `IPv6`, `UUID`, `ULID`, `Alphanumeric(n)`, `Password()` (bcrypt of "password", hashed once), `Now()`, `Unique()`.
**Files:** `database/factories/<model>.go`, package `factories`, package-level `var`; states are plain funcs; nothing registered.
**Gotchas:**
- `new(expr)` (Go 1.26+) is used for pointer fields: `new(fake.Now())`.
- Relationship args are snake_case relationship names (`"user"`, `"posts"`); wrong name/kind panics. `For` with a zero-ID model panics.
- `count()` is the `CreateMany(count, ...)` arg, not a factory method. States/overrides are typed funcs, not arrays.
- Times in states must come from `fake.Now()/Past/Future` (follows test time travel), never `time.Now()`.
- Test faker seeded from the test name (repeatable); seeders share one faker per run; custom seed via `factory.WithFaker(ctx, &factory.Faker{Hasher: hash.From(ctx), Seed: 42})`.
- `Unique()` tracks only generated values, not DB rows. `fake()->safeEmail()`, `realText`, `randomElement` → `Email`, `Paragraph`, `Pick`. `trashed()` state: NOT FOUND. `AfterMaking(func(m *M))`: source only (factory/factory.go).

## Search (Scout)  (docs: search.md)
```php
use Searchable; public function toSearchableArray() {...} Post::search($q)->where('published', true)->paginate(15); Post::makeAllSearchable();
```
```go
type Post struct {
	ID        int64     `json:"id"`
	UserID    int64     `json:"user_id" search:"filterable"`
	Title     string    `json:"title" search:"text,weight=3"`  // database engine: prefix | fulltext variants
	Published bool      `json:"published" search:"filterable"`
	CreatedAt time.Time `json:"created_at" search:"filterable,sortable"`
}
func (Post) SearchIndexed(q *model.Builder[Post]) *model.Builder[Post] { return q.WhereEq("published", true) } // shouldBeSearchable
func (Post) SearchIndex() string { return "articles" }                                                    // searchableAs
// bootstrap/app.go: laravel.Options{ Searchable: []any{models.Post{}}, SearchEmbedder: services.Embedder{} }
posts, err := search.Query[models.Post](terms).WhereEq("published", true).With("user").Paginate(r, r.Page(15))
ids, err := search.Query[models.Post](terms).Keys(r)       // Get, First, Paginate, SimplePaginate, Raw; Semantic(), Hybrid(), MinSimilarity, Weights, Options
err = search.Sync(r, model.Query[models.Post]().WhereEq("user_id", u.ID)) // after bulk writes
muted := search.Muted(ctx)                                  // withoutSyncingToSearch
```
Env: `SEARCH_ENGINE` = `database` (default) | `meilisearch` | `typesense` | `turbopuffer` | `discard`; `SEARCH_QUEUE`, `SEARCH_PREFIX`, `MEILISEARCH_HOST/KEY`, `TYPESENSE_*`, `TURBOPUFFER_*`. CLI: `search:index`, `search:delete-index`, `search:import [--fresh]`, `search:flush`. Custom engine: implement `search.Engine`, register `app.SearchEngine("algolia", ...)` in `Options.Register`.
**Gotchas:** `toSearchableArray` NOT FOUND: only tagged fields are indexed (at least one `text`/`prefix`/`fulltext` string tag required; validated at boot). Filters/sorts only on PK or `filterable`/`sortable` fields; no OR across fields except via raw `Options`. `algolia` driver NOT FOUND (custom engine). Sync runs after commit; sync failures are reported, not returned (except explicit `search.Sync`). Turbopuffer can't sort with terms; Typesense PK is text.

## Testing (data, HTTP client, auth, time)  (docs: testing.md, factories.md)
```php
uses(RefreshDatabase::class); $this->actingAs($user)->getJson('/api/user')->assertOk()->assertJsonPath('data.0.name','Taylor'); $this->assertDatabaseHas('posts', [...]); $this->travel(25)->hours();
```
```go
// tests/feature/posts_test.go
package feature_test

func TestUsersCanDeleteTheirPosts(t *testing.T) {
	client := tests.New(t)                                   // app + RefreshDatabase (tests/tests.go)
	user := client.Create(factories.User)
	post := client.Create(factories.Post.For("user", user))

	client.ActingAs(&user).Delete(fmt.Sprintf("/posts/%d", post.ID)).AssertRedirect("/posts")
	client.AssertModelMissing(&post)
	client.AssertDatabaseHas("posts", db.Values{"title": "Hello"}) // AssertDatabaseMissing/Count/Empty, AssertModelExists, OnConnection("x")
	client.WithToken("tok").GetJSON("/api/user").AssertOK().
		AssertJSONPath("data.0.name", "Taylor").AssertJSONCount("data", 2).
		AssertJSON(map[string]any{"data": []any{map[string]any{"name": "Taylor"}}})
	client.PostJSON("/api/posts", map[string]any{"title": "x"}).AssertCreated()
	client.Post("/posts", url.Values{"title": {"Hello"}}).AssertRedirect("/posts").AssertOK().AssertSee("Post created!")
	client.Get("/users/1").AssertInertia("Users/Show").AssertProp("user.name", "Taylor").AssertPropMissing("user.password")
	client.Travel(25 * time.Hour)                            // TravelTo, Freeze, FreezeSecond, TravelBack, Now()
	posts, err := digest.PopularPosts(client.Context(), user) // call code directly inside the test tx
	body := client.GetJSON("/api/users").JSON[usersResponse]()
	client.Seed("posts")                                     // runs a seeder in the test tx
}
```
Client request methods: `Get`, `Post/Put/Patch(path, url.Values)`, `Delete`, `Head`, `GetJSON`, `PostJSON/PutJSON/PatchJSON(path, any)`, `DeleteJSON`, `PostBody/PutBody/PatchBody(path, contentType, []byte)`, `Upload(path, url.Values, webtest.File...)`, `Do(*http.Request)`; modifiers `WithHeader`, `WithToken`, `WithIP`, `WithCookie`, `WithSession`, `From` (Referer), `WithoutRedirects`, `ActingAs(&user)`, `NewBrowser`; URL helpers `Route`, `SignedRoute`, `TemporarySignedRoute`. JSON: `AssertJSON`, `AssertExactJSON`, `AssertSimilarJSON`, `AssertJSONPath`, `AssertJSONPathWhere`, `AssertJSONMissingPath`, `AssertJSONCount`, `AssertJSONFragment`, `AssertJSONMissing`, `AssertJSONStructure`, `AssertExactJSONStructure`, `AssertJSONMatches(func(j *webtest.JSON))` (`Has/HasAny/Missing/Equals/Where/Contains/Count/CountBetween/Scope/First/Each/Etc`). Auth: `AssertAuthenticated`, `AssertAuthenticatedAs(&u)`, `AssertGuest`. Validation: `AssertInvalid`, `AssertValid`, `AssertInvalidMessage`, `AssertRedirectBackWithErrors`, `AssertSessionHasInput`. Fakes: `eventtest.New(client)`, `mailtest.New`, `notificationtest.New`, `queuetest.New`, `httpclienttest.New`, `broadcasttest.New`, `processtest.New`, `slacktest.New`, `smstest.New`; options `laraveltest.FakeDisk("public")`, `laraveltest.Env(map[string]string{...})`, `laraveltest.SeedOnce("roles")`; commands `client.Command("posts:prune --days=30").AssertSuccessful()`.
**Files:** `tests/tests.go` (`func New(t testing.TB, with ...laraveltest.Option) *laraveltest.Client`), tests in `tests/feature/*_test.go`, package `feature_test`; optional `.env.testing`.
**Gotchas:**
- Pass `client.Context()`, never `t.Context()`/`context.Background()` (Laravel functions panic without an app in ctx).
- Assertions don't stop the test (they `t.Errorf` and return the response for chaining).
- `ActingAs` requests count as guest for `AssertAuthenticated` unless the handler logs in. The client follows redirects by default (unlike PHP); `AssertRedirect` still checks the first hop. CSRF passes via `Sec-Fetch-Site: same-origin`.
- IDs keep incrementing across tests (rollback doesn't reset sequences): never assert `id = 1`.
- `assertSoftDeleted`, `DatabaseMigrations`, `DatabaseTruncation`, `LazilyRefreshDatabase`, `DatabaseTransactions` trait variants, `assertDatabaseHas` with model class arg, `Carbon::setTestNow`: NOT FOUND (use `RefreshDatabase` + `Travel*`).
- Rows written by a test are invisible to other connections (e.g., a worker you start) and to MySQL full-text; use `SeedOnce` for committed rows.

# Part: Auth & I/O

## Authentication  (docs: authentication.md)

### User model + session guard (replaces `config/auth.php` guards/providers)
```php
class User extends Authenticatable { protected $hidden = ['password', 'remember_token']; }
// config/auth.php 'guards' => ['web' => ['driver' => 'session', 'provider' => 'users']]
```
```go
// models/user.go (skeleton)
type User struct {
	ID              int64      `json:"id"`
	Name            string     `json:"name"`
	Email           string     `json:"email"`
	EmailVerifiedAt *time.Time `json:"email_verified_at"`
	Password        string     `json:"-"`
	RememberToken   *string    `json:"-"`
	CreatedAt       time.Time  `json:"created_at"`
	UpdatedAt       time.Time  `json:"updated_at"`
}

func CurrentUser(ctx context.Context) *User { return auth.User[User](ctx) }

// bootstrap/app.go (skeleton already has this)
Middleware: func(m *laravel.Middleware, cfg *config.Config) {
	m.Web.Append(auth.Session[models.User]{})              // after StartSession (already in m.Web)
	// m.Web.Append(auth.Session[models.User]{Username: "username"}) // login by another column
},
```
- Fields are read **by name** via reflection: `ID`, `Password` (bcrypt hash), `RememberToken` (`string` or `*string`); verification also reads `Email` + `EmailVerifiedAt` (or a bool `EmailVerified`). Source: `auth/auth.go` package doc, `auth/users.go`.
- Migration: `table.String("password")`, `table.RememberToken()`, `table.Timestamp("email_verified_at").Nullable()`.
- `json:"-"` replaces `$hidden`. Keep it on every secret field.
- **One** `auth.Session` per app, for one user type. Multiple guards / admin guard: NOT FOUND. Docs: put roles on `User` and check them in abilities.

### Custom user provider (replaces `Auth::provider()` / custom `UserProvider`, global scopes on login)
```go
// models/users.go
type Users struct{ auth.ModelUsers[User] }

func (Users) Find(ctx context.Context, id string) (*User, error) {
	user, err := model.Query[User]().WhereNull("suspended_at").Find(ctx, id)
	return auth.Found(&user, err)
}
func (Users) FindForLogin(ctx context.Context, email string) (*User, error) { /* same with Where("email","=",email).First(ctx) */ }

// bootstrap/app.go Options
Users: []laravel.UserProvider{laravel.Users[models.User](models.Users{})},
```
- Interface `auth.Users[U]`: `Find(ctx, id string)`, `FindForLogin(ctx, login string)`, `UpdatePassword(ctx, user, hash string)`, `UpdateRememberToken(ctx, user, token string)`. Optional `auth.EmailVerifier[U]` (`MarkEmailAsVerified`). `Find`/`FindForLogin` must return `nil, nil` on no match; `auth.Found(&user, err)` maps `sql.ErrNoRows` → `nil, nil`.
- `Find` runs on **every request**; returning nil logs the user out (suspension takes effect next request).

### Login / attempt / remember / logout
```php
if (Auth::attempt($request->only('email','password'), $request->boolean('remember'))) { $request->session()->regenerate(); return redirect()->intended('dashboard'); }
Auth::login($user); Auth::logout(); $request->session()->invalidate();
```
```go
// handlers/sessions/sessions.go
if err := auth.Attempt(r, form.Email, form.Password, form.Remember); err != nil {
	return web.Fail(err) // wrong creds → validation error on "email" (422 JSON / back-with-errors)
}
return auth.RedirectIntendedRoute("dashboard") // or auth.RedirectIntended("/dashboard")

user, err := auth.Validate[models.User](r, email, password) // *User or nil, no login
err = auth.Login(r, &user, remember)                        // no password check (after register)
err = auth.Logout(r)                                        // clears session, new ID + CSRF, rotates remember token
```
- `Attempt` = `Validate` + `Login`; regenerates the session ID itself (no manual `regenerate()`), rehashes when `BCRYPT_ROUNDS` changed (`auth/guard.go` `validate`).
- Failure message: "These credentials do not match our records." on `email` (or the `Username` field). With two forms on one page use `r.ValidateIn[Login]("login")` (error bag).
- Remember me: encrypted cookie `remember_web`, 400 days. Value is JSON `{"id","token","fingerprint"}` (`auth/guard.go` `remembered`). PHP's `remember_web_<sha1>` cookie (`id|token|hash`) is NOT read: remembered users must log in again after cutover.
- Session keys: `_auth.web.id` (`session.UserIDKey`) + `_auth.web.fingerprint`; PHP's `login_web_<sha1>` is not read.
- Custom failure flow: `web.Invalid("email", "...")` returns a field error response.
- `auth.RedirectIntended*` reads session key `url.intended` (same key as PHP).
- Throttle the login route yourself (rate-limiting.md); no built-in login throttle.

### Current user (replaces `Auth::user()`, `$request->user()`, `auth()->id()`, `Auth::check()`)
```go
user := r.User[models.User]()           // in a handler; nil for guest, never nil behind Authenticate
user := models.CurrentUser(ctx)         // below handlers (= auth.User[models.User](ctx))
ok := auth.Check(r); id := auth.ID(r)   // id is string, "" for guest
ctx = auth.WithUser(ctx, &j.Author)     // jobs/commands: log a user into a ctx
```
- `r.User[T]()` / `auth.User[T]` return a **copy** (pointer to a copy); mutate via `model.Update`, not the struct.
- `auth.User` **panics** when ctx has no auth guard (queued job, command, scheduled task, or a route without `auth.Session`/`auth.Via`). `auth.ID` returns "" instead of panicking.
- Panics if `U` differs from the guard's type.

### Route protection (replaces `auth` / `guest` middleware)
```php
Route::middleware('auth')->group(...); Route::middleware('guest')->group(...);
```
```go
route.Middleware(auth.Authenticate{}).Group(func(route *routing.Router) { ... })
route.Middleware(auth.RedirectIfAuthenticated{}).Group(func(route *routing.Router) { ... })
```
- Guest + HTML: redirect to route named `login` (stores `url.intended` on GET). JSON request or no `login` route: 401. Handlers/forms may `return web.Fail(auth.ErrUnauthenticated)` or use `auth.Authenticated(r)` in a form's `Authorize`.
- `RedirectIfAuthenticated` → route `dashboard`, else `home`, else `/` (PHP's `RouteServiceProvider::HOME`/`redirectUsersTo` has no equivalent).
- Route names the framework looks up: `login`, `dashboard`/`home`, `password.reset` (needs `{token}`), `verification.notice`, `verification.verify` (needs `{id}`,`{hash}`). Missing params on these routes = app refuses to start.

### Password change / logout other devices
```php
Auth::logoutOtherDevices($password); $user->update(['password' => Hash::make($new)]);
```
```go
rule.Field(&f.CurrentPassword, rule.Required, auth.CurrentPassword) // replaces 'current_password' rule
if err := auth.UpdatePassword(r, form.Password); err != nil { return web.Fail(err) } // hashes + stores
```
- Any stored-hash change (even from a command) logs out every other session and remember cookie (fingerprint check per request). PHP needs `AuthenticateSession` for this; here it's always on.

### API tokens / request guards (replaces Sanctum, `auth:sanctum`, `Auth::viaRequest`)
```php
Route::middleware('auth:sanctum')->get('/me', fn (Request $r) => $r->user());
```
```go
// handlers/apitokens/apitokens.go
func User(r *web.Request) (*models.User, error) {
	token := r.BearerToken()
	if token == "" { return nil, nil }
	sum := sha256.Sum256([]byte(token))
	user, err := model.Query[models.User]().Where("api_token", "=", hex.EncodeToString(sum[:])).First(r)
	return auth.Found(&user, err)
}
// routes/api.go
route.Middleware(auth.Via(apitokens.User)).Get("/me", users.Me)
```
- No Sanctum: no `personal_access_tokens` table, no `createToken`, no abilities/`tokenCan`, no SPA cookie auth: **NOT FOUND in docs**. Port recipe for Sanctum tokens: keep the PHP table, write a guard that splits the bearer `"{id}|{plaintext}"`, looks up the row by `id`, and compares `hex(sha256(plaintext))` to the `token` column (Sanctum's storage format), then loads `tokenable_id`. Token minting: write it yourself (`crypto/rand` + sha256).
- Guard returns `nil, nil` → 401 (`ErrUnauthenticated`); a non-nil error → `web.Fail(err)` (500 unless it carries a status).
- `auth.Via` routes have no session: `Attempt`/`Login`/`Logout`/`UpdatePassword` return errors there. `ActingAs` in tests skips the guard.

### Password confirmation (`password.confirm` middleware, `RequirePassword`)
- **NOT FOUND in docs** (no middleware, no `password.confirmed_at`). Port: a form with `auth.CurrentPassword`, store a timestamp with `r.Session().Put(...)`, and a small middleware of your own that checks it.

**Files:** `models/user.go`, `models/users.go` (optional provider), `bootstrap/app.go` (`auth.Session`, `Users`), `routes/web.go`, `handlers/sessions/`, `handlers/registrations/`, `handlers/apitokens/`.
**Gotchas:** every auth function takes `r`/ctx (no facade); errors returned, pass to `web.Fail`; generics name the user type (`auth.Validate[models.User]`, `r.User[models.User]()`); `transform:"lowercase"` on email fields because PG/SQLite compare case-sensitively; tests: `client.ActingAs(&user)`, `AssertAuthenticated`, `AssertAuthenticatedAs(&user)`, `AssertGuest`, `AssertCookiePresent("remember_web")` (ActingAs requests count as guest in these assertions).

## Authorization  (docs: authorization.md)

### Gates & policies → ability functions
```php
Gate::define('update-post', fn (User $u, Post $p) => $u->id === $p->user_id);
class PostPolicy { public function update(User $u, Post $p): bool|Response { ... } }
```
```go
// policies/post.go
func UpdatePost(post *models.Post) auth.Ability[models.User] {
	return func(user *models.User) error { return auth.Allow(user.ID == post.UserID) }
}
func CreatePost() auth.Ability[models.User] { ... }            // no-record ability
func DeletePost(ctx context.Context, post *models.Post) auth.Ability[models.User] { ... } // needs DB
```
- No registration, no `Gate::define`, no policy auto-discovery: import `policies` and call the function. Name convention `ViewAnyPost`, `ViewPost`, `CreatePost`, `UpdatePost`, `DeletePost`, `RestorePost`, `ForceDeletePost`.
- Skeleton skill alternatively puts abilities in `models/<model>.go` below the struct; either works.

### Responses (`Response::deny`, `denyAsNotFound`, `denyWithStatus`)
```go
return auth.Deny("You do not own this post.") // 403 + message
return auth.DenyAsNotFound()                   // 404
return auth.DenyWithStatus(401)                // status + standard text
return auth.Allow(cond)                        // nil or 403 "This action is unauthorized."
```
- Denials are `*auth.Denial{Status, Message}`. Any other non-nil error from an ability = failure → 500 (not a denial).

### Guests (`?User $user` in policy)
```go
func ViewPost(post *models.Post) auth.GuestAbility[models.User] {
	return func(user *models.User) error { return auth.Allow(post.Published || user != nil && user.ID == post.UserID) }
}
```
- Plain `auth.Ability` denies guests (403) without running.

### `before` hooks → wrapper functions
```php
public function before(User $user): ?bool { return $user->isAdmin() ? true : null; }
```
```go
func orAdmin(ability auth.Ability[models.User]) auth.Ability[models.User] {
	return func(user *models.User) error { if user.IsAdmin { return nil }; return ability(user) }
}
func UpdatePost(post *models.Post) auth.Ability[models.User] { return orAdmin(func(user *models.User) error { ... }) }
```
- `Gate::before` global hook: NOT FOUND. Wrap each ability explicitly; `Gate::after`: NOT FOUND.

### Checking
```php
$this->authorize('update', $post); Gate::allows('update', $post); $user->can('update', $post); Gate::forUser($u)->allows(...)
```
```go
if err := auth.Authorize(r, policies.UpdatePost(&post)); err != nil { return web.Fail(err) }
canDelete, err := auth.Can(r, policies.DeletePost(&post))        // err only for failures, never denials
err = auth.AuthorizeFor(&otherUser, policies.UpdatePost(&post))   // Gate::forUser
ok, err := auth.Allows(&team, policies.CreateProject())           // non-user subject
err = policies.UpdatePost(post)(author)                           // direct call (jobs/commands)
```
- FormRequest `authorize()` → form type method `func (UpdatePost) Authorize(r *web.Request) error { ...; return auth.Authorize(r, ...) }`; `r.Validate` calls it before validating.
- `@can` in Blade → views `{{if can (updatePost .Post)}}` / `cannot`; register policy funcs in `ViewFuncs` (bootstrap/app.go).
- Inertia `can` props: compute with `auth.Can` per ability, or in `share` (`"auth.permissions.post.create": ...`).
- `can:` route middleware (`->can('update','post')`): NOT FOUND in docs; authorize in the handler or form.

**Files:** `policies/<model>.go`, `policies/admin.go`, form types, `bootstrap/app.go` (`ViewFuncs`, `share`).
**Gotchas:** compile-time checked (wrong record type won't build); `auth.Authorize`/`auth.Can` panic if ctx has no guard; `auth.Can` returns `(bool, error)`; tests: `AssertForbidden().AssertJSONPath("message", "...")`, or unit-call `policies.UpdatePost(&post)(&user)`.

## Password reset  (docs: passwords.md)
```php
Password::sendResetLink($request->only('email')); Password::reset($creds, fn ($user, $pw) => ...);
```
```go
// routes/web.go, inside RedirectIfAuthenticated group
route.Get("/reset-password/{token}", passwords.ShowResetPassword).Name("password.reset")

err := auth.SendResetLink[models.User](r, form.Email)                         // nil even when no user
user, err := auth.ResetPassword[models.User](r, form.Email, form.Token, form.Password) // does NOT log in
user, err := auth.ValidateResetToken[models.User](r, email, token)             // peek, nil if bad
err := auth.SendResetLinkWith(r, form.Email, func(ctx context.Context, user *models.User, link string) error {
	return mail.To(user).Queue(ctx, mails.ResetPassword{Name: user.Name, Link: link})
})
```
- `User` needs `func (u User) MailAddress() mail.Address`. Email is **queued** (worker must run); mailable `auth.ResetPasswordEmail{URL}`, view `auth::reset-password` (publish: `laravel vendor:publish auth reset-password` → `resources/views/vendor/auth/reset-password.html`, vars `.URL`, `.Minutes`).
- Token storage: **default cache store**, not a table (see Parity notes). Use a shared store (`database`/`redis`) on multi-server.
- Link: `/reset-password/{token}?email=...`. Token single-use, 60 min; resend throttle 60 s (silently skips). Bad token → validation error on `email`: "This password reset token is invalid." Reset logs out all devices.
- No `Password::broker('admins')`, no status constants (`Password::RESET_LINK_SENT`), no `Password::defaults()` (password rules go on form structs; add `hash.Password`).

**Files:** `handlers/passwords/`, `routes/web.go`, `models/user.go` (`MailAddress`).
**Gotchas:** keep the status message identical whether or not the user exists; test via `mailtest.New(client)` + `emails.Queued[auth.ResetPasswordEmail]()`.

## Email verification  (docs: verification.md)
```php
class User implements MustVerifyEmail; Route::middleware('verified'); $request->fulfill(); $user->sendEmailVerificationNotification();
```
```go
route.Middleware(auth.Authenticate{}).Group(func(route *routing.Router) {
	route.Get("/email/verify", verification.Notice).Name("verification.notice")
	route.Post("/email/verification-notification", verification.Resend).
		Middleware(middleware.ThrottlePerMinute(6).WithBucket("verification-resend"))
	route.Get("/email/verify/{id}/{hash}", verification.Verify).Name("verification.verify").
		Middleware(middleware.ThrottlePerMinute(6).WithBucket("verification-verify"))
})
err := auth.SendVerificationLink(r, &user)        // queues auth.VerificationEmail; no-op if verified
_, err := auth.VerifyEmail[models.User](r)       // checks signature/expiry/id/hash, sets email_verified_at
link, err := auth.VerificationLink(r, user)      // raw signed link
route.Middleware(auth.Authenticate{}, auth.RequireVerifiedEmail{}).Group(...) // 'verified'
```
- Signed link: `urls.TemporarySignedRoute`, 60 min, `{hash}` = hex sha1(email) (same as PHP). Signature is HMAC-SHA256 of the URL with the app key in `?signature=`, `?expires=` (`urls/signed.go`).
- Errors: expired/tampered → 403 wrapping `urls.ErrExpired` / `urls.ErrInvalidSignature` ("This link has expired." / "Invalid signature."); wrong user/address → `auth.ErrInvalidVerificationLink` (403 "This verification link is invalid."). Guest → login, then back via intended URL.
- `RequireVerifiedEmail`: HTML → redirect `verification.notice` (saves intended); JSON or no notice route → 403 "Your email address is not verified."
- No `MustVerifyEmail` interface and no `Registered` event listener: call `SendVerificationLink` in the sign-up handler. On email change: `model.Update(r, user, db.Values{"email": ..., "email_verified_at": nil})` then resend.
- Customize: `laravel vendor:publish auth verify-email` (`.URL`, `.Minutes`) or `auth.SendVerificationLinkWith(r, user, func(ctx, user *models.User, link string) error {...})`.

**Files:** `handlers/verification/`, `routes/web.go`.
**Gotchas:** test factory state `factories.Unverified`; read `sent[0].Mailable.URL` and `client.ActingAs(&user).Get(link.RequestURI())`.

## Social login  (docs: social-login.md)
```php
return Socialite::driver('github')->redirect(); $u = Socialite::driver('github')->user();
```
```go
// handlers/sociallogin/sociallogin.go
func Redirect(r *web.Request) *web.Response {
	return social.Redirect(r, social.Provider(r.PathValue("provider")))
}
func Callback(r *web.Request) *web.Response {
	profile, err := social.User(r, social.Provider(r.PathValue("provider")))
	if errors.Is(err, social.ErrDenied) { return web.Redirect("/login") }
	if err != nil { return web.Fail(err) }
	// find by profile.Provider + profile.ID, else link by profile.VerifiedEmail(), then:
	if err := auth.Login(r, user, true); err != nil { return web.Fail(err) }
	return auth.RedirectIntended("/dashboard")
}
// scopes / params (Socialite ->scopes([...])->with([...]))
return social.RedirectWith(r, social.GitHub, social.Options{Scopes: []string{"repo"}, Params: url.Values{"prompt": {"select_account"}}})
```
- Package `go.laravel.com/auth/social`. Built-in `social.Google`, `social.GitHub`, `social.Microsoft`. Env `GOOGLE_CLIENT_ID/SECRET`, `GITHUB_*`, `MICROSOFT_*`, optional `*_REDIRECT_URI`, `GITHUB_URL` (GHE), `MICROSOFT_TENANT`. Default callback `/auth/{provider}/callback`.
- Extra providers (Socialite Providers): `app.SocialProvider("gitlab", social.OAuth2{AuthorizeURL, TokenURL, Scopes, ClientID, ClientSecret, User: social.UserInfo(url)})` in `Options.Register`; custom `User func(ctx context.Context, token social.Token) (*social.Profile, error)`.
- `*social.Profile`: `Provider`, `ID`, `Name`, `Nickname`, `Email`, `EmailVerified`, `Avatar`, `Token` (`social.Token{Access, Refresh, ExpiresAt, Scopes}`), `Raw map[string]any`; method `VerifiedEmail()`.
- Errors: `social.ErrDenied` (403), `social.ErrInvalidState` (403), `*social.ProviderError` (502). Unknown/unconfigured provider → 404. State + PKCE always on (no `->stateless()`).
- Store tokens as `*crypt.Encrypted[social.Token]` with `db:"github_token"` tag on a `text` column.
- Schema: `password` nullable (`*string` field), `provider` (`*social.Provider`), `provider_id`, unique (`provider`,`provider_id`).
- Twitter/OAuth1: NOT FOUND.

**Files:** `handlers/sociallogin/`, `routes/web.go` (in `RedirectIfAuthenticated` group), `bootstrap/app.go` (`Register`).
**Gotchas:** link existing accounts only by `VerifiedEmail()`; tests: `client.FakeSocial(social.Google, &social.Profile{...})`, `client.FakeSocialDenied(social.Microsoft)`; fake `Raw` is nil.

## Hashing  (docs: hashing.md)
```php
Hash::make($pw); Hash::check($pw, $hash); Hash::needsRehash($hash);
```
```go
hashed, err := hash.Make(r, form.Password)   // ctx first; err = hash.ErrTooLong (>72 bytes, 422)
ok := hash.Check(form.Password, user.Password) // no ctx, bool, false for unreadable hash
if hash.NeedsRehash(r, user.Password) { ... }
rule.Field(&f.Password, rule.Required, rule.Min(8), hash.Password, rule.Confirmed) // 72-byte rule
```
- bcrypt only; `BCRYPT_ROUNDS` (default 12; tests use 4 via `laraveltest.New`). `hash.From(ctx)` returns a `hash.Hasher{Rounds}`; consts `hash.MaxBytes` (72), `hash.MinRounds`, `hash.MaxRounds`.
- Argon2/argon2id (`Hash::driver('argon')`): NOT FOUND; `hash.Check` returns false for `$argon2id$` hashes (`hash/hash.go` `isBcrypt`).
- `Make` refuses >72 bytes (PHP silently truncates); add `hash.Password` to password rules.

**Files:** handlers/seeders that create users.
**Gotchas:** `auth.Attempt` already checks + rehashes; use it rather than `hash.Check` for logins (constant-time on unknown users).

## Encryption  (docs: encryption.md)
```php
Crypt::encryptString($v); Crypt::decryptString($p); Crypt::encrypt($arr); protected $casts = ['token' => 'encrypted'];
```
```go
payload, err := crypt.EncryptString(r, token)
token, err := crypt.DecryptString(r, payload)                 // ErrInvalidPayload / ErrInvalidMAC / ErrDecrypt / ErrMissingKey
payload, err := crypt.Encrypt(r, profile.Token)               // JSON-encodes any value
tok, err := crypt.Decrypt[social.Token](r, payload)
e, err := crypt.New(key, crypt.AES256CBC, previousKeys...)   // standalone Encrypter
// model cast:
GitHubToken *crypt.Encrypted[string] `json:"-" db:"github_token"` // .Value; crypt.NewEncrypted(v); .UsesPreviousKey()
```
- `APP_KEY=base64:...` (same format as PHP), `APP_CIPHER` (`AES-256-CBC` default, `AES-128-CBC`, `AES-128-GCM`, `AES-256-GCM`), `APP_PREVIOUS_KEYS` comma-separated (same as PHP). `laravel key:generate [--force]`.
- `crypt.Encrypted[T]` refuses JSON encoding (forces `json:"-"`), prints redacted; non-string `T` stored as encrypted JSON. Needs a `text` column. `Where` on encrypted columns never matches (only `WhereNull`/`WhereNotNull`).
- Re-encrypt after rotation: re-assign `user.GitHubToken.Value` in `model.Update` for rows where `UsesPreviousKey()`.

**Files:** `.env` (`APP_KEY`), models with `crypt.Encrypted` fields.
**Gotchas:** see Parity notes: `encryptString` payloads are interchangeable; PHP `encrypt()` (serialize) payloads decrypt to PHP-serialized text, not JSON.

## Cache  (docs: cache.md)
```php
Cache::remember('k', 600, fn () => ...); Cache::get('k'); Cache::put('k', $v, 600); Cache::forever('k', $v);
Cache::forget('k'); Cache::increment('k'); Cache::lock('x', 10)->get(fn () => ...); Cache::store('redis')->get('k');
```
```go
users, err := cache.Remember(r, "users:count", 10*time.Minute, func(ctx context.Context) (int, error) { return db.Table("users").Count(ctx) })
name, ok, err := cache.Get[string](r, "user:42:name")
err = cache.Put(r, "user:42:name", "Taylor", 10*time.Minute)
added, err := cache.Add(r, key, true, 10*time.Minute)
n, err := cache.IncrementOrAdd(r, "hits:"+r.IP(), 1, time.Minute)
n, ok, err := cache.Increment(r, "credits", -1)                 // decrement = negative
v, ok, err := cache.Pull[string](r, key); m, err := cache.Many[string](r, k1, k2)
err = cache.PutMany(r, map[string]any{...}, ttl); touched, err := cache.Touch(r, key, ttl)
err = cache.Forget(r, key); err = cache.Flush(r)
v, err := cache.Flexible(r, key, 5*time.Minute, 10*time.Minute, fn) // Cache::flexible
memo := cache.Memo(r)                                            // Cache::memo()
reports := cache.Named(r, "database")                            // Cache::store('database'); methods: reports.Remember[int](...)
acquired, err := cache.Lock(r, "reports", 10*time.Second).Run(r, func(ctx context.Context) error { ... })
err = cache.Lock(r, "reports", 10*time.Second).BlockRun(r, 5*time.Second, fn) // *cache.LockTimeoutError → 423
_, err = cache.RestoreLock(ctx, "processing", owner).Release(ctx)          // Cache::restoreLock
```
- Stores (`CACHE_STORE`): `memory` (default when unset), `database` (skeleton default), `redis`, `failover` (`CACHE_FAILOVER_STORES`, default `database,memory`), `discard`. Custom: implement `cache.Store`, register `app.CacheStore("memcached", ...)`.
- Database store: migration `cache.CreateTables(ctx)` creates `cache` + `cache_locks`; env `DB_CACHE_TABLE`, `DB_CACHE_LOCK_TABLE`, `DB_CACHE_CONNECTION`, `DB_CACHE_LOCK_CONNECTION`. Auto-prunes ~hourly; `laravel cache:prune [store]`. Writes join an open DB transaction on the same connection.
- Redis store: `cache` connection (DB 1 via `REDIS_CACHE_DB`), locks on `default`; `REDIS_CACHE_CONNECTION`, `REDIS_CACHE_LOCK_CONNECTION`.
- Lock methods: `Owner`, `Acquire`, `Block`, `Run`, `BlockRun`, `Refresh`, `RefreshFor`, `IsLocked`, `IsOwned`, `Release`, `ForceRelease`.
- `laravel cache:clear [store]` (can't clear another process's `memory` store).

**Files:** `database/migrations/*_create_cache_table.go` (skeleton), handlers/jobs.
**Gotchas:**
- **No `forever`**: `Put`/`PutMany` with ttl `<= 0` **delete** the key (`cache/cache.go`). Use a long TTL. `Cache::rememberForever` → `Remember` with a long TTL.
- **Tags: NOT FOUND.** Replace with key prefixes + explicit `Forget`, or a version key in the cache key.
- `Remember` caches whatever `fn` returns, including a nil pointer/zero value (stored as JSON `null`, read back as a hit). PHP's `remember` effectively re-runs on `null`. To skip caching misses, `Get` then `Put` only on success. `fn` error → returned, nothing cached.
- `Get` on a value of the wrong type → error; `Remember`/`Flexible` treat it as a miss and recompute.
- Generic type in brackets is required on `Get`/`Pull`/`Many` (`cache.Get[string]`); methods on `*cache.Cache` are generic too (`reports.Remember[int](...)`).
- `Flush` ignores `CACHE_PREFIX` (empties the whole table / Redis DB).
- Lock ttl must be > 0 (panics). No stampede protection in `Remember`.
- Tests: memory store, empty per test; `client.Travel(2*time.Hour)` to expire.

## Redis  (docs: redis.md)
```php
Redis::incr('k'); Redis::connection('reports')->hset(...); Redis::pipeline(fn ($p) => ...); Redis::publish('ch', $msg);
```
```go
views, err := redis.Default(r).Incr(r, key).Result()
name, err := redis.Default(r).Get(r, "user:42:name").Result() // errors.Is(err, redis.Nil) on missing
reports := redis.Connection(r, "reports")                    // panics on unknown name
_, err = redis.Default(ctx).Pipelined(ctx, func(pipe redis.Pipeliner) error { ...; return nil })
_, err = redis.Default(r).TxPipelined(r, func(tx redis.Pipeliner) error { ... })   // MULTI/EXEC
n, err := redis.NewScript(lua).Run(r, redis.Default(r), keys, args...).Int64()
sub := redis.Default(ctx).Subscribe(ctx, "orders"); defer sub.Close(); for msg := range sub.Channel() {...}
info, err := redis.Default(r).Do(r, "CLIENT", "INFO").Text()
redis.From(ctx).Add("team:"+slug, config.RedisConnection{URL: url}); redis.From(ctx).Remove("team:"+slug)
```
- Client is go-redis (methods mirror Redis commands, each takes ctx, `.Result()`/`.Err()`/`.Bytes()`/`.Int()`/`.Val()`). Types re-exported: `redis.Nil`, `redis.Pipeliner`, `*redis.IntCmd`.
- Config: `cfg.Redis.Connections["name"] = config.RedisConnection{URL, DB}` or `{Cluster: []string{...}}` in `configure`. Env `REDIS_URL` (`redis://`, `rediss://`, `unix://`), `REDIS_DB` (0), `REDIS_CACHE_DB` (1). Timeouts via URL query (`?read_timeout=10s`, `pool_size=20`).
- No key prefix (PHP's `REDIS_PREFIX`/`database.redis.options.prefix`): NOT FOUND; keys are raw. Values are strings: JSON-encode yourself.
- Writes are retried up to 3 times on dropped connections (INCR may double-apply).

**Files:** `bootstrap/app.go` (`configure`), console commands for subscribers.
**Gotchas:** don't store/close clients; `Subscribe` belongs in a console command (`ctx` ends on Ctrl+C); cluster: DB 0 only, hash tags for multi-key.

## Feature flags  (docs: feature-flags.md)
```php
Feature::define('new-api', fn (User $u) => ...); Feature::active('new-api'); Feature::for($team)->active(...); Feature::activate(...);
```
```go
// features/features.go
var NewAPI = feature.Define("new_api", func(ctx context.Context, user *models.User) (bool, error) {
	return user.IsStaff || lottery.Odds(1, 100).Draw(ctx), nil
})
var All = []feature.Definition{NewAPI}           // bootstrap/app.go: Features: features.All
// models/user.go
func (u *User) FeatureScope() string { return feature.KeyOf("User", u.ID) }
// check
active, err := feature.For(user).Active(r, features.NewAPI)
color, err := feature.For(user).Value(r, features.PurchaseButton) // rich value, zero = inactive
err = feature.For(user).Activate(r, f); ActivateWith(r, f, v); Deactivate(r, f); Forget(r, f)
active, err := feature.Active(r, features.MaintenanceBanner)      // feature.Global scope
err = feature.ForEveryone().Activate(r, features.NewAPI)          // Feature::activateForEveryone
route.Middleware(middleware.RequireFeature(features.NewAPI)).Get(...) // EnsureFeaturesAreActive
```
- Storage: `FEATURE_STORE` (`database` default, `memory`), `DB_FEATURE_TABLE` (`features`), `DB_FEATURE_CONNECTION`. Migration calls `feature.CreateTable(ctx)`. Custom: `feature.Store` + `app.FeatureStore(...)`.
- Guests: `.ForGuests()` on the definition; else inactive for nil. Before hooks: `.Before(func(ctx, user *models.User) (bool, bool))`. Eager load: `feature.Load(r, flag, teams...)`. By name: `feature.Find(r, name)`, `feature.For(&u).Set(r, def, value)`, `feature.Defined(r)`. Share: `feature.For(user).All(r)`, `feature.All(r)`. Views: `{{if feature "new_api"}}`. Purge: `laravel feature:purge [names] [--except x] [--except-defined]`.
- Class-based features, `Feature::when`, `Lottery` inside `define` work via the function body; `Feature::someAreActive`/`allAreActive`: NOT FOUND (check each).

**Files:** `features/features.go`, `models/*.go` (`FeatureScope`), `bootstrap/app.go` (`Features`), migration.
**Gotchas:** checking a feature not in `Options.Features` panics; inactive `RequireFeature` = **400** (Pennant middleware gives 400 too); type-safe scope (team feature for a user doesn't compile); tests: `feature.Fake(client.Context(), f, v)`, `feature.FakeUsing(...)`.

## File storage  (docs: filesystem.md)
```php
Storage::put('a.csv', $c); Storage::disk('s3')->get('a.csv'); Storage::url($p); Storage::temporaryUrl($p, now()->addMinutes(5)); $request->file('avatar')->store('avatars', 'public');
```
```go
err := storage.Put(r, "reports/monthly.csv", data)
contents, err := storage.Get(r, path)                          // >8 MiB → storage.ErrTooLarge; missing → fs.ErrNotExist
settings, err := storage.JSON[Settings](r, "settings.json")
err = storage.Use("s3").Put(r, path, data)                      // panics on unknown disk
link, err := storage.Use("public").URL(r, "avatars/1.png")
link, err := storage.TemporaryURL(r, "invoices/1.pdf", 5*time.Minute)
upload, err := storage.TemporaryUploadURL(r, path, 5*time.Minute) // .URL .Method .Header
f, err := storage.ReadStream(ctx, path); defer f.Close(); err = storage.WriteStream(ctx, path, reader)
path, err := form.Avatar.Store(r, storage.Use("public"), "avatars") // *web.Upload; StoreAs(r, disk, dir, name)
return web.DiskDownload(storage.From(r), path, "Invoice.pdf")      // Storage::download; web.DiskFile for inline
for p, err := range storage.Files(r, "reports") { ... }            // AllFiles, Directories, AllDirectories
```
- Disks: `local` (`storage/app/private`, default), `public` (`storage/app/public`, served at `/storage` automatically: **no `storage:link`**), `s3` (added when `AWS_BUCKET` set; `AWS_ENDPOINT`, `AWS_USE_PATH_STYLE_ENDPOINT`, `AWS_URL`, `AWS_PROFILE`, IAM role chain; no SDK). `FILESYSTEM_DISK` picks default.
- Custom disks in `configure`: `config.LocalDisk{Root, Mount, Public}`, `config.S3Disk{Bucket, Region, Endpoint, PathStyle, URL, Credentials: config.AWSCredentials{...}}`, `config.CloudDisk{...}`, `config.ReadThroughDisk{Primary, Fallback, Promotion}`. On-demand: `storage.From(ctx).Build(config.LocalDisk{...})`.
- Other: `Exists`, `Missing`, `Delete` (missing = ok), `Copy`, `Move`, `CopyToDisk`, `MoveToDisk`, `Size`, `LastModified`, `MimeType`, `storage.From(r).Metadata(r, p)`, `GetWithLimit`, `MakeDirectory`, `DirectoryExists`, `DeleteDirectory`.
- Visibility (`setVisibility`, `'public'` option), `Storage::append/prepend`, FTP/SFTP: NOT FOUND.

**Files:** `bootstrap/app.go` (`configure`), handlers.
**Gotchas:** paths starting with `/` or containing `..` → `fs.ErrInvalid`; missing file through `web.Fail` = 500 (map `fs.ErrNotExist` to `web.Abort(http.StatusNotFound)`); `*web.Upload` files are deleted after the response (don't pass to jobs); tests: `tests.New(t, laraveltest.FakeDisk("public"))`, `client.Disk("public").AssertExists/AssertMissing/AssertContents`.

## HTTP client  (docs: http-client.md)
```php
Http::withToken($t)->retry(3, 100)->timeout(3)->get($url)->throw()->json();
Http::fake(['github.com/*' => Http::response([...], 200)]); Http::assertSent(fn ($req) => ...);
```
```go
res, err := httpclient.Get(r, url)                            // err only for transport failures; 4xx/5xx are not errors
user, err := res.JSON[GitHubUser]()                            // res.Text(), res.Status, res.Header, res.Body
user, err := httpclient.Token(tok).GetJSON[GitHubUser](r, url) // 2xx or *StatusError, decoded
res, err = httpclient.JSON(payload).Retry(3, 100*time.Millisecond).Timeout(3*time.Second).EnsureSuccessful().Post(r, url)
res, err = httpclient.Form(vals).Post(r, url)                 // asForm
res, err = httpclient.Attach("report", httpclient.AttachFile("storage/app/q3.pdf")).Post(r, url)
res, err = httpclient.URLParameters("owner", "laravel").Get(r, "https://api.github.com/repos/{owner}")
stream, err := httpclient.Stream(r, http.MethodGet, url); defer stream.Body.Close() // *http.Response
// tests
fake := httpclienttest.New(client).Respond("api.github.com/*", httpclienttest.JSON(map[string]string{"login": "x"})).PreventStrayRequests()
fake.AssertSent(func(req *httpclienttest.Request) bool { return req.Method == http.MethodPost && req.Data()["name"] == "Taylor" })
```
- Builders (each returns a new `*httpclient.Client`): `BaseURL`, `Token`, `BasicAuth`, `Header`, `Headers`, `Accept`, `AcceptJSON`, `JSON`, `Form`, `Body`, `BodyFile`, `Attach`, `QueryParam`, `Query`, `URLParameters`, `Timeout`, `ConnectTimeout`, `TotalTimeout`, `Retry(n, waits...)`, `RetryWhen(func(err error, attempt int) bool)`, `EnsureSuccessful`, `UserAgent`, `BeforeSending`, `AfterResponse`, `Transport`, `CheckRedirect`. Verbs: `Get`, `Post`, `Put`, `Patch`, `Delete`, `Head`, `Send(ctx, method, url)`, `*JSON[T]` variants, `Stream`. SSE: `httpclient.Events(body)`.
- Defaults: 30 s timeout, 10 s connect, 10 redirects, UA `Laravel-Go/<version>`. App-wide: `Options.HTTP: func(client *httpclient.Client) *httpclient.Client`.
- Errors: `*httpclient.ConnectionError` (`.Timeout()`), `*httpclient.StatusError` (`.Response`), `*httpclient.DecodeError`, `httpclient.ErrNotFaked`.
- Reusable API clients (Http macros / `Http::github()`): build once in `services.New` from `httpclient.BaseURL(...)`, never `httpclient.New` (escapes fakes).
- Concurrency (`Http::pool`): `task.Run` / `task.Map`.
- Fake answers: `httpclienttest.Status`, `Text`, `JSON`, `.WithStatus`, `.WithHeader`, `.WithBody`, `FailedConnection()`, `NewSequence(...).WhenEmpty(...)`, `AnswerFunc(func(req *httpclienttest.Request) httpclienttest.Answer)`. Assertions: `AssertSent`, `AssertNotSent`, `AssertSentCount`, `AssertNothingSent`, `Sent()`, `Recorded()`, `AllowStrayRequests(patterns...)`.

**Files:** `services/services.go`, `bootstrap/app.go` (`HTTP`), handlers/jobs.
**Gotchas:** PHP `retry()` throws on final failure by default; Go `Retry` returns the last error and also treats non-2xx as retryable failures; one fake per test client (second `httpclienttest.New` fails the test), unmatched requests get empty 200 unless `PreventStrayRequests`; JSON decodes with `encoding/json/v2` (exact, case-sensitive field names: add `json` tags); SDKs with their own `http.Client` aren't faked.

# Part: Async & messaging

## Queues: config & drivers  (docs: queues.md)
```php
// .env QUEUE_CONNECTION=redis ; config/queue.php 'connections' => [...]
```
```go
// .env: QUEUE_CONNECTION=database|redis|sqs|cloud|sync|discard
//   default: database, or sync when DATABASE_URL is unset; tests always use sync
// bootstrap/app.go (Options.Configure)
func configure(cfg *config.Config, env *config.Env) {
	cfg.Queue.Connections["reports"] = config.QueueConnection{
		Driver: "database", Connection: "reporting", Table: "report_jobs", Queue: "reports",
	}
	redisQueue := cfg.Queue.Connections["redis"]
	redisQueue.BlockFor = 5 * time.Second // blocking pop instead of --sleep polling
	cfg.Queue.Connections["redis"] = redisQueue
	cfg.Queue.Failed.Discard = true // don't store failed jobs
}
```
```php
php artisan queue:table / queue:failed-table / queue:batches-table
```
```go
// database/migrations/0001_01_01_000002_create_jobs_table.go (already in skeleton)
func createJobsTable(ctx context.Context) error { return queue.CreateTables(ctx) } // "go.laravel.com/queue"
// creates jobs, failed_jobs, job_batches, job_batch_jobs
```
- **Files:** `bootstrap/app.go` (`configure`), `database/migrations/0001_01_01_000002_create_jobs_table.go` + entry in `database/migrations/migrations.go` (`migrations.All`).
- **Env:** `QUEUE_CONNECTION`; `DB_QUEUE_CONNECTION`, `DB_QUEUE_TABLE`, `DB_QUEUE`; `REDIS_QUEUE_CONNECTION`, `REDIS_QUEUE`; `DB_QUEUE_FAILED_CONNECTION`, `DB_QUEUE_FAILED_TABLE`; SQS: `AWS_DEFAULT_REGION`, `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`/`AWS_SESSION_TOKEN`, `SQS_PREFIX`, `SQS_SUFFIX`, `SQS_QUEUE`, `AWS_ENDPOINT_URL_SQS`, `SQS_OVERFLOW_ENABLED`, `SQS_OVERFLOW_STORE`; Cloud: `CLOUD_QUEUE_OVERFLOW_ENABLED`, `CLOUD_QUEUE_OVERFLOW_STORE`.
- **Gotchas:**
  - Driver list is exactly `database`, `redis`, `sqs`, `cloud`, `sync`, `discard` (source: `queues.go`). No `beanstalkd`, no `null` (use `discard`).
  - Redis queue keys are **not prefixed**: separate apps need separate Redis DBs/servers. Keep queues off the cache DB (the default Redis connection is DB 0, cache is DB 1, but a `REDIS_URL` naming a DB makes both share it).
  - Failed jobs and batches always go to the database even with redis/sqs, so keep the jobs-table migration (except `cloud`, which keeps failed jobs in the Cloud dashboard).
  - SQS: queues are not auto-created. Delays over 15 min work. A `.fifo` suffix = FIFO queue (`OnGroup`, `DeduplicationID`); FIFO can't take per-message delays. Over 1 MiB fails unless overflow is on.
  - Debounce, `MaxErrors`, `queue:restart`, `queue:pause` all use the **default cache store**: it must be shared (`database`/`redis`), not `memory`.
  - Custom driver: implement `queue.Driver` (`Push`, `Reserve`, `Clear`) + `queue.Reserved` (`Queue`, `Payload`, `Attempts`, `Renew`, `Delete`, `Release`); optional `queue.BulkPusher`, `queue.Sizer`, `queue.Failer`. Register with `app.QueueConnection("name", queue.Connection{Driver: ..., Queue: ...})` in `Options.Register`. Contract test: `queuetest.TestDriver(t, driver)`.

## Queues: defining & dispatching jobs  (docs: queues.md)
```php
class ProcessPodcast implements ShouldQueue { use Queueable; public function __construct(public Podcast $podcast) {} public function handle(AudioProcessor $p) {...} }
```
```go
// jobs/process_podcast.go  (laravel make:job ProcessPodcast writes it AND adds it to jobs.All)
package jobs

type ProcessPodcast struct {
	PodcastID int64                       // exported fields are stored as JSON
	User      models.User `queue:"model"` // stores only the ID, re-read before Handle
}

func (j ProcessPodcast) Handle(ctx context.Context) error {
	podcast, err := model.Find[models.Podcast](ctx, j.PodcastID)
	if err != nil {
		return err
	}
	return services.From(ctx).Audio.Process(ctx, podcast) // no DI into Handle: services via ctx
}

// jobs/jobs.go
var All = []any{ProcessPodcast{}}
```
```php
ProcessPodcast::dispatch($podcast)->onConnection('redis')->onQueue('podcasts')->delay(now()->addMinutes(10));
```
```go
id, err := queue.Dispatch(r, jobs.ProcessPodcast{PodcastID: p.ID}) // id is queue.JobID (UUIDv7)
_, err = queue.OnConnection("reports").OnQueue("podcasts").Delay(10*time.Minute).
	Dispatch(r, jobs.ProcessPodcast{PodcastID: p.ID})
_, err = queue.DelayUntil(event.StartsAt.Add(-time.Hour)).Dispatch(r, jobs.SendReminder{EventID: event.ID})
err = queue.DispatchSync(r, jobs.ProcessPodcast{PodcastID: p.ID})          // dispatchSync / dispatchNow
ids, err := queue.OnQueue("notifications").Bulk(r, notify)                 // Queue::bulk; takes ...any or a typed slice
```
```php
class UpdateSearchIndex implements ShouldQueue, ShouldBeUnique { public $uniqueFor = 30; public function uniqueId() {...} }
```
```go
// closest equivalent is debouncing (latest dispatch wins), NOT ShouldBeUnique (first wins)
func (UpdateSearchIndex) JobOptions() queue.Options {
	return queue.Options{DebounceFor: 30 * time.Second, MaxWait: 2 * time.Minute}
}
func (j UpdateSearchIndex) DebounceID() string { return strconv.FormatInt(j.PostID, 10) }
```
- **Files:** `jobs/<snake>.go`, `jobs/jobs.go` (`jobs.All`), wired by skeleton `bootstrap/app.go` as `Jobs: jobs.All`. A job may live in another package: `laravel make:job store.FulfillOrder` writes `store/fulfill_order.go` and still lists it in `jobs.All` (avoids import cycles).
- **Gotchas:**
  - **Registration is mandatory.** Dispatching a type not in `jobs.All` returns `queue: %T isn't a job the application knows: add %T{} to laravel.Options.Jobs` (source: `queue/queue.go`). Chain/batch callbacks must be listed too.
  - Every dispatch returns an `error`; `Dispatch`/`Bulk` also return IDs. A handler passes `r`; jobs, listeners, commands pass `ctx`.
  - Payload = JSON of exported fields (`encoding/json/v2`, source `queue/payload.go`): `json:"name"` renames, `json:"-"` omits. No PHP `SerializesModels`; use `queue:"model"` (also `*models.User`, `[]models.User`, `queue:"model,connection=reporting"`). Relationships are not stored: call `model.Load(ctx, &j.User, "posts")`.
  - Model field with deleted row: job is **deleted silently** (logged INFO, outcome `queue.MissingModels`) unless `queue.Options{FailWhenMissingModels: true}` (then `*queue.MissingModelsError`, and `Failed` does NOT run). Dispatching an unsaved model (no ID) errors.
  - Job name in payload = package path + type (`app/jobs.ProcessPodcast`). Moving/renaming strands queued jobs; add `func (ProcessPodcast) JobName() string { return "podcasts.process" }`. Renamed fields: keep old name in `json` tag.
  - Inside `db.Transaction(ctx, ...)` with the tx `ctx`, dispatch waits for commit (PHP `afterCommit` is the default here). `DispatchSync` does not wait.
  - `sync` ignores delays; `Dispatch` on `sync` returns the job's error.
  - Default queue per job type: `queue.Options{Queue: "podcasts"}` (PHP `$queue` property / `onQueue` in constructor). `OnQueue` at dispatch overrides.
  - Job runs without the dispatching user/request; carry the user as a model field, use `auth.WithUser` if code needs a logged-in user. Log values (`context.md`) are carried into the job.
  - No `dispatchIf`/`dispatchUnless`/`dispatchAfterResponse`: use an `if`, or `r.Background(...)` for after-response in-memory work.

## Queues: inside a job  (docs: queues.md)
```php
public $tries = 3; public $backoff = [10, 60]; public $timeout = 120; public function failed(Throwable $e) {} $this->release(30); $this->attempts();
```
```go
func (ProcessPodcast) JobOptions() queue.Options {
	return queue.Options{
		Queue:   "podcasts",
		Tries:   3,                                          // default 1 (no retries!)
		Backoff: []time.Duration{10 * time.Second, time.Minute}, // last repeats
		Timeout: 2 * time.Minute,                            // default 60s
		// RetryFor: time.Hour (= retryUntil), MaxErrors: 3 (= maxExceptions)
	}
}

func (j ProcessPodcast) Handle(ctx context.Context) error {
	attempt := queue.AttemptOf(ctx) // .Number() (from 1), .ID(), .Name(), .Connection(), .Queue(), .Batch()
	switch {
	case gone:
		return queue.Delete()               // $this->delete()
	case !ready:
		return queue.Release(30 * time.Second) // $this->release(30); counts toward Tries
	case bad:
		return queue.Fail(err)              // $this->fail($e)
	}
	return nil
}

func (j ProcessPodcast) Failed(ctx context.Context, err error) error { ... } // failed(Throwable)

// job middleware: func(ctx, next) error
func MailRateLimit(ctx context.Context, next func(ctx context.Context) error) error {
	if _, err := rate.Attempt(ctx, "mail", rate.PerSecond(14)); err != nil {
		return err // *rate.TooManyAttemptsError => released until allowed
	}
	return next(ctx)
}
func (j SendNewsletter) Middleware() []queue.Middleware {
	return []queue.Middleware{SkipUnverifiedUsers(j.UserID), MailRateLimit}
}
```
- **Gotchas:**
  - Default `Tries` is 1: a PHP job relying on `--tries=3` on the worker must set `Tries` in `JobOptions` (worker has no `--tries`, `--timeout`, `--backoff`, `--memory` flags).
  - Timeout cancels `ctx` and fails with `*queue.TimeoutError`; Go can't kill goroutines, so pass `ctx` into every query/HTTP call.
  - A panic fails the attempt as `*queue.PanicError`.
  - `JobOptions` is evaluated on the decoded job at run time, so it may depend on fields and changes apply to already-queued jobs.
  - `Failed` gets a fresh copy decoded from the stored payload (mutations in `Handle` are lost); its error is only logged.
  - Returning `*rate.TooManyAttemptsError` (from `rate.Attempt`) releases instead of failing (PHP `RateLimited` middleware behaviour built in).
  - **No built-in `WithoutOverlapping`, `RateLimited`, `ThrottlesExceptions`, `Skip` job middleware**: write a `queue.Middleware` (docs: build overlap guard around a cache lock, `cache.md#atomic-locks`; rate limit via `rate.Attempt`).
  - A struct can't be both a job (`Handle`) and a callback (`Then`/`Catch`/`Finally`) (source: `queue/job.go`).
  - Method signatures are checked by reflection at startup: `Handle(ctx context.Context) error`, `Failed(ctx, error) error`, `Middleware() []queue.Middleware`.

## Queues: chains & batches  (docs: queues.md)
```php
Bus::chain([new A, new B])->catch(fn($e) => ...)->dispatch();
Bus::batch([...])->name('Import')->then(fn($b)=>...)->catch(...)->finally(...)->allowFailures()->dispatch();
```
```go
_, err := queue.NewChain(jobs.ProcessPodcast{ID: id}, jobs.OptimizePodcast{ID: id}).
	Then(jobs.ReleasePodcast{ID: id}).            // append (returns copy)
	Catch(jobs.PodcastFailed{PodcastID: id}).    // callback struct with Catch(ctx, err) error, listed in jobs.All
	OnConnection("redis").OnQueue("podcasts").   // optional, applies to all
	Dispatch(r)

batchID, err := queue.NewBatch(jobs.ImportCsv{From: 1, To: 100}, jobs.ImportCsv{From: 101, To: 200}).
	Name("Import CSV").
	Then(jobs.ImportFinished{ImportID: id}).     // Then(ctx) error
	Catch(jobs.ImportFinished{ImportID: id}).    // Catch(ctx, err) error
	Finally(jobs.ImportFinished{ImportID: id}).  // Finally(ctx) error; any may add *queue.Batch after ctx
	AllowFailures().
	Dispatch(r)                                  // returns queue.BatchID

batch, ok, err := queue.FindBatch(r, queue.BatchID(r.PathValue("batch"))) // Bus::findBatch
err = queue.CancelBatch(ctx, batchID)
// inside a job: queue.AttemptOf(ctx).PrependToChain(...), .AppendToChain(...), .AddToBatch(...), .CancelBatch()
```
- **Gotchas:**
  - PHP closures in `then/catch/finally` become **structs with methods**, registered in `jobs.All` and serialized as JSON. Callbacks run inline on the worker (not retried; errors logged).
  - Chains and batches nest: `queue.NewBatch(queue.NewChain(...), ...)` and `queue.NewChain(job, queue.NewBatch(...))`.
  - A chain job deleted for missing models ends the chain without `Catch`.
  - `*queue.Batch` fields: `TotalJobs`, `PendingJobs`, `FailedJobs`; methods `Progress()`, `ProcessedJobs()`, `Finished()`, `Cancelled()`; JSON adds `processed_jobs`, `progress`.
  - Batch rows always on the default DB connection. Prune: `s.Command("queue:prune-batches --hours=48").Daily()` (`--unfinished=N`, `--cancelled=N`).
  - `Finally` may run again after `queue:retry-batch`; make it idempotent.

## Queues: workers & failed jobs  (docs: queues.md)
```php
php artisan queue:work redis --queue=high,default --tries=3 --timeout=60
```
```shell
laravel queue:work [CONNECTION] --queue=high,default --concurrency=8 --sleep=3 --max-jobs=1000 --max-time=3600 --stop-when-empty
laravel queue:restart
laravel queue:pause database:emails     # queue:continue database:emails ; --all
laravel queue:failed
laravel queue:retry <ID>... | all       # also accepts a Laravel Cloud failed-jobs URL
laravel queue:forget <ID>
laravel queue:flush [--hours=48]
laravel queue:clear [CONNECTION] --queue=emails
laravel queue:retry-batch <BATCH_ID>...
laravel queue:prune-batches [--hours=48]
```
```go
sizes, ok, err := queue.From(ctx).Sizes(ctx, "database", "emails") // sizes.Pending, .Delayed, .Reserved, .Total()
```
- **Files:** none; built-in commands (source: `queue_commands.go`). Locally `npm run dev` (queues.md) / `laravel dev` (broadcasting.md) runs server+worker+scheduler+Vite.
- **Gotchas:**
  - Commands present: `queue:work`, `queue:restart`, `queue:pause`, `queue:continue`, `queue:failed`, `queue:retry`, `queue:forget`, `queue:flush`, `queue:clear`, `queue:retry-batch`, `queue:prune-batches`. **No** `queue:listen`, `queue:monitor`, `queue:prune-failed` (use `queue:flush --hours`), `queue:table`.
  - `--concurrency` runs jobs in goroutines in one process (replaces multiple Supervisor `numprocs`).
  - On SIGTERM the worker drains in-flight jobs; set supervisor stop timeout > 2x the longest `Timeout`. A crashed worker's jobs are reclaimed after ~1 min and that counts as an attempt.
  - Failed job IDs are UUIDv7 `JobID`s (not PHP's integer ID/`uuid` pair).
  - Worker events: `queue.JobProcessed` (`Job queue.JobInfo`, `Duration`, `Outcome` one of `queue.Succeeded|Released|Deleted|Debounced|MissingModels|Retrying|Failed`) and `queue.JobFailed` (`Job`, `Err`); register with `laravel.Listen`. Not dispatched by `sync`/`DispatchSync`. (PHP `Queue::failing`, `JobProcessed`.)

## Queues: testing  (docs: queues.md)
```php
Queue::fake(); ...; Queue::assertPushed(ProcessPodcast::class, fn($job) => $job->podcast->is($p));
```
```go
client := tests.New(t)
queued := queuetest.New(client) // or queuetest.New(client, queuetest.Only(jobs.X{})) / queuetest.Except(...)
client.Post("/podcasts", url.Values{"title": {"Episode 1"}}).AssertRedirect("/podcasts")
queued.AssertPushed[jobs.ProcessPodcast]()
queued.AssertPushedTimes[jobs.ProcessPodcast](1)
queued.AssertPushed(func(job queuetest.Job[jobs.ProcessPodcast]) bool { // .Job .ID .Connection .Queue .Delay .Chain
	return job.Job.PodcastID == podcast.ID && job.Delay == 0
})
queued.AssertNotPushed[jobs.X](); queued.AssertNothingPushed(); queued.Pushed[jobs.X]()
queued.AssertChained[jobs.ShipOrder](jobs.RecordShipment{}, jobs.UpdateInventory{})
queued.AssertPushedWithoutChain[jobs.ShipOrder]()
queued.AssertBatched(func(b queue.Batched) bool { return b.Name == "Import CSV" && len(b.Jobs) == 3 })
queued.AssertBatchCount(1); queued.AssertNothingBatched()

// run one attempt of a job (PHP: (new Job)->handle() / withFakeQueueInteractions)
client.Attempt(jobs.ProcessPodcast{PodcastID: id}).AssertReleasedAfter(30 * time.Second)
client.Attempt(job, queuetest.Number(3), queuetest.InBatch()).AssertSucceeded().AssertChained(jobs.Next{})
// also AssertReleased, AssertDeleted, AssertFailed, AssertFailedWith(target), AssertBatchCancelled; result.AddedToBatch, .Chained

// real worker end to end
client := tests.New(t, laraveltest.Queue("database"))
client.Command("queue:work --stop-when-empty").AssertSuccessful()
```
- **Gotchas:** without a fake, tests use `sync` (jobs run inline, even if a connection is named). Fake records only after commit and round-trips each job through JSON (unencodable job fails the test). `client.Attempt` runs middleware but never retries or calls `Failed`. Generic assertions need the type parameter or a typed match func.

## Workflows  (docs: workflows.md)
```php
// no PHP core equivalent (closest: chained delayed jobs + status columns, or Laravel Workflow / Temporal packages)
```
```go
// workflows/onboard_user.go
type OnboardUser struct {
	UserID int64 `json:"user_id"`
}

func (o OnboardUser) Handle(run *workflow.Run) error { // or (T, error): T is the run output
	if err := run.Do("send welcome email", o.sendWelcomeEmail); err != nil { // func(ctx) error
		return err
	}
	if err := run.Sleep(3 * 24 * time.Hour); err != nil { // suspends; no worker held
		return err
	}
	projects, err := run.Step("count projects", o.countProjects) // func(ctx) (T, error), result saved as JSON
	if err != nil || projects > 0 {
		return err
	}
	return run.Do("send tips", o.sendTips)
}

// workflows/workflows.go
var All = []any{OnboardUser{}}
// bootstrap/app.go: Workflows: workflows.All   (NOT in skeleton by default)
// migration: func createWorkflowTables(ctx context.Context) error { return workflow.CreateTables(ctx) }

id, err := workflow.Start(r, workflows.OnboardUser{UserID: user.ID})            // workflow.RunID
started, err := workflow.StartOnce(r, "expenses.42", workflows.ApproveExpense{ExpenseID: 42}) // .Outcome StartedNew|StartedExisting|StartedOnCommit
decision, err := run.WaitFor(workflow.Token[Decision]("expenses.42.decision"))
resumed, err := workflow.Resume(r, token, workflows.Approved) // ResumeDelivered|ResumeNotFound|ResumeOnCommit
```
- **Files:** `workflows/*.go`, `workflows/workflows.go`, add `Workflows: workflows.All` to `bootstrap/app.go`, add a migration calling `workflow.CreateTables` (tables `workflow_runs`, `workflow_steps`, `workflow_waits`, `workflow_resumes`, `workflow_attributes`) to `migrations.All`.
- **API:** `workflow.OnConnection/OnQueue/Delay/DelayUntil/Attribute/ClaimToken/PurgeWhenFinished(...).Start`; step options `workflow.Tries(n)`, `workflow.Backoff(...)`, `workflow.Timeout(d)`; errors `workflow.Fatal(err)`, `workflow.RetryAfter(d, err)`, `workflow.RetryAt(t, err)`, `*workflow.StepFailedError`, `*workflow.TokenOwnedError`; `run.Go(name, fn).Wait()`, `run.SleepUntil`, `workflow.Named("...")`, `run.WaitWithin(token, d)`, `run.Inbox(token).Next()/NextWithin(d)`, `run.NewToken[T]()`, `run.SetAttribute`, `run.ID()`, `run.StartedAt()`; `workflow.CurrentStep(ctx).Key/.Number`; `workflow.ResumeURL(ctx, token, value, workflow.Expires(d), workflow.Through(route, params...))`, `workflow.WebhookURL(ctx, token)`, `workflow.Accept[T](r)`, `workflow.WaitingFor`, `workflow.Find` (`RunInfo`), `workflow.Cancel(ctx, id, reason)`; optional methods `WorkflowName() string`, `WorkflowOptions() workflow.Options`, `Failed(ctx, err) error`; events `workflow.RunCompleted`, `workflow.RunFailed`, `workflow.RunCancelled`.
- **Commands:** `workflow:list` (`--status`, `--name`, `--attribute k=v`, `--json`), `workflow:show ID`, `workflow:retry ID`, `workflow:cancel` (`--reason`, `--limit`, `--force`), `workflow:recover`, `workflow:prune` (`--hours`). Schedule `workflow:recover` every 5 min and `workflow:prune` daily.
- **Gotchas:** `Handle` replays from the top on every advance: all I/O, time and randomness go inside steps; step names must be unique (index them in loops); renaming a step with side effects re-runs it. Needs a delay-capable queue connection (`sync` stops at first sleep; SQS FIFO can't delay). Steps default to 3 tries (10s, 1m). Tests use the `memory` store + `sync` queue. `workflowtest.New` (fake starts: `AssertStarted`, `AssertStartedTimes`, `AssertNotStarted`, `AssertNothingStarted`, `workflowtest.Only/Except`), `workflowtest.Start(client, wf, workflowtest.WithStep(...), workflowtest.ClaimToken(...))` then `run.Advance()`, `run.Resume(token, v)`, `AssertSleeping`, `AssertCompleted`, `AssertCompletedWith`, `AssertFailed`, `AssertFailedWith`, `AssertCancelled`, `AssertRetrying`, `AssertStepRan`, `AssertStepNotRan`, `AssertStepTries`, `AssertWaitingFor`. Custom store: implement `workflow.Store`, contract test `workflowtest.StoreContract`, register `app.WorkflowStore(name, store)`, select with `WORKFLOW_STORE`; `DB_WORKFLOW_CONNECTION` moves the tables. Good porting target for PHP flows built from delayed job chains + status columns.

## Events & listeners  (docs: events.md)
```php
class OrderPlaced { use Dispatchable; public function __construct(public Order $order) {} }
Event::listen(OrderPlaced::class, SendReceipt::class); OrderPlaced::dispatch($order); event(new OrderPlaced($order));
```
```go
// events/order_placed.go
type OrderPlaced struct {
	OrderID int64
	Email   string
	Total   int64
}

// listeners/send_receipt.go
func SendReceipt(ctx context.Context, e events.OrderPlaced) error {
	return mail.To(mail.Addr(e.Email)).Send(ctx, mails.OrderReceipt{OrderID: e.OrderID})
}

// listeners/listeners.go
var All = []laravel.Listener{ // import laravel "go.laravel.com"
	laravel.Listen(SendReceipt),
	laravel.ListenAtDispatch(ReserveStock),          // runs inside the open transaction
	laravel.ListenQueued(QueueReceipt).Connection("redis").Delay(10 * time.Minute), // ShouldQueue listener
}

err := event.Dispatch(ctx, events.OrderPlaced{OrderID: o.ID, Email: c.Email, Total: t}) // "go.laravel.com/event"
```
```php
class SendReceipt implements ShouldQueue { public $queue = 'emails'; public function shouldQueue(OrderPlaced $e) {} public function handle(OrderPlaced $e) {} }
```
```go
type SendReceipt struct{ OrderID int64; Email string }             // the job
func QueueReceipt(e events.OrderPlaced) SendReceipt {               // event -> job builder
	return SendReceipt{OrderID: e.OrderID, Email: e.Email}
}
func (j SendReceipt) Handle(ctx context.Context) error { ... }
func (SendReceipt) JobOptions() queue.Options { return queue.Options{Queue: "emails", Tries: 3} }
func (j SendReceipt) ShouldQueue() bool { return true }            // optional; also Failed, Middleware, DebounceID
```
- **Files:** `events/*.go`, `listeners/*.go`, `listeners/listeners.go` (`listeners.All`, wired as `Listeners: listeners.All`).
- **Gotchas:**
  - No auto-discovery and no `EventServiceProvider`; an unregistered listener silently never runs. No `make:event`/`make:listener` generator (only `make:job`, `make:command`, `make:migration` in source).
  - Listener error stops later listeners and `Dispatch` returns it (PHP: exception propagates the same way; PHP `return false` to stop propagation has no equivalent). Use `laravel.Report(ctx, err)` to swallow.
  - **Transaction-aware by default**: inside `db.Transaction` with the tx `ctx`, `Dispatch` returns `nil` and runs listeners after commit (discarded on rollback); post-commit errors are reported, not returned. Opt out per listener with `laravel.ListenAtDispatch`, or per event with `func (E) AtDispatch() bool { return true }`.
  - Wildcards: no string patterns (`'orders.*'`). A listener whose event param is an **interface** gets every event implementing it; `any` gets every event.
  - Subscribers (`subscribe()`): NOT FOUND; list each listener. Packages use `app.Listeners(...)`; package listeners run before app listeners.
  - Queued listener = job type (auto-registered, don't add to `jobs.All`) + builder func. Job name defaults to `app/listeners.SendReceipt`; add `JobName` before renaming.
  - Model events: `model.Created[T]`, `model.Updated[T]` (`Changes`, `Changed(col)`), `model.Deleted[T]` only (source: `model/events.go`), dispatched after the write. No `creating`/`saving`/`updating`/`deleting`/`retrieved`/`restored` (NOT FOUND). Silence with `event.Muted(ctx)` (PHP `Model::withoutEvents`).
  - Fire-and-forget: `laravel.Background(ctx, func(ctx) error { return event.Dispatch(ctx, e) })` / `r.Background(...)` (in memory, not retried).
- **Testing:** `dispatched := eventtest.New(client [, eventtest.Only(events.A{}), eventtest.Except(...)])`; `AssertDispatched[T]()`, `AssertDispatched(func(e T) bool)`, `AssertDispatchedTimes[T](n)`, `AssertNotDispatched`, `AssertNothingDispatched()`, `Dispatched[T]()`. Fake records model events too: create fixtures before installing it. Don't combine with `queuetest` when testing queued listeners (the event fake stops the push). Call a listener directly: `listeners.ReserveStock(client.Context(), events.OrderPlaced{...})`.

## Broadcasting  (docs: broadcasting.md)
```php
class OrderShipped implements ShouldBroadcast { public function broadcastOn() { return [new PrivateChannel('orders.'.$this->order->id)]; } }
```
```go
type OrderShipped struct {
	OrderID        int64  `json:"order_id"`        // payload = JSON encoding of the event
	TrackingNumber string `json:"tracking_number"`
	InternalNote   string `json:"-"`
}

func (e OrderShipped) BroadcastOn() []broadcast.Channel { // "go.laravel.com/broadcast"
	return []broadcast.Channel{broadcast.Private(fmt.Sprintf("orders.%d", e.OrderID))} // Public / Private / Presence
}
// optional: BroadcastWith() any, BroadcastAs() string, BroadcastWhen() bool, BroadcastNow() bool,
//           BroadcastVia() string, BroadcastQueue() (connection, queue string), BroadcastProps (Inertia live props)

err := event.Dispatch(broadcast.ToOthers(r), events.OrderShipped{...}) // ->toOthers(); X-Socket-ID header
err = broadcast.Send(ctx, broadcast.Private("exports.7"), "export.progress", map[string]any{"percent": 75}) // anonymous broadcast; SendNow
err = broadcast.OnQueue("exports").Send(...) // also broadcast.Via(name), broadcast.OnConnection(name), broadcast.ExceptSocket(ctx, id)
```
```php
// routes/channels.php
Broadcast::channel('orders.{order}', fn (User $user, Order $order) => $user->id === $order->user_id);
```
```go
// routes/channels.go (wired as Routes.Channels in bootstrap/app.go)
func Channels(channel *routing.Channels) {
	channel.Private("orders.{order}", order)  // func(r *web.Request) (bool, error)
	channel.Presence("teams.{team}", team)    // func(r *web.Request) (*broadcast.Member, error)
}

func team(r *web.Request) (*broadcast.Member, error) {
	user := r.User[models.User]()
	if user == nil || strconv.FormatInt(user.TeamID, 10) != r.PathValue("team") {
		return nil, nil // deny
	}
	return &broadcast.Member{ID: strconv.FormatInt(user.ID, 10), Info: map[string]any{"id": user.ID, "name": user.Name}}, nil
}
```
- **Files:** `events/*.go`, `routes/channels.go` (skeleton ships a sample `example-channel` that returns `true`: replace it), `resources/js/app.tsx` (`configureEcho({broadcaster: 'reverb', namespace: false})`).
- **Env:** `BROADCAST_CONNECTION=reverb|log|discard` (default `discard`), `REVERB_APP_ID`, `REVERB_APP_KEY`, `REVERB_APP_SECRET`, `REVERB_HOST`, `REVERB_PORT`, `REVERB_SCHEME`, `BROADCAST_QUEUE_CONNECTION`, `BROADCAST_QUEUE`; `VITE_REVERB_*` for Echo.
- **Gotchas:**
  - Drivers: `reverb`, `log`, `discard` only. Hosted Pusher works by adding a connection with `Driver: "reverb"` and `URL: "https://api-mt1.pusher.com"` in `cfg.Broadcasting.Connections` (source comment: `config/broadcasting.go`). No Ably/Redis broadcaster.
  - With `log`/`discard`, every private/presence auth returns 403 even if the callback allows it.
  - Broadcasts go **through the queue by default** (PHP `ShouldBroadcast`); `BroadcastNow() bool` = `ShouldBroadcastNow`. Needs a running worker locally. Transaction-aware.
  - Event name defaults to the **bare Go type name** (`OrderShipped`), not `App\Events\OrderShipped`: Echo must use `namespace: false`, or PHP-era frontend listeners (`.listen('OrderShipped')` with default namespace) break. Dotted custom names need a leading dot in Echo (`'.order.updated'`).
  - Broadcast runs before listeners; a broadcast failure doesn't stop listeners but is joined into `Dispatch`'s error.
  - Callback gets `*web.Request`, not `(User $user, Order $order)`: read `r.User[models.User]()` and bind with `model.FromRoute[models.Order](r, "order")`. Callback errors mapping to 401/403/404 become 403 (no login redirect). `{param}` matches one dot-separated segment. A callback returning `true` without checking the user lets guests in.
  - `private-encrypted-*` channels are refused (source: `routing/channels.go`).
- **Testing:** `broadcasts := broadcasttest.New(client)`; `AssertBroadcasted[T]()`, `AssertBroadcasted(func(e T, b broadcasttest.Broadcast) bool { return b.Channels[0] == broadcast.Private("orders.42") && b.Payload()["tracking_number"] == "TRACK-123" })`, `AssertBroadcastedTimes`, `AssertNotBroadcasted`, `AssertNothingBroadcasted`, `b.JSON[T]()`, `broadcasts.Named("export.progress")`. Numbers in `Payload()` are `float64`. Install it alongside `queuetest` if you fake the queue; don't use the event fake.

## WebSockets / Reverb server  (docs: websockets.md)
```php
php artisan reverb:start --host=0.0.0.0 --port=8080 --debug
```
```shell
laravel reverb:start [--host=127.0.0.1] [--port=9000] [--path=/reverb] [--debug]
```
```go
// extra apps on one local server: bootstrap/app.go configure()
admin := config.NewReverbApp(env.Require("ADMIN_REVERB_APP_ID"), env.Require("ADMIN_REVERB_APP_KEY"), env.Require("ADMIN_REVERB_APP_SECRET"))
admin.AllowedOrigins = []string{"admin.myapp.test"}
admin.ClientEvents = config.ClientEventsFromNone
cfg.Reverb.Apps = append(cfg.Reverb.Apps, admin)
```
- **Env:** `REVERB_SERVER_HOST`/`REVERB_SERVER_PORT` (bind, default `0.0.0.0:8080`) vs `REVERB_HOST`/`REVERB_PORT` (where clients connect); `REVERB_SERVER_PATH`, `REVERB_MAX_REQUEST_SIZE`, `REVERB_SERVER_TLS_CERT`, `REVERB_SERVER_TLS_KEY`, `REVERB_APP_ALLOWED_ORIGINS`, `REVERB_APP_PING_INTERVAL`, `REVERB_APP_ACTIVITY_TIMEOUT`, `REVERB_APP_MAX_MESSAGE_SIZE`, `REVERB_APP_MAX_CONNECTIONS`, `REVERB_APP_MAX_CHANNELS_PER_CONNECTION`, `REVERB_APP_ACCEPT_CLIENT_EVENTS_FROM` (`members`|`all`|`none`), `REVERB_APP_RATE_LIMITING_ENABLED`, `REVERB_APP_RATE_LIMIT_MAX_ATTEMPTS`, `REVERB_APP_RATE_LIMIT_DECAY_SECONDS`, `REVERB_APP_RATE_LIMIT_TERMINATE`.
- **Gotchas:** built-in Go Reverb server (source: `reverb.go`, `internal/reverb/`) speaks the Pusher protocol (Echo, pusher-js work unchanged; supports `cache-*` channels and `client-*` whispers). **Local development only**: single process, in-memory state, no horizontal scaling (no Redis scaling option). Production = managed Reverb on Laravel Cloud (or an external Pusher-protocol server via the env vars). All three `REVERB_APP_*` credentials are required or `reverb:start` exits. No `reverb:restart` (NOT FOUND).

## Notifications  (docs: notifications.md)
```php
class InvoicePaid extends Notification implements ShouldQueue { public function via($n) { return ['mail', 'vonage']; } public function toMail($n) {...} }
$user->notify(new InvoicePaid($invoice)); Notification::send($users, new InvoicePaid($invoice));
```
```go
// notifications/invoice_paid.go
type InvoicePaid struct{ Invoice models.Invoice }

// the arg type decides who can receive it; no ctx: preload data/URLs into fields
func (n InvoicePaid) Messages(user *models.User) (notification.Messages, error) {
	return notification.Messages{
		Mail: mails.InvoicePaidEmail{Name: user.Name, InvoiceID: n.Invoice.ID}, // any mailable or mail.Message
		Channels: []any{
			sms.Text{Body: fmt.Sprintf("Invoice #%d is paid.", n.Invoice.ID)},
			// slack.Message{...}, package-channel messages
		},
	}, nil
}

// models/user.go: routing methods (routeNotificationForX)
func (u User) MailAddress() mail.Address { return mail.Address{Name: u.Name, Email: u.Email} }
func (u User) SMSNumber() string         { return u.Phone }
func (t Team) SlackRoute() slack.Route   { return slack.Route{Channel: t.SlackChannelID} }

err := notification.Queue(r, notifications.InvoicePaid{Invoice: inv}, &customer) // or Send; variadic notifiables
err = notification.SendAll(ctx, notifications.WeeklySummary{Report: rep}, teams) // QueueAll for []models.Team
err = notification.OnQueue("notifications").Delay(5*time.Minute).Queue(r, n, &customer) // also OnConnection
ops := notification.Routes{"mail": mail.Addr("ops@example.com", "Operations"), "slack": slack.Route{Channel: "C0123"}}
err = notification.Send(ctx, notifications.ImportFinished{Rows: count}, ops) // Notification::route(...)
```
- **Files:** `notifications/*.go`, routing methods on models, custom channels in `bootstrap/app.go` `NotificationChannels: []notification.Channel{...}`.
- **Gotchas:**
  - Channels: `mail`, `sms` (Telnyx), `slack`, plus package channels (`notification.NewChannel(name, routeFunc, sendFunc)`, registered via `app.NotificationChannels` or `Options.NotificationChannels`). **No `database` channel and no `broadcast` channel** (source: `notification/`); no `Notifiable` trait, `$user->notifications`, `unreadNotifications`, `markAsRead`, or `notifications` table. Port database notifications to your own model/table + an explicit insert (or a custom channel), and broadcast ones to a `BroadcastOn` event or `broadcast.Send`.
  - No `via()`: a channel is used when its message is present in `Messages`; per-user opt-out = leave it out. A zero route (empty phone) skips silently; a **missing route method panics** naming the interface (e.g. `sms.Notifiable`).
  - `Queue` renders everything up front, then one job per notifiable x channel (retries isolated). Queue defaults: mail jobs `MAIL_QUEUE_CONNECTION`/`MAIL_QUEUE`, SMS `SMS_QUEUE_CONNECTION`/`SMS_QUEUE`, others default queue. Transaction-aware; `Send` is not.
  - Notification type is generic over the notifiable (`notification.Notification[N]`): one type per notifiable type (user vs team); on-demand ones take `notification.Routes`.
  - Package channel messages: optional `Validate() error`; send errors with `Permanent() bool == true` stop retries; channel name is stored in the job, keep it stable.
- **Testing:** `sent := notificationtest.New(client)`; `AssertSent[T](match...)`, `AssertSentTo[T](notifiable, match...)` with `func(n notificationtest.Sent[T]) bool` (`.Notification`, `.Queued`, `.Mail` (*mail.Email or nil), `.Mailable[M]()`, `.Message[sms.Text]()` / `[slack.Message]()`), `AssertNotSentTo`, `AssertSentTimes`, `AssertNotSent`, `AssertNothingSent`, `Sent[T]()`. While active, mail/SMS fakes don't see notification messages.

## Mail  (docs: mail.md)
```php
class OrderShipped extends Mailable { public function envelope() { return new Envelope(subject: '...'); } public function content() { return new Content(markdown: 'mail.orders.shipped'); } }
Mail::to($user)->cc(...)->queue(new OrderShipped($order));
```
```go
// mails/order_shipped.go
type OrderShipped struct{ Order models.Order }

func (m OrderShipped) Build() mail.Message { // no ctx
	return mail.Message{
		Subject: fmt.Sprintf("Order #%d has shipped", m.Order.ID),
		View:    "mails.order-shipped", // resources/views/mails/order-shipped.html (html/template)
		Data:    m,
		// From, ReplyTo, To, CC, BCC, TextView, HTML, Text, Attachments, Inline, Headers, Tags, Options
	}
}

err := mail.To(customer).CC(mail.Addr("sales@example.com")).Queue(r, mails.OrderShipped{Order: o})
err = mail.To(customer).Delay(10*time.Minute).OnConnection("redis").OnQueue("mail").Queue(r, m)
err = mail.Use("ses").To(customer).Send(ctx, m)                 // Mail::mailer('ses')
err = mail.To(mail.Addr("ops@example.com")).Send(ctx, mail.Message{Subject: "Import finished", Text: "Done."}) // Mail::raw
email, err := mail.Render(r, m)                                  // preview: web.HTML(email.HTML)
// attachments: mail.AttachData(b, name), AttachUpload(upload, name), AttachFile(path), AttachDisk(disk, name), AttachFS(fsys, name), AttachURL(url); .As(name).WithMime(type)
```
```html
<!-- resources/views/mails/order-shipped.html : replaces Markdown mail + @component('mail::button') -->
{{template "mail::layout" .}}
{{define "content"}}<h1>Your order shipped</h1>
{{template "mail::button" (dict "Label" "Track your order" "URL" (route "orders.show" "order" .Order.ID))}}
{{template "mail::panel" (render "delivery" .)}}{{end}}
{{define "delivery"}}<strong>ETA</strong> {{.Order.ETA}}{{end}}
```
- **Files:** `mails/*.go`, `resources/views/mails/*.html` (+ optional `.txt` for `TextView`), overrides in `resources/views/vendor/mail/` (`laravel vendor:publish mail [button]`), custom mailers in `Options.Register` via `app.Mailer(name, transport)`.
- **Env:** `MAIL_MAILER` (default `log`), `MAIL_FROM_ADDRESS`, `MAIL_FROM_NAME`, `MAIL_QUEUE_CONNECTION`, `MAIL_QUEUE`, `MAIL_LOGO_URL`, `RESEND_API_KEY`, `AWS_DEFAULT_REGION`, `SES_CONFIGURATION_SET`. Failover order: `cfg.Mail.Failover = []string{"ses", "resend"}`.
- **Gotchas:**
  - Mailers: `resend`, `ses`, `log`, `failover` only. **No SMTP, Mailgun, Postmark, sendmail, `array`** (source grep finds no smtp). Local Mailpit/Mailtrap SMTP setups need a custom transport: any type with `Send(ctx context.Context, email *mail.Email) error` (`email.MIME(ctx)` gives raw MIME for SMTP-style providers).
  - Blade/Markdown mail templates must be rewritten as `html/template`; components: `mail::layout`, `mail::button`, `mail::panel`, `mail::table`, `mail::subcopy`, `mail::header`, `mail::footer`; helpers `dict`, `render`, `isText`, `mso`, `route`, `url`, `config`. Text body auto-generated from the HTML. Request helpers (`old`, `csrfField`, `session`) fail in mail views.
  - Recipients need a `MailAddress() mail.Address` method (or `mail.Addr(email, name...)`).
  - `Queue` renders and encrypts the email with the app key **at queue time** (content frozen; PHP re-renders on the worker). 3 tries (10s, 1m); 4xx (except 408/409/429) fails immediately. For send-time data, dispatch your own job that calls `Send`.
  - `Send` doesn't wait for commit; wrap in `db.AfterCommit` or use `Queue`. `AttachFS` can't be queued; file/disk/URL attachments are read at send time.
  - Transport options: `resend.Template{ID, Variables}`, `resend.Topic{ID}` (`go.laravel.com/mail/resend`); custom ones implement `TransportOption() string`, read via `email.Option[T]()`.
- **Testing:** `emails := mailtest.New(client)`; `AssertSent[T]`/`AssertQueued[T]` with `func(m T, email *mail.Email) bool` / `func(m T, email mail.QueuedEmail) bool` (`HasTo`, `HasCC`, `HasBCC`, `Subject`, `HTML`, `Text`, `Attachments`; queued adds `Connection`, `Queue`, `Delay`), `AssertSentTimes`, `AssertQueuedTimes`, `AssertNotSent`, `AssertNothingSent`, `Sent[T]()`, `Queued[T]()`, `Emails()`, `QueuedEmails()`.

## SMS  (docs: sms.md)
```php
// Vonage/Twilio notification channel: ->toVonage() / (new VonageMessage)->content('...')
```
```go
err := sms.To(customer.Phone).Send(r, fmt.Sprintf("Order #%d has shipped.", o.ID)) // "go.laravel.com/sms"
err = sms.To("+15555550123").From("+15555550199").Send(r, "Your order shipped.")
err = sms.To("+15555550123").Delay(5*time.Minute).OnQueue("sms").Queue(r, "Your order shipped.") // OnConnection too
err = sms.Use("alerts").To("+15555550123").Send(ctx, "The deploy finished.")
phone, err := sms.Normalize(form.Phone) // E.164 or error
// in notifications: sms.Text{Body: "...", From: "+1555..."}
```
- **Env:** `SMS_SENDER` (`log` default | `telnyx`), `SMS_FROM`, `TELNYX_KEY`, `TELNYX_MESSAGING_PROFILE_ID`, `SMS_QUEUE_CONNECTION`, `SMS_QUEUE`. Extra senders: `cfg.SMS.Senders = map[string]config.Telnyx{"alerts": {Key: ..., MessagingProfileID: ..., From: ...}}`.
- **Gotchas:** **Telnyx only** (no Vonage/Twilio; write a package notification channel for those). Numbers must be E.164 (national numbers fail). Queued messages are encrypted; retries reuse an idempotency key. Carrier rejections show only in the Telnyx portal.
- **Testing:** `texts := smstest.New(client)`; `AssertSent(func(m sms.Message) bool)` (`To`, `From`, `Text`), `AssertQueued(func(m sms.QueuedMessage) bool)` (+`Sender`, `Connection`, `Queue`, `Delay`), `AssertSentTimes`, `AssertQueuedTimes`, `AssertNothingSent`, `Sent()`, `Queued()`.

## Slack  (docs: slack.md)
```php
public function toSlack($n) { return (new SlackMessage)->text('...')->headerBlock('...')->sectionBlock(fn($b) => $b->text('...')); }
public function routeNotificationForSlack($n) { return '#ops'; }
```
```go
slack.Message{
	Text: slack.Markdownf("%s was deployed", n.Site), // fallback text; user strings MUST go through Markdownf/Escape
	Blocks: []slack.Block{
		slack.Header{Text: "Deployment finished"},
		slack.Section{Text: slack.Markdownf("Deployed `%s`", n.Commit), Fields: []slack.Field{{Label: "Amount", Value: "$1,200"}}},
		slack.Actions{Elements: []slack.Element{
			slack.Button{Label: "View", URL: n.URL, Style: slack.Primary},
			slack.Button{Label: "Refund", Action: actions.Refund{InvoiceID: 42}, Style: slack.Danger, Confirm: &slack.Confirm{Text: "Refund?"}},
		}},
	},
}
func (t Team) SlackRoute() slack.Route { return slack.Route{Channel: t.SlackChannelID} } // or {Webhook: url} or {Channel, Token}

// interactive actions: routes/api.go
route.Handle("POST /slack/interactions", slack.Interactions{})
// bootstrap/app.go: SlackActions: []slack.Action{actions.Refund{}}
func (a Refund) Handle(ctx context.Context, interaction *slack.Interaction) error {
	return interaction.Update(ctx, slack.Message{Text: "Refunded"}) // Reply / Update / Delete
}
```
- **Env:** `SLACK_BOT_TOKEN`, `SLACK_SIGNING_SECRET`, `SLACK_CLIENT_ID`, `SLACK_CLIENT_SECRET`.
- **Gotchas:** Slack only via notifications (no standalone send API in docs). Blocks: `Header`, `Section`, `Divider`, `Image`, `Actions`, `Context`, `JSONBlock`; elements `Button`, `Select`, `Overflow`, `UsersSelect`, `ConversationsSelect`; text helpers `slack.Markdownf`, `slack.Escape`, `slack.Mention`, `slack.Link`, `slack.Date`. Message fields `Thread`, `ReplyBroadcast`, `HideLinkPreviews`, `HideMediaPreviews`, `Username`, `IconEmoji`, `IconURL`. Block Kit limits are validated at build time. Actions run as queued jobs (need a worker, or `QUEUE_CONNECTION=sync`), their fields are JSON in the message; add `ActionName()` before renaming. OAuth install: `slack.AuthorizeURL(r, state, scopes...)`, `slack.Install(r, code)`. Testing: `notificationtest` + `Message[slack.Message]()`; actions with `slacktest.New(client)` and `AssertSent(func(post slack.Post) bool)` (`post.Response == slack.Replied|Updated|Deleted`).

## Task scheduling  (docs: scheduling.md)
```php
// routes/console.php (or Kernel::schedule)
Schedule::command('emails:send --force')->dailyAt('08:00')->withoutOverlapping()->onOneServer();
Schedule::job(new SendWeeklyDigest)->weeklyOn(1, '8:00'); Schedule::call(fn () => DB::table('recent_users')->delete())->daily();
```
```go
// commands/schedule.go (wired as Options.Schedule = commands.Schedule)
func Schedule(ctx context.Context, s *schedule.Schedule) { // "go.laravel.com/schedule"
	s.Call("prune-recent-users", PruneRecentUsers).Daily()           // closure: name is required
	s.Command("emails:send Taylor --force").DailyAt("08:00").WithoutOverlapping().OnOneRunner()
	s.Command("backup:run --disk", config.From(ctx).Filesystems.Default).Daily() // extra args unescaped
	s.Job(jobs.SendWeeklyDigest{}).OnQueue("emails").WeeklyOn(time.Monday, "08:00")
	s.Exec("node", "scripts/report.js").Hourly()
	s.Shell("node scripts/report.js | gzip > storage/report.gz").Daily()
	s.Command("statements:send").Hourly().Between("08:00", "17:00").Environments("production")
	s.Command("orders:sync").EveryTenSeconds()
}

func PruneRecentUsers(ctx context.Context) error {
	_, err := db.Table("recent_users").Delete(ctx)
	return err
}
```
```shell
* * * * * cd /path/to/app && ./app schedule:run >> /dev/null 2>&1
laravel schedule:work | schedule:list [-v] [--json] | schedule:clear-cache | schedule:interrupt
```
- **Files:** `commands/schedule.go` (skeleton has `s.Command("inspire").Hourly()`).
- **Frequencies (source `schedule/frequencies.go`):** `Cron`, `EverySecond`, `EveryTwoSeconds`, `EveryFiveSeconds`, `EveryTenSeconds`, `EveryFifteenSeconds`, `EveryTwentySeconds`, `EveryThirtySeconds`, `EveryMinute`, `EveryTwoMinutes`..`EveryThirtyMinutes`, `Hourly`, `HourlyAt`, `EveryTwoHours`..`EverySixHours`, `Daily`, `DailyAt`, `At`, `TwiceDaily`, `TwiceDailyAt`, `Weekly`, `WeeklyOn`, `Days`, `Weekdays`, `Weekends`, `Mondays`..`Sundays`, `Monthly`, `MonthlyOn`, `DaysOfMonth`, `TwiceMonthly`, `LastDayOfMonth`, `Quarterly`, `QuarterlyOn`, `Yearly`, `YearlyOn`. Constraints/hooks: `Between`, `UnlessBetween`, `Environments`, `When`, `Skip` (funcs `func(ctx) (bool, error)`), `Name`, `OnQueue`, `OnConnection`, `Blocking`, `OnOneRunner`, `WithoutOverlapping`, `WithoutOverlappingFor`, `Before`, `After`, `OnSuccess`, `OnFailure` (`schedule.Result`: `Err`, `ExitCode`, `Duration`, `Output`, `Succeeded()`), `SendOutputTo`, `AppendOutputTo`; `s.UseCache(cache.Named(ctx, "database"))`.
- **Gotchas:**
  - **Everything is UTC**; no `->timezone()` (NOT FOUND). Convert PHP times from `app.timezone`/`schedule_timezone`.
  - `onOneServer()` -> `OnOneRunner()`; `runInBackground()` is unnecessary (due tasks always run concurrently; use `Blocking()` for ordering). `evenInMaintenanceMode`, `emailOutputTo`, `pingBefore/thenPing`, `->description()` NOT FOUND (use `Name`, hooks).
  - Weekday args are `time.Weekday` (`time.Monday`), months `time.June`, not ints.
  - `Call` needs an explicit name; scheduling the same job type twice with different fields needs `.Name(...)` or `OnOneRunner` dedupes them into one.
  - Locks need a shared cache store (database/redis); `memory` breaks `WithoutOverlapping`/`OnOneRunner`/`schedule:interrupt` (`schedule:list` warns). Lock TTL default 24h.
  - `Command` strings are split shell-like but not run by a shell (`$HOME`, `*` literal). Output is discarded unless `SendOutputTo`.
  - A failing task makes `schedule:run` exit 1; missed minutes are not caught up.
  - Events: `schedule.TaskStarting`, `TaskFinished`, `TaskSkipped`, `TaskFailed` (`e.Result.Task.Name`, `e.Result.Err`).
  - In-process repeating work inside `serve` = ticks (`tasks.md#ticks`), no cron.
  - Testing: no schedule fake; call the named func with `client.Context()`, `client.Command("...")`, or `client.Attempt(job)`.

# Parity traps

Byte-level answers for ports that must keep wire/DB compatibility. Quick answers first, then per-area notes with source paths (paths relative to the framework checkout).

| Question | Answer (source) |
|---|---|
| JSON encoder | `encoding/json/v2` (`web/response.go`). `<>&` NOT escaped (PHP doesn't either by default); `/` and non-ASCII raw (PHP emits `\/` and `\uXXXX`) → compare decoded JSON, not strings. nil slice → `[]`, nil map → `{}`, nil pointer → `null`. `map[string]any` keys unsorted → use structs for stable order. Invalid UTF-8 → 500. Untagged fields use the Go field name; `omitempty`/`omitzero` per struct tags. |
| Timestamps in JSON | RFC 3339 UTC with variable fraction (`2026-11-10T09:00:00Z`); Carbon emits `2026-11-10T09:00:00.000000Z`. No framework type for Carbon format (NOT FOUND). `date.Date` → `"YYYY-MM-DD"`, `numeric.Decimal` → JSON string. |
| Timestamp storage | All written UTC, truncated to `DB_TIME_PRECISION` (default 6). SQLite text `2026-12-01 23:58:36.807358` (PHP-identical only with `DB_TIME_PRECISION=0`); reads accept PHP format. Postgres `timestamp(6) without time zone` (PHP `timestamp(0)`), MySQL `datetime(6)`. Non-UTC PHP `APP_TIMEZONE` data reads shifted. (`db/values.go`, `db/schema_grammar.go`) |
| 422 body | `{"message":"<first> (and N more errors)","errors":{"field":["..."]}}`; same as PHP; keys in struct-declaration order (`web/error.go`, `validation/`). Messages copied from Laravel's `lang/en/validation.php` (`validation/messages.go`). |
| 401 / 403 / 404 / 405 / 419 / 500 JSON | `{"message":"Unauthenticated."}` / `{"message":"This action is unauthorized."}` (same as PHP) / `{"message":"Not Found"}` (PHP: `No query results for model [...]` for missing models) / `{"message":"Method Not Allowed"}` + `Allow` / `{"message":"CSRF token mismatch."}` / `{"message":"Server Error"}`. Debug 5xx adds `error` (+ `trace` for panics), not PHP's `exception/file/line`. |
| Paginator JSON | Same keys as PHP's LengthAwarePaginator (`current_page, data, first_page_url, from, last_page, last_page_url, links, next_page_url, path, per_page, prev_page_url, to, total`); `links[]` adds `page`. Simple and cursor shapes match PHP's (`pagination/pagination.go`, `cursor.go`). |
| `migrations` table | Identical to PHP (`id`, `migration`, `batch`; `db/migrate.go`). Keep PHP filenames (minus `.php`) as `db.Migration.Name` and history is honored. |
| Framework-owned tables | Differ: `cache`/`cache_locks`/`sessions`/`jobs`/`job_batches` use timestamp columns (PHP: int epochs); `failed_jobs` has `job_id`/`error` (PHP `uuid`/`exception`); extra `job_batch_jobs`; no `failed_job_ids`; no `password_reset_tokens` (resets live in cache); no `notifications` table. Skeleton migration names equal PHP's → on an existing PHP DB they count as already run. Write a forward migration that drops and recreates them before using DB-backed cache/session/queue. |
| LIKE escaping | `WhereLike` / `Where(col,"like",v)` bind the pattern verbatim (same as PHP's `whereLike`); only the search `database` engine escapes `\ % _` (`db/query.go`, `search/query.go`). |
| Test client tokens | `client.WithToken(t)` → `Authorization: Bearer <t>` (`webtest/webtest.go`); other schemes: `WithHeader`. |
| `route:list` and `/up` | Shows the health route as the first row (`GET\|HEAD /up`, handler "health check"; `builtin.go`). Health answers before any middleware. Also shows `POST /broadcasting/auth` when `Routes.Channels` is set, `/_workflow/resume` when workflows are registered, and the public storage disk mount (`router.go`). A user route on the health path fails at boot (`hiddenByHealth`). |
| Session/cookie encryption | Cookie encryption is PHP wire-compatible (same iv/value/mac/tag payload, HMAC-SHA1 name prefix `v2`, 40-char IDs); PHP cookies decrypt with the same `APP_KEY`. Session payload is JSON, not PHP `serialize()` → everyone logs out once; CSRF tokens rotate (expect 419 on open forms). |
| Encryption / hashing | `crypt` decrypts PHP payloads (tested against PHP fixtures, all four ciphers); PHP `Crypt::encrypt`/`encrypted` cast values decrypt to PHP-serialized text. bcrypt `$2y$` read and written (cost 12); Argon2 not readable. |
| Queue payloads | Not interchangeable (`queue/payload.go`, `version:1`). Drain PHP queues before cutover. |
| Morph types | Stored as snake-cased Go type name (`post`), not `App\Models\Post`; add `MorphName()` on targets to read existing rows. |
| Feature flag scopes | Go `User\|1` vs Pennant `App\Models\User\|1`; return `feature.KeyOf(\`App\Models\User\`, u.ID)` to keep PHP rows. |
| Broadcast event names | Bare Go type name (`OrderShipped`); Echo needs `namespace: false` or explicit `.OrderShipped`. |
| Inertia | Server emits protocol v3 markup: `<script data-page="app" type="application/json">…</script><div id="app"></div>` (`inertia/page.go`). v1/v2 clients render blank; a prop named `head` is rejected. |

## Parity notes (HTTP)

- **Validation messages** (validation/messages.go) are copied from Laravel's `lang/en/validation.php`; examples identical to PHP:
  - required: `The :attribute field is required.`
  - email: `The :attribute field must be a valid email address.`
  - min.string: `The :attribute field must be at least :min characters.` (max.string: `must not be greater than :max characters.`)
  - unique: `The :attribute has already been taken.`; exists/in: `The selected :attribute is invalid.`
  - integer: `The :attribute field must be an integer.`; confirmed: `The :attribute field confirmation does not match.`; current_password: `The password is incorrect.`
  - Default label: path lowercased, `_` and camelCase boundaries -> spaces (`last_name`/`lastName` -> "last name"); list paths (`items.2.quantity`) kept verbatim (matches PHP). Unknown rule fallback: `The :attribute field is invalid.`
- **422 JSON body** (web/error.go `errorJSON`, `InputError.Error`): `{"message": "<first msg>", "errors": {"field": ["..."], "author.name": ["..."]}}`; message suffix ` (and 1 more error)` / ` (and N more errors)` counting ALL messages; zero errors -> `The given data was invalid.`. `errors` keys in struct-declaration order (validation.Errors `MarshalJSONTo`). Matches PHP shape. Bag name never appears in JSON.
- **Error JSON** (non-validation): `{"message": "..."}` only. Debug + 5xx adds `"error": "<Go type>"` and, for panics, `"trace": [lines]` (PHP has `exception`, `file`, `line`, `trace`). Messages: 404 `Not Found` (incl. missing model row outside debug; PHP says `No query results for model [...]`), 401 `Unauthenticated.` (auth.ErrUnauthenticated, same as PHP), 403 policy/`auth.Allow` `This action is unauthorized.`, 405 `Method Not Allowed` + `Allow` header (PHP: `The X method is not supported for route ...`), 419 `CSRF token mismatch.` (403 `Origin mismatch.` is Go-only), 422 summary above, 500 `Server Error`. `web.Abort(s)` -> reason phrase; `Abortf` -> your message. Phrases (internal/reason): 413 `Content Too Large`, 419 `Page Expired`, 422 `Unprocessable Content`, 500 `Server Error`.
- **HTML error pages** (web/error.go `errorTemplate`): `<title>{Status} {Reason}</title>` body `<strong>{Status}</strong><span>{Message}</span>`; Message = reason phrase for all statuses except 403, which shows the error's message. Debug + 5xx -> debug page. Override with `resources/views/errors/{code|4xx|5xx}.html`. 405 rendered as JSON if any route on that path is JSON. OPTIONS on a path with other methods -> 200 + `Allow`.
- **Browser + validation**: web-group route with session and not ExpectsJSON -> 302 back (Referer -> session previous URL -> `/`), errors + old input flashed (minus password fields and `DontFlash`). Routes without session -> 422 HTML page.
- **JSON encoding** (web/response.go): `encoding/json/v2` `json.Marshal` (Go 1.27). Verified: `<`, `>`, `&` NOT escaped; `/` and non-ASCII emitted raw (PHP `JsonResponse` default options 0 -> `\/` and `\uXXXX`; byte-compare tests must decode, not string-match); nil slice -> `[]`, nil map -> `{}` (v1 would be `null`; PHP `[]`); nil pointer -> `null`; map keys NOT sorted (non-deterministic order for `map[string]any`; use structs for stable order); invalid UTF-8 -> marshal error -> 500. Struct fields without tag use Go field name. Paginators force `data: []` for empty pages (`nonNil`).
- **Paginator JSON keys** (pagination/pagination.go, cursor.go):
  - `Paginator`: `current_page, data, first_page_url, from, last_page, last_page_url, links, next_page_url, path, per_page, prev_page_url, to, total`.
  - `links[]`: `{url, label, page, active}`; gap: `{url: null, label: "...", active: false}` (no `page`); labels `&laquo; Previous` / `Next &raquo;` (HTML entities, like PHP). Window: first 2, 3 each side (OnEachSide), last 2. `page` key may be absent in older PHP versions.
  - `SimplePaginator`: `current_page, current_page_url, data, first_page_url, from, next_page_url, path, per_page, prev_page_url, to` (no total/last_page/links).
  - `CursorPaginator`: `data, path, per_page, next_cursor, next_page_url, prev_cursor, prev_page_url`.
  - `from`/`to`/`next_page_url`/`prev_page_url` are `null` when absent.
- **Trailing slash** (web/kernel.go `trimTrailingSlashes`): `/users/` is routed internally as `/users` (no redirect; PHP's .htaccess 301-redirects). Directories under `public/` keep their slash. Encoded `%2F` at end of a param kept.
- **Method spoofing** (middleware/spoofing.go `SpoofMethods`, global): only on POST; precedence `X-HTTP-Method-Override` header > `_method` body field (urlencoded or multipart, first 64 KiB only) > `_method` query param; only PUT/PATCH/DELETE accepted (case-insensitive).

## Parity notes (views/session)

Answers from source; verify them before relying on a "drop-in" cutover.
- **Session cookie name:**
  - Default is `slug(APP_NAME)+"_session"` (`config/config.go:305`, `slug` lowercases, strips non-ASCII and joins words with `_`), the same as PHP's `Str::slug(APP_NAME,'_').'_session'`. `SESSION_COOKIE` overrides it.
  - The cookie lives for `SESSION_LIFETIME` via Max-Age, or for the browser session if `SESSION_EXPIRE_ON_CLOSE` is set.
  - With a store driver, the value is the 40-char `[A-Za-z0-9]` session ID (`session/session.go` `NewID`/`ValidID`), the same shape as PHP.
- **Cookie encryption is wire-compatible with PHP:**
  - `crypt.Encrypter.EncryptString` writes base64(JSON `{"iv","value","mac","tag"}`): AES-CBC + hex HMAC-SHA256 MAC, or GCM with `tag` (`crypt/crypt.go` `payload`).
  - The ciphers are `aes-128-cbc`, `aes-256-cbc`, `aes-128-gcm` and `aes-256-gcm`. Keys use the `base64:` APP_KEY format, and previous keys are tried on decrypt (APP_PREVIOUS_KEYS).
  - Cookie values carry PHP's `CookieValuePrefix`: `hex(HMAC-SHA1(key, name+"v2"))+"|"` (`cookie/cookie.go` `prefix`), unserialized, and are percent-encoded on output.
  - So **with the same APP_KEY/cipher, a PHP-issued session cookie and `XSRF-TOKEN` cookie decrypt to a valid session ID / token string**. Whether the session *data* survives depends on the store, as below.
- **Session payload is NOT PHP-compatible:**
  - Go stores JSON `{"token","data","flash_new","flash_old","previous_url"}` (`session/session.go` `payload`).
  - PHP stores base64(serialize(array)) with `_token`, `_flash.old/new`, `_previous.url` and `login_web_<sha1>`. Go keeps the auth ID at `_auth.web.id`, old input at `_old_input`, and errors at `errors`.
  - An undecodable payload silently starts an empty session (`session.New`), so **every user is logged out once** on cutover (file/redis/database drivers), and flashed data and intended URLs are lost.
  - The `cookie` driver payload differs too: `{"id","session","expires"}` JSON in `middleware/session.go` `cookiePayload`. PHP cookie sessions are discarded.
- **Database sessions table differs:**
  - `session.CreateTable` (`session/migration.go`) creates `id` string PK, `user_id` bigint nullable indexed, `ip_address` string(45) nullable, `user_agent` text nullable, `payload` longText, and **`last_activity` TIMESTAMP (indexed)**.
  - PHP's table has the same columns but `last_activity` is an INTEGER unix epoch.
  - `DatabaseStore.Read` scans `last_activity` into `time.Time` and compares it with `now - lifetime`. Against a PHP table the integer column either errors or misreads, so **drop/recreate the `sessions` table** (or `TRUNCATE` plus `ALTER last_activity` to a timestamp) in a forward migration before switching `SESSION_DRIVER=database`.
  - For UUID users, build the table yourself with `table.UUID("user_id")`.
  - Rows are upserted and the user ID comes from the session key `_auth.web.id`.
- **`SESSION_ENCRYPT=true`** encrypts the stored payload with the same Encrypter (`middleware/session.go` `storeDriver`). A payload that won't decrypt starts empty.
- **XSRF-TOKEN cookie:**
  - Set on every web response, not HttpOnly, and encrypted by `EncryptCookies` (it isn't in `Except`), like PHP.
  - `X-XSRF-TOKEN` is decrypted with the cookie-name prefix check (`middleware/csrf.go`). The decrypted value must equal the session token, which is a new random 40-char string, so old PHP tokens fail after cutover. Expect a 419 on forms that were open during the cutover.
- **Rate-limit headers:** `X-RateLimit-Limit` / `X-RateLimit-Remaining` on success, plus `Retry-After` and `X-RateLimit-Reset` (unix) on 429 (`rate/rate.go` `Header`). These are the same names as PHP's ThrottleRequests. The counters live in the Go cache under `throttle:…|user:…`/`|ip:…` keys, so PHP counters don't carry over.
- **Inertia session keys:** `inertia.flash_data`, `inertia.clear_history`, `inertia.preserve_fragment` (`inertia/page.go`, "the same as Inertia's Laravel adapter uses"). The payload format still differs (see above).

## Parity notes (data)

- **Timestamp storage per driver** (source: db/values.go:101-108, db/schema_grammar.go:690-700): every `time.Time` is truncated to the connection precision (`DB_TIME_PRECISION`, default 6 = microseconds) and written in UTC. SQLite: text `"2006-01-02 15:04:05.999999999"` in UTC with no zone (trailing zeros trimmed), e.g. `2026-12-01 23:58:36.807358`; a whole-second value is byte-identical to PHP's `Y-m-d H:i:s`. Set `DB_TIME_PRECISION=0` for exact PHP byte parity on shared SQLite DBs (otherwise mixed-precision text still sorts correctly but equality on PHP-written values can fail). Reads accept PHP format, `T` separator, zones, date-only (`parseSQLiteTime`, db/values.go:263-281). Postgres: `Timestamp`/`Timestamps()` create `timestamp(6) without time zone` (PHP: `timestamp(0) without time zone`); no timestamptz builder. Writing microseconds into a PHP-created `timestamp(0)` column makes Postgres ROUND (possibly forward); set `DB_TIME_PRECISION=0` or migrate columns with `.Precision(6).Change()`. MySQL/MariaDB: `datetime(6)` (PHP: `timestamp`). All drivers read back as UTC: a PHP app with non-UTC `APP_TIMEZONE` stored local wall times that Go will read as UTC (shift) — convert data or keep UTC.
- **JSON serialization of timestamps**: models are encoded with `encoding/json/v2` like every response, so `time.Time` encodes RFC 3339 with variable fraction in UTC: `"2026-11-10T09:00:00Z"` / `"2026-11-10T09:00:00.123456Z"` (docs example models.md / model-relationships.md "Serializing join rows"). PHP/Carbon emits `"2026-11-10T09:00:00.000000Z"` (always 6 digits). JS `Date` parses both; exact-string frontend/snapshot/contract tests differ. A custom JSON time type would be needed for byte parity (NOT FOUND in framework). `date.Date` → `"YYYY-MM-DD"`; `numeric.Decimal` → JSON string.
- **migrations table**: name `migrations`, columns `id` (Increments), `migration` (String 255), `batch` (Integer), created only if missing (source: db/migrate.go:71, 217-231) = identical to PHP. Go treats a migration as ran when a row's `migration` equals the `db.Migration.Name`; keep PHP filenames (minus `.php`) as Names and PHP history is honored, new Go migrations get `max(batch)+1`. Rows for PHP migrations not in `All` show as `ran, not registered` (harmless). Each connection has its own table.
- **Framework-owned tables vs PHP skeleton** (Go: cache/migration.go, queue/migration.go, session/migration.go, skeleton database/migrations/*.go; skeleton Names are `0001_01_01_000000_create_users_table`, `0001_01_01_000001_create_cache_table`, `0001_01_01_000002_create_jobs_table` — SAME as PHP, so on an existing PHP DB the Go versions never run and the PHP shapes remain):
  - `users`: identical columns (id, name, email unique, email_verified_at nullable, password, remember_token, timestamps). Go's users migration also creates `sessions`; it does NOT create `password_reset_tokens` (resets are cache-backed).
  - `sessions`: same columns (id string PK, user_id nullable indexed, ip_address(45), user_agent text, payload longText) but `last_activity` is a Timestamp in Go vs integer unix seconds in PHP; PHP `user_id` is `foreignId`, Go `BigInteger`.
  - `cache`: key PK, value mediumText same; `expiration` Timestamp (indexed) in Go vs integer in PHP. `cache_locks`: key, owner same; `expiration` Timestamp+index vs integer.
  - `jobs`: id, queue (indexed), payload longText, attempts; Go `attempts` Integer default 0 vs PHP unsignedTinyInteger; `reserved_at`/`available_at`/`created_at` Timestamps in Go vs unsigned integers in PHP.
  - `failed_jobs`: Go `job_id` string(36) unique vs PHP `uuid` string unique; Go `error` longText vs PHP `exception` longText; Go `failed_at` Timestamp without default vs PHP `useCurrent()`; Go adds index (connection, queue, failed_at); Go `connection`/`queue` are String vs PHP text.
  - `job_batches`: Go lacks `failed_job_ids`; Go `name` nullable; `options` LongText not null vs PHP mediumText nullable; `created_at`/`cancelled_at`/`finished_at` Timestamps vs integers. Go adds `job_batch_jobs` (batch_id, job_id, status; composite PK) with no PHP counterpart.
  - (PHP column shapes above are from the Laravel 11/12 default skeleton migrations; diff against the app's actual `database/migrations/0001_01_01_*.php`.)
  - `password_reset_tokens`: no Go table.
  - Port action: on an existing PHP DB, add a forward migration that drops and recreates `cache`, `cache_locks`, `sessions`, `jobs`, `failed_jobs`, `job_batches` via the Go helpers (contents are transient; sessions/cache payloads aren't cross-compatible anyway) and drops `password_reset_tokens`, BEFORE switching `CACHE_STORE`/`SESSION_DRIVER`/`QUEUE_CONNECTION` to `database`.
- **LIKE escaping**: `WhereLike`/`Where(col, "like", v)` bind the pattern verbatim; `%`, `_`, `\` from user input act as wildcards (source: db/query.go:791-813). Only the search `database` engine escapes: `likeEscaper` escapes `\ % _` with `\` and adds `escape '\'`; Postgres `ilike`, MySQL/MariaDB `lower(col) like lower(?)`, SQLite plain `like` (source: search/query.go:487-529). (PHP's `whereLike` also binds the pattern verbatim, so behaviour matches; Go's search `database` engine escaping is stricter than Scout's.)
- **Bearer tokens in tests**: `client.WithToken(t)` = `WithHeader("Authorization", "Bearer "+t)` on a client sharing the cookie jar (source: webtest/webtest.go:140-142, laraveltest/auth.go:63).
- **DB refresh strategy** (source: laraveltest/database.go:27-60,141-200, docs testing.md): `laraveltest.RefreshDatabase` gives each test PACKAGE (test binary) a numbered persistent copy `<db>_test_N` on Postgres/MySQL (created; user needs CREATE DATABASE), rebuilt from schema dump + migrations only when code/migrations/schema change (fingerprint); each client then runs in one never-committed transaction (requests, factories, `client.Context()` and `Command` share it; app transactions become savepoints; per-statement savepoints). SQLite: `sqlite::memory:` fresh in-memory DB migrated per client. Tests ignore `DB_CONNECTION` (copy named after `DATABASE_URL`). `SeedOnce` seeds committed rows into the copy. No truncation/migrate-fresh per test.

## Parity notes (auth/IO)

- **bcrypt cost and `$2y$`:** default 12 rounds (`hash/hash.go` `Hasher.rounds`), `BCRYPT_ROUNDS` overrides (same as PHP). `Make` emits `$2y$...` (rewrites Go's `$2a$` prefix), so PHP can verify Go hashes. `Check` accepts `$2y$`, `$2b$`, `$2a$`, so existing PHP `users.password` rows work unchanged. `NeedsRehash` is true for any non-`$2y$` prefix or a different cost; `auth.Attempt` rehashes on login. Argon2 hashes are not readable (Check → false): users with argon hashes must reset passwords.
- **Encryption payloads:** wire format identical to PHP (`crypt/crypt.go` `payload` struct, "shared with Laravel's other implementations"): base64(JSON `{"iv","value","mac","tag"}`), CBC = PKCS7 + `mac = hex(HMAC-SHA256(key, iv_b64 . value_b64))`, `tag:""`; GCM = 12-byte IV, `value`/`tag` split, `mac:""`. Fixtures in `crypt/fixtures_test.go` are payloads produced by PHP Laravel for all four ciphers, a previous key, and an `EncryptCookies` cookie, so **PHP → Go decrypt is tested**; Go → PHP works by the same format. Caveat: PHP `Crypt::encrypt()`/`encrypted` casts `serialize()` the value (`s:5:"hello";`), Go `Encrypt` JSON-encodes. So `encryptString` ↔ `EncryptString` and `encrypted:array`/`encrypted:json` casts (PHP JSON-encodes those, then `encryptString`) interchange; plain `encrypted` cast columns and `Crypt::encrypt` payloads decrypt in Go via `DecryptString` to PHP-serialized text you must unserialize (string case: strip `s:N:"..."`). Reuse the same `APP_KEY` and `APP_CIPHER`.
- **Cache table schema:** Go `cache.CreateTables`: `cache(key string PK, value mediumText, expiration timestamp indexed)`, `cache_locks(key PK, owner string, expiration timestamp indexed)` (`cache/migration.go`). PHP: `expiration` is an **integer** Unix time and `value` is PHP-`serialize()`d. Go values are JSON. Not shareable: drop/recreate (or rename) the PHP `cache` tables at cutover; don't point both apps at one store. Default prefix `<app_slug>_cache_` matches PHP's default.
- **Password reset tokens:** stored in the **default cache store** under key `password_reset:web:<userID>` as JSON `{"signature": hmac_sha256(APP_KEY, token+"\n"+email), "created": unix_ms}` (`auth/passwords.go`), 60 min TTL, single use via `CompareAndSwap`. PHP's `password_reset_tokens(email, token=bcrypt, created_at)` table is unused; outstanding PHP reset links stop working at cutover; the table can be dropped.
- **API tokens:** no built-in storage. Docs pattern = SHA-256 hex in a column (`users.api_token`) looked up by `auth.Via` guard. Sanctum's `personal_access_tokens.token` is also hex SHA-256 of the plaintext part of `"{id}|{plaintext}"`, so existing Sanctum tokens can be honored with a hand-written guard (split on `|`, hash, compare, check `expires_at`, load `tokenable_id`). Abilities, `last_used_at` updates: write yourself.
- **401 for unauthenticated:** `auth.ErrUnauthenticated` message "Unauthenticated." (same as PHP), status 401 (`auth/auth.go`). JSON body `{"message":"Unauthenticated."}` (`web/error.go` `errorJSON`; debug mode adds `error`/`trace`). HTML: redirect to route named `login` (saves `url.intended` on GET); with no `login` route, the 401 error page. PHP redirects to `route('login')` the same way.
- **403 body:** `auth.Allow(false)` → `{"message":"This action is unauthorized."}` (PHP same text); `auth.Deny(msg)` → `{"message": msg}`; `DenyAsNotFound` → 404 "Not Found"; `DenyWithStatus(s)` → standard status text. Unverified email → 403 "Your email address is not verified."; HTML gets the built-in error page / your error page (Inertia `ErrorPage`).
- **Verification links:** `{hash}` = hex sha1(email) like PHP; signature is hex HMAC-SHA256 of the link in `?signature=` with `?expires=` (`urls/signed.go` `sign`/`mac`), the same scheme as PHP `URL::temporarySignedRoute`, but cross-compatibility of PHP-issued links (key string form, absolute vs path-only URL) is untested. Treat in-flight PHP links as possibly broken; users can resend.
- **Remember-me / sessions:** cookie name `remember_web` (PHP: `remember_web_<sha1>`), value JSON `{id, token, fingerprint}`, session keys `_auth.web.id`/`_auth.web.fingerprint`. PHP sessions and remember cookies do not carry over: everyone logs in again. `remember_token` column is reused but values are rotated.
- **Pennant data:** `features(id, name, scope, value text, timestamps, unique(name,scope))` matches Pennant's table; values are JSON in both. Scope keys differ: Go `feature.KeyOf("User", id)` → `User|1`, Pennant → `App\Models\User|1`; guests `__laravel_null` (same); Go global = `__laravel_global`. To keep stored PHP values, return `feature.KeyOf(`App\Models\User`, u.ID)` from `FeatureScope` (raw-string kind) or migrate the `scope` column.

## Parity notes (async)

- **`jobs` table** (source: `queue/migration.go`, called from skeleton `database/migrations/0001_01_01_000002_create_jobs_table.go`): `id` (auto ID), `queue` string indexed, `payload` longText, `attempts` integer default 0, `reserved_at` **timestamp** nullable, `available_at` **timestamp**, `created_at` **timestamp**. Same column names as PHP, but PHP uses unsigned-int Unix epochs for `reserved_at`/`available_at`/`created_at` and `tinyInteger` attempts. Not interchangeable with a PHP `jobs` table.
- **`failed_jobs`**: `id`, `job_id` string(36) unique, `connection`, `queue`, `payload` longText, `error` longText, `failed_at` timestamp; index (`connection`,`queue`,`failed_at`). PHP: `id`, `uuid` unique, `connection` text, `queue` text, `payload`, `exception`, `failed_at` timestamp default current. Renamed columns: `uuid`->`job_id`, `exception`->`error`.
- **`job_batches`**: `id` string(36) PK, `name` nullable, `total_jobs`, `pending_jobs`, `failed_jobs`, `options` longText, `created_at`, `cancelled_at` nullable, `finished_at` nullable (all timestamps). PHP has `name` NOT NULL, `failed_job_ids` longText, and int-epoch `created_at`/`cancelled_at`/`finished_at`. Go adds **`job_batch_jobs`** (`batch_id`, `job_id`, `status` string(16), PK both ids); no `failed_job_ids`.
- **Migration-name collision:** the skeleton names the migration `0001_01_01_000002_create_jobs_table`, the same as Laravel's default. On a PHP-created database already recorded in `migrations`, it counts as run and the Go-shaped tables are never created. Write a forward migration that drops/recreates `jobs`, `failed_jobs`, `job_batches` and creates `job_batch_jobs` (after draining the PHP queue) before switching `QUEUE_CONNECTION` to `database`.
- **Payload compatibility: none.** Go payload (source: `queue/payload.go`, `payloadVersion = 1`) is JSON `{"version":1,"id":<UUIDv7>,"job":"app/jobs.ProcessPodcast","data":{...fields...},"dispatched_at":<unix>,"debounce_id","chain","batch","group","deduplication_id","trace","context","hidden_context"}`. PHP's is `{"uuid","displayName","job":"Illuminate\\Queue\\CallQueuedHandler@call","data":{"commandName","command":"O:...serialized PHP..."}}`. `decodePayload` rejects any payload whose `version` != 1, so a Go worker cannot run PHP jobs and PHP cannot run Go jobs. Drain PHP queues (and retry/clear PHP `failed_jobs`) before cutover, or run both workers on separate queues/connections during migration. Queued mail and SMS payloads are additionally encrypted with the app key. Cross-language handoff needs your own job that reads a plain JSON message (e.g. a custom `queue.Driver` or a table you poll).
- **Notifications table:** none. No `database` notification channel exists (source: `notification/` has only mail, plus `sms.Channel` and `slack.Channel` wired in `laravel.go`). PHP's `notifications` table (`id` uuid, `type`, `notifiable_type`/`notifiable_id` morphs, `data` text JSON, `read_at`, timestamps) has no Go counterpart; keep the table and read/write it with your own model, or write a package channel with `notification.NewChannel("database", ...)`.
- **Broadcast auth endpoint:** `POST /broadcasting/auth`, registered under the **web** middleware group (session auth) when `Routes.Channels` is set (source: `router.go`, `routing/channels.go`). Reads `socket_id` and `channel_name` from form or JSON (Echo/pusher-js default). Responds `Cache-Control: no-store, private` with the Pusher-format grant JSON `{"auth":"<key>:<signature>","channel_data":"<json string>"}` (`channel_data` only for presence; source `broadcast/broadcast.go` `Grant`). Refusals are a bare 403; malformed requests 400. PHP's `Broadcast::routes(['middleware' => ['auth:sanctum']])` for token-authenticated SPAs/mobile has no documented equivalent (the route sits on web middleware only). `private-encrypted-*` refused.
- **Broadcast event names:** Go type name (`OrderShipped`) instead of FQCN `App\Events\OrderShipped`; existing Echo code using the default namespace or `.listen('.App\\Events\\OrderShipped')` must change.
- **Workflow tables:** Go-only (`workflow_runs`, `workflow_steps`, `workflow_waits`, `workflow_resumes`, `workflow_attributes`), not in the skeleton's migrations.

# Not available / no direct equivalent

Merged from each part. "source only" = exists in code but undocumented.

## Not available (core)

- IoC container API: `app()->make`, `bind`, `singleton`, `scoped`, contextual binding, auto-wiring, method injection.
- Facades (any `Foo::bar()` static proxies); `Artisan::call()` from code.
- Service provider `register()`/`boot()` split; package auto-discovery; `mergeConfigFrom`; `publishes()` for config/migrations (only `vendor:publish` of views).
- `config('dotted.key')` string lookup, `config()->set()`, `config:cache`, `route:cache`, `optimize`, `config/*.php` files.
- `app.timezone` / app-wide timezone; Carbon / `CarbonImmutable` / `Str::of()` fluent `Stringable`; `Number::format` locale; `Lottery::winner/loser` callbacks.
- `make:*` generators other than `make:command`, `make:job`, `make:migration` (no make:model, make:controller, make:request, make:middleware, make:event, make:listener, make:mail, make:notification, make:policy, make:factory, make:seeder, make:test, make:resource).
- `migrate:rollback`, `migrate:reset`, `migrate:refresh`, `db:wipe` (only `migrate`, `migrate:fresh`, `migrate:status`).
- Artisan signature DSL (`{id*} {--force}`), `$this->argument()/option()`.
- `Process::pool`/`Process::concurrently` (use `task.Run`).
- `action()` URL helper for controllers.
- Maintenance mode docs (exists in source only: `laravel down/up`, `laravel.IsDownForMaintenance`, `middleware.PreventRequestsDuringMaintenance`); no cache-store maintenance driver.
- `Context` facade (dehydrate/hydrate custom data): only `log.With`/`log.WithHidden` + `context.WithValue`.
- Source only (undocumented): `urls.Has`, `urls.TemporarySignedURL`, `urls.TemporarySignedURLUntil`, `urls.Verify`; `numeric.New/FromInt/Parse/MustParse`.

## Not available (HTTP-1)

- `Route::pattern`, `Route::bind`, `->withTrashed()`, `->missing()`, `->scopeBindings()`, `Route::controller()`, `apiResource`, `->shallow()`, resource `names()`/`parameters()` maps, `Route::current()`
- Implicit route-model binding in handler signature (explicit `model.FromRoute` only); auto-derived route names for non-resource routes
- Invokable controllers, controller middleware / `HasMiddleware`, method injection
- Middleware string aliases & `:param` syntax, `terminate()` (use `r.OnFinish`), `$middlewarePriority`
- `$request->input/all/only/except/has/filled/missing/merge/boolean/date/enum`, `$request->file()`, `hasFile`, `userAgent()`, `fullUrlIs()`
- Pipe-string rules, `Validator::make`, `after()`/`withValidator`/`prepareForValidation`/`passedValidation`, lang validation files/`attributes()`, `required_if`/`_with`/`_without`/`_unless`/`accepted_if`/`prohibited_if`/`exclude*` rules (use `rule.When`), `Rule::enum`, `dimensions`, `active_url`, `mimetypes`, `in_array`, `prohibits`, `any_of`, `Password::uncompromised`
- API Resources (`JsonResource`, `ResourceCollection`, `whenLoaded`, `additional`), response macros, `redirect()->away()/action()`, bulk `withHeaders`
- Error-type `report()`/`render()`/`context()` methods, `reportable`/`renderable` registries, `abort_if`/`abort_unless`, `ShouldntReport`
- Paginator `through()`, `fragment()`, `setPageName()`, `useBootstrap()`, request-driven `per_page`

## Not available (HTTP-2)

- Blade itself: `@parent`, `@push`/`@stack`/`@prepend`, `@once`, `@php`, `@inject`, `@env`/`@production` (use `{{if eq config.App.Env "production"}}`), `@props`/`@aware`, anonymous `<x-…>` component tag syntax, `View::composer`/`View::creator`.
- Translation helpers in templates (`__()`, `@lang`, `trans_choice`); no localization doc exists.
- `asset()` / `secure_asset()` helper (use absolute `/path` for `public/` or `viteAsset`).
- `@routes` / Ziggy / Wayfinder route export to JS.
- `Inertia::share()` outside the middleware `Share` func.
- `Cookie::queue()` / queued cookies.
- `session()->increment/decrement/push/remember/missing`; a global `session()` helper.
- Named rate limiters (`RateLimiter::for`, `throttle:name` string middleware); fixed-window limiter semantics.
- Log channels `stack`, `single`, `slack`, `syslog`, `errorlog`, `papertrail`; `Log::channel()` / `Log::build()` on demand; `critical`/`alert`/`emergency` as distinct levels.
- PHP-compatible session payload / `sessions.last_activity` integer schema (see parity notes).

## Not available (data)

- Model-level soft deletes (`SoftDeletes`, `withTrashed`, `onlyTrashed`, `restore`, `forceDelete`, `trashed`, `assertSoftDeleted`); only `table.SoftDeletes()`.
- Global scopes (`addGlobalScope`, `withoutGlobalScope(s)`).
- Accessors/mutators (`Attribute::make`, `get/set*Attribute`), `$appends`, `$visible`, `makeVisible/makeHidden`, `toArray`.
- `$fillable` / `$guarded` / `forceFill` / `fill`.
- `$casts` array, custom cast classes, `AsCollection`, date serialization format per attribute.
- Observer classes; `saving/saved/retrieved/restoring/replicating` events; `withoutTimestamps`, `touch()` (internal `touched` only), `isDirty/getChanges` (only `model.Updated.Changes`).
- Per-model `$connection`, `$primaryKey`/`$keyType`/`$incrementing` overrides (key is always field `ID`).
- `firstOrNew`, `findOr`, `firstOr`, `firstWhere`, `syncWithoutDetaching`, `dissociate`, `push`, `saveMany`, `withDefault`, `withWhereHas`, `$with` default eager loads, `preventLazyLoading` (lazy loading doesn't exist).
- Morph map (`Relation::enforceMorphMap`) as a central registry: per-model `MorphName()` method instead.
- Migration `down()`, `migrate:rollback`, `migrate:reset`, `migrate:refresh`.
- Schema: `timestampTz`, `timestampsTz`, `dateTimeTz`, `softDeletesTz`, `foreignIdFor`, `password_reset_tokens` helper.
- Query builder: `dd()/dump()`, `whereAny/whereAll`, named bindings, automatic LIKE escaping.
- Scout: `toSearchableArray`, Algolia driver, `makeAllSearchable()` (use `search:import`).
- Testing: `DatabaseMigrations`, `DatabaseTruncation`, `LazilyRefreshDatabase`, `DatabaseTransactions` variants, `Carbon::setTestNow` (use `client.Travel*`).
- Custom JSON time format matching Carbon (`.000000Z`).

## Not available (auth/IO)

- Multiple guards / `Auth::guard('admin')` / more than one `auth.Session` per app
- Sanctum: `personal_access_tokens`, `createToken`, token abilities, SPA cookie auth, `auth:sanctum`
- Passport / OAuth server
- `password.confirm` middleware / `RequirePassword` / `password.confirmed_at`
- `Gate::define`, `Gate::before`/`after` (global), policy registration/discovery, `can:` route middleware, `@can` without `ViewFuncs` registration
- `Password::broker()` (multiple brokers), password status constants, `Password::defaults()`, `password_reset_tokens` table
- `MustVerifyEmail` interface, `Registered` event auto-sending verification
- Socialite OAuth1 (Twitter), `->stateless()`
- Argon2 / argon2id hashing driver
- `Cache::forever` / `rememberForever` (ttl<=0 deletes), cache tags, `Cache::decrement` (use negative `Increment`), `Cache::many` with defaults
- Redis key prefix option
- `Feature::someAreActive` / `allAreActive`, class-based Pennant features
- File visibility (`setVisibility`, `getVisibility`), `append`/`prepend`, FTP/SFTP disks, `storage:link` (not needed)
- `Http::macro`, `Http::pool` (use `task.Run`/`task.Map`), `Http::withMiddleware` (use `BeforeSending`/`AfterResponse`/`Transport`)

## Not available (async)

- Unique jobs (`ShouldBeUnique`, `uniqueId`, `uniqueFor`, `ShouldBeUniqueUntilProcessing`): only debouncing (`DebounceFor`/`DebounceID`, latest wins) exists.
- Built-in job middleware `WithoutOverlapping`, `RateLimited`/`RateLimitedWithRedis`, `ThrottlesExceptions`, `Skip`: write `queue.Middleware` funcs (rate limiting via `rate.Attempt` is built into release handling).
- `ShouldBeEncrypted` for arbitrary jobs (only queued mail/SMS are encrypted).
- `dispatchIf`/`dispatchUnless`/`dispatchAfterResponse`; `Bus::dispatchChain` closures; closures as jobs (`dispatch(function () {...})`).
- Worker flags `--tries`, `--timeout`, `--backoff`, `--memory`, `--rest`, `--once`; commands `queue:listen`, `queue:monitor`, `queue:prune-failed`, `queue:table`/`queue:failed-table`/`queue:batches-table`.
- Queue drivers `beanstalkd`, `null`; Horizon.
- Event subscribers (`subscribe()`), string wildcard listeners (`'orders.*'`), `make:event`, `make:listener`, `make:mail`, `make:notification`, `event:list`.
- Model events other than `Created`/`Updated`/`Deleted` (no `creating`, `saving`, `saved`, `updating`, `deleting`, `retrieved`, `restored`, `forceDeleted`); observers.
- Notification channels `database` and `broadcast`; `notifications` table, `Notifiable` trait (`notify()`, `notifications()`, `unreadNotifications`, `markAsRead`); `Notification::route` beyond `notification.Routes`; `shouldSend`; Vonage/Twilio/other SMS providers.
- Mail transports SMTP, sendmail, Mailgun, Postmark, `array`; Markdown mail (`markdown:` content), `Mail::alwaysTo`, `Mailable::locale`.
- Broadcast drivers Pusher (as a named driver; works via `Driver: "reverb"` + URL), Ably, Redis; encrypted private channels; `Broadcast::routes` with custom (e.g. Sanctum) middleware; broadcast auth for token-only clients.
- Reverb horizontal scaling / production server mode; `reverb:restart`.
- Scheduler `timezone()`, `evenInMaintenanceMode()`, `runInBackground()` (implicit), `emailOutputTo`, `pingBefore`/`thenPing`, `description()`, `schedule:test`.

# Go-only features

## Go-only (core)

- `context.Context` everywhere; `r` is a ctx; `app.Context(ctx)` for custom mains.
- `laravel.Once` / `laravel.OnceFor` (per-request memoization, goroutine-safe, generic).
- `task` package: `Run`, `Both`, `NewGroup`, `First`, `Map`, `Each`, `Timeout` (-> 504), `Sleep`, `Go`.
- Ticks (`laravel.Tick`, `laravel.Host`, `laravel.CurrentHost`, `RunOnShutdown`, `WithTicks`).
- `r.Background` / `laravel.Background` with graceful-shutdown wait; `r.OnFinish`.
- `log.WithHidden`/`log.Hidden[T]` (values carried to jobs but not logged).
- `head` package with `jsonld` structured data and Inertia `serverHead`.
- `date.Date` calendar-date type; app-controllable clock via `date.Now(ctx)`.
- Startup validation that lists every bad env var / duplicate route / package error at once.
- `SERVER_MAX_CONNECTIONS`, `SERVER_SHUTDOWN_TIMEOUT`, built-in `/up` health route before middleware.
- Version-matched docs bundled in the module + `docs-path.sh`.
- Package assets served from `embed.FS` at `/vendor/<ns>/` with content hash.

## Go-only (HTTP-1)

- `laravel.Routes{Bare: ...}` route set with no group/prefix/session; route funcs receive `*config.Config`
- `route.Handle` for std `http.Handler`; `web.WrapMiddleware` for std `func(http.Handler) http.Handler`; app is itself an `http.Handler`
- Per-route `Limits(web.Limits{Body, Uploads, Fields, Files})` / `web.NoLimit` and `Timeout(d)` (default 30s -> 503); `route.WithHead(head.Head{...})`
- Ambiguous-route detection at startup with file:line; constraints are `func(string) bool`
- Typed input binding (`r.Bind/BindInto/Query/QueryInto/JSON/JSONInto`), `transform:"lowercase|uppercase"` tag, `r.Transform` middleware hook
- `validation.Sometimes[T]` PATCH semantics; field-pointer rules (compile-checked); Go-type implicit validation (`date.Date`, `time.Time`, `netip.Addr`, `numeric.Decimal`); `.Invalid(msg)` for type-check message; `validation.Validate(ctx, &v)` without request
- Upload content sniffing (`ContentType()`/`Extension()` from bytes)
- `web.StreamJSON`/`web.JSONStream`, `web.StreamEvents`/`web.EventStream` with `web.Partial` view-rendered SSE
- `r.Report(err)` report-and-continue; `web.StatusOf`, `web.PublicMessage`; `location` + `type` on error logs; `web.Responder` interface; `Errors.Respond` post-processor
- `middleware.CacheHeaders{Public, Private, MaxAge, SharedMaxAge, NoStore, ETag}`; `SecurityHeaders` default; 403 `Origin mismatch.` CSRF origin check
- Source only: `(*Router).JSON()` (force JSON errors for a group), `r.PeekBody`, `r.ParseInput`, `(*Response).Then`

## Go-only (HTTP-2)

- `web.View(...).Fragment("form").WithErrors(invalid)` renders a single `{{define}}` block, for htmx.
- `view.Share` is request-scoped shared data; `{{shared "k"}}`.
- Template helpers with no Blade equivalent: `merge` (attribute bags), `render` (block → HTML for component slots), `groupBy`/`batch`/`pluck`/`seq`/`sum`, `compactForHumans`, `dump` (debug-only).
- `AssertRenders(view, data)` whole-page diff; `AssertSee` matches escaped text.
- `inertia.RenderPage` typed page structs (`inertia.Page` interface); `route.Inertia`/`route.View` handler-less routes.
- `inertia.Middleware{ErrorPage: "Error"}` renders errors through an Inertia page; `RootID`; `AllErrors`; `PreserveBigIntegers` (`{"$bigint": …}`).
- Live props (`.Live`, `.LiveOn`, `.Throttle`, `BroadcastProps`) tied to broadcasting.
- Head metadata sent as the reserved `head` prop + `serverHead: true` client option; `{{.Head}}` in the root view.
- CSRF `Sec-Fetch-Site` origin check, `AllowSameSite`, `OriginOnly` (403 instead of 419).
- Throttle `WithBucket` / `WithKey` / `Globally` / `WithLimits`; `TooManyAttemptsError.On(field, msg)` → validation error; rate-limited jobs auto-release.
- `log.With` / `log.WithHidden` context propagated into dispatched jobs; per-package log levels (`LOG_LEVEL=info,sms=debug`); per-channel level/format; `laravel-cloud-socket` channel; `LogHandler`/`Logger` options.
- Built-in OpenTelemetry tracing with auto spans and data redaction; `tracing.Start`; `TracerProvider` option.
- `vite.WithCSPNonce` / `{{cspNonce}}`; Vite Plus toolchain (`vp dev/build/check`).

## Go-only (data)

- Column names checked against the model at clause time (panic with the valid column list); relationship names likewise.
- `db:",embed"` value objects across several columns; `db:",uuid"` / `db:",ulid"` key generation; `db:",default"` to defer to DB defaults.
- `crypt.Encrypted[T]` refuses JSON encoding unless `json:"-"` (secret-leak guard).
- `validation.Sometimes[T]` in `db.Values` for true PATCH semantics.
- `model.Changes{Attached, Detached, Updated}` from Sync/Toggle; `model.Updated[T].Changed("col")` with Old/New.
- `WithQuery`/`LoadQuery` limits apply per parent (`LimitPer` on raw queries); `of_many=max:col` on has_one/morph_one/has_one_through.
- Typed aggregate fields (`model:"count"`, `sum=`, `avg=`, `min=`, `max=`, `exists=`).
- `db.TransactionWithAttempts`, `db.AfterCommit`, `db.Concurrent`, `db.Outside`, `db.FailureOf` classification, `db.Open` for runtime databases, `PreventStaleDatabaseReads` middleware, `db.Writer`/`db.ReadFromWriter`.
- `WhereDistinctFrom`/`WhereNotDistinctFrom`, `WherePast/Future/Today/...`, `WhereVectorSimilarTo`/`OrderByVectorDistance`, `db.FullText` with modes, `UpsertSet`+`db.Excluded`, `InsertReturning/UpdateReturning/DeleteReturning`.
- Migrations compile into the binary, per-migration `NoTransaction`, migration lock, `schema:dump` embedded via `Options.Schema`, `migrate:status` "ran, not registered"/"out of order".
- Factory `Recycle` with slices (random pick), `HasWith`/`AttachWith` join values, deterministic per-test faker seed, `client.InsertMany` batched inserts.
- Search: semantic/hybrid search (`Semantic`, `Hybrid`, `Weights`, `MinSimilarity`), `SearchEmbedder`, Turbopuffer engine, `discard` engine, debounced queued syncs with row locks.
- Test DB copies per package with fingerprint-based rebuild; `client.NewBrowser()` second cookie jar; `AssertJSONMatches` fails on unchecked keys.

## Go-only (auth/IO)

- Compile-time-checked abilities (`auth.Ability[U]` / `auth.GuestAbility[U]` function values) and `auth.AuthorizeFor`/`auth.Allows` for non-user subjects
- Password-hash fingerprint in every session and remember cookie: any password change logs out other devices automatically
- `hash.Password` rule (72-byte limit) and `hash.ErrTooLong`
- `crypt.Encrypted[T]` generic encrypted columns with `UsesPreviousKey()` and JSON-refusal
- `cache.Flexible` with background refresh on a non-cancelled ctx, `cache.Memo`, `failover` store, `discard` store, `CompareAndSwap`, lock `Refresh`/`RefreshFor`, DB cache writes joining transactions, debug cache logging
- `redis.From(ctx).Add/Remove` runtime connections
- `feature.Define` typed scopes and rich values, `.Before`, `.ForGuests()`, `feature.Load`, `feature.Find`/`Set`, `feature:purge --except-defined`
- Read-through disks with promotion, `TemporaryUploadURL`, local temporary URLs signed with APP_KEY, built-in S3 signing (no SDK), Laravel Cloud buckets auto-added
- HTTP client `URLParameters` placeholders, `TotalTimeout`, `Retry-After` honoring, `Stream` + `httpclient.Events` (SSE), `AnswerFunc`/`NewSequence` fakes, `AllowStrayRequests` patterns

## Go-only (async)

- Durable workflows (`go.laravel.com/workflow`): replayed `Handle`, `run.Step`/`Do`/`Go`/`Sleep`/`WaitFor`/`Inbox`, typed tokens, signed resume/webhook URLs, `StartOnce`, attributes, `PurgeWhenFinished`, `workflow:*` commands, `workflowtest`.
- Transaction-aware dispatch everywhere by default (jobs, chains, batches, events, broadcasts, queued mail/SMS/notifications, workflow starts/resumes); `laravel.ListenAtDispatch` / `AtDispatch()` opt-out.
- Debounced jobs and listeners (`DebounceFor`, `MaxWait`, `DebounceID`); `RetryFor` + `MaxErrors`.
- `queue:"model"` tag with `FailWhenMissingModels`; `JobName()` for rename-safe payloads; `--concurrency` goroutine workers; SQS overflow to cache and FIFO `OnGroup`/`DeduplicationID`; `queue:pause`/`queue:continue`.
- `client.Attempt(job, queuetest.Number(n), queuetest.InBatch())` single-attempt job testing; fakes round-trip JSON; `queuetest.TestDriver` driver contract test.
- Interface-typed listeners (receive every event implementing the interface); `event.Muted(ctx)`; `laravel.Background` / `r.Background` in-process background work; `model.Updated[T].Changed(col)`.
- Built-in local Reverb server in the binary (`reverb:start`, TLS, multi-app); `broadcast.Send` one-off broadcasts; `BroadcastQueue()`, `BroadcastVia()`; Inertia live props via `BroadcastProps`.
- Notifications built per notifiable with compile-time-typed notifiable; message `Validate()` at build time; per-channel queued jobs; package channels via `notification.NewChannel`.
- Mail: `html/template` components with auto-generated text body, `mail.Render` previews, Resend templates/topics, failover mailer, encrypted queued mail, tracing spans.
- Slack interactive actions (`slack.Interactions`, typed action structs, `Reply`/`Update`/`Delete`), OAuth install helpers, Block Kit validation, `BuilderURL()`.
- Scheduler sub-minute tasks with `schedule:interrupt`, `Blocking()` ordering, `Exec`/`Shell`, `UseCache`, task events, ticks for in-process repetition.

# Commands

- Install CLI: `curl -fsSL https://laravel.com/install.sh | sh` (Windows: `powershell -ExecutionPolicy Bypass -c "irm https://laravel.com/install.ps1 | iex"`); check `laravel --version` starts with `Laravel CLI` (Herd/Composer installer may shadow it).
- Create app: `laravel new example-app` and pick Go, or non-interactive `laravel new example-app --go`. Requires Go 1.27+, Node LTS, Git. Module is named `app`; CLI generates `APP_KEY`, `.env`, installs npm deps, compiles.
- Switch DB: replace `postgres.Driver` with `sqlite.Driver`/`mysql.Driver` (import `go.laravel.com/db/sqlite`/`db/mysql`), then `go mod tidy`.
- Run: `laravel dev` (server+queue+Vite) or `laravel serve` (`--host`, `--port`); binary: `./app` (no args = serve).
- Migrate: `laravel migrate` (offers to create DB), prod `./app migrate --force`; `laravel migrate:fresh`, `laravel migrate:status`, `laravel db:seed`, `laravel make:migration`.
- Test: `go test ./...` (`-count=1`, `-run`, `-race`).
- Routes: `laravel route:list` (`--json`, `--path`, `--name`, `--method`, `--middleware`).
- List/help: `laravel list`, `laravel help <cmd>`, `laravel <cmd> --help`.
- Fallback without CLI: `go run . <cmd>` (e.g. `go run . route:list`, `go run . queue:work`); built binary: `./app <cmd>`.
- Generators: `laravel make:command posts:prune`, `laravel make:job ProcessPodcast` / `laravel make:job orders.Fulfill`, `laravel make:migration --create=posts <name>`.
- Version-matched docs: `.agents/skills/writing-laravel-go-apps/scripts/docs-path.sh` (prints `go list -m -f '{{.Dir}}/docs' go.laravel.com`); start at `<docs>/documentation.md`.
- Verify: `gofmt -w . && go vet ./... && go test ./... && npm run types:check && npm run check`.
- `route:list` includes `GET|HEAD /up` (health check, first row) and framework routes (`POST /broadcasting/auth`, `/_workflow/resume`, storage disk) when those features are configured; see Parity traps.
- Queue/schedule/other built-in command names: see the Queues: workers, Task scheduling and Console commands sections (`laravel list` is authoritative).

# Skeleton contents to strip before porting

`laravel new <app> --go` produces these example pieces (verified in the skeleton). Remove or replace them; keep the wiring files.

| File | Example content | Action |
|---|---|---|
| `routes/web.go` | `route.Get("/", welcome.Show)` + a `route.Fallback` returning `web.Abort(404)` | replace routes; keep `Web(route *routing.Router, cfg *config.Config)` signature; drop the fallback unless the PHP app has one |
| `routes/api.go` | `route.Get("/version", version)` returning `{"laravel": laravel.Version}` | delete the route (and `version` func) |
| `routes/channels.go` | `channel.Private("example-channel", ...)` returning `true` | delete; remove `Channels` from `laravel.Routes` if the PHP app has no broadcasting (else `/broadcasting/auth` is mounted) |
| `handlers/welcome/welcome.go` | `inertia.Render("Welcome", inertia.Props{"laravelVersion": ...})` | delete package |
| `resources/js/pages/Welcome.tsx` | welcome page | delete; keep `Error.tsx` if `inertia.Middleware{ErrorPage: "Error"}` stays |
| `resources/images/{sky.webp,laravel.svg}` | welcome-page images | delete |
| `events/example.go` | `type ExampleEvent struct{ ID uint64 }` | delete |
| `listeners/example.go` | `HandleExample(ctx, events.ExampleEvent) error` | delete; empty `listeners.All` (`listeners/listeners.go` lists `laravel.Listen(HandleExample)`) |
| `jobs/jobs.go` | `var All = []any{}` | keep (registry) |
| `commands/inspire.go` | `Inspire` command (`inspiring.Quote()`) | delete; remove `&Inspire{}` from `commands.All` in `commands/commands.go` |
| `commands/schedule.go` | `s.Command("inspire").Hourly()` | replace with the PHP app's `routes/console.php` schedule |
| `bootstrap/app.go` | `share` passes `name` and `status` props; middleware `auth.Session[models.User]{}`, `inertia.Middleware{Share: share, ErrorPage: "Error"}` | adapt `share` to the PHP `HandleInertiaRequests::share`; drop Inertia middleware for API-only apps |
| `tests/feature/welcome_test.go` | `AssertInertia("Welcome")` | delete |
| `tests/feature/api_test.go` | `GetJSON("/api/version")` | delete |
| `database/seeders/seeders.go` | `database` seeder creating "Test User" / `test@example.com` via `factories.User` | replace with the PHP `DatabaseSeeder` |
| `database/factories/user.go`, `models/user.go` | default `User` model/factory | adapt to the PHP `users` columns |
| `database/migrations/0001_01_01_00000{0,1,2}_*.go` | users(+sessions), cache, jobs tables; names equal Laravel's defaults | keep names if porting onto a PHP DB (history honored), see Parity traps for the shape mismatch |
| `.env.example` | `DATABASE_URL=postgres://...`, `SESSION_DRIVER=database`, `CACHE_STORE=database`, `QUEUE_CONNECTION=database`, `LOG_CHANNEL=stderr` | copy PHP values; `LOG_CHANNEL=stack`/`single` refuses to boot |
| `bootstrap/app.go` `Drivers` | `postgres.Driver` | switch to `sqlite.Driver` / `mysql.Driver` to match the PHP DB, then `go mod tidy` |

Keep: `main.go`, `bootstrap/app.go`, `services/services.go`, `resources/resources.go`, `resources/views/app.html`, `resources/js/app.tsx`, `resources/css/app.css`, `tests/tests.go`, `database/schema/schema.go`, `vite.config.ts`, `package.json`, `.agents/skills/`, `AGENTS.md`.

## Addenda from the Go trial port (verified on go.laravel.com v0.1.0)

- **Raw response bytes:** no `web.Raw`/`web.Bytes`. Build `&web.Response{Status: s, Header: http.Header{"Content-Type": {"application/json"}}, Body: b}` (exported fields, `web/response.go:28`).
- **`r.PeekBody(n)`** (`web/body.go:64`) reads the body without consuming it: the way to read JSON in middleware, and on GET (PHP's `input()` reads JSON bodies on any method).
- **Scalar queries:** `db.SelectOne[int64](ctx, "select count(*) from ...")` (`db/context.go:181`) scans into a scalar, not only structs.
- **No-op updates:** `model.Update` dirty-checks and skips `updated_at` when nothing changed (`model/write.go`), like Eloquent's `isDirty`, so `updatedAt` stays identical.
- **Factory states:** the definition's states are `func(*factory.Faker, *M)` (`factory/factory.go:18,58`); `laraveltest.Client.Create[M](f, states ...func(*M))` (`laraveltest/factory.go:27`) takes `func(*M)`. Creating a parent inside a state fails with `db: a nested transaction on this transaction`; create parents first.
- **Optional auth:** `auth.Via` 401s on a nil user (`auth/middleware.go:90-118`); `auth.User[T](ctx)` panics without a guard in ctx (`auth/auth.go:69`). Resolve optional users in your own API-stack middleware under your own ctx key.
- **Storage routes:** `mountDisks` (`storage.go:21`) adds `ANY <Mount>/{fallback...}` for each `config.LocalDisk` with a `Mount`; clear `Mount` in `Options.Configure` to drop them.
- **405 body:** compact `{"message":"Method Not Allowed"}`; the allowed methods are on `(*web.Error).Header["Allow"]` (`routing/table.go:379`). Laravel 9 wording is "…is not supported for this route. Supported methods: …".
- **Relation order:** without `orderBy`, rows come back in the query plan's order (e.g. via a unique `(article_id, tag_id)` index), not insertion order. Mirror Eloquent's SQL shape for byte parity.
- **Test client floats:** `float64(123.0)` JSON-encodes as `123`, so PHP data-provider cases built on `123.0` need a raw body.
- **Laravel 9 validation semantics** a hand-written validator must reproduce: presence vs implicit rules, `sometimes`, `nullable`, `unique` only when no earlier rule failed, stop after an implicit failure, `getSize` per numeric/array/string, raw wildcard display names, the "(and N more errors)" summary suffix, and `Password::min` running its own `string|min`. `validated()` with both `tags` and `tags.*` rules returns the list once; setting each dotted key turns it into an object.
