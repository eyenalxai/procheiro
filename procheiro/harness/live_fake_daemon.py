#!/usr/bin/env python3
"""Test-only fake Procheiro daemon for the live picker smoke.

Speaks the shared newline-JSON protocol over a temporary Unix socket, records
commands to a log, serves fixed fixture entries (one of each kind), parses the
same typed filter tokens the picker chips emit (`is:pinned`, `type:text|url|image|file`,
with optional `-` negation), and sends one `Changed` event after the first `git`
search. It never touches the real clipboard.
"""
import json
import os
import re
import socket
import sys
import threading
from pathlib import Path

sock_path = Path(sys.argv[1])
log_path = Path(sys.argv[2])

PNG_B64 = (
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOoWvT9PwAGwAMTz+NwKgAAAABJRU5ErkJggg=="
)
entries = [
    {
        "id": 1, "kind": "text", "mime": "text/plain;charset=utf-8",
        "preview": "git status --short", "fingerprint": "fp1", "byte_size": 18,
        "created_at": 10, "last_seen_at": 20, "last_used_at": 0,
        "seen_count": 1, "use_count": 0, "pinned": False,
    },
    {
        "id": 2, "kind": "url", "mime": "text/uri-list",
        "preview": "https://example.com/docs/picker", "fingerprint": "fp2", "byte_size": 31,
        "created_at": 11, "last_seen_at": 21, "last_used_at": 0,
        "seen_count": 1, "use_count": 0, "pinned": False,
    },
    {
        "id": 3, "kind": "image", "mime": "image/png",
        "preview": "screenshot.png", "fingerprint": "fp3", "byte_size": 100,
        "created_at": 12, "last_seen_at": 22, "last_used_at": 0,
        "seen_count": 1, "use_count": 0, "pinned": True,
    },
    {
        "id": 4, "kind": "text", "mime": "text/plain;charset=utf-8",
        "preview": "git rebase -i origin/main", "fingerprint": "fp4", "byte_size": 25,
        "created_at": 13, "last_seen_at": 23, "last_used_at": 0,
        "seen_count": 1, "use_count": 0, "pinned": False, "app_id": "foot",
    },
]
KINDS = {"text", "url", "image", "file"}
event_sent = False


def log(obj):
    with log_path.open("a") as f:
        f.write(json.dumps(obj) + "\n")
        f.flush()


def entry_by_id(eid):
    for e in entries:
        if e["id"] == eid:
            return e
    return entries[0]


def parse_search(query):
    kinds = []
    pinned = None
    terms = []
    for token in query.split():
        low = token.lower()
        negate = low.startswith("-")
        body = low[1:] if negate else low
        if body.startswith("type:"):
            kind = body[5:]
            if kind not in KINDS:
                return None, None, None, "unknown type filter: %s" % kind
            kinds.append((kind, negate))
        elif body == "is:pinned":
            pinned = not negate
        else:
            terms.append(token)
    return kinds, pinned, terms, None


def content_matches(entry, terms, regex, case_mode):
    if not terms:
        return True
    content = " ".join(terms)
    text = entry["preview"]
    if regex:
        if case_mode == "smart":
            flags = 0 if any(c.isupper() for c in content) else re.IGNORECASE
        elif case_mode == "sensitive":
            flags = 0
        else:
            flags = re.IGNORECASE
        return re.search(content, text, flags) is not None
    if case_mode == "sensitive":
        return content in text
    return content.lower() in text.lower()


def run_search(command):
    query = command.get("query", "")
    pattern_mode = command.get("pattern_mode", "fuzzy")
    regex = pattern_mode == "regex"
    case_mode = command.get("case_mode", "smart")
    kinds, pinned, terms, issue = parse_search(query)
    if issue is not None:
        return [], issue
    matched = []
    for e in entries:
        if pinned is not None and e["pinned"] != pinned:
            continue
        if any((e["kind"] == kind) == negate for kind, negate in kinds):
            continue
        try:
            content_ok = content_matches(e, terms, regex, case_mode)
        except re.error as exc:
            return [], str(exc)
        if content_ok:
            matched.append(e)
    return matched, None


def respond(req):
    rid = req.get("id")
    cmd = req.get("command")
    if cmd == "subscribe":
        return {"version": 1, "id": rid, "result": {"subscribe": {"0": {"subscribed": True}}}}
    if isinstance(cmd, dict) and "search" in cmd:
        matched, issue = run_search(cmd["search"])
        return {"version": 1, "id": rid, "result": {"search": {"0": {"entries": matched, "regex_error": issue}}}}
    if isinstance(cmd, dict) and "preview" in cmd:
        eid = cmd["preview"]["id"]
        e = entry_by_id(eid)
        if e["kind"] == "image":
            return {"version": 1, "id": rid, "result": {"preview": {"0": {
                "entry": e, "text": None, "thumbnail_base64": PNG_B64, "thumbnail_mime": "image/png",
            }}}}
        text = "Preview for entry %d\nsecond line" % eid
        return {"version": 1, "id": rid, "result": {"preview": {"0": {
            "entry": e, "text": text, "thumbnail_base64": None, "thumbnail_mime": None,
        }}}}
    if isinstance(cmd, dict) and "copy" in cmd:
        return {"version": 1, "id": rid, "result": {"copy": {"0": {
            "id": cmd["copy"]["id"], "copied": True,
        }}}}
    if isinstance(cmd, dict) and "pin" in cmd:
        e = dict(entry_by_id(cmd["pin"]["id"]))
        e["pinned"] = cmd["pin"]["pinned"]
        return {"version": 1, "id": rid, "result": {"pin": {"0": {"entry": e}}}}
    if isinstance(cmd, dict) and "delete" in cmd:
        return {"version": 1, "id": rid, "result": {"delete": {"0": {
            "id": cmd["delete"]["id"], "deleted": True,
        }}}}
    return {"version": 1, "id": rid, "error": {"code": "unsupported", "message": "unsupported"}}


sock_path.parent.mkdir(parents=True, exist_ok=True)
try:
    sock_path.unlink()
except FileNotFoundError:
    pass
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(str(sock_path))
os.chmod(sock_path, 0o600)
srv.listen(4)
log({"event": "listening", "path": str(sock_path)})


def handle(conn):
    global event_sent
    try:
        f = conn.makefile("rb")
        for line in f:
            if not line:
                break
            try:
                req = json.loads(line.decode("utf-8"))
            except Exception:
                continue
            log({"received": req})
            resp = respond(req)
            conn.sendall((json.dumps(resp, separators=(",", ":")) + "\n").encode("utf-8"))
            cmd = req.get("command")
            if isinstance(cmd, dict) and "search" in cmd and cmd["search"].get("query") == "git" and not event_sent:
                event_sent = True
                ev = {"version": 1, "event": {"changed": {"revision": 1}}}
                log({"sent_event": ev})
                conn.sendall((json.dumps(ev, separators=(",", ":")) + "\n").encode("utf-8"))
    except Exception as e:
        log({"error": str(e)})
    finally:
        conn.close()


while True:
    conn, _ = srv.accept()
    threading.Thread(target=handle, args=(conn,), daemon=True).start()
