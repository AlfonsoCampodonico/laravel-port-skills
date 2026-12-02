# laravel-rust-port

A skill for porting Laravel PHP apps to [Laravel for Rust](https://github.com/laravel/rust) with Claude Code, Codex, or Cursor.

It doesn't transliterate PHP into Rust. It keeps the app's behaviour and data (routes, status codes, JSON shapes, validation messages, schema, existing tokens) and lets the code take the Rust framework's shape: extractors instead of controllers, typed `Inject<T>` instead of autowiring, `#[model]` structs, typed config, `Result` instead of exceptions.

## Install

### Codex and Cursor

From the Laravel project's Git repository, run this once with the GitHub CLI. Both agents read the installed skill from `.agents/skills/port-laravel-to-rust/`.

```sh
gh skill install AlfonsoCampodonico/laravel-rust-port port-laravel-to-rust --agent codex --scope project
```

For a manual install, copy the entire `skills/port-laravel-to-rust` folder into the project's `.agents/skills/`, or into `~/.agents/skills/` for all local projects.

Start a new chat in the Laravel project. Use `$port-laravel-to-rust` in Codex or `/port-laravel-to-rust` in Cursor, followed by a request such as “inventory this app and draft a port plan.”

### Claude Code

Run these commands in Claude Code.

```
/plugin marketplace add AlfonsoCampodonico/laravel-rust-port
/plugin install laravel-rust-port@laravel-rust-port
```

Or copy `skills/port-laravel-to-rust` into `~/.claude/skills/` (every project) or a repo's `.claude/skills/` (one project).

Then ask for it in plain words, e.g. "port this Laravel app to Laravel Rust" or "how does Eloquent's whereHas map to the Rust framework?".

## What it does

1. **Inventory** the PHP app (`scripts/inventory.sh`): routes with their source, controllers, models, migrations, jobs, policies, packages, exception rendering, translation overrides, and the things that usually need a decision.
2. **Record a baseline**: the PHP test suite and a fresh schema dump.
3. **Plan** the port: a mapping per item, a package audit, and the gaps, which are left for you to decide.
4. **Scaffold** a Laravel for Rust app, with or without the `laravel` CLI, and strip the skeleton's examples.
5. **Port** in dependency order: config, migrations, models, services, auth, validation, handlers and routes, views, jobs, commands, tests.
6. **Prove parity**: route and schema diffs, ported tests with a mutation check, and an in-process request replay (`scripts/parity/`) that diffs every response against the PHP app byte for byte, with no servers needed.

`references/concept-map.md` maps each PHP Laravel idiom to its Rust equivalent, and also lists what doesn't exist yet.

## License

MIT. The concept map summarises the [laravel/rust-framework](https://github.com/laravel/rust-framework) documentation, which is MIT licensed by Laravel Holdings Inc.
