// Template: copy to tests/parity/replay_test.go in the Go app. Replays
// PARITY_DIR/requests.json in-process and writes PARITY_DIR/go.json for compare.py.
// Skipped unless PARITY_DIR is set.
//
//	PARITY_DIR=$PWD/parity PARITY_APP_KEY=... go test ./tests/parity -run Replay -count=1
//
// Every run copies PARITY_DIR/fixture.sqlite to go.sqlite first, so POST/DELETE requests
// replay against the same starting data each time (set PARITY_FIXTURE to use another file).
// App-specific env goes in PARITY_GO_ENV ("K=V,K=V"), e.g. "DB_TIME_PRECISION=0,JWT_TTL=3600";
// it overrides the defaults below. No edits to this file should be needed.
//
// It deliberately does NOT use laraveltest.RefreshDatabase: both sides must read
// copies of the same fixture database. Check the installed docs (testing.md) if any
// call below has moved.
package parity_test

import (
	"encoding/json"
	"io"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"go.laravel.com/laraveltest"

	"app/bootstrap"
)

type replayRequest struct {
	M  string            `json:"m"`
	U  string            `json:"u"`
	As json.RawMessage   `json:"as"`
	H  map[string]string `json:"h"`
	B  json.RawMessage   `json:"b"`
}

type replayResult struct {
	Req         string `json:"req"`
	Status      int    `json:"status"`
	ContentType string `json:"content_type"`
	Body        string `json:"body"`
}

func TestReplay(t *testing.T) {
	dir := os.Getenv("PARITY_DIR")
	if dir == "" {
		t.Skip("PARITY_DIR not set")
	}
	scheme := os.Getenv("PARITY_AUTH_SCHEME")
	if scheme == "" {
		scheme = "Bearer"
	}

	fixture := os.Getenv("PARITY_FIXTURE")
	if fixture == "" {
		fixture = filepath.Join(dir, "fixture.sqlite")
	}
	database := filepath.Join(dir, "go.sqlite")
	copyFile(t, fixture, database)

	env := map[string]string{
		"APP_ENV":   "testing",
		"APP_DEBUG": "false",
		"APP_KEY":   os.Getenv("PARITY_APP_KEY"),
		// The app must list sqlite.Driver in bootstrap/app.go for this URL to work.
		"DATABASE_URL":     "sqlite://" + database,
		"CACHE_STORE":      "memory",
		"SESSION_DRIVER":   "memory",
		"QUEUE_CONNECTION": "sync",
	}
	for _, pair := range strings.Split(os.Getenv("PARITY_GO_ENV"), ",") {
		if k, v, ok := strings.Cut(pair, "="); ok {
			env[strings.TrimSpace(k)] = v
		}
	}

	client := laraveltest.New(t, bootstrap.Options(), laraveltest.Env(env))
	// Capture redirects as PHP returns them instead of following them.
	http := client.WithoutRedirects()

	var requests []replayRequest
	mustReadJSON(t, filepath.Join(dir, "requests.json"), &requests)
	tokens := map[string]string{}
	if _, err := os.Stat(filepath.Join(dir, "tokens.json")); err == nil {
		mustReadJSON(t, filepath.Join(dir, "tokens.json"), &tokens)
	}
	substitute := func(s string) string {
		for key, token := range tokens {
			s = strings.ReplaceAll(s, "{token:"+key+"}", token)
		}
		return s
	}

	var out []replayResult
	for _, r := range requests {
		body := ""
		if len(r.B) > 0 {
			body = substitute(string(r.B))
		}
		// httptest.NewRequest accepts a body on any method, GET included, like PHP's input().
		req := httptest.NewRequest(r.M, substitute(r.U), strings.NewReader(body))
		req.Header.Set("Accept", "application/json")
		if len(r.B) > 0 {
			req.Header.Set("Content-Type", "application/json")
		}
		who := strings.Trim(string(r.As), `"`)
		if who != "" && who != "null" {
			req.Header.Set("Authorization", scheme+" "+tokens[who])
		}
		for k, v := range r.H {
			req.Header.Set(k, substitute(v))
		}
		res := http.Do(req)
		label := r.M + " " + r.U
		if who != "" && who != "null" {
			label += " as " + who
		}
		out = append(out, replayResult{
			Req:         label,
			Status:      res.Status,
			ContentType: res.Header.Get("Content-Type"),
			Body:        res.Body,
		})
	}

	encoded, err := json.MarshalIndent(out, "", "  ")
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "go.json"), encoded, 0o644); err != nil {
		t.Fatal(err)
	}
}

func copyFile(t *testing.T, from, to string) {
	t.Helper()
	src, err := os.Open(from)
	if err != nil {
		t.Fatalf("fixture: %v", err)
	}
	defer src.Close()
	for _, suffix := range []string{"", "-wal", "-shm", "-journal"} {
		_ = os.Remove(to + suffix)
	}
	dst, err := os.Create(to)
	if err != nil {
		t.Fatal(err)
	}
	defer dst.Close()
	if _, err := io.Copy(dst, src); err != nil {
		t.Fatal(err)
	}
}

func mustReadJSON(t *testing.T, path string, into any) {
	t.Helper()
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(raw, into); err != nil {
		t.Fatalf("%s: %v", path, err)
	}
}
