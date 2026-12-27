"""Nextcloud Tasks through the actual reader controllers and sleep entry point."""
import unittest

from reader import unpack
from test_calendar import EPOCH, HOME, directory, discover, fields, listing, row, xml
from test_client import connect
from test_faces import load_lock
from test_startup import hits, labels

LIST = HOME + "tasks/"
ITEM = LIST + "job.ics"


def collection(tag="v1", write=True, label="Personal", url=LIST):
    props = fields(label, write).replace("VEVENT", "VTODO")
    return row(url, props + f"<cs:getctag>{tag}</cs:getctag>")


def task(title="Water the garden", due="20261226", extra="", uid="job"):
    date = "DUE;VALUE=DATE:" + due + "\n" if due else ""
    return (f"BEGIN:VCALENDAR\nVERSION:2.0\nBEGIN:VTODO\nUID:{uid}\nSUMMARY:{title}\n"
            f"{date}{extra}END:VTODO\nEND:VCALENDAR\n").replace("\n", "\r\n").encode()


def items(*bodies):
    return xml(*(listing(v, LIST + ("job" if i == 0 else str(i)) + ".ics", "v1")
                 for i, v in enumerate(bodies)))


def buttons(r, key):
    """Navigate only by hardware keys, without simulating a tap."""
    r.assert_bounds()
    assert key in hits(r), (key, hits(r))
    for _ in range(len(hits(r)) + 1):
        if r.app.focus == key.encode():
            r.key("ok")
            r.assert_bounds()
            return
        r.key("down")
    raise AssertionError(f"Unreachable target {key}")


def launch(section="tasks", remember=True, classic=False, titles=False):
    r = connect(remember=remember)
    r.g.customTime = EPOCH
    r.g.desk()
    if classic:
        r.g.host.input.pointer = False
        r.g.host.input[b"keys"].ok = True
        r.app.keys = True
    if titles:
        r.g.host.state.taskTitles = True
    go = (lambda k: buttons(r, k)) if classic else r.tap
    go("apps")
    r.assert_bounds()
    if section != "apps":
        go(section)
        r.assert_bounds()
    return r


def loaded(*bodies, write=True, **options):
    r = launch(**options)
    discover(r, [collection(write=write)])
    assert r.op == "davTasks"
    assert b"VTODO" in r.req.body and b"COMPLETED" in r.req.body
    r.complete(207, raw=items(*bodies))
    r.advance(80)
    r.assert_bounds()
    return r


class Tasks(unittest.TestCase):
    def test_today_includes_overdue_and_started_but_not_finished_or_future(self):
        r = loaded(task(), task("Yesterday", "20261225"), task("Later", "20270101"),
                   task("No date", ""), task("In progress", "", "DTSTART;VALUE=DATE:20261225\n"),
                   task("Done", extra="PERCENT-COMPLETE:100\n"), task("Cancelled", extra="STATUS:CANCELLED\n"))
        self.assertEqual({e.title for e in r.app.frame.entries.values()},
                         {b"Yesterday", b"Water the garden", b"In progress"})
        self.assertIn("3 left · 1 overdue", labels(r))
        r.tap("all")
        self.assertIn("5 left · 1 overdue", labels(r))
        self.assertIn("No date", labels(r))
        self.assertIn("Later", labels(r))
        r.tap("row1")
        r.assert_bounds()
        self.assertIn("completeTask", hits(r))
        r.key("back")
        self.assertIn("tick1", hits(r))

    def test_classic_create_select_date_tick_and_undo(self):
        r = loaded(classic=True)
        buttons(r, "addTask")
        self.assertEqual(r.g.inputOptions.max_bytes, 256)
        title = "Lunch, fruit; thé"
        r.enter(title)
        buttons(r, "pickDay")
        original = r.app.panel.pick
        r.key("right")
        r.key("ok")
        self.assertEqual(r.app.panel.draft.day, original + 1)
        buttons(r, "today")
        buttons(r, "chooseList")
        buttons(r, "list1")
        buttons(r, "saveTask")
        self.assertEqual(r.req.method, b"PUT")
        self.assertEqual(r.req.headers[b"If-None-Match"], b"*")
        self.assertIn(b"DUE;VALUE=DATE:20261226", r.req.body)
        self.assertIn(r"SUMMARY:Lunch\, fruit\; thé".encode(), r.req.body)
        original = r.req.body
        target = r.req.url
        r.complete(201, headers={"etag": '"v2"'})
        self.assertIn(title, labels(r))
        buttons(r, "tick1")
        self.assertEqual((r.req.method, r.req.url), (b"GET", target))
        r.complete(200, raw=original, headers={"etag": '"v2"'})
        self.assertEqual((r.req.method, r.req.url), (b"PUT", target))
        self.assertEqual(r.req.headers[b"If-Match"], b'"v2"')
        self.assertIn(b"STATUS:COMPLETED", r.req.body)
        self.assertEqual(r.req.body.count(b"PERCENT-COMPLETE:"), 1)
        r.complete(204, headers={"etag": '"v3"'})
        self.assertEqual(r.g.tiles.tasks.count, b"0 left")
        buttons(r, "undo")
        self.assertEqual(r.req.headers[b"If-Match"], b'"v3"')
        self.assertEqual(r.req.body, original)
        r.complete(204, headers={"etag": '"v4"'})
        self.assertEqual(r.g.tiles.tasks.count, b"1 left")
        self.assertEqual(r.app.frame.entries[1].title, title.encode())

    def test_preserves_alarm_and_unknown_fields_and_changes_sequence(self):
        original = task(extra="SEQUENCE:2\nX-TEST:yes\nDESCRIPTION:One\\nTwo\nBEGIN:VALARM\n"
                              "ACTION:DISPLAY\nSUMMARY:Do not replace\nTRIGGER:-PT30M\nEND:VALARM\n")
        r = loaded(original)
        r.tap("tick1")
        r.complete(200, raw=original, headers={"etag": '"v1"'})
        self.assertEqual(r.op, "davTaskSave")
        self.assertIn(b"SEQUENCE:3\r\n", r.req.body)
        self.assertIn(b"X-TEST:yes\r\n", r.req.body)
        self.assertIn(b"SUMMARY:Do not replace\r\n", r.req.body)
        self.assertIn(b"DESCRIPTION:One\\nTwo", r.req.body)

    def test_respect_permissions_recurrence_and_concurrent_edit(self):
        for write, extra in [(False, ""), (True, "RRULE:FREQ=WEEKLY\n")]:
            r = loaded(task(extra=extra), write=write)
            r.tap("tick1")
            self.assertIsNone(r.req)
            r.tap("row1")
            self.assertNotIn("completeTask", hits(r))
        r = loaded(task())
        r.tap("tick1")
        r.complete(200, raw=task("Edited on phone"), headers={"etag": '"changed"'})
        self.assertEqual(r.op, "davList")
        self.assertNotIn(b"tasks-open.bin", r.files)
        directory(r, [collection("v2")])
        r.complete(207, raw=items(task("Edited on phone")))
        self.assertIn("Edited on phone", labels(r))
        self.assertNotIn("undo", hits(r))

    def test_uncertain_write_verifies_resource_once(self):
        r = loaded()
        r.tap("addTask")
        r.enter("Verify order")
        r.tap("saveTask")
        sent, url = r.req.body, r.req.url
        r.complete(None, error="timeout")
        self.assertEqual((r.op, r.req.method, r.req.url), ("davTaskCheck", b"GET", url))
        r.complete(200, raw=sent, headers={"etag": '"verified"'})
        self.assertIn("Verify order", labels(r))
        self.assertIsNone(r.req)
        self.assertNotIn("undo", hits(r))

    def test_task_list_is_created_only_when_confirmed(self):
        r = launch()
        discover(r)
        self.assertIsNone(r.req)
        r.tap("addTask")
        self.assertIsNone(r.req)
        r.tap("createList")
        self.assertEqual(r.req.method, b"MKCOL")
        self.assertEqual(r.req.headers[b"If-None-Match"], b"*")
        self.assertIn(b'comp name="VTODO"', r.req.body)
        r.complete(201)
        directory(r, [collection()])
        r.complete(207, raw=b'<d:multistatus xmlns:d="DAV:"/>')
        self.assertIn("All done for today", labels(r))
        self.assertIn("+ Task", labels(r))

    def test_manual_refresh_deduplicates_and_rechecks_tags(self):
        r = loaded(task())
        r.g.swipe(b"swipe_down")
        self.assertEqual(r.op, "davList")
        attempts = r.g.attempts
        r.tap("refresh")
        self.assertEqual(attempts, r.g.attempts)
        directory(r, [collection()])
        self.assertIsNone(r.req)
        r.advance(60000)
        directory(r, [collection("changed")])
        self.assertEqual(r.op, "davTasks")
        r.complete(207, raw=items(task("From phone")))
        self.assertIn("From phone", labels(r))

    def test_oversized_report_splits_and_partial_data_clears_old_previews(self):
        r = loaded(task(), titles=True)
        self.assertTrue(r.g.tiles.tasks.task1)
        r.tap("refresh")
        directory(r, [collection("new")])
        r.complete(None, error="limit_exceeded")
        r.advance(80)
        self.assertNotIn(b"<c:calendar-data>", r.req.body)
        r.complete(207, raw=xml(row(ITEM, "<d:getetag>v2</d:getetag>")))
        r.advance(80)
        self.assertIn(b"calendar-multiget", r.req.body)
        self.assertIn(ITEM.encode(), r.req.body)
        r.complete(207, raw=items(task("Latest")))
        self.assertIn("Latest", labels(r))
        r.tap("refresh")
        directory(r, [collection("v3")])
        r.complete(207, raw=items(b"not a task"))
        self.assertIn("Partial results. Check Nextcloud.", labels(r))
        self.assertIsNone(r.g.tiles.tasks)
        self.assertNotIn(b"tasks-view.bin", r.files)
        self.assertNotIn(b"tasks-open.bin", r.files)

    def test_default_private_and_opt_in_titles_plus_deadline(self):
        r = loaded(task("Sensitive"))
        tile = unpack(r.g.tiles.tasks)
        self.assertEqual(tile["open"], {"page": "tasks"})
        self.assertNotIn("Sensitive", str(tile))
        self.assertEqual(tile["expires_at"], (EPOCH // 86400 + 1) * 86400)
        r = loaded(task("Visible"), task("Secret", extra="CLASS:PRIVATE\n"), titles=True)
        self.assertIn("Visible", str(unpack(r.g.tiles.tasks)))
        self.assertNotIn("Secret", str(unpack(r.g.tiles.tasks)))
        self.assertIn("Private task", str(unpack(r.g.tiles.tasks)))
        r.g.host.state.sleepView = b"tasks"
        load_lock(r, False)
        self.assertIn(b"Visible", r.g.draw_test())
        self.assertNotIn(b"Secret", r.g.draw_test())
        self.assertIsNone(r.req)
        r.g.customTime = EPOCH + 86400
        r.g.on_load(r.g.host)
        self.assertNotIn(b"Visible", r.g.draw_test())

    def test_home_and_sleep_refresh_independently(self):
        r = loaded(task("Before"), titles=True)
        r.g.leave()
        r.g.isHome = True
        r.g.host.launch = r.table({"source": "home"})
        r.g.host.state.homeView = b"tasks"
        r.g.host.state.sleepView = b"tasks"
        r.g.open(True)
        directory(r, [collection("v2")])
        r.complete(207, raw=items(task("During Home")))
        self.assertIn("During Home", labels(r))
        self.assertEqual(r.g.tiles.tasks.task1, b"During Home")
        load_lock(r, True)
        self.assertTrue(r.req.url.decode().endswith(HOME))
        r.complete(207, raw=xml(collection("v3")))
        r.complete(207, raw=items(task("During sleep")))
        self.assertTrue(r.g.finished)
        self.assertIn(b"During sleep", r.g.draw_test())
        self.assertEqual(r.g.tiles.tasks.task1, b"During Home")

    def test_classic_home_cycles_all_five_panels_and_denial_hides_titles(self):
        r = loaded(task("Hidden on denial"), titles=True)
        r.g.leave()
        r.g.isHome = True
        r.g.host.launch = r.table({"source": "home"})
        r.g.host.state.homeView = b"month"
        r.g.open(False)
        r.key("right")
        self.assertEqual(r.app.home.mode, b"tasks")
        self.assertEqual(r.op, "davList")
        self.assertIn("Hidden on denial", labels(r))
        r.complete(401)
        self.assertNotIn("Hidden on denial", labels(r))
        self.assertNotIn(b"tasks-view.bin", r.files)
        self.assertNotIn(b"tasks-open.bin", r.files)
        self.assertIsNone(r.g.tiles.tasks)
        r.key("right")
        self.assertEqual(r.app.home.mode, b"updates")

    def test_session_only_does_not_persist_tasks(self):
        r = loaded(task(), remember=False)
        self.assertIsNone(r.g.tiles.tasks)
        self.assertFalse(r.files)
        self.assertFalse(r.g.host.state.tasksOn)
