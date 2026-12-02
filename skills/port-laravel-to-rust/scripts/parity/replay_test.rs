//! Template: copy to `tests/parity.rs` in the Rust app. Replays `PARITY_DIR/requests.json`
//! in-process and writes `PARITY_DIR/rust.json` for `compare.py`. Skipped unless PARITY_DIR is set.
//!
//!   cp fixture.sqlite rust.sqlite
//!   PARITY_DIR=$PWD/parity PARITY_APP_KEY=... cargo test --test parity -- --nocapture
//!
//! Adjust `parity_app` to the app's env (driver names, extra keys). It deliberately does NOT use
//! `refresh_database`: both sides must read copies of the same fixture database.
//! Check the installed docs (testing.md) if any call below has moved.

use laravel::Application;
use laravel::testing::prelude::*;
use serde_json::Value;

fn parity_dir() -> String {
    std::env::var("PARITY_DIR").unwrap_or_else(|_| ".".into())
}

fn parity_app() -> Application {
    let dir = parity_dir();
    app::configure()
        .for_testing(env!("CARGO_MANIFEST_DIR"))
        .with_envs([
            ("APP_ENV", "testing".to_owned()),
            ("APP_DEBUG", "false".to_owned()),
            ("APP_KEY", std::env::var("PARITY_APP_KEY").unwrap_or_default()),
            ("DB_CONNECTION", "sqlite".to_owned()),
            ("DATABASE_URL", format!("sqlite://{dir}/rust.sqlite")),
            ("CACHE_STORE", "memory".to_owned()),
            ("SESSION_DRIVER", "memory".to_owned()),
        ])
        .create()
}

#[laravel::test(app = parity_app)]
async fn replay_requests(app: Application) {
    if std::env::var("PARITY_DIR").is_err() {
        return;
    }
    let dir = parity_dir();
    let scheme = std::env::var("PARITY_AUTH_SCHEME").unwrap_or_else(|_| "Bearer".into());
    let read = |name: &str| std::fs::read_to_string(format!("{dir}/{name}"));
    let requests: Vec<Value> = serde_json::from_str(&read("requests.json").unwrap()).unwrap();
    let tokens: Value = read("tokens.json").ok().map(|t| serde_json::from_str(&t).unwrap()).unwrap_or(Value::Null);
    let substitute = |text: &str| {
        let mut text = text.to_owned();
        if let Some(map) = tokens.as_object() {
            for (key, token) in map {
                text = text.replace(&format!("{{token:{key}}}"), token.as_str().unwrap_or_default());
            }
        }
        text
    };

    let mut out = Vec::new();
    for request in requests {
        let method = request["m"].as_str().unwrap();
        let uri = substitute(request["u"].as_str().unwrap());
        let mut pending = match method {
            "GET" => app.get(&uri),
            "POST" => app.post(&uri),
            "PUT" => app.put(&uri),
            "PATCH" => app.patch(&uri),
            "DELETE" => app.delete(&uri),
            other => panic!("unsupported method {other}"),
        };
        pending = pending.header("accept", "application/json");
        let who = request.get("as").map(|v| v.as_str().map(str::to_owned).unwrap_or_else(|| v.to_string()));
        if let Some(key) = &who {
            pending = pending.header("authorization", format!("{scheme} {}", tokens[key].as_str().unwrap()));
        }
        if let Some(headers) = request.get("h").and_then(Value::as_object) {
            for (name, value) in headers {
                pending = pending.header(&name.to_lowercase(), substitute(value.as_str().unwrap()));
            }
        }
        if let Some(body) = request.get("b") {
            pending = pending.json(serde_json::from_str::<Value>(&substitute(&body.to_string())).unwrap());
        }
        let response = pending.await;
        out.push(json!({
            "req": format!("{method} {}{}", request["u"].as_str().unwrap(), who.map(|w| format!(" as {w}")).unwrap_or_default()),
            "status": response.status().as_u16(),
            "body": response.text(),
        }));
    }
    std::fs::write(format!("{dir}/rust.json"), serde_json::to_string_pretty(&out).unwrap()).unwrap();
}
