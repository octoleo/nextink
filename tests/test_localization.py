"""Localized UI and resource budgets on touch and button-only readers."""
import json
import re
import unittest
from collections import Counter

from reader import Reader, ROOT, messages, unpack
from test_calendar import EPOCH, discover, event, listing, xml
from test_client import ACCOUNT, BASE, FLOW, PAIR, caps, room
from test_faces import load_lock
from test_startup import labels
from test_tasks import buttons, collection, items, task


LANGUAGES = ("en", "zh", "zh-TW", "ru", "fr", "nl", "de", "ja", "es", "it", "sv")
PROFILES = {"X4 Pro": (True, (480, 800)), "X4 Classic": (False, (480, 800)),
            "NEO": (True, (552, 768)), "X6": (True, (758, 1024))}


def label(lang, key):
    return messages(lang)[key.encode()].decode()


def signed_in(lang, touch=True, screen=None):
    r = Reader(touch=touch, locale=lang, screen=screen)
    r.g.customTime = EPOCH
    r.g.desk()
    go = r.tap if touch else lambda action: buttons(r, action)
    r.assert_bounds()
    assert label(lang, "auth.domain") in labels(r)
    go("address")
    if not touch:
        assert r.g.inputOptions.title.decode() == label(lang, "auth.address")
    r.enter(BASE[8:])
    go("remember")
    go("connect")
    assert r.req.url.decode() == BASE + "/index.php/login/v2"
    r.complete(200, PAIR, ocs=False)
    assert r.g.qrValue == FLOW.encode()
    r.assert_bounds()
    r.complete(200, ACCOUNT, ocs=False)
    r.complete(200, caps())
    r.complete(200, [dict(room(1), displayName="Today")])
    r.assert_bounds()
    assert "Today" in labels(r)
    return r, go


class Resources(unittest.TestCase):
    def test_catalogs_and_host_limits(self):
        expected = set(LANGUAGES)
        manifest = json.loads((ROOT / "manifest.json").read_text())
        self.assertEqual(set(p.stem for p in (ROOT / "lang").glob("*.tsv")), expected)
        data = {entry["name"]: entry for entry in manifest["data_files"]}
        self.assertEqual({k for k in data if k.startswith("guide.")},
                         {f"guide.{lang}.json" for lang in LANGUAGES})
        action = manifest["reader_actions"][0]
        for group in [manifest["display_names"], action["names"],
                      *(w["names"] for w in manifest["widgets"])]:
            self.assertEqual(set(group), expected)
            self.assertTrue(all(group.values()))
        self.assertLessEqual(max(len(s.encode()) for s in action["names"].values()), 32)
        guides = set(json.loads((ROOT / "data/guide.en.json").read_text()))
        titles = ("auth.address chat.write lock.enter lock.new lock.repeat group.pass file.folder_name "
                  "file.name task.key event.title event.place app.notes file.append file.edit "
                  "note.text note.query note.title note.category").split()
        for lang in LANGUAGES:
            with self.subTest(language=lang):
                tsv = ROOT / "lang" / f"{lang}.tsv"
                self.assertLessEqual(tsv.stat().st_size, 32 * 1024)
                catalog = messages(lang)
                lines = [s for s in tsv.read_bytes().splitlines() if s and not s.startswith(b"#")]
                self.assertEqual(len(lines), len(catalog), "duplicate or malformed key")
                self.assertEqual(catalog.keys(), messages("en").keys())
                for key, value in catalog.items():
                    self.assertRegex(key, rb"^[a-z0-9_.]+$")
                    self.assertTrue(value.decode().strip())
                    self.assertNotIn(b"\t", value)
                    self.assertEqual(Counter(re.findall(rb"{\w+}", value)),
                                     Counter(re.findall(rb"{\w+}", messages("en")[key])), key)
                for key in titles:
                    self.assertLessEqual(len(catalog[key.encode()]), 64, key)
                name = f"guide.{lang}.json"
                path = ROOT / "data" / name
                self.assertEqual(data[name]["format"], "json")
                self.assertLessEqual(path.stat().st_size, data[name]["max_bytes"])
                guide = json.loads(path.read_text())
                self.assertEqual(set(guide), guides)
                for k, v in guide.items():
                    self.assertTrue(k.startswith("help.") and v.strip())
                    self.assertNotRegex(v, r"{\w+}")
                self.assertEqual(action["names"][lang], label(lang, "app.clip"))
        keys = set(k.decode() for k in messages("en")) | guides
        for path in (ROOT / "lib").glob("*.lua"):
            direct = set(re.findall(r'\btr\("([\w.]+)"\s*[,)]', path.read_text()))
            self.assertFalse(direct - keys, (path.name, direct - keys))

    def test_load_long_text_once_and_follow_reader_after_restart(self):
        r = Reader(locale="ko")
        load = r.lua.eval(b'require("lib.locale").t')
        self.assertIn(label("en", "auth.domain"), labels(r))
        paths = []
        def read(_, path):
            paths.append(path)
            return r.package_read(_, path)
        r.g.host.package.read = read
        for lang in ("ko", "zh-TW", "ja", "fr"):
            expected = "en" if lang == "ko" else lang
            r.g.leave()
            r.g.host.i18n.locale = lang.encode()
            r.g.open(True)
            paths.clear()
            key = "help.file.privacy"
            guide = json.loads((ROOT / "data" / f"guide.{expected}.json").read_text())
            for _ in range(3):
                self.assertEqual(load(key.encode()).decode(), guide[key])
            self.assertEqual(paths.count(f"guide.{expected}.json".encode()), 1)

    def test_plural_and_date_forms(self):
        r = Reader(locale="ru")
        count = r.lua.eval(b'require("lib.locale").count')
        for n, form in [(0, "many"), (1, "one"), (2, "few"), (5, "many"), (11, "many"),
                        (12, "many"), (21, "one"), (22, "few"), (111, "many")]:
            self.assertEqual(count(b"note.total", n).decode(),
                             label("ru", "note.total." + form).replace("{n}", str(n)))
        r = Reader(locale="fr")
        count = r.lua.eval(b'require("lib.locale").count')
        self.assertEqual(count(b"note.total", 0).decode(), "0 note")
        for lang in LANGUAGES:
            r = Reader(locale=lang)
            dates = r.lua.eval(b'require("lib.dates")')
            for m in range(1, 13):
                d = dates.day(2026, m, 25)
                self.assertEqual(dates.ymd(d).decode(), f"2026{m:02}25")
                self.assertIn(label(lang, "mon." + str(m)), dates.monthLabel(d).decode())
                self.assertNotIn("{", dates.weekLabel(d).decode())
                self.assertIn(label(lang, "abbr." + str(m)), dates.short(d).decode())
            for hour in (0, 13):
                display = dates.time(hour * 60 + 15, r.table({"hour12": True})).decode()
                self.assertIn(label(lang, "time.am" if hour == 0 else "time.pm"), display)


class Interaction(unittest.TestCase):
    def test_sign_in_and_navigate_every_language_and_profile(self):
        for lang in LANGUAGES:
            for name, (touch, size) in PROFILES.items():
                with self.subTest(language=lang, profile=name):
                    r, go = signed_in(lang, touch, size)
                    go("apps")
                    r.assert_bounds()
                    for section in ("talk", "cal", "tasks", "notes", "files", "mail", "widgets"):
                        self.assertIn(label(lang, "app." + section), labels(r))
                    go("notes")
                    r.complete(200, [{"id": 2, "title": "Today", "modified": EPOCH}], ocs=False)
                    self.assertIn("Today", labels(r))
                    r.assert_bounds()
                    r.key("back")
                    self.assertEqual(r.view, "apps")
                    go("tasks")
                    discover(r, [collection()])
                    self.assertIn(b"VTODO", r.req.body)
                    r.complete(207, raw=items(task("Today"), task("Read", "20261225")))
                    r.advance(80)
                    r.assert_bounds()
                    self.assertIn("Today", labels(r))
                    tile = unpack(r.g.tiles.tasks)
                    self.assertEqual(tile["title"], label(lang, "tile.tasks"))
                    self.assertEqual(tile["open"]["page"], "tasks")
                    self.assertNotIn("Read", tile.values())
                    self.assertLessEqual(len(json.dumps(tile, ensure_ascii=False).encode()), 4096)
                    go("addTask")
                    r.assert_bounds()
                    self.assertIn(label(lang, "task.new"), labels(r))
                    self.assertEqual(r.g.inputOptions.title.decode(), label(lang, "task.key"))
                    r.enter("Return the books")
                    go("pickDay")
                    self.assertEqual(r.app.panel.page, b"pick")
                    r.assert_bounds()

    def test_address_example_stays_between_prompt_and_keyboard_field(self):
        for lang in LANGUAGES:
            for name, (touch, screen) in PROFILES.items():
                if not touch:
                    continue
                with self.subTest(language=lang, profile=name):
                    r = Reader(touch=True, locale=lang, screen=screen)
                    if name == "NEO":
                        # Studio reserves extra space above the visible keys.
                        r.g.host.input.keyboard_h = 394
                    r.tap("address")
                    r.assert_bounds()
                    ops = list(r.app.frame.ops.values())
                    fields = {op[6].decode(): op for op in ops if op[1] == b"text_box"}
                    hint = fields[label(lang, "auth.https")]
                    example = fields[label(lang, "auth.example")]
                    frame = next(op for op in ops if op[1] == b"rect")
                    self.assertLessEqual(hint[3] + hint[5], example[3])
                    self.assertLess(example[3] + example[5], frame[3])
                    self.assertLessEqual(max(hit.y + hit.h for hit in r.app.frame.hits.values()),
                                         screen[1] - r.g.host.input.keyboard_h)

    def test_installed_version_is_visible_before_and_after_sign_in(self):
        version = json.loads((ROOT / "manifest.json").read_text())["version"]
        for lang in LANGUAGES:
            with self.subTest(language=lang):
                self.assertIn(version, labels(Reader(locale=lang)))
                r, go = signed_in(lang, touch=False)
                go("account")
                self.assertIn(version, labels(r))
                r.assert_bounds()

    def test_calendar_widgets_and_sleep(self):
        for lang in LANGUAGES:
            with self.subTest(language=lang):
                r, go = signed_in(lang)
                go("calendar")
                discover(r)
                self.assertIn(b"VEVENT", r.req.body)
                r.complete(207, raw=xml(listing(event(title="Today"))))
                r.complete(200, [])
                r.advance(100)
                r.assert_bounds()
                for key in ("time.today", "app.tasks", "ui.refresh", "cal.add"):
                    self.assertIn(label(lang, key), labels(r))
                for name in ("week", "next", "day", "updates"):
                    tile = unpack(r.g.tiles[name.encode()])
                    self.assertTrue(tile)
                    self.assertLessEqual(len(json.dumps(tile, ensure_ascii=False).encode()), 4096)
                self.assertEqual(unpack(r.g.tiles.updates)["date"], label(lang, "cal.updates"))
                r.g.host.state.sleepView = b"day"
                load_lock(r, False)
                text = r.g.draw_test().decode()
                self.assertIn(label(lang, "face.in").replace("{n}", "11"), text)
                self.assertIn(label(lang, "face.busy"), text)
                self.assertNotIn("Today", text)
                self.assertNotRegex(text, r"\b(help|time|cal)\.\w+|\{\w+\}")
