"""CalDAV, appointment safety, calendar controls and iCalendar regressions."""
import datetime as dt
import html
import unittest

from test_client import BASE, ACCOUNT, PAIR, connect
from reader import Reader
from test_startup import hits, labels

DAV = "/nc/remote.php/dav/"
HOME = DAV + "calendars/id%40example.org/"
WHO = DAV + "principals/users/id%40example.org/"
COL = HOME + "work/"
URL = COL + "appointment.ics"
DAY = dt.date(2026, 12, 26)
EPOCH = int(dt.datetime(2026, 12, 26, 11, 49, tzinfo=dt.timezone.utc).timestamp())


def row(url, fields, status=200):
    return (f"<d:response><d:href>{url}</d:href><d:propstat><d:prop>{fields}</d:prop>"
            f"<d:status>HTTP/1.1 {status} Test</d:status></d:propstat></d:response>")


def xml(*records):
    return ('<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" xmlns:cs="http://calendarserver.org/ns/" xmlns:c="urn:ietf:params:xml:ns:caldav">'
            + "".join(records) + "</d:multistatus>").encode()


def fields(name, write=True):
    return (f'<d:displayname>{name}</d:displayname><d:resourcetype><c:calendar/></d:resourcetype>'
            '<c:supported-calendar-component-set><c:comp name="VEVENT"/></c:supported-calendar-component-set>'
            '<d:current-user-privilege-set><d:privilege><d:read/></d:privilege>'
            + ('<d:privilege><d:write/></d:privilege>' if write else '') +
            '</d:current-user-privilege-set>')


def event(title="Coffee", start="DTSTART:20261226T120000Z", end="DTEND:20261226T130000Z", extra=""):
    return (f"BEGIN:VCALENDAR\nVERSION:2.0\nBEGIN:VEVENT\nUID:appointment\nSUMMARY:{title}\n"
            f"{start}\n{end}\nDTSTAMP:20260101T000000Z\n{extra}"
            "END:VEVENT\nEND:VCALENDAR\n").replace("\n", "\r\n").encode()


MEETING = ('ORGANIZER;CN="Lee: Jones":mailto:lee@example.org\n'
           'ATTENDEE;PARTSTAT=ACCEPTED:mailto:other@example.org\n'
           'ATTENDEE;CN="Me; test";PARTSTAT=NEEDS-ACTION;RSVP=TRUE:mailto:me@exam\n ple.org\n')


def listing(body, path=URL, etag="rev1"):
    return row(path, f"<d:getetag>&quot;{etag}&quot;</d:getetag><c:calendar-data>"
                     + html.escape(body.decode()).replace("\r", "&#13;") + "</c:calendar-data>")


def discover(r, more=(), tag=""):
    assert r.op == "davPrincipal"
    assert r.req.method == b"PROPFIND" and r.req.headers.Depth == b"0"
    assert r.req.url.decode() == BASE + "/remote.php/dav/"
    r.complete(207, raw=xml(row(DAV, f"<d:current-user-principal><d:href>{WHO}</d:href></d:current-user-principal>")))
    assert r.op == "davHome" and r.req.url.decode().endswith(WHO)
    r.complete(207, raw=xml(row(WHO, f"<c:calendar-home-set><d:href>{HOME}</d:href></c:calendar-home-set>"
                                 '<c:calendar-user-address-set><d:href>mailto:me@example.org</d:href></c:calendar-user-address-set>')))
    directory(r, more, tag)


def directory(r, more=(), tag=""):
    assert r.op == "davList" and r.req.headers.Depth == b"1"
    assert r.req.url.decode().endswith(HOME)
    rev = f"<cs:getctag>{tag}</cs:getctag>" if tag else ""
    r.complete(207, raw=xml(row(COL, fields("Work &amp; play") + rev), *more))


def ready(contents=None, save=False, more=(), touch=True):
    r = connect(remember=save)
    r.g.customTime = EPOCH
    if save and touch:
        r.g.desk()
    if not touch:
        r.g.host.input.pointer = False
        r.g.host.input[b"keys"].ok = True
        r.app.keys = True
    r.tap("calendar")
    discover(r, more)
    assert r.op == "davEvents" and r.req.method == b"REPORT"
    assert b"c:expand" in r.req.body and b"VEVENT" in r.req.body
    r.complete(207, raw=xml(listing(contents or event())))
    if save:
        assert not r.app.cal.loading and r.op == "reminders"
        r.complete(200, [])
        r.advance(60)
    return r


class Calendar(unittest.TestCase):
    def test_dates_round_trip_and_reader_time(self):
        d = Reader().lua.eval(b'(require("lib.dates"))')
        for year in (1901, 1970, 1999, 2000, 2027, 2028, 2038, 2099):
            for month in range(1, 13):
                value = d.day(year, month, 1)
                expected = dt.date(year, month, 1)
                self.assertEqual(value, (expected - dt.date(1970, 1, 1)).days)
                self.assertEqual(d.parts(value), (year, month, 1))
                self.assertEqual(d.week(value), value - expected.weekday())
        self.assertIsNone(d.parseDate(b"20260229"))
        self.assertEqual(d.parts(d.nextMonth(d.day(2028, 1, 31), 1)), (2028, 2, 29))
        t = d.day(2026, 12, 26) * 1440
        self.assertEqual(d.utc(t, 330), b"20261225T183000Z")
        self.assertEqual(d.parse(b"20261225T183000Z", 330), (t, False))
        self.assertEqual(d.parse(b"20261226", -720), (t, True))

    def test_only_this_installation_and_safe_descendants(self):
        dav = Reader().lua.eval(b'(require("lib.caldav"))')
        self.assertIsNotNone(dav.href(BASE.encode(), URL.encode(), COL[3:].encode(), False))
        for path in ["https://other.example.org" + URL, URL.replace("/nc/", "/"),
                     URL + "#x", URL + "?x", COL + "%2e%2e", COL + "a%2fb", COL + "%255c",
                     COL + "../victim.ics", COL + "a\\b", COL + "bad%"]:
            self.assertIsNone(dav.href(BASE.encode(), path.encode(), COL[3:].encode(), False), path)
        r = connect()
        r.tap("calendar")
        r.complete(207, raw=xml(row(DAV, f'<d:current-user-principal><d:href>https://other.invalid{WHO}</d:href></d:current-user-principal>')))
        self.assertIsNone(r.req)
        self.assertIn("refresh", hits(r))
        r.key("back")
        self.assertEqual(r.op, "rooms")

    def test_without_talk_goes_straight_to_calendar(self):
        r=Reader()
        r.tap("address")
        r.enter(BASE)
        r.tap("connect")
        r.complete(200, PAIR, ocs=False)
        r.complete(200, ACCOUNT, ocs=False)
        r.complete(200, {"capabilities": {"dav": {}}})
        self.assertEqual(r.op, "davPrincipal")

    def test_month_week_day_and_buttons(self):
        r=ready(event("Catch-up & plans"))
        r.assert_bounds()
        self.assertIn("December 2026", labels(r))
        r.tap("week")
        r.assert_bounds()
        self.assertIn("12:00  Catch-up & plans", labels(r))
        r.tap("week"+str(r.app.cal.day))
        r.assert_bounds()
        r.tap("event1")
        self.assertIn("Catch-up & plans", labels(r))
        self.assertIn("Work & play", labels(r))
        r.key("back")
        r.key("back")
        self.assertEqual(r.app.cal.mode,b"week")
        r.g.swipe(b"swipe_down")
        self.assertEqual(r.op, "davList")
        r.key("back")
        self.assertEqual(r.op, "rooms")

    def test_dpad_moves_by_week_and_opens_a_date(self):
        r=ready(touch=False)
        date=r.app.cal.day
        self.assertEqual(r.app.focus, ("date"+str(date)).encode())
        r.key("up")
        self.assertEqual(r.app.focus, ("date"+str(date-7)).encode())
        r.key("down")
        r.key("ok")
        self.assertEqual(r.app.cal.mode,b"day")
        r.key("ok")
        self.assertEqual(r.app.cal.page,b"detail")

    def test_read_only_and_filters(self):
        more=(row(HOME+"z/",fields("Zed",False)),row(HOME+"tasks/",fields("Tasks").replace("VEVENT","VTODO")))
        r=ready(more=more)
        self.assertEqual(len(r.app.cal.book.calendars),2)
        r.complete(207,raw=xml(listing(event("Holiday"), HOME+"z/test.ics")))
        r.tap("menu")
        r.tap("filters")
        r.tap("cal1")
        r.tap("apply")
        self.assertTrue(r.req.url.endswith(b"z/"))
        r.complete(207,raw=xml(listing(event("Holiday"), HOME+"z/test.ics")))
        self.assertIsNone(r.req)
        self.assertNotIn("add",hits(r))
        r.tap("day")
        r.tap("event1")
        self.assertNotIn("editEvent",hits(r))
        self.assertNotIn("deleteEvent",hits(r))

    def test_all_day_ends_exclusively_and_cancelled_skipped(self):
        r=ready(event("Trip","DTSTART;VALUE=DATE:20261225","DTEND;VALUE=DATE:20261227"))
        r.tap("day")
        self.assertIn("All day",labels(r))
        r.tap("nextDate")
        self.assertNotIn("Trip",labels(r))
        r=ready(event(extra="STATUS:CANCELLED\n"))
        self.assertEqual(len(r.app.cal.data.events),0)

    def test_new_event_escape_and_unique_precondition(self):
        r=ready()
        r.tap("add")
        r.assert_bounds()
        r.tap("title")
        r.enter("Tea, cake; café ☕")
        r.tap("notes")
        r.enter("Line one\nEND:VEVENT\nLine three")
        r.tap("startTime")
        r.assert_bounds()
        r.tap("hour16")
        r.tap("minute30")
        r.tap("applyTime")
        r.tap("saveEvent")
        self.assertEqual(r.req.method,b"PUT")
        self.assertEqual(r.req.headers[b"If-None-Match"],b"*")
        self.assertIn(b"DTSTART:20261226T163000Z",r.req.body)
        self.assertIn(b"DTEND:20261226T173000Z",r.req.body)
        self.assertIn(b"Tea\\, cake\\; caf",r.req.body)
        self.assertIn(b"Line one\\nEND:VEVENT\\nLine three",r.req.body)
        self.assertEqual(r.req.body.count(b"\r\nEND:VEVENT"),1)
        r.complete(201)
        self.assertEqual(r.op,"davEvents")

    def test_phone_edit_during_write_and_lost_reply(self):
        for choice in ("before","after","lost"):
            r=ready()
            r.tap("day")
            r.tap("event1")
            r.tap("editEvent")
            r.tap("title")
            r.enter("Updated")
            r.tap("saveEvent")
            self.assertEqual(r.req.method,b"GET")
            r.complete(200,raw=event(),headers={"etag":'"changed"' if choice=="before" else '"rev1"'})
            if choice!="before":
                self.assertEqual(r.req.headers[b"If-Match"],b'"rev1"')
                if choice=="after":
                    r.complete(412)
                else:
                    r.advance(22000)
            self.assertIsNone(r.req)
            self.assertIn("refreshEvent",hits(r))
            self.assertNotIn("saveEvent",hits(r))

    def test_edits_preserve_alarm_and_non_calendar_text(self):
        original=event(extra="X-ORIGINAL:yes\nBEGIN:VALARM\nACTION:DISPLAY\nDESCRIPTION:Reminder\nEND:VALARM\n")
        r=ready(original)
        for action in ("day","event1","editEvent","notes"):
            r.tap(action)
        r.enter("New notes")
        r.tap("saveEvent")
        r.complete(200,raw=original,headers={"etag":'"rev1"'})
        self.assertIn(b"DESCRIPTION:New notes",r.req.body)
        self.assertIn(b"X-ORIGINAL:yes",r.req.body)
        self.assertIn(b"DESCRIPTION:Reminder",r.req.body)
        self.assertIn(b"UID:appointment",r.req.body)

    def test_delete_requires_confirmation_and_etag(self):
        r=ready()
        for action in ("day","event1","deleteEvent"):
            r.tap(action)
        self.assertIsNone(r.req)
        r.key("back")
        self.assertIsNone(r.req)
        r.tap("deleteEvent")
        r.tap("confirmWrite")
        r.complete(200,raw=event(),headers={"etag":'"rev1"'})
        self.assertEqual(r.req.method,b"DELETE")
        self.assertEqual(r.req.headers[b"If-Match"],b'"rev1"')
        self.assertIsNone(r.req.body)
        r.complete(204)
        self.assertEqual(r.op,"davEvents")

    def test_reply_preserves_other_attendees_and_requires_confirmation(self):
        for action,answer in (("acceptInvite","ACCEPTED"),("maybeInvite","TENTATIVE"),("declineInvite","DECLINED")):
            original=event(extra=MEETING)
            r=ready(original)
            self.assertIn("invites",hits(r))
            for choice in ("invites","event1","respond",action):
                r.tap(choice)
                r.assert_bounds()
            self.assertIsNone(r.req)
            r.tap("confirmWrite")
            r.complete(200,raw=original,headers={"etag":'"rev1"'})
            data=r.req.body.replace(b"\r\n ",b"")
            self.assertIn(b"ATTENDEE;PARTSTAT=ACCEPTED:mailto:other@example.org",data)
            self.assertIn(("PARTSTAT="+answer+";RSVP=FALSE:mailto:me@example.org").encode(),data)
            self.assertNotIn(b"RSVP=TRUE",data)
            self.assertEqual(r.req.headers[b"If-Match"],b'"rev1"')

    def test_large_report_is_split_and_deduplicated(self):
        r=connect()
        r.g.customTime=EPOCH
        r.tap("calendar")
        discover(r)
        body=r.req.body
        r.complete(207,error="limit_exceeded")
        self.assertNotEqual(body,r.req.body)
        r.complete(207,raw=xml(listing(event())))
        r.complete(207,raw=xml(listing(event())))
        self.assertIsNone(r.req)
        self.assertEqual(len(r.app.cal.data.events),1)

    def test_time_picker_on_keys_and_midnight_all_day_round_trip(self):
        r = ready(touch=False)
        r.tap("add")
        r.tap("startTime")
        for key in ("right", "down", "ok"):
            r.key(key)
        self.assertEqual(r.app.focus, b"minute0")
        r.key("right")
        r.key("ok")
        self.assertEqual(r.app.focus, b"applyTime")
        r.key("ok")
        self.assertEqual(r.app.cal.draft.start % 1440, 19 * 60 + 5)
        r.tap("startTime")
        r.tap("hour23")
        r.tap("minute0")
        r.tap("applyTime")
        old = r.app.cal.draft.finish
        self.assertEqual(old % 1440, 0)
        r.tap("allDay")
        self.assertEqual(r.app.cal.draft.finish, old)
        self.assertEqual(old - r.app.cal.draft.start, 1440)
        r.tap("allDay")
        self.assertEqual(r.app.cal.draft.finish, old)
        self.assertEqual(old - r.app.cal.draft.start, 60)

    def test_month_invite_count_ignores_next_month_padding(self):
        raw = event("January meeting", "DTSTART:20270101T120000Z", "DTEND:20270101T130000Z", MEETING)
        r = ready(raw)
        self.assertNotIn("invites", hits(r))
        r.tap("nextDate")
        r.complete(207, raw=xml(listing(raw)))
        self.assertIn("invites", hits(r))
        r.tap("invites")
        self.assertIn("• January meeting", labels(r))
