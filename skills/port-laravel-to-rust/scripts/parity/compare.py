#!/usr/bin/env python3
"""Diff php.json against rust.json from the two replays.

Usage: python3 -I compare.py <parity-dir> [--mask REGEX=REPLACEMENT ...]

Byte-level comparison is the default, because API clients see bytes. Each difference is labelled:
  STATUS      status codes differ
  BYTES-ONLY  same decoded JSON, different bytes (escaping `\\/`, `\\uXXXX`, pretty-printing, key order)
  BODY        different content
Masks normalise volatile values on both sides before comparing (issued tokens, "now" timestamps),
for example:
  --mask '"token":"[^"]+"="token":"<token>"'
  --mask '"(createdAt|updatedAt)":"2026-[0-9T:.\\-]+Z"="\\1":"<now>"'
Check what you masked separately (token cross-validation, a format regex), or it isn't checked.
Exit code 1 when anything differs.
"""
import json
import re
import sys

args = sys.argv[1:]
if not args:
    sys.exit(__doc__)
directory = args[0]
masks = []
i = 1
while i < len(args):
    if args[i] == "--mask" and i + 1 < len(args):
        pattern, _, replacement = args[i + 1].partition("=")
        masks.append((re.compile(pattern), replacement))
        i += 2
    else:
        sys.exit(f"unknown argument: {args[i]}")

php = json.load(open(f"{directory}/php.json"))
rust = json.load(open(f"{directory}/rust.json"))
if len(php) != len(rust):
    print(f"request count differs: php {len(php)} rust {len(rust)}")


def norm(body):
    for pattern, replacement in masks:
        body = pattern.sub(replacement, body)
    return body


diffs = 0
for index, (p, r) in enumerate(zip(php, rust)):
    pb, rb = norm(p["body"]), norm(r["body"])
    if p["status"] == r["status"] and pb == rb:
        continue
    diffs += 1
    try:
        same_json = json.loads(pb) == json.loads(rb)
    except ValueError:
        same_json = False
    kind = "STATUS" if p["status"] != r["status"] else ("BYTES-ONLY" if same_json else "BODY")
    print(f"#{index} {kind} {p['req']}: php {p['status']} rust {r['status']}")
    print("   php :", pb[:600])
    print("   rust:", rb[:600])

print(f"{len(php)} requests, {diffs} differ")
sys.exit(1 if diffs else 0)
