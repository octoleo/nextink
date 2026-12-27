"""Network and display regressions for Calendar, Live Home and timer wakes."""
import gzip
import json
import unittest

from reader import ROOT, Reader, unpack
from test_calendar import (COL, EPOCH, HOME, directory, discover, event,
                           fields, listing, row, xml)
from test_client import connect
from test_faces import CACHE, load_lock, reminder, settings
from test_startup import hits, labels

ROUTE = b"calendar-route.bin"
OTHER = HOME + "z/"
TAG = "<cs:getctag>{}</cs:getctag>"


def other(tag="z1", write=True):
    return row(OTHER, fields("Z Team", write) + (TAG.format(tag) if tag else ""))


def report(r, title="Reading", path=COL):
    assert r.op == "davEvents" and r.req.url.decode().endswith(path)
    r.complete(207, raw=xml(listing(event(title), path + "session.ics")))


def board(saved=False, two=False, alerts=True):
    r = connect(remember=saved)
    r.g.customTime = EPOCH
    if saved:
        r.g.desk()
    r.tap("calendar")
    discover(r, (other(),) if two else (), tag="v1")
    report(r)
    if two:
        report(r, "Tea", OTHER)
    if saved and alerts:
        assert r.op == "reminders"
        r.complete(200, [])
        r.advance(60)
    return r


def home(r):
    r.g.leave()
    r.g.keepWifi = None
    r.g.isHome = True
    r.g.host.launch = r.table({"source": "home"})
    r.g.open(True)
    assert r.view == "home"


def names(r):
    return [e.title.decode() for e in r.app.cal.data.events.values()]


class Refresh(unittest.TestCase):
    def test_brand_and_original_identity(self):
        manifest = json.loads((ROOT / "manifest.json").read_text())
        self.assertEqual(manifest["display_name"], "Nextink")
        self.assertEqual(manifest["display_names"], {f.stem: "Nextink" for f in (ROOT / "lang").glob("*.tsv")})
        self.assertEqual(manifest["app_id"], "nextchat-4e6a4805")
        self.assertIn("Nextink", labels(Reader()))
        r = connect()
        self.assertIn("Nextink", labels(r))
        r.tap("calendar")
        self.assertTrue(r.req.headers[b"User-Agent"].startswith(
            f"Nextink/{manifest['version']} ".encode()))

    def test_open_wakes_with_real_read_and_no_online_probe(self):
        r = board(saved=True)
        r.g.leave()
        r.g.keepWifi, r.g.offline = None, True
        r.g.open(False)
        self.assertEqual(r.g.keepWifi, -1)
        self.assertEqual(r.op, "davList")
        self.assertEqual(r.req.method, b"PROPFIND")
        self.assertGreaterEqual(r.req.timeout_ms, 12000)
        self.assertIn("Connecting to Wi-Fi", " ".join(labels(r)))
        self.assertGreater(r.app.cal.counts[r.app.cal.day], 0)
        r.g.offline = False
        self.assertEqual(names(r), ["Reading"])  # Available before the first reply
        directory(r, tag="v1")
        self.assertEqual(r.op, "reminders")  # No events downloaded for an unchanged month
        r.complete(200, [])
        r.advance(91000)
        self.assertIsNone(r.req)
        r.g.keepWifi = None
        r.app.resume(r.app, r.g.host)
        self.assertEqual(r.g.keepWifi, -1)
        self.assertEqual(r.op, "davList")

    def test_repeated_taps_swipes_and_unchanged_auto_check(self):
        r = board(saved=True)
        before, published, file = r.g.attempts, r.g.publishes, r.files[CACHE]
        for _ in range(4):
            r.tap("refresh")
            r.g.swipe(b"swipe_down")
        self.assertEqual(r.g.attempts - before, 1)
        self.assertIn(b"getctag", r.req.body)
        directory(r, tag="v1")
        self.assertFalse(r.app.cal.loading)
        self.assertEqual(names(r), ["Reading"])
        self.assertIsNone(r.req)
        r.advance(120000)
        self.assertEqual(r.op, "davList")
        directory(r, tag="v1")
        self.assertEqual(r.op, "reminders")
        r.complete(200, [])
        r.advance(100)
        self.assertEqual(r.g.publishes, published)
        self.assertEqual(r.files[CACHE], file)

    def test_edit_then_remove_on_phone_only_loads_changed_collection(self):
        r = board(two=True)
        before = r.g.attempts
        r.tap("refresh")
        directory(r, (other("z2"),), tag="v1")
        report(r, "Changed on phone", OTHER)
        self.assertIsNone(r.req)
        self.assertEqual(r.g.attempts-before, 2)
        self.assertCountEqual(names(r), ["Reading", "Changed on phone"])
        r.tap("refresh")
        directory(r, (other("z3"),), tag="v1")
        self.assertTrue(r.req.url.decode().endswith(OTHER))
        r.complete(207, raw=xml())
        self.assertEqual(names(r), ["Reading"])

    def test_membership_privileges_and_missing_tags(self):
        r = board(two=True)
        r.tap("refresh")
        r.complete(207, raw=xml(row(COL, fields("Renamed", False) + TAG.format("v1"))))
        self.assertIsNone(r.req)
        self.assertEqual(names(r), ["Reading"])
        self.assertNotIn("add", hits(r))
        self.assertFalse(r.app.cal.data.events[1].calendar.edit)
        self.assertEqual(r.app.cal.data.events[1].calendar.name, b"Renamed")
        for title in ("New event", "Another edit"):
            r.tap("refresh")
            directory(r, (other(None),), tag="v1")
            report(r, title, OTHER)
            self.assertCountEqual(names(r), ["Reading", title])
            self.assertIsNone(r.req)

    def test_new_month_offset_and_partial_data_never_trust_old_tag(self):
        r = board()
        r.g.zone = 120
        r.tap("refresh")
        directory(r, tag="v1")
        self.assertEqual(r.op, "davEvents")
        r.complete(207, raw=xml(listing(b"broken calendar")))
        self.assertTrue(r.app.cal.data.limited)
        r.tap("refresh")
        directory(r, tag="v1")
        report(r)
        self.assertEqual(r.app.cal.data.offset, 120)
        r.tap("nextDate")
        self.assertEqual(r.op, "davEvents")
        self.assertIn(b'start="20261226T220000Z" end="20270208T220000Z"', r.req.body)
        r.tap("prevDate")
        self.assertIsNone(r.req)
        self.assertFalse(r.app.cal.loading)
        self.assertEqual(names(r), ["Reading"])

    def test_slow_or_missing_notifications_do_not_block_events(self):
        r = board(saved=True, alerts=False)
        self.assertFalse(r.app.cal.loading)
        self.assertIn("refresh", hits(r))
        self.assertEqual(r.op, "reminders")
        r.tap("day")
        self.assertIn("Reading", labels(r))
        r.advance(100)
        self.assertIn(CACHE, r.files)
        self.assertIn(b"week", r.g.tiles)
        r.advance(4000)
        self.assertIsNone(r.req)
        self.assertIsNone(r.app.cal.problem)
        r.tap("refresh")
        directory(r, tag="v2")
        report(r, "Edited")
        self.assertEqual(names(r), ["Edited"])
        self.assertIsNone(r.req)

    def test_offline_wakes_through_calendar_and_recovers_during_backoff(self):
        r = board()
        r.g.offline = True
        r.advance(4000)
        self.assertEqual(r.op, "davList")
        self.assertGreaterEqual(r.req.timeout_ms, 12000)
        r.complete(None, error="no_network")
        r.advance(400)
        self.assertEqual(r.op, "davList")
        self.assertEqual(r.req.headers.Connection, b"close")
        r.complete(None, error="no_network")
        self.assertFalse(r.app.cal.loading)
        self.assertEqual(names(r), ["Reading"])
        r.advance(2000)
        r.complete(None, error="io_error")
        r.advance(400)
        r.complete(None, error="io_error")
        r.g.offline = False
        r.advance(1200)
        self.assertEqual(r.op, "davList")
        directory(r, tag="v1")
        self.assertFalse(r.app.cal.problem)
        self.assertIsNone(r.req)

    def test_switching_view_does_not_postpone_network_recovery(self):
        r = board()
        r.tap("refresh")
        r.complete(None, error="io_error")
        r.advance(400)
        r.complete(None, error="io_error")
        r.advance(1000)
        r.tap("day")
        self.assertIn("Reading", labels(r))
        r.advance(999)
        self.assertIsNone(r.req)
        r.advance(1)
        self.assertEqual(r.op, "davList")
        directory(r, tag="v1")
        self.assertIsNone(r.app.cal.problem)
        self.assertIsNone(r.req)

    def test_filters_stay_with_collection_when_directory_changes_during_refresh(self):
        r = board(two=True)
        r.tap("refresh")
        r.tap("menu")
        r.tap("filters")
        r.tap("cal1")  # hide Work
        moved = row(OTHER, fields("A Team") + TAG.format("z1"))
        directory(r, (moved,), tag="v1")
        self.assertIn("A Team", labels(r))
        r.tap("apply")
        report(r, "Still selected", OTHER)
        self.assertEqual(names(r), ["Still selected"])
        self.assertIsNone(r.req)

    def test_429_hold_blocks_manual_and_radio_retry(self):
        r = board()
        r.tap("refresh")
        r.complete(429, headers={"retry-after": "90"})
        r.g.offline = True
        r.tap("refresh")
        r.advance(89999)
        self.assertIsNone(r.req)
        r.advance(1)
        self.assertEqual(r.op, "davList")

    def test_timeout_busy_and_navigation_release_the_slot(self):
        r = board()
        r.tap("refresh")
        r.advance(7000)
        self.assertIsNone(r.req)
        r.advance(400)
        self.assertEqual(r.op, "davList")
        r.advance(4600)
        self.assertFalse(r.app.cal.loading)
        self.assertIn("timed out", r.app.cal.problem.decode())
        self.assertEqual(names(r), ["Reading"])
        r.g.alwaysBusy = True
        r.tap("refresh")
        r.advance(3300)
        self.assertFalse(r.app.cal.loading)
        r.g.alwaysBusy = False
        r.tap("refresh")
        r.complete(None, error="io_error")
        r.key("back")
        self.assertEqual(r.op, "rooms")
        r.advance(500)
        self.assertEqual(r.op, "rooms")

    def test_route_is_bound_to_user_checked_and_expired(self):
        for failure in ("garbled", "foreign", "stale", "other user"):
            with self.subTest(failure=failure):
                r = board(saved=True)
                self.assertNotIn(b"example.org", r.files[ROUTE])
                self.assertNotIn(b"Reading", r.files[ROUTE])
                self.assertNotIn(b"remote.php", r.files[ROUTE])
                session = r.lua.eval(b'(require("lib.session"))')
                host = r.g.host
                if failure == "garbled":
                    r.files[ROUTE] = b"bad"
                elif failure == "foreign":
                    saved = session.route(host, r.app.account)
                    saved.home = b"https://other.example.org/remote.php/dav/calendars/new/"
                    session.saveRoute(host, r.app.account, saved)
                elif failure == "stale":
                    r.g.customTime = EPOCH + 6*3600
                else:
                    r.app.account.authorization = b"Basic bmV3OnVzZXI="
                    session.save(host, r.app.account)
                r.g.leave()
                r.g.open(True)
                self.assertEqual(r.op, "davPrincipal")

    def test_moved_home_discovers_once_on_original_origin(self):
        r = board(saved=True)
        r.g.leave()
        r.g.open(True)
        self.assertEqual(r.op, "davList")
        r.complete(301, headers={"location":"https://other.example.org/dav/"})
        self.assertEqual(r.op, "davPrincipal")
        self.assertNotIn(b"other.example.org", r.req.url)
        discover(r, tag="later")
        report(r, "Found again")
        self.assertEqual(names(r), ["Found again"])

    def test_gzip_and_controlled_recovery_on_bad_collection_response(self):
        r = board()
        r.tap("refresh")
        self.assertEqual(r.req.headers[b"Accept-Encoding"], b"gzip")
        r.complete(207, raw=gzip.compress(xml(row(COL,fields("Work")+TAG.format("v1")))))
        self.assertIsNone(r.req)
        r.tap("refresh")
        r.complete(207, raw=b"not XML")
        self.assertEqual(r.op, "davPrincipal")
        r.complete(207, raw=b"not XML")
        self.assertIsNone(r.req)
        self.assertEqual(names(r), ["Reading"])

    def test_deferred_publish_cannot_undo_signout_or_privacy_change(self):
        for action in ("titles", "widgets", "saveLogin"):
            r = board(saved=True, alerts=False)
            if action == "saveLogin":
                for key in ("menu", "account", action):
                    r.tap(key)
            else:
                settings(r)
                r.tap(action)
            r.advance(500)
            if action == "titles":
                self.assertEqual(r.g.tiles.next.event.text, b"Reading")
            else:
                self.assertFalse(list(r.g.tiles))
            if action == "saveLogin":
                self.assertFalse(r.files)

    def test_home_recovers_and_refreshes_event_before_late_reminder(self):
        r = board(saved=True)
        home(r)
        self.assertEqual(r.g.keepWifi, -1)
        directory(r, tag="v1")
        self.assertEqual(r.op, "reminders")
        r.advance(100)
        first = r.g.publishes
        r.complete(200, [reminder()])
        r.advance(100)
        self.assertIn("Reminder", labels(r))
        self.assertGreater(r.g.publishes, first)
        r.g.offline = True
        r.advance(4000)
        self.assertEqual(r.op, "davList")
        r.g.offline = False
        r.g.keepWifi = None
        r.app.resume(r.app, r.g.host)
        self.assertEqual(r.g.keepWifi, -1)
        directory(r, tag="v2")
        report(r, "Call")
        r.complete(404)
        self.assertFalse(r.app.home.stale)
        self.assertIsNone(r.req)

    def test_timer_wakes_with_dav_reuses_tags_and_keeps_failed_alerts_optional(self):
        r = board(saved=True)
        r.g.offline = True
        r.g.keepWifi = None
        load_lock(r, True)
        self.assertIsNone(r.g.keepWifi)
        self.assertEqual(r.req.method, b"PROPFIND")
        self.assertTrue(r.req.url.decode().endswith(HOME))
        self.assertGreaterEqual(r.req.timeout_ms, 12000)
        r.g.offline = False
        r.complete(None, error="io_error")
        r.advance(300)
        self.assertTrue(r.req.url.decode().endswith(HOME))
        r.complete(207, raw=xml(row(COL, fields("Work")+TAG.format("v1"))))
        self.assertIn(b"notifications", r.req.url)
        r.complete(None, error="timeout")
        self.assertTrue(r.g.finished)
        self.assertIn(b"Nextink", r.g.draw_test())
        self.assertIn(b"Busy", r.g.draw_test())


    def test_large_decode_can_be_cancelled_without_late_overwrite(self):
        r = board()
        r.tap("refresh")
        directory(r, tag="v2")
        rows = [listing(event(f"Event {i}"), COL + f"event{i}.ics") for i in range(150)]
        r.complete(207, raw=xml(*rows))
        self.assertTrue(r.app.cal.loading)
        self.assertIsNotNone(r.app.calParse)
        before = r.g.attempts
        r.tap("refresh")
        self.assertEqual(r.g.attempts, before)
        r.tap("nextDate")
        self.assertIsNone(r.app.calParse)
        r.complete(207, raw=xml())
        r.advance(100)
        self.assertEqual(names(r), [])
        self.assertIsNone(r.req)
        self.assertFalse(r.app.cal.loading)

    def test_many_events_fit_two_mib_and_unchanged_check_skips_reports(self):
        r = board(saved=True)
        for i in range(3):
            r.tap("refresh")
            directory(r, tag=f"v{2+i}")
            r.complete(None, error="limit_exceeded")
            for part in range(2):
                r.complete(None, error="limit_exceeded")
                for page in range(2):
                    start = (part * 2 + page) * 73
                    batch = [listing(event(f"Event {n}"), COL + f"event{n}.ics")
                             for n in range(start, start+73)]
                    r.complete(207, raw=xml(*batch))
                    r.advance(20)
            self.assertIsNone(r.req)
            self.assertEqual(len(names(r)), 292)
            self.assertFalse(r.app.cal.data.limited)
            r.advance(100)
            self.assertLessEqual(len(r.app.cal.snapshot.events), 96)
        r.tap("refresh")
        directory(r, tag="v4")
        self.assertIsNone(r.req)
        self.assertEqual(len(names(r)), 292)


    def test_home_and_timer_merge_changes_without_leaking_private_details(self):
        r = board(saved=True, two=True)
        settings(r)
        r.tap("titles")
        home(r)
        directory(r, (other("z2"),), tag="v1")
        self.assertTrue(r.req.url.decode().endswith(OTHER))
        report(r, "On the phone", OTHER)
        r.complete(200, [])
        self.assertCountEqual([e.title for e in r.app.home.sheet.events.values()],
                              [b"Reading", b"On the phone"])
        load_lock(r, True)
        r.complete(207, raw=xml(row(COL, fields("Work") + TAG.format("v1")), other("z3")))
        self.assertTrue(r.req.url.decode().endswith(OTHER))
        body = event("Private appointment", extra="CLASS:PRIVATE\nLOCATION:Private room\n")
        r.complete(207, raw=xml(listing(body, OTHER+"session.ics")))
        self.assertIn(b"notifications", r.req.url)
        r.complete(200, [])
        self.assertTrue(r.g.finished)
        faces = r.lua.eval(b'(require("lib.faces"))')
        saved = faces.read(r.g.host)
        self.assertCountEqual([e.title for e in saved.events.values()], [b"Reading", b"Busy"])
        encoded = json.dumps(unpack(saved))
        for forbidden in ("Private appointment", "Private room", "On the phone", "example.org",
                          "Work", "Team", "remote.php", "session.ics", "z3"):
            self.assertNotIn(forbidden, encoded)

    def test_removing_calendar_updates_month_dots_outside_shortlist(self):
        r = connect(remember=True)
        r.g.customTime = EPOCH
        r.g.desk()
        r.tap("calendar")
        discover(r, (other(),), tag="v1")
        earlier = event("Week one", "DTSTART:20261203T140000Z", "DTEND:20261203T160000Z")
        r.complete(207, raw=xml(listing(earlier)))
        report(r, "Removed later", OTHER)
        r.complete(200, [])
        r.advance(100)
        home(r)
        today = r.app.home.sheet.day
        faces = r.lua.eval(b'(require("lib.faces"))')
        directory(r, tag="v1")
        self.assertEqual(r.op, "reminders")
        r.complete(200, [])
        self.assertEqual(len(r.app.home.sheet.events), 0)
        counts = faces.counts(r.app.home.sheet)
        self.assertEqual(counts[today-23], 1)
        self.assertEqual(counts[today], 0)
        self.assertIn("Removed", labels(r))

    def test_crowded_live_projection_pulls_everything_on_change(self):
        r = connect(remember=True)
        r.g.customTime = EPOCH
        r.tap("calendar")
        discover(r, (other(),), tag="v1")
        crowded = [listing(event(f"Meeting {i}"), COL + f"m{i}.ics") for i in range(100)]
        r.complete(207, raw=xml(*crowded))
        r.advance(60)
        report(r, "Other", OTHER)
        r.complete(200, [])
        r.advance(60)
        self.assertTrue(r.app.cal.snapshot.crowded)
        home(r)
        directory(r, (other("z2"),), tag="v1")
        report(r)
        report(r, "Updated", OTHER)
        self.assertEqual(r.op, "reminders")
        r.complete(200, [])
        self.assertEqual(len(r.app.home.sheet.events), 2)
        self.assertFalse(r.app.home.sheet.crowded)
