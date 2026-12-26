"""Read structured quota observations from account-matched local Codex sessions."""
import hashlib
import json
import os
import threading
from datetime import datetime
from pathlib import Path

from quota_math import number

_cache = {}
_lock = threading.Lock()


def read_session_quota(account_key, root=None):
    if not isinstance(account_key, str) or not account_key:
        return []
    root = Path(root) if root is not None else Path(os.environ.get("CODEX_HOME") or Path.home()/".codex")
    result = []
    with _lock:
        for folder in (root/"sessions", root/"archived_sessions"):
            if not folder.is_dir():
                continue
            for path in folder.rglob("*.jsonl"):
                try:
                    stat = path.stat()
                    identity = (account_key, str(path))
                    signature = (stat.st_size, stat.st_mtime_ns)
                    old = _cache.get(identity)
                    if old and old[0] == signature:
                        result.extend(old[1])
                        continue
                    rows = []
                    with path.open("rb") as stream:
                        try:
                            meta = json.loads(stream.readline())
                        except (ValueError, UnicodeDecodeError):
                            meta = {}
                        payload = meta.get("payload", {}) if isinstance(meta, dict) else {}
                        creator = payload.get("creator_account_id") if isinstance(payload, dict) else None
                        matched = isinstance(meta, dict) and meta.get("type")=="session_meta" and isinstance(creator,str) and hashlib.sha256(creator.encode()).hexdigest()==account_key
                        if matched:
                            for line in stream:
                                if b'"rate_limits"' not in line:
                                    continue
                                try:
                                    event = json.loads(line)
                                    if not isinstance(event,dict) or event.get("type")!="event_msg":
                                        continue
                                    payload = event.get("payload")
                                    if not isinstance(payload,dict) or payload.get("type")!="token_count":
                                        continue
                                    limits = payload.get("rate_limits")
                                    if not isinstance(limits,dict) or not isinstance(limits.get("limit_id"),str):
                                        continue
                                    at = datetime.fromisoformat(event["timestamp"].replace("Z","+00:00")).timestamp()
                                    for name in ("primary","secondary"):
                                        window = limits.get(name)
                                        if not isinstance(window,dict) or window.get("window_minutes")!=10080:
                                            continue
                                        used, reset = window.get("used_percent"),window.get("resets_at")
                                        if not number(used) or not 0<=used<=100 or not number(reset):
                                            continue
                                        rows.append(dict(at=at,date=datetime.fromtimestamp(at).strftime("%Y-%m-%d"),used=used,reset=reset,duration=10080,limitId=limits["limit_id"],source="session"))
                                except (ValueError, KeyError, TypeError, AttributeError, UnicodeDecodeError):
                                    continue
                    _cache[identity] = (signature, rows)
                    result.extend(rows)
                except OSError:
                    continue
    return result
