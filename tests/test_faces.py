"""Live Home, native timelines, the independent lock script and app privacy."""
import hashlib
import json
import unittest

from reader import ROOT, unpack
from test_calendar import (BASE, EPOCH, COL, DAV, HOME, WHO, discover, event, fields,
                           listing, ready, row, xml)
from test_client import connect
from test_startup import hits, labels

LOCK = b"entry-lock.bin"
CACHE = b"calendar-view.bin"
LOGIN = b"account-v1.bin"


def settings(r):
    r.tap("menu")
    r.tap("settings")
    r.assert_bounds()


def enable_lock(r, code="654321"):
    r.tap("account")
    r.tap("guard")
    r.tap("changeLock")
    assert r.g.inputOptions.secret
    r.enter(code)
    r.enter(code)
    assert r.g.host.state.gate
    r.assert_bounds()


def load_lock(r, net):
    r.g.leave()
    r.lua.execute((ROOT / "lock.lua").read_bytes())
    r.lua.execute(b"""
      finished=false
      host.lock={set_interval=function(_,n)interval=n end,done=function()finished=true end}
      function draw_test()
        local text={}
        local g=setmetatable({},{__index=function(_,k)return function(_,x,y,w,h,t)
          if k=="text_box" then text[#text+1]=t end
        end end})
        on_draw(host,g)
        return table.concat(text, " / ")
      end""")
    r.g.host.lock.net = net
    r.g.on_load(r.g.host)


def lock_reply(r, note, item):
    assert b"/notifications/api/v2/notifications" in r.req.url
    r.complete(200, note)
    assert r.req.url == BASE.encode() + b"/remote.php/dav/"
    r.complete(207, raw=xml(row(DAV, f"<d:current-user-principal><d:href>{WHO}</d:href></d:current-user-principal>")))
    r.complete(207, raw=xml(row(WHO, f"<c:calendar-home-set><d:href>{HOME}</d:href></c:calendar-home-set>")))
    r.complete(207, raw=xml(row(COL, fields("Work"))))
    assert r.req.method == b"REPORT"
    r.complete(207, raw=xml(listing(item)))


def reminder():
    return {"app": "dav", "object_type": "dav", "datetime": "2026-12-26T12:48:00+01:00",
            "subject": "Server subject", "object_id": hashlib.sha256(b"appointment").hexdigest()}


class LockTests(unittest.TestCase):
    def test_optional_masked_confirmation_delay_and_unlock(self):
        r = connect(remember=True)
        self.assertIsNone(r.g.host.state.gate)
        r.tap("account")
        r.tap("guard")
        r.tap("changeLock")
        r.enter("111")
        self.assertNotIn(LOCK, r.files)
        r.tap("changeLock")
        r.enter("abcdef")
        r.enter("abcdefg")
        self.assertNotIn(LOCK, r.files)
        r.tap("changeLock")
        r.enter("reader phrase")
        r.enter("reader phrase")
        self.assertEqual(len(r.files[LOCK]), 48)
        self.assertNotIn(b"reader phrase", r.files[LOCK])
        self.assertNotIn("reader phrase", json.dumps(unpack(r.g.host.state)))
        r.tap("lockNow")
        self.assertEqual(r.view, "locked")
        self.assertIsNone(r.app.account)
        self.assertEqual(len(r.app.rooms), 0)
        self.assertIsNone(r.req)
        for _ in range(3):
            r.tap("unlock")
            self.assertTrue(r.g.inputOptions.secret)
            r.enter("wrong entry")
        r.g.leave()
        r.g.open(False)
        self.assertEqual(r.view, "locked")
        r.key("ok")
        self.assertIsNone(r.g.classicInput)
        self.assertIsNone(r.req)
        r.advance(5100)
        r.key("ok")
        r.enter("reader phrase")
        self.assertEqual(r.op, "rooms")
        self.assertIsNone(r.g.host.state.misses)

    def test_previous_code_required_before_change_or_disable(self):
        r = connect(remember=True)
        enable_lock(r)
        saved = r.files[LOCK]
        r.tap("changeLock")
        r.enter("incorrect")
        self.assertEqual(r.files[LOCK], saved)
        r.tap("changeLock")
        r.enter("654321")
        r.enter("another one")
        r.enter("another one")
        self.assertNotEqual(r.files[LOCK], saved)
        r.tap("removeLock")
        r.enter("654321")
        self.assertIn(LOCK, r.files)
        r.tap("removeLock")
        r.enter("another one")
        r.g.leave()
        r.g.open(True)
        self.assertNotIn(LOCK, r.files)
        self.assertEqual(r.op, "rooms")

    def test_reset_explicit_and_local_even_for_damaged_file(self):
        r = ready(save=True)
        r.tap("menu")
        enable_lock(r)
        r.g.leave()
        r.files[LOCK] = b"damaged"
        r.g.open(True)
        self.assertEqual(r.view, "locked")
        r.tap("unlock")
        self.assertIsNone(r.g.classicInput)
        r.tap("resetLock")
        r.tap("back")
        self.assertIn(LOGIN, r.files)
        r.tap("resetLock")
        r.tap("accept")
        self.assertEqual(r.view, "setup")
        self.assertFalse(r.files)
        self.assertFalse(list(r.g.tiles))
        self.assertIsNone(r.req)

    def test_tapping_widget_still_requires_pin(self):
        r = ready(save=True)
        r.tap("menu")
        enable_lock(r)
        r.g.leave()
        r.g.host.launch = r.table({"source": "widget", "widget": "week"})
        r.g.open(True)
        self.assertEqual(r.view, "locked")
        self.assertIsNone(r.req)
        r.tap("unlock")
        r.enter("654321")
        self.assertEqual(r.app.cal.mode, b"week")
        self.assertEqual(r.op, "davPrincipal")


class CalendarSurfaces(unittest.TestCase):
    def test_saved_projection_and_widgets_are_private_by_default(self):
        r = ready(event("Sensitive appointment", extra="DESCRIPTION:Bank details\nLOCATION:Home\n"), save=True)
        self.assertEqual(set(r.g.tiles), {b"next", b"day", b"week", b"month", b"updates"})
        self.assertNotIn(b"Sensitive", r.files[CACHE])
        self.assertNotIn(b"Coffee", r.files[CACHE])
        sheet = unpack(r.app.cal.snapshot)
        self.assertEqual(sheet["events"][0]["title"], "Busy")
        for text in ("Sensitive", "Bank details", "Home", "one-use-test", "example.org"):
            self.assertNotIn(text, json.dumps(sheet))
        self.assertEqual(r.g.tiles.next.event.text, b"Busy")
        self.assertEqual(r.g.tiles.next.caption.text, b"Next event")
        self.assertEqual(r.g.tiles.next.caption.timeline[1].at, EPOCH + 11 * 60)
        self.assertEqual(r.g.tiles.next.caption.timeline[1].text, b"Now")
        self.assertEqual(r.g.tiles.next.event.timeline[1].text, b"No plans")
        self.assertEqual(r.g.tiles.updates.t0.text, b"Soon")
        self.assertEqual(r.g.tiles.month.picture, b"grid")
        self.assertEqual(r.g.tiles.month.d26.timeline[1].at, EPOCH - (11 * 60 + 49) * 60)
        self.assertEqual(r.g.tiles.month.d27.timeline[1].at, r.g.tiles.month.d26.timeline[2].at)
        self.assertEqual(r.g.tiles.month.d31.timeline[2].at, r.g.tiles.month.expires_at)
        settings(r)
        r.tap("titles")
        self.assertEqual(r.g.tiles.next.event.text, b"Sensitive appointment")
        r.tap("titles")
        self.assertEqual(r.g.tiles.next.event.text, b"Busy")
        r.tap("widgets")
        self.assertFalse(list(r.g.tiles))
        r.tap("widgets")
        self.assertTrue(list(r.g.tiles))
        r.tap("back")
        r.tap("account")
        r.tap("saveLogin")
        self.assertFalse(r.files)
        self.assertFalse(list(r.g.tiles))

    def test_no_remember_no_file_and_no_widgets(self):
        r = ready()
        self.assertFalse(r.files)
        settings(r)
        self.assertNotIn("titles", hits(r))
        r.tap("homeToggle")
        self.assertFalse(r.g.isHome)
        r.tap("sleep")
        r.tap("sleepToggle")
        self.assertFalse(r.g.isSleep)
        self.assertFalse(r.files)

    def test_scheduled_network_wake_gated_and_draws_new_data(self):
        r = ready(save=True)
        settings(r)
        r.tap("titles")
        r.tap("sleep")
        r.tap("net5")
        r.tap("sleepToggle")
        self.assertTrue(r.g.isSleep)
        r.tap("back")
        r.tap("back")
        enable_lock(r)
        old = r.files[CACHE]
        load_lock(r, True)
        self.assertEqual(r.g.interval, 300)
        self.assertIn(b"Coffee", r.g.draw_test())
        lock_reply(r, [reminder(), {"app": "spreed", "subject": "chat text"}], event("Changed on phone"))
        self.assertTrue(r.g.finished)
        self.assertIsNone(r.req)
        page = r.g.draw_test()
        self.assertIn(b"Reminder", page)
        self.assertEqual(page.count(b"Changed on phone"), 1)
        self.assertNotIn(b"Server subject", page)
        self.assertNotIn(b"Coffee", page)
        self.assertNotIn(b"chat text", page)
        self.assertNotEqual(old, r.files[CACHE])
        self.assertEqual(r.g.tiles.next.event.text, b"Coffee")  # firmware blocks publishing here
        r.g.host.lock = None
        r.g.open(True)
        self.assertEqual(r.view, "locked")
        self.assertIsNone(r.req)
        load_lock(r, False)
        self.assertIsNone(r.req)
        self.assertIn(b"Changed on phone", r.g.draw_test())

    def test_reclassifying_private_and_deleting_drops_old_titles(self):
        r = ready(save=True)
        settings(r)
        r.tap("titles")
        r.g.host.state.sleepNet = 900
        load_lock(r, True)
        lock_reply(r, [reminder()], event("Classified", extra="CLASS:PRIVATE\n"))
        self.assertEqual(r.g.interval, 900)
        page = r.g.draw_test()
        self.assertIn(b"Busy", page)
        self.assertNotIn(b"Classified", page)
        self.assertNotIn(b"Coffee", page)
        r.g.host.lock = None
        r.g.open(True)
        f = r.lua.eval(b'(require("lib.faces"))')
        sheet = f.read(r.g.host)
        data = r.table({"events": [], "first": sheet.first, "last": sheet.last, "offset": 0})
        empty = f.project(r.g.host, data, sheet)
        self.assertEqual(empty.changes[1].kind, b"Removed")
        self.assertNotIn("Classified", json.dumps(unpack(empty)))
        data.first += 7
        self.assertIsNone(f.project(r.g.host, data, sheet))

    def test_timed_sleep_off_expired_cache_and_network_error(self):
        for mode in ("day", "week", "month", "updates"):
            r = ready(save=True)
            settings(r)
            r.tap("sleep")
            r.tap(mode)
            r.tap("net0")
            r.tap("preview")
            r.assert_bounds()
            load_lock(r, True)
            self.assertIsNone(r.req)
            self.assertIn(b"Busy", r.g.draw_test())
            r.advance(3 * 86400000)
            r.g.on_load(r.g.host)
            self.assertNotIn(b"Busy", r.g.draw_test())
        r = ready(save=True)
        r.g.host.state.sleepNet = 3600
        load_lock(r, True)
        self.assertEqual(r.g.interval, 3600)
        r.complete(401)
        self.assertTrue(r.g.finished)
        self.assertIn(b"Last sync", r.g.draw_test())
        self.assertIn(b"Busy", r.g.draw_test())

    def test_live_home_panels_updates_and_exit_gate(self):
        r = ready(save=True)
        settings(r)
        r.tap("titles")
        r.tap("back")
        enable_lock(r)
        r.g.leave()
        r.g.isHome = True
        r.g.host.launch = r.table({"source": "home"})
        r.g.open(True)
        self.assertEqual(r.view, "home")
        self.assertEqual(r.op, "reminders")
        r.complete(200, [])
        discover(r)
        r.complete(207, raw=xml(listing(event("Remote event"))))
        self.assertIn("Remote event", labels(r))
        self.assertEqual(r.g.tiles.next.event.text, b"Remote event")
        for mode in ("week", "month", "updates", "day"):
            r.tap("tile_" + mode)
            self.assertEqual(r.view, "home")
            self.assertEqual(r.app.home.mode, mode.encode())
            r.assert_bounds()
        r.advance(60000)
        self.assertEqual(r.op, "reminders")
        r.complete(200, [])
        self.assertEqual(r.op, "davEvents")
        r.complete(207, raw=xml(listing(event("Remote edit"))))
        self.assertIn("Remote edit", labels(r))
        self.assertEqual(r.g.tiles.next.event.text, b"Remote edit")
        r.tap("enterCalendar")
        self.assertEqual(r.view, "locked")
        self.assertIsNone(r.req)
        r.tap("unlock")
        r.enter("654321")
        self.assertEqual(r.app.cal.mode, b"day")
        r.key("back")
        self.assertEqual(r.view, "home")
        r.tap("openApp")
        self.assertEqual(r.view, "locked")
        r.key("back")
        self.assertEqual(r.view, "home")
        r.tap("homeToggle")
        self.assertFalse(r.g.isHome)
        self.assertIsNone(r.req)
        r.advance(600000)
        self.assertIsNone(r.req)

    def test_live_home_user_confirmation_and_offline_retry(self):
        r = ready(save=True, touch=False)
        settings(r)
        r.tap("homeToggle")
        self.assertTrue(r.g.isHome)
        self.assertEqual(r.view, "home")
        self.assertEqual(r.op, "reminders")
        r.complete(429, headers={"retry-after": "90"})
        r.tap("homeRefresh")
        self.assertIsNone(r.req)
        r.advance(89999)
        self.assertIsNone(r.req)
        r.advance(1)
        self.assertEqual(r.op, "reminders")
        r.key("right")
        self.assertEqual(r.app.home.mode, b"day")
        r.key("down")
        r.key("ok")
        self.assertEqual(r.app.home.mode, b"week")

    def test_next_widget_can_open_tomorrow(self):
        r = ready(save=True)
        r.g.leave()
        r.g.host.launch = r.table({"source": "widget", "widget": "next"})
        r.g.open(True)
        discover(r)
        r.complete(200, [])
        tomorrow = event("Tomorrow", "DTSTART:20261227T133000Z", "DTEND:20261227T150000Z")
        r.complete(207, raw=xml(listing(tomorrow)))
        self.assertEqual(r.app.cal.mode, b"day")
        self.assertIn("Tomorrow", labels(r))

    def test_large_weekday_timeline_fits_host_json_limit(self):
        r = ready(save=True)
        r.g.host.state.faceTitles = True
        r.tap("refresh")
        discover(r)
        r.complete(200, [])
        rows = []
        for i in range(24):
            raw = event("Appointment " + str(i) + " ☕" * 15,
                        f"DTSTART:20261226T{i:02d}0000Z", f"DTEND:20261226T{i:02d}4500Z")
            rows.append(listing(raw, COL + f"item{i}.ics"))
        r.complete(207, raw=xml(*rows))
        for key in (b"day", b"next", b"week", b"updates"):
            tile = unpack(r.g.tiles[key])
            total = len(json.dumps(tile, separators=(",", ":"), ensure_ascii=False).encode())
            self.assertLessEqual(total, 4096, (key, total))
            for part in tile.values():
                if isinstance(part, dict) and "timeline" in part:
                    self.assertLessEqual(len(part["timeline"]), 32)

    def test_app_lock_can_sleep_only_on_explicit_selection(self):
        r = ready(save=True)
        settings(r)
        r.tap("sleep")
        r.tap("sleepToggle")
        self.assertEqual(r.g.host.state.sleepNet, 900)
        r.tap("back")
        r.tap("back")
        enable_lock(r)
        self.assertIsNone(r.g.systemAction)
        r.tap("lockSleep")
        self.assertEqual(r.g.systemAction, b"sleep")
        self.assertEqual(r.view, "locked")
        self.assertIsNone(r.app.account)
        self.assertIsNone(r.req)
        load_lock(r, False)
        self.assertIn(b"Busy", r.g.draw_test())
        self.assertNotIn(b"Coffee", r.g.draw_test())

    def test_home_rechecks_tags_without_skipping_notifications(self):
        r = ready(save=True)
        r.g.leave()
        r.g.isHome = True
        r.g.host.launch = r.table({"source": "home"})
        r.g.open(True)
        self.assertEqual(r.op, "reminders")
        r.complete(200, [])
        discover(r, tag="same-v1")
        self.assertEqual(r.op, "davEvents")
        r.complete(207, raw=xml(listing(event())))
        self.assertIsNone(r.req)
        r.advance(60000)
        r.complete(200, [reminder()])
        self.assertEqual(r.op, "davList")
        self.assertIn(b"getctag", r.req.body)
        r.complete(207, raw=xml(row(COL, fields("Work") + "<cs:getctag>same-v1</cs:getctag>")))
        self.assertIsNone(r.req)
        self.assertIn("Reminder", labels(r))
        r.tap("tile_month")
        r.assert_bounds()
        self.assertIn("tile_alert", hits(r))
        r.tap("tile_alert")
        self.assertEqual(r.app.home.mode, b"updates")
        r.advance(60000)
        r.complete(200, [])
        r.complete(207, raw=xml(row(COL, fields("Work") + "<cs:getctag>new-v2</cs:getctag>")))
        self.assertEqual(r.op, "davEvents")
        r.complete(207, raw=xml())
        self.assertIn("Removed", labels(r))
        self.assertNotIn("Reminder", labels(r))

    def test_private_alarms_do_not_leak_calendar_or_preference(self):
        r = ready(save=True)
        settings(r)
        r.tap("titles")
        f = r.lua.eval(b'(require("lib.faces"))')
        wrong = reminder()
        wrong["object_id"] = hashlib.sha256(b"unselected").hexdigest()
        before = r.app.cal.snapshot
        before.alerts = f.alerts(r.g.host, r.table([wrong, {"app": "spreed", "subject": "urgent"}]))
        feed = unpack(f.stream(before, r.g.host.clock.now()))
        self.assertNotIn("Reminder", json.dumps(feed))
        self.assertNotIn("urgent", json.dumps(feed))
        r.g.zone = 60
        self.assertIsNone(f.read(r.g.host))
        r.g.zone = 0
        r.g.host.state.faceTitles = False
        self.assertIsNone(f.read(r.g.host))

    def test_week_on_classic_never_requires_desk(self):
        r = ready(save=True, touch=False)
        self.assertIsNone(r.g.host.widget)
        self.assertIn(CACHE, r.files)
        settings(r)
        self.assertNotIn("widgets", hits(r))
        r.tap("sleep")
        r.tap("week")
        r.tap("net60")
        load_lock(r, False)
        self.assertIn(b"Mon", r.g.draw_test())
        self.assertEqual(r.g.interval, 3600)

    def test_sleep_batches_full_response_and_favors_upcoming_over_past(self):
        r = ready(save=True)
        settings(r)
        r.tap("titles")
        r.g.host.state.sleepNet = 300
        load_lock(r, True)
        r.complete(200, [])
        r.complete(207, raw=xml(row(DAV, f"<d:current-user-principal><d:href>{WHO}</d:href></d:current-user-principal>")))
        r.complete(207, raw=xml(row(WHO, f"<c:calendar-home-set><d:href>{HOME}</d:href></c:calendar-home-set>")))
        r.complete(207, raw=xml(row(COL, fields("Work"))))
        data = [listing(event("Earlier", "DTSTART:20261222T090000Z", "DTEND:20261222T093000Z"),
                        COL + f"past{i}.ics") for i in range(103)]
        data.append(listing(event("Upcoming meeting")))
        body = xml(*data)
        self.assertLess(len(body), 131072)
        r.complete(207, raw=body)
        self.assertFalse(r.g.finished)
        self.assertIn(b"Coffee", r.g.draw_test())
        r.advance(200)
        self.assertTrue(r.g.finished)
        self.assertIn(b"Upcoming meeting", r.g.draw_test())
        self.assertIn(b"Limited view", r.g.draw_test())
        sheet = r.lua.eval(b'(require("lib.faces"))').read(r.g.host)
        self.assertEqual(len(sheet.events), 96)
        self.assertTrue(sheet.crowded)

    def test_changed_calendar_selection_refuses_old_cache_even_if_card_removal_fails(self):
        r = ready(save=True)
        f = r.lua.eval(b'(require("lib.faces"))')
        self.assertIsNotNone(f.read(r.g.host))
        r.g.host.state.hidden = r.table({"a": True})
        self.assertIsNone(f.read(r.g.host))

    def test_lock_keeps_chat_previews_disabled(self):
        r = connect(remember=True)
        r.tap("account")
        r.tap("previews")
        r.tap("guard")
        r.tap("changeLock")
        r.enter("reader key")
        r.enter("reader key")
        r.tap("lockNow")
        r.tap("unlock")
        r.enter("reader key")
        self.assertFalse(r.app.previews)
        self.assertIn(b"includeLastMessage=0", r.req.url)
