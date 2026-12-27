"""Run the real Lua client with deterministic host callbacks, no live network."""
import base64
import gzip
import hashlib
import json
import hmac
import secrets
import re
from functools import lru_cache
from pathlib import Path
from urllib.parse import urlencode

from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.exceptions import InvalidTag
from lupa.lua55 import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]


def encode(value):
    if isinstance(value, str):
        return value.encode()
    if isinstance(value, (bytes, int, float, bool)) or value is None:
        return value
    if isinstance(value, list):
        return [encode(item) for item in value]
    return {encode(k): encode(v) for k, v in value.items()}


def string_dict(table):
    return {k.decode(): v.decode() for k, v in table.items()}


def unpack(value):
    if isinstance(value, bytes):
        return value.decode()
    if hasattr(value, "items"):
        keys = list(value.keys())
        if keys and all(isinstance(key, int) for key in keys) and set(keys) == set(range(1, len(keys) + 1)):
            return [unpack(value[i]) for i in range(1, len(keys) + 1)]
        return {unpack(k): unpack(v) for k, v in value.items()}
    return value


@lru_cache(maxsize=24)
def messages(locale):
    path = ROOT / "lang" / (locale + ".tsv")
    result = {}
    if path.is_file():
        for line in path.read_bytes().splitlines():
            if not line.startswith(b"#") and b"\t" in line:
                key, value = line.split(b"\t", 1)
                result.setdefault(key, value.replace(b"\\n", b"\n"))
    return result


def translate(i18n, key, params=None):
    loc = i18n.locale.decode()
    order = (loc, "zh", "en") if loc == "zh-TW" else (loc, "en")
    for locale in order:
        if key in messages(locale):
            result = messages(locale)[key]
            break
    else:
        raise AssertionError(f"Missing translation for {key!r}")
    if params is None:
        return result

    def value(match):
        arg = params[match[1]]
        if arg is None:
            raise AssertionError(f"Missing {match[1]!r} for {key!r}")
        return arg if isinstance(arg, bytes) else str(arg).encode()

    return re.sub(rb"{(\w+)}", value, result)


class Reader:
    def __init__(self, touch=True, locale="en", screen=None):
        # Use the firmware contract's minimum script heap.
        self.lua = LuaRuntime(encoding=None, unpack_returned_tuples=True, max_memory=2*1024*1024)
        self.g = self.lua.globals()
        self.g.package.path = (str(ROOT) + "/?.lua").encode()
        self.lua.execute((ROOT / "tests/host.lua.in").read_bytes())
        host = self.g.host
        host.i18n = self.table({"locale": locale})
        host.i18n.t = translate
        if screen:
            host.screen.width, host.screen.height = screen
        self.files = {}
        host.package.read = self.package_read
        host.json.decode = self.decode
        host.json.encode = lambda _, v: json.dumps(unpack(v), ensure_ascii=False).encode()
        host.base64.encode = lambda _, v: base64.b64encode(v)
        host.hex.encode = lambda _, v: v.hex().encode()
        host.hash.sha256 = lambda _, v: hashlib.sha256(v).digest()
        host.hash.hmac_sha256 = lambda _, k, v: hmac.digest(k, v, "sha256")
        host.crypto.aes_gcm_encrypt = lambda _, k, n, p, a: AESGCM(k).encrypt(n, p, a)
        host.crypto.aes_gcm_decrypt = self.decrypt
        host.random.bytes = lambda _, n: secrets.token_bytes(n)
        host.zlib.decompress = lambda _, s: gzip.decompress(s)
        host.url.query = lambda _, d: urlencode(sorted(d.items())).replace("+", "%20").encode()
        host.storage.read = lambda _, f: self.files.get(f, (None, b"not_found"))
        host.storage.remove = self.remove
        host.storage.write = self.write
        self.g.open(touch)

    def table(self, v):
        return self.lua.table_from(encode(v), recursive=True)

    @staticmethod
    def package_read(_, name):
        filename = name.decode()
        path = ROOT / "data" / filename
        if filename == path.name and path.is_file():
            return path.read_bytes()
        return None, b"not_found"

    def decode(self, _, value):
        try:
            return self.table(json.loads(value))
        except (json.JSONDecodeError, UnicodeDecodeError, ValueError):
            return None, b"invalid_argument"

    @staticmethod
    def decrypt(_, k, n, p, a):
        try:
            return AESGCM(k).decrypt(n, p, a)
        except InvalidTag:
            return None, b"auth_failed"

    def write(self, _, name, data):
        self.files[name] = data
        return True

    def remove(self, _, name):
        self.files.pop(name, None)
        return True

    @property
    def app(self):
        return self.g.app

    @property
    def view(self):
        return self.g.app.view.decode()

    @property
    def req(self):
        return self.g.request

    @property
    def op(self):
        return self.app.job.op.decode() if self.app.job else None

    def tap(self, name):
        self.g.activate(name.encode())

    def key(self, key):
        return self.g.press(key.encode())

    def enter(self, text):
        self.g.enter(text.encode())

    def advance(self, ms):
        self.g.advance(ms)

    def complete(self, status, data=None, *, headers=None, error=None, ocs=True, raw=None):
        if raw is None:
            if data is not None and ocs:
                data = {"ocs": {"meta": {"status": "ok", "statuscode": 200}, "data": data}}
            raw = json.dumps(data, ensure_ascii=False).encode() if data is not None else b""
        self.g.complete(self.table({
            "ok": bool(status), "status": status, "err": error, "headers": headers or {},
            "body": raw, "bytes": len(raw),
        }))

    def assert_bounds(self):
        frame = self.app.frame
        assert len(frame.ops) < 512
        rects = list(frame.hits.values())
        for i, hit in enumerate(rects):
            assert hit.x >= 0 and hit.x + hit.w <= frame.w
            assert hit.y >= 0 and hit.y + hit.h <= frame.h
            assert hit.w >= 44 and hit.h >= 44
            for b in rects[i + 1:]:
                assert (hit.x + hit.w <= b.x or b.x + b.w <= hit.x or
                        hit.y + hit.h <= b.y or b.y + b.h <= hit.y), (hit.id, b.id)
        for op in frame.ops.values():
            if op[1] in (b"text_box", b"rect"):
                x, y, w, h = (op[i] for i in range(2, 6))
                assert x >= 0 and y >= 0 and x + w <= frame.w and y + h <= frame.h
            if op[1] == b"text_box":
                assert len(op[6]) <= 8192
                op[6].decode()
