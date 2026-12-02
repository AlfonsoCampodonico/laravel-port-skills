#!/usr/bin/env bash
# Inventory a Laravel for Go or Laravel for Rust app before porting it to the other.
# Usage: inventory.sh [path-to-app]   (prints Markdown to stdout)
# Detects the framework from go.mod (go.laravel.com) or Cargo.toml (laravel-rust).
set -uo pipefail

ROOT="${1:-.}"
cd "$ROOT" || { echo "no such directory: $ROOT" >&2; exit 1; }

if [ -f go.mod ] && grep -q 'go.laravel.com' go.mod; then
  FW=go
elif [ -f Cargo.toml ] && grep -q 'laravel-rust' Cargo.toml; then
  FW=rust
else
  echo "not a Laravel for Go or Laravel for Rust app: $ROOT" >&2; exit 1
fi

section() { printf '\n## %s\n\n' "$1"; }

# list <title> <ext> <dir...>
list() {
  local title="$1" ext="$2"; shift 2
  local found
  found=$(find "$@" -type f -name "*.$ext" ! -name '*_test.go' 2>/dev/null | grep -v '/target/' | sort)
  section "$title ($(printf '%s' "$found" | grep -c .))"
  [ -n "$found" ] && printf '%s\n' "$found" | sed 's/^/- /' || echo "_none_"
}

echo "# Port inventory: $(basename "$(pwd)") (Laravel for $FW)"
echo
echo "Generated $(date -u +%Y-%m-%dT%H:%MZ)."

section "Framework version"
if [ "$FW" = go ]; then
  grep -E '^(go |\s*go\.laravel\.com|replace)' go.mod | sed 's/^/- /'
  command -v go >/dev/null && go list -m -f '- resolved: {{.Path}} {{.Version}} {{.Dir}}' go.laravel.com 2>/dev/null
else
  grep -E 'laravel-rust' Cargo.toml | sed 's/^/- /'
  [ -f Cargo.lock ] && awk '/name = "laravel-rust"/{getline; print "- locked: laravel-rust " $3}' Cargo.lock | tr -d '"'
fi

section "Database driver and env"
if [ "$FW" = go ]; then
  grep -nE '(postgres|sqlite|mysql)\.Driver' bootstrap/*.go 2>/dev/null | sed 's/^/- /'
else
  grep -nE 'database-(postgres|sqlite|mysql)' Cargo.toml | sed 's/^/- /'
fi
[ -f .env.example ] && grep -E '^(APP_URL|DB_|DATABASE_URL|QUEUE_CONNECTION|CACHE_STORE|SESSION_DRIVER|BROADCAST_|MAIL_MAILER|FILESYSTEM_DISK)' .env.example | sed 's/^/- /'

section "Routes"
if [ "$FW" = go ]; then cmd="go run . route:list --json"; else cmd="cargo run --quiet -- route:list --json"; fi
echo "From \`$cmd\` (builds the app; slow the first time):"
echo
routes_file=$(mktemp 2>/dev/null || echo "${TMPDIR:-.}/routes.$$.json")
if $cmd > "$routes_file" 2>/dev/null && [ -s "$routes_file" ]; then
  python3 -I "$(dirname "$0")/parity/routes.py" table "$routes_file" || echo "_route:list did not return JSON; read the route files_"
  echo
  echo "Raw JSON kept for the route diff in step 5: copy it before it's gone (\`$cmd > source-routes.json\`)."
else
  echo "_route:list failed; read the route files below._"
fi
rm -f "$routes_file"

if [ "$FW" = go ]; then
  list "Route files"        go routes
  list "Handlers"           go handlers
  list "Middleware"         go middleware handlers/middleware
  list "Models"             go models
  list "Services"           go services
  list "Jobs"               go jobs
  list "Events"             go events
  list "Listeners"          go listeners
  list "Commands"           go commands
  list "Migrations"         go database/migrations
  list "Seeders"            go database/seeders
  list "Factories"          go database/factories
  list "Policies"           go policies models
  list "Tests"              go tests
  section "Registration (bootstrap/app.go)"
  grep -nE '(Jobs|Listeners|Commands|Migrations|Seeders|Features|Morph|Schedule|Middleware|Services)\b' bootstrap/*.go 2>/dev/null | sed 's/^/- /' || echo "_none_"
  # Go tests: *_test.go were excluded above; list them on their own.
  section "Go test files"
  find . -name '*_test.go' -not -path './node_modules/*' | sort | sed 's/^/- /'
else
  list "Route files"        rs src/routes
  list "Handlers"           rs src/http/handlers
  list "Middleware"         rs src/http/middleware
  list "Models"             rs src/models
  list "Services"           rs src/services
  list "Jobs"               rs src/jobs
  list "Events"             rs src/events
  list "Listeners"          rs src/listeners
  list "Console / schedule" rs src/console
  list "Config"             rs src/config
  list "Migrations"         rs database/migrations
  list "Seeders"            rs database/seeders src/database/seeders
  list "Factories"          rs database/factories src/database/factories
  list "Policies"           rs src/policies
  list "Tests"              rs tests
  section "Registration (src/app.rs)"
  grep -nE 'with_[a-z_]+|\.(job|listener|command|schedule|middleware|singleton|instance)\(' src/app.rs 2>/dev/null | sed 's/^/- /' || echo "_none_"
  section "Attribute macros in use"
  grep -rhoE '#\[(laravel::)?[a-z_]+' src 2>/dev/null | sort | uniq -c | sort -rn | sed 's/^/- /'
fi

section "Other packages and modules (not covered above; read each)"
if [ "$FW" = go ]; then
  known=" routes handlers middleware models services jobs events listeners commands database policies tests bootstrap config resources public storage node_modules vendor "
  for d in */; do n=${d%/}; case "$known" in *" $n "*) ;; *)
    c=$(find "$n" -name '*.go' ! -name '*_test.go' 2>/dev/null | wc -l | tr -d ' '); [ "$c" -gt 0 ] && echo "- $n/ ($c files)";; esac; done
else
  known=" routes http models services jobs events listeners console config database policies app.rs main.rs lib.rs testing.rs "
  for f in src/*; do n=${f#src/}; case "$known" in *" $n "*) ;; *)
    c=$(find "$f" -name '*.rs' 2>/dev/null | wc -l | tr -d ' '); echo "- src/$n ($c files)";; esac; done
fi

section "Frontend"
pages=$(find resources/js -type f -ipath '*/pages/*' 2>/dev/null | sort -fu | wc -l | tr -d ' ')
echo "- Inertia pages: $pages"
[ -f package.json ] && for p in @inertiajs/react @inertiajs/vue3 @inertiajs/svelte react vue svelte tailwindcss vite vite-plus; do
  grep -q "\"$p\"" package.json && echo "- $p $(grep -oE "\"$p\": *\"[^\"]+\"" package.json | sed 's/.*: *//')"
done
find resources/views -type f 2>/dev/null | sed 's/^/- view: /'

section "Non-framework dependencies (each needs an equivalent on the other side)"
if [ "$FW" = go ]; then
  awk '/^require \(/{f=1;next} f&&/^\)/{f=0} f&&!/indirect/{print "- " $1 " " $2}' go.mod | grep -v 'go.laravel.com'
else
  awk '/^\[dependencies\]/{f=1;next} /^\[/{f=0} f&&NF{print "- " $0}' Cargo.toml | grep -v 'laravel-rust'
fi

echo
echo "_Map each item with references/go-rust-map.md before planning._"
