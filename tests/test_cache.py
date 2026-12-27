"""Warm starts never authorize a write, expose stale credentials or send a read."""
import unittest

from reader import unpack
from test_calendar import EPOCH, directory, discover, event, listing, ready, xml
from test_client import connect, msg, query, room
from test_faces import LOGIN, enable_lock
from test_startup import hits, labels
from test_tasks import collection, items, loaded, task

MONTH = b"calendar-month.bin"
TASKS = b"tasks-open.bin"
TALK = b"talk-recent.bin"


def saved_chat():
    r = connect(remember=True)
    r.advance(40)
    r.tap("room1")
    r.complete(200, [msg(i, f"Row {i} " + "abc " * 60) for i in range(18, 12, -1)])
    r.advance(40)
    return r


class Cache(unittest.TestCase):
    def test_pinned_month_restores_quickly_and_skips_unchanged_report(self):
        r = connect(remember=True)
        r.g.customTime = EPOCH
        r.g.desk()
        r.tap("calendar")
        discover(r, tag="same")
        r.complete(207, raw=xml(listing(event("Project planning"))))
        r.complete(200, [])
        r.advance(80)
        self.assertNotIn(b"Project planning", r.files[MONTH])
        r.tap("nextDate")
        self.assertEqual(r.op, "davEvents")
        saved = r.files[MONTH]
        r.complete(207, raw=xml())
        r.advance(80)
        self.assertEqual(r.files[MONTH], saved)
        r.tap("today")
        r.tap("day")
        self.assertIsNone(r.req)
        self.assertIn("Project planning", labels(r))
        r.g.leave()
        r.g.offline = True
        r.g.open(False)
        self.assertIn("Project planning", labels(r))
        self.assertEqual(r.op, "davList")
        r.g.offline = False
        directory(r, tag="same")
        self.assertEqual(r.op, "reminders")
        self.assertIn("Project planning", labels(r))

    def test_switching_month_while_revalidating_keeps_discovery_and_invitations(self):
        r = ready(save=True)
        r.g.leave()
        r.g.open(True)
        r.tap("nextDate")
        self.assertEqual(r.op, "davList")
        directory(r)
        self.assertEqual(r.op, "davEvents")
        self.assertTrue(r.app.cal.book.addresses)

    def test_new_month_and_changed_zone_do_not_present_wrong_events(self):
        for change in ("month", "zone"):
            r = ready(save=True)
            r.tap("day")
            r.g.leave()
            if change == "month":
                r.g.customTime = EPOCH + 10 * 86400
            else:
                r.g.zone = 330
            r.g.open(True)
            self.assertIsNone(r.app.cal.data)
            self.assertNotIn("Coffee", labels(r))

    def test_task_widget_launch_before_radio_and_live_removal(self):
        r = loaded(task())
        self.assertNotIn(b"Water the garden", r.files[TASKS])
        r.g.leave()
        r.g.offline = True
        r.g.host.launch = r.table({"source": "widget", "widget": "tasks"})
        r.g.open(False)
        self.assertIn("Water the garden", labels(r))
        self.assertEqual(r.op, "davList")
        directory(r, [collection("v2")])
        self.assertEqual(r.op, "davTasks")
        r.complete(207, raw=items())
        self.assertNotIn("Water the garden", labels(r))
        self.assertEqual(r.g.tiles.tasks.count, b"0 left")

    def test_saved_chat_scroll_has_no_read_receipts_send_or_reaction(self):
        r = saved_chat()
        self.assertNotIn(b"Row 18", r.files[TALK])
        r.g.leave()
        r.g.offline = True
        r.g.open(True)
        self.assertTrue(r.app.savedRooms)
        self.assertIn("Room 1", labels(r))
        r.tap("room1")
        self.assertTrue(r.app.savedChat)
        self.assertFalse(r.app.loaded)
        self.assertEqual(query(r)["setReadMarker"], ["0"])
        self.assertIn("Row 18", " ".join(labels(r)))
        self.assertNotIn("reply", hits(r))
        self.assertFalse(any(k.startswith(("react", "url")) for k in hits(r)))
        r.key("right")
        self.assertGreater(r.app.pos.row, 1)
        r.key("left")
        self.assertEqual(r.app.pos.row, 1)
        self.assertEqual(len(r.app.pendingReads), 0)
        self.assertIsNone(r.app.frame.seen)
        r.complete(200, [msg(19, "New arrival")])
        self.assertFalse(r.app.savedChat)
        self.assertIn("New arrival", labels(r))
        self.assertNotIn("Row 18", " ".join(labels(r)))

    def test_chat_expires_and_disappears_after_access_denied(self):
        r = saved_chat()
        r.g.leave()
        r.g.open(True)
        r.tap("room1")
        r.complete(403)
        self.assertNotIn(TALK, r.files)
        self.assertEqual(r.view, "confirm")
        r.key("back")
        self.assertNotIn("Room 1", labels(r))
        r = saved_chat()
        r.g.leave()
        r.g.customTime = 1781000000 + 86401
        r.g.open(True)
        self.assertFalse(r.app.savedRooms)
        self.assertNotIn("Room 1", labels(r))

    def test_never_copy_password_or_expiring_text_to_the_card(self):
        for protected in (False, True):
            last = msg(42, "Never store me", expirationTimestamp=0 if protected else 1781000900)
            r = connect(remember=True, rooms=[room(1, hasPassword=protected, lastMessage=last)])
            r.tap("room1")
            r.complete(200, [last])
            r.advance(100)
            session = r.lua.eval(b'(require("lib.session"))')
            saved = session.readFor(r.g.host, r.app.account, TALK, 57344)
            self.assertNotIn("Never store me", str(unpack(saved)))
            self.assertFalse(list(saved.chats.values()))

    def test_invalid_or_different_account_cache_falls_back_to_live(self):
        for kind in ("different", "damaged"):
            r = saved_chat()
            raw = r.files[TALK]
            if kind == "different":
                # Simulate an old card image without sharing any login material.
                r.g.leave()
                r.g.host.device.id_for_app = b"2" * 32
                r.g.open(True)
                self.assertEqual(r.view, "confirm")
                self.assertNotIn("Room 1", labels(r))
                r.tap("accept")
                self.assertNotIn(TALK, r.files)
            else:
                r.g.leave()
                r.files[TALK] = raw[:32]
                r.g.open(True)
                self.assertFalse(r.app.savedRooms)
                self.assertEqual(r.op, "rooms")

    def test_clear_cache_preserves_login_stop_remembering_wipes_everything(self):
        for action in ("clearCache", "saveLogin", "logout"):
            r = ready(save=True)
            r.tap("tasks")
            directory(r, [collection()])
            r.complete(207, raw=items(task()))
            r.advance(60)
            self.assertTrue({MONTH, TALK, TASKS, LOGIN}.issubset(r.files))
            r.tap("apps")
            r.tap("account")
            r.tap(action)
            if action != "saveLogin":
                r.tap("accept")
            if action == "logout" and r.req:
                r.complete(200, {})
            r.advance(5000)
            self.assertEqual(set(r.files), {LOGIN} if action == "clearCache" else set())
            self.assertEqual(list(r.g.tiles.keys()), [])
            self.assertFalse(r.app.savedMonth)
            self.assertFalse(r.app.savedTasks)

    def test_lock_gate_before_cache_and_disabling_previews(self):
        r = connect(remember=True)
        r.advance(100)
        self.assertIn(TALK, r.files)
        enable_lock(r)
        r.tap("lockNow")
        self.assertEqual(r.view, "locked")
        self.assertNotIn("Room 1", labels(r))
        self.assertIsNone(r.app.recent)
        r.tap("unlock")
        r.enter("654321")
        self.assertIn("Room 1", labels(r))
        r.tap("account")
        r.tap("previews")
        self.assertNotIn(TALK, r.files)
        r.advance(5000)
        self.assertNotIn(TALK, r.files)
