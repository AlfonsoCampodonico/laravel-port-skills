# laravel-port-skills

Skills for porting apps between Laravel PHP, [Laravel for Go](https://github.com/laravel/go) and [Laravel for Rust](https://github.com/laravel/rust), for Claude Code, Codex, or Cursor.

| Skill | From | To |
|---|---|---|
| `port-laravel-to-rust` | Laravel PHP | Laravel for Rust |
| `port-laravel-to-go` | Laravel PHP | Laravel for Go |
| `port-go-to-rust` | Laravel for Go | Laravel for Rust |
| `port-rust-to-go` | Laravel for Rust | Laravel for Go |

They don't transliterate code. Each one keeps the app's behaviour and data (routes, status codes, JSON shapes, validation messages, schema, existing tokens) and lets the code take the target framework's shape.

## Install

### Codex and Cursor

From the project's Git repository, run this once per skill with the GitHub CLI. Both agents read installed skills from `.agents/skills/<skill>/`.

```sh
gh skill install AlfonsoCampodonico/laravel-port-skills port-laravel-to-rust --agent codex --scope project
```

For a manual install, copy the skill's folder from `skills/` into the project's `.agents/skills/`, or into `~/.agents/skills/` for all local projects.

Start a new chat in the project. Use `$port-laravel-to-rust` in Codex or `/port-laravel-to-rust` in Cursor (or another skill's name), followed by a request such as “inventory this app and draft a port plan.”

### Claude Code

Run these commands in Claude Code.

```
/plugin marketplace add AlfonsoCampodonico/laravel-port-skills
/plugin install laravel-port-skills@laravel-port-skills
```

Or copy a folder from `skills/` into `~/.claude/skills/` (every project) or a repo's `.claude/skills/` (one project).

Then ask in plain words, e.g. "port this Laravel app to Laravel Go" or "how does Eloquent's whereHas map to the Rust framework?".

## What they do

1. **Inventory** the source app (`scripts/inventory.sh`): routes with their source, handlers, models, migrations, jobs, policies, packages, custom guards and token formats, and the things that usually need a decision.
2. **Record a baseline**: the source test suite and a fresh schema dump.
3. **Plan** the port: a mapping per item, a package audit, and the gaps, which are left for you to decide.
4. **Scaffold** the target app and strip the skeleton's examples.
5. **Port** in dependency order: config, migrations, models, services, auth, validation, handlers and routes, views, jobs, commands, tests.
6. **Prove parity**: route and schema diffs, ported tests with a mutation check, and an in-process request replay (`scripts/parity/`) that diffs every response against the source app byte for byte, with no servers needed.

Each skill's `references/` maps the source framework's idioms to the target's, lists what doesn't exist yet, and says what survives a cutover on a shared database and `APP_KEY` (sessions, reset links, queued jobs and more do not).

## License

MIT. The references summarise the [laravel/rust-framework](https://github.com/laravel/rust-framework) and [laravel/go](https://github.com/laravel/go) documentation, both MIT licensed by Laravel Holdings Inc.
