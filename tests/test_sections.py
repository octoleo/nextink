"""Touch and key operation, Notes, the reader inbox and optional Mail."""
import json
import unittest

from reader import ROOT
from test_calendar import EPOCH, discover
from test_client import BASE, query
from test_startup import hits, labels
from test_tasks import buttons, collection, items, launch


def note(i=42, title="Garden plans", **data):
    return dict(id=i, title=title, modified=EPOCH+i%420, etag="notes-tag", **data)


def mail(i=1, **fields):
    return {"databaseId": i, "from": [{"email": "kai@example.test", "label": "Kai"}],
            "subject": f"Planning {i}", "dateInt": EPOCH-i, "flags": {"seen": False}, **fields}


def inbox(classic=False):
    r = launch("mail", classic=classic)
    assert r.req.method == b"GET" and r.req.url.decode().startswith(BASE + "/ocs/v2.php/apps/mail/account/list?")
    r.complete(200, [{"id": 12, "email": "test@example.test"}, {"id": 15, "email": "new@example.test"}])
    assert query(r)["accountId"] == ["12"]
    r.complete(200, [{"databaseId": 117, "specialRole": "inbox", "name": "Posteingang"}])
    assert b"117/messages" in r.req.url
    return r


class Sections(unittest.TestCase):
    def test_manifest_and_tiles(self):
        m = json.loads((ROOT / "manifest.json").read_text())
        self.assertEqual(m["display_name"], "Nextink")
        self.assertEqual(m["permissions"], ["net", "folders", "reader"])
        self.assertTrue(m["lockscreen"]["net"])
        self.assertEqual(m["reader_actions"][0]["on"], ["word", "text"])
        tile = next(w for w in m["widgets"] if w["id"] == "tasks")
        self.assertEqual(set(tile["layouts"]), {"2x1", "2x2"})
        for p in tile["layouts"].values():
            self.assertIn("task1", json.dumps(json.loads((ROOT / p).read_text())))
        r = launch("apps", classic=True)
        for name in ["chats", "calendar", "tasks", "notes", "files", "mail", "settings"]:
            self.assertIn(name, hits(r))
        buttons(r, "notes")
        r.key("back")
        self.assertEqual(r.view, "apps")
        self.assertEqual(r.app.focus, b"notes")
        self.assertIsNone(r.req)

    def test_optional_apps_do_not_sign_out_other_services(self):
        r = launch("apps")
        for name, code in [("notes", 404), ("files", 401), ("mail", 403)]:
            r.tap(name)
            r.complete(code)
            r.assert_bounds()
            self.assertIn("refresh", hits(r))
            self.assertIn(b"account-v1.bin", r.files)
            r.tap("apps")
        r.tap("chats")
        self.assertEqual(r.op, "rooms")

    def test_notes_only_fetch_metadata_until_opened_and_save_if_match(self):
        r = launch("notes")
        self.assertIn("content", query(r)["exclude"][0])
        r.complete(200, [note(category="Planting"), note(44, "Picnic", favorite=True)], ocs=False)
        self.assertEqual(r.app.frame.entries[1].title, b"Picnic")
        r.tap("search")
        r.enter("planting")
        self.assertNotIn("Picnic", labels(r))
        r.tap("row1")
        self.assertTrue(r.req.url.endswith(b"/v1/notes/42"))
        r.complete(200, note(content="Dig\nPlant", category="Planting"), ocs=False)
        r.assert_bounds()
        r.tap("editNote")
        r.tap("append")
        r.enter("Water")
        r.tap("saveNote")
        self.assertEqual(r.req.method, b"PUT")
        self.assertEqual(r.req.headers[b"If-Match"], b'"notes-tag"')
        self.assertEqual(json.loads(r.req.body), {"content": "Dig\nPlant\n\nWater"})
        r.complete(412)
        self.assertIn("saveCopy", hits(r))
        r.tap("saveCopy")
        self.assertIsNone(r.req)
        r.tap("saveNote")
        self.assertEqual(r.req.method, b"POST")
        self.assertIn("(copy)", json.loads(r.req.body)["title"])
        r.complete(200, note(50, "Garden plans (copy)"), ocs=False)
        self.assertIn("Saved to Nextcloud.", labels(r))
        self.assertNotIn(b"Water", b"".join(r.files.values()))

    def test_new_note_classic_and_cancel_without_writing(self):
        r = launch("notes", classic=True)
        r.complete(200, [], ocs=False)
        buttons(r, "newNote")
        r.enter("In the valley")
        buttons(r, "append")
        r.enter("A trail through the woods")
        buttons(r, "category")
        r.enter("Walks")
        r.key("back")
        self.assertIn("discard", hits(r))
        r.key("back")
        buttons(r, "saveNote")
        self.assertEqual(json.loads(r.req.body), {"title": "In the valley", "category": "Walks",
                                                 "content": "In the valley\n\nA trail through the woods"})
        r.complete(None, error="timeout")
        r.advance(30000)
        self.assertEqual(r.app.panel.page, b"uncertain")
        self.assertIsNone(r.req)
        self.assertNotIn("saveNote", hits(r))

    def test_note_chunks_are_sorted_together_and_urls_keep_ids_exact(self):
        r = launch("notes")
        r.complete(200, [note(i, "Earlier") for i in range(1, 5)], ocs=False,
                   headers={"x-notes-chunk-cursor": "a+/="})
        self.assertEqual(query(r)["chunkCursor"], ["a+/="])
        huge = 123456789120
        r.complete(200, [note(huge, "Most recent", favorite=True), {"id": 1}], ocs=False)
        self.assertEqual(len(r.app.panel.entries), 5)
        self.assertEqual(r.app.frame.entries[1].title, b"Most recent")
        r.tap("row1")
        self.assertTrue(r.req.url.endswith(str(huge).encode()))
        r.complete(200, note(huge, content="naïve 消息 " * 1000), ocs=False)
        self.assertIn("nextPage", hits(r))
        r.key("right")
        r.assert_bounds()
        self.assertEqual(r.app.panel.pos, 2)
        r.key("left")
        self.assertEqual(r.app.panel.pos, 1)
        self.assertEqual(r.app.focus, b"nextPage")

    def test_reading_clip_requires_consent_and_acknowledges_only_one_after_save(self):
        r = launch("apps")
        r.g.readerClips(r.table([dict(seq=i, action="clip", kind="word", text=t, definition="Meaning",
                                      book_title="The valley") for i, t in enumerate(["Bird", "Tree"], 1)]))
        r.tap("notes")
        r.complete(200, [], ocs=False)
        r.tap("clips")
        self.assertIn("The valley", labels(r))
        self.assertIsNone(r.req)
        r.tap("useClip")
        self.assertIsNone(r.req)
        self.assertEqual(r.app.panel.clips, 2)
        r.tap("saveNote")
        body = json.loads(r.req.body)
        self.assertEqual(body["category"], "Reading")
        self.assertEqual(body["content"], "Bird\n\nMeaning\n\n— The valley")
        r.complete(403)
        self.assertEqual(r.app.panel.clips, 2)
        r.tap("saveNote")
        r.complete(200, note(80, "Bird"), ocs=False)
        self.assertEqual(r.app.panel.clips, 1)
        r.key("back")
        r.tap("clips")
        self.assertEqual(r.app.panel.clip.title, b"Tree")

    def test_task_from_note_only_copies_title_and_requires_save(self):
        r = launch("notes")
        r.complete(200, [note()], ocs=False)
        r.tap("row1")
        r.complete(200, note(content="Private details", category="Secret"), ocs=False)
        r.tap("taskFrom")
        discover(r, [collection()])
        r.complete(207, raw=items())
        self.assertEqual(r.app.panel.page, b"form")
        self.assertIsNone(r.req)
        self.assertIn("Garden plans", labels(r))
        r.tap("saveTask")
        self.assertIn(b"SUMMARY:Garden plans", r.req.body)
        self.assertNotIn(b"Private details", r.req.body)
        self.assertNotIn(b"Secret", r.req.body)


class Mail(unittest.TestCase):
    def test_account_switch_inbox_then_plain_html_and_single_recipient_reply(self):
        r = inbox(classic=True)
        r.complete(200, [])
        buttons(r, "accounts")
        buttons(r, "account2")
        self.assertEqual(query(r)["accountId"], ["15"])
        r.complete(200, [{"id": 14, "name": "INBOX"}])
        r.complete(200, [mail()])
        buttons(r, "row1")
        self.assertEqual(r.req.method, b"GET")
        r.complete(200, mail(id=1, body="<p>Hello &amp; welcome</p><img src='https://track.invalid'>"
                             "<script>alert(1)</script><p>Test &#x4E00;</p>", hasHtmlBody=True,
                             replyTo=[{"email": "team@example.test"}], messageId="<123@example.test>"))
        text = r.app.panel.text.decode()
        self.assertIn("Hello & welcome", text)
        self.assertIn("Test 一", text)
        self.assertNotIn("track", text)
        self.assertNotIn("alert", text)
        self.assertIsNone(r.req)
        buttons(r, "replyMail")
        r.enter("See you at six.")
        r.assert_bounds()
        self.assertIn("Reply address differs from sender.", labels(r))
        self.assertIn("team@example.test", " ".join(labels(r)))
        self.assertIsNone(r.req)
        buttons(r, "sendMail")
        self.assertEqual(r.req.method, b"POST")
        self.assertEqual(json.loads(r.req.body), dict(
            accountId="15", fromEmail="new@example.test", to=[{"email": "team@example.test"}],
            subject="Re: Planning 1", references="<123@example.test>", isHtml=False, body="See you at six."))
        r.complete(200, "ok")
        self.assertIn("Reply sent.", labels(r))
        self.assertNotIn("replyMail", hits(r))

    def test_failed_inbox_keeps_account_switch_available(self):
        r = inbox()
        r.complete(200, [mail()])
        r.tap("row1")
        r.complete(500)
        self.assertIn("Check this inbox in Nextcloud Mail.", labels(r))
        r.tap("accounts")
        r.tap("account2")
        r.complete(200, [{"id": 14, "name": "INBOX"}])
        r.complete(200, [mail(2)])
        self.assertIn("Planning 2", labels(r))

    def test_delivery_timeout_never_replays(self):
        r = inbox()
        r.complete(200, [mail()])
        r.tap("row1")
        r.complete(200, mail(id=1, body="Plain text"))
        r.tap("replyMail")
        r.assert_bounds()
        r.enter("Thanks")
        r.tap("sendMail")
        attempts = r.g.attempts
        r.complete(None, error="timeout")
        r.advance(30000)
        self.assertEqual(attempts, r.g.attempts)
        self.assertIsNone(r.req)
        self.assertIn("Delivery unconfirmed", labels(r))
        r.key("back")
        self.assertNotIn("replyMail", hits(r))

    def test_ambiguous_and_unsafe_reply_targets(self):
        r = inbox()
        r.complete(200, [mail()])
        for fields in [{"replyTo": [{"email": "a@example.test"}, {"email": "b@example.test"}]},
                       {"replyTo": [{"email": "a@example.test\r\nBcc:example@test"}]},
                       {"encrypted": True}, {"phishingDetails": {"warning": True}}]:
            r.tap("row1")
            r.complete(200, mail(id=1, body="Hello", **fields))
            self.assertNotIn("replyMail", hits(r))
            r.key("back")

    def test_inbox_pages_only_fetch_more_at_the_end(self):
        r = inbox()
        self.assertEqual(query(r)["limit"], ["15"])
        r.complete(200, [mail(i) for i in range(1, 16)])
        for expect in [6, 11]:
            r.tap("nextPage")
            self.assertIn(f"Planning {expect}", labels(r))
            self.assertIsNone(r.req)
        r.tap("nextPage")
        self.assertEqual(query(r)["cursor"], [str(EPOCH-15)])
        r.complete(200, [mail(16), mail(17)])
        self.assertIn("Planning 16", labels(r))
        self.assertIn("Planning 17", labels(r))
        self.assertNotIn("nextPage", hits(r))
        r.tap("prevPage")
        self.assertIn("Planning 11", labels(r))
