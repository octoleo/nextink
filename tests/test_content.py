"""Exercise the reader's message actions, icon sheets and rich-text layout."""
import unittest
from urllib.parse import parse_qs

from test_client import FEATURES, chat, connect, msg, room, query

REACT = FEATURES + ["reactions"]
ME = {"actorType": "users", "actorId": "lea"}
OTHER = {"actorType": "users", "actorId": "other"}


def controls(r, prefix=""):
    return [hit.id.decode() for hit in r.app.frame.hits.values() if hit.id.decode().startswith(prefix)]


def image_count(r):
    return sum(1 for op in r.app.frame.ops.values() if op[1] == b"image" and op[5].src)


class Content(unittest.TestCase):
    def test_qr_round_trip_and_no_link_requests(self):
        dest = "https://example.org/a_(b)?q=caf%C3%A9&sort=1#page"
        r = chat([msg(12, f"See ({dest}). Or www.example.com/test")])
        r.assert_bounds()
        urls = controls(r, "url")
        self.assertEqual(len(urls), 2)
        for hit, expected in zip(urls, [dest, "https://www.example.com/test"]):
            r.tap(hit)
            self.assertEqual(r.g.qrValue, expected.encode())
            self.assertIsNone(r.req)
            r.assert_bounds()
            r.key("back")
            self.assertIsNone(r.g.qrValue)
            self.assertEqual(r.view, "chat")

    def test_rich_urls_and_files(self):
        dest = "https://cloud.example.org/shares/X?"
        cases = [
            ("{object}", {"object": {"type": "link", "name": "Agenda", "link": dest}}, "Agenda"),
            ("My caption", {"file": {"type": "file", "name": "Clip", "link": dest,
                                     "mimetype": "video/mp4"}}, "[Video] Clip"),
            ("{file}", {"file": {"type": "file", "name": "Memo.OGG", "link": dest}}, "[Audio] Memo.OGG"),
            ("{file}", {"file": {"type": "file", "name": "Record.webm", "mimeType": "audio/webm",
                                  "link": dest}}, "[Audio] Record.webm"),
        ]
        for text, params, label in cases:
            with self.subTest(label=label):
                item = msg(1, text, messageParameters=params)
                r = chat([item], rooms=[room(1, lastMessage=item)])
                self.assertIn(label.encode(), r.app.room.preview)
                self.assertIn(label.encode(), r.app.messages[1].text)
                if text == "My caption":
                    self.assertIn(b"My caption", r.app.messages[1].text)
                r.tap(controls(r, "url")[0])
                self.assertEqual(r.g.qrValue, dest.encode())
                self.assertIsNone(r.req)
        r = chat([msg(1, "", messageType="voice-message")])
        self.assertEqual(r.app.messages[1].text, b"[Audio]")

    def test_reject_ambiguous_links_and_page_long_url(self):
        scan = connect().lua.eval(b'require("lib.links").scan')
        for text in ["https://user:pass@site.example/a", "https://example.com:99999/",
                     "http://host.test/a\\bad", "file:///example", "mailto:a@www.example.org",
                     "javascript:alert(1)", "https://a.test/\u202eevil", "https://e.test/" + "X"*1030]:
            self.assertIsNone(scan(text.encode()), text)
        dest = "https://example.org/path?" + "ab"*400
        r = chat([msg(1, dest)])
        r.tap(controls(r, "url")[0])
        for i in range(1, 30):
            r.assert_bounds()
            self.assertEqual(r.g.qrValue, dest.encode())
            self.assertEqual(r.app.link.page, i)
            if "next" not in controls(r):
                break
            r.tap("next")
        self.assertTrue(1 < i < 29)
        r.tap("prev")
        self.assertEqual(r.app.link.page, i-1)

    def test_compound_emoji_dense_pages_and_room_badges(self):
        rooms = [room(1), room(2), room(3), room(4)]
        rooms[2]["type"], rooms[3]["type"] = 6, 3
        rooms[1].update(displayName="Friends 🎉", lastMessage=msg(14, "Okay 👍🏽"))
        r = connect(rooms=rooms)
        self.assertEqual([item.badge for item in r.app.rooms.values()], [0, 1, 2, 3])
        self.assertEqual(image_count(r), 6)
        r.tap("room1")
        r.complete(200, [msg(1, "Yes 👍🏽 ❤️ 👨‍👩‍👧 🇿🇦")])
        self.assertEqual(image_count(r), 3)
        self.assertTrue(any(op[1] == b"text_box" and op[6] == b"[ZA]" for op in r.app.frame.ops.values()))
        r = chat([msg(4, "🎉"*450)])
        total = 0
        for _ in range(10):
            r.assert_bounds()
            total += image_count(r)
            if not r.app.frame.more:
                break
            r.tap("next")
        self.assertEqual(total, 450)

    def test_link_expiration_and_arrival_while_scanning(self):
        item = msg(12, "https://example.org/", expirationTimestamp=1781000005)
        r = chat([item], rooms=[room(1, lastReadMessage=12)])
        r.tap(controls(r, "url")[0])
        r.advance(3000)
        self.assertEqual(query(r)["setReadMarker"], ["0"])
        r.complete(200, [msg(13)])
        self.assertEqual(r.app.newCount, 1)
        self.assertEqual(len(r.app.pendingReads), 0)
        r.advance(2000)
        self.assertIsNone(r.app.link)
        self.assertIsNone(r.g.qrValue)
        self.assertEqual(len(r.app.messages), 0)
        r.tap("latest")
        r.complete(200, [msg(13)])
        self.assertEqual(r.app.pendingReads[1].id, b"13")


class Reactions(unittest.TestCase):
    def test_add_remove_and_counts(self):
        r = chat([msg(61, "Hello", reactions={"❤️": 2}, reactionsSelf=["❤️"])], features=REACT)
        r.tap("react61")
        r.assert_bounds()
        self.assertTrue(r.app.picker.choices[2].me)
        self.assertEqual(len(r.app.picker.choices), 32)
        r.tap("next")
        r.assert_bounds()
        self.assertEqual(len(controls(r, "pick")), 16)
        r.tap("prev")
        r.tap("pick2")
        self.assertEqual(r.op, "unreact")
        self.assertEqual(r.req.method, b"DELETE")
        self.assertTrue(r.req.url.endswith(b"/reaction/room1/61?format=json"))
        self.assertEqual(parse_qs(r.req.body.decode()), {"reaction": ["❤️"]})
        r.complete(200, {"❤️": [OTHER]})
        self.assertIsNone(r.app.picker)
        self.assertEqual(r.app.messages[1].reactions.list[1].count, 1)
        self.assertFalse(r.app.messages[1].reactions.list[1].me)
        r.tap("counts61")
        r.tap("pick1")
        self.assertEqual(r.req.method, b"POST")
        self.assertEqual(parse_qs(r.req.body.decode()), {"reaction": ["👍"]})
        r.complete(201, {"❤️": [OTHER], "👍": [ME]})
        first = r.app.messages[1].reactions.list[1]
        self.assertTrue(first.me)
        self.assertEqual(first.icon, "👍".encode())
        self.assertEqual(len(r.app.messages), 1)
        self.assertIsNone(r.app.picker)
        r.assert_bounds()

    def test_dropped_confirmation_uses_two_read_only_paths(self):
        for applied in (True, False):
            r = chat([msg(5)], features=REACT)
            r.tap("react5")
            r.tap("pick1")
            self.assertIsNone(r.app.picker)
            self.assertTrue(r.app.reaction.active)
            self.assertEqual(r.app.reaction.icon, "👍".encode())
            self.assertEqual(r.app.reaction.status, "Saving…".encode())
            self.assertGreater(image_count(r), 0)
            r.complete(None, error="io_error")
            self.assertEqual(r.op, "reactions")
            self.assertEqual(r.req.method, b"GET")
            self.assertIsNone(r.req.body)
            r.complete(None, error="timeout")
            self.assertEqual(r.op, "reactionMessage")
            self.assertEqual(r.req.method, b"GET")
            params = query(r)
            for key, value in (("lastKnownMessageId", "5"), ("includeLastKnown", "1"),
                               ("limit", "1"), ("setReadMarker", "0"), ("markNotificationsAsRead", "0")):
                self.assertEqual(params[key], [value])
            r.complete(200, [msg(5, reactions={"👍": 1} if applied else {},
                                 reactionsSelf=["👍"] if applied else [])])
            if applied:
                self.assertIsNone(r.app.picker)
                self.assertEqual(r.app.messages[1].reactions.list[1].count, 1)
            else:
                self.assertFalse(r.app.reaction.active)
                self.assertIn(b"Not saved", r.app.reaction.status)
                self.assertIn("react5", controls(r))
            r.advance(5000)
            self.assertNotIn(r.op, ("react", "unreact"))

    def test_permissions_and_rejected_request(self):
        cases = [
            (FEATURES, room(1), False),
            (REACT, room(1, readOnly=1), False),
            (REACT, room(1, permissions=7), False),
            (REACT, room(1, permissions=128), True),
            (REACT + ["react-permission"], room(1, permissions=128), False),
            (REACT + ["react-permission"], room(1, permissions=256), True),
        ]
        for flags, item, allowed in cases:
            r = chat([msg(12), msg(11, messageType="system"), msg(10, messageType="comment_deleted")],
                     rooms=[item], features=flags)
            self.assertEqual(controls(r, "react"), ["react12"] if allowed else [])
            if allowed:
                r.tap("react12")
                r.tap("pick3")
                r.complete(403)
                self.assertIsNone(r.app.picker)
                self.assertIn(b"Not allowed", r.app.reaction.status)
                self.assertFalse(r.app.reaction.active)
                self.assertIsNone(r.app.messages[1].reactions)

    def test_incoming_reaction_events_and_picker_refresh(self):
        r = chat([msg(12)], rooms=[room(1, lastReadMessage=12)], features=REACT)
        r.tap("react12")
        parent = {"id": 12, "reactions": {"🥳": 2, "👍": 1}, "reactionsSelf": ["👍"]}
        r.advance(3000)
        r.complete(200, [msg(13, messageType="system", systemMessage="reaction", parent=parent)])
        self.assertEqual(r.app.messages[1].reactions.list[1].icon, "👍".encode())
        self.assertEqual(r.app.picker.choices[33].count, 2)
        self.assertTrue(r.app.picker.choices[1].me)
        self.assertEqual(r.app.newCount, 0)
        self.assertEqual(r.app.future, b"13")
        r.tap("next")
        r.tap("next")
        self.assertEqual(r.app.picker.page, 3)
        r.advance(3000)
        self.assertEqual(query(r)["lastKnownMessageId"], ["13"])
        r.complete(200, [msg(14, messageType="system", systemMessage="reaction_revoked",
                             parent={"id": 12, "reactions": {}})])
        self.assertIsNone(r.app.messages[1].reactions)
        self.assertEqual(r.app.picker.page, 2)
        self.assertEqual(len(r.app.messages), 1)

    def test_event_only_page_and_unchanged_head(self):
        r = chat([msg(i, messageType="system", systemMessage="reaction", parent={"id": 8})
                  for i in range(18, 8, -1)], rooms=[room(1, lastReadMessage=8)], features=REACT)
        self.assertEqual(r.op, "history")
        self.assertEqual(query(r)["lastKnownMessageId"], ["9"])
        r.complete(200, [msg(8)])
        self.assertEqual(r.app.future, b"18")
        for i in range(6):
            r.advance(3000)
            if i < 5:
                r.complete(304)
                if r.op == "inbox":
                    r.complete(200, [room(1, lastReadMessage=8)])
            else:
                self.assertEqual(r.op, "history")
                r.complete(200, [msg(8)])
        r.tap("react8")
        r.tap("pick1")
        r.complete(201, {"👍": [ME]})
        self.assertTrue(r.app.messages[1].reactions.list[1].me)
        self.assertIn("counts8", controls(r))

    def test_expiration_during_reaction_recovery(self):
        r = chat([msg(9, expirationTimestamp=1781000001)], features=REACT)
        r.tap("react9")
        r.tap("pick1")
        r.complete(None, error="timeout")
        self.assertIsNone(r.app.picker)
        self.assertEqual(r.app.reaction.status, "Checking…".encode())
        r.advance(1000)
        self.assertIsNone(r.app.picker)
        self.assertIsNone(r.req)
        self.assertEqual(len(r.app.messages), 0)
        r.advance(1500)
        self.assertIn(r.op, ("read", "updates"))

    def test_first_reaction_keeps_bottom_message_and_long_messages_visible(self):
        for length in (1, 63, 122, 155, 311, 350, 407, 431, 457, 500, 650, 1050):
            with self.subTest(chars=length):
                r = chat([msg(5, 'A' * length), msg(4), msg(3), msg(2)], features=REACT)
                before = controls(r, "react")
                target = before[-1]
                r.tap(target)
                r.tap("pick2")
                self.assertIn("chats", controls(r))
                self.assertIsNone(r.app.picker)
                self.assertEqual(image_count(r), 1)
                r.assert_bounds()
                r.complete(201, {"❤️": [ME]})
                self.assertEqual(before, controls(r, "react"))
                self.assertIn("counts" + target[5:], controls(r))
                self.assertIsNone(r.app.reaction)
                self.assertEqual(image_count(r), 1)
                r.assert_bounds()
                if length > 500:
                    r.tap("next")
                    self.assertIn("counts5", controls(r))

    def test_incoming_reaction_visible_without_opening_picker(self):
        r = chat([{**msg(12), "actorId": "lea"}], features=REACT, rooms=[room(1, lastReadMessage=12)])
        self.assertNotIn("counts12", controls(r))
        r.advance(3000)
        r.complete(200, [msg(13, messageType="system", systemMessage="reaction",
                             parent={"id": 12, "reactions": {"❤️": 1}})])
        self.assertIn("counts12", controls(r))
        self.assertFalse(r.app.messages[1].reactions.list[1].me)
        self.assertEqual(image_count(r), 1)
        r.advance(3000)
        r.complete(200, [msg(14, messageType="system", systemMessage="reaction", parent={"id": 12})])
        self.assertIn("counts12", controls(r))
        self.assertEqual(r.op, "reactionMessage")
        r.complete(200, [msg(12, reactions={"❤️": 1, "🐝": 1})])
        self.assertEqual(image_count(r), 2)
        self.assertEqual(r.app.future, b"14")

    def test_accepted_reaction_status_and_actor_aliases(self):
        r = chat([msg(11)], rooms=[room(1, actorType='users', actorId='uid-17')], features=REACT)
        r.tap("react11")
        r.tap("pick1")
        r.complete(None, error="io_error")
        self.assertEqual(r.op, "reactions")
        r.complete(200, {"👍": [{"actorId":"uid-17", "actorType":"users"}]})
        self.assertTrue(r.app.messages[1].reactions.list[1].me)
        self.assertIn("counts11", controls(r))
        r.tap("counts11")
        r.tap("pick1")
        self.assertEqual(r.op, "unreact")
        r.complete(200, {})
        self.assertNotIn("counts11", controls(r))

    def test_no_reaction_reply_never_replays_or_blocks_chat(self):
        r = chat([msg(11)], features=REACT, rooms=[room(1, lastReadMessage=11)])
        r.tap("react11")
        r.tap("pick1")
        self.assertEqual(r.op, "react")
        r.advance(17000)
        self.assertEqual(r.op, "reactions")
        r.advance(10000)
        self.assertEqual(r.op, "reactionMessage")
        r.advance(10000)
        self.assertIsNone(r.app.picker)
        self.assertFalse(r.app.reaction.active)
        self.assertEqual(r.app.reaction.status, b"Unconfirmed")
        self.assertIn("reply", controls(r))
        r.advance(500)
        self.assertEqual(r.op, "updates")
        r.complete(200, [msg(12, systemMessage="reaction",
                             parent={"id": 11, "reactions": {"👍": 1}, "reactionsSelf": ["👍"]})])
        self.assertIsNone(r.app.reaction)
        self.assertIn("counts11", controls(r))

    def test_list_preview_reflects_reactions_even_if_message_id_unchanged(self):
        preview = msg(4, "Latest")
        item = room(1, lastMessage=preview)
        r = connect(rooms=[item])
        before = image_count(r)
        preview.update(reactions={"❤️":1, "👍":2})
        r.advance(6000)
        r.complete(200, [item])
        self.assertEqual(image_count(r), before+2)
        self.assertIn(b'Latest', r.app.rooms[1].preview)
        self.assertIn("👍 2".encode(), r.app.rooms[1].preview)
        r.tap("account")
        r.tap("previews")
        r.key("back")
        r.complete(200, [item])
        self.assertIsNone(r.app.rooms[1].preview)
