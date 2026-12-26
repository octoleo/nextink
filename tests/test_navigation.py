"""Foreground updates, gestures and button-only operation."""
import unittest
from test_client import FEATURES, chat, connect, msg, room, query, caps
from test_startup import hits, labels, reopen


class Navigation(unittest.TestCase):
    def test_pull_on_first_page_and_navigate_from_older_pages(self):
        r = connect(rooms=[room(i) for i in range(1, 7)])
        r.g.swipe(b"swipe_down")
        self.assertEqual(r.op, "rooms")
        r.complete(200, [room(i) for i in range(1, 7)])
        r.g.swipe(b"swipe_up")
        self.assertEqual(r.app.listPage, 2)
        r.g.swipe(b"swipe_down")
        self.assertEqual(r.app.listPage, 1)
        self.assertIsNone(r.req)
        r.tap("room1")
        r.complete(200, [msg(i) for i in range(10, 0, -1)])
        r.g.swipe(b"swipe_up")
        self.assertGreater(r.app.pos.row, 1)
        r.g.swipe(b"swipe_down")
        self.assertEqual(r.app.pos.row, 1)
        self.assertIsNone(r.req)
        r.g.swipe(b"swipe_down")
        self.assertEqual(r.op, "history")
        self.assertEqual(query(r)["lastKnownMessageId"], ["0"])
        r.complete(200, [msg(11, "New text")])
        self.assertEqual(r.app.messages[1].text, b"New text")

    def test_classic_buttons_refresh_and_react(self):
        r = reopen(touch=False)
        r.complete(200, [room(1)])
        r.complete(200, caps(FEATURES + ["reactions"]))
        r.key("left")
        self.assertEqual(r.op, "rooms")
        r.complete(200, [room(1)])
        r.key("ok")
        r.complete(200, [msg(10)])
        r.key("left")
        self.assertEqual(r.op, "history")
        r.complete(200, [msg(11)])
        for i in range(12):
            if r.app.focus == b"react11":
                break
            r.key("up")
        r.key("ok")
        self.assertEqual(r.app.focus, b"pick1")
        r.key("right")
        self.assertEqual(r.app.focus, b"pick17")
        r.key("left")
        self.assertEqual(r.app.focus, b"pick1")
        r.key("ok")
        self.assertEqual(r.op, "react")
        r.complete(201, {"👍": [{"actorType": "users", "actorId": "lea"}]})
        self.assertIn("counts11", hits(r))

    def test_read_status_changes_in_both_directions(self):
        r = connect()
        raw = caps(FEATURES + ["chat-read-status"])
        raw["capabilities"]["spreed"]["config"] = {"chat": {"read-privacy": 0}}
        r.app.features = r.lua.eval(b'require("lib.talk").features')(r.table(raw))
        r.tap("room1")
        r.complete(200, [msg(12), {**msg(11), "actorId": "lea"}])
        self.assertIn("Unread", labels(r))
        self.assertIn("Sent", labels(r))
        r.advance(650)
        self.assertEqual(r.op, "read")
        r.complete(200, {"lastReadMessage": 12})
        self.assertNotIn("Unread", labels(r))
        r.advance(2350)
        r.complete(200, [], headers={"x-chat-last-common-read": "11"})
        self.assertIn("Read", labels(r))
        r.advance(3000)
        r.complete(200, [], headers={"x-chat-last-common-read": "0"})
        self.assertNotIn("Read", labels(r))

    def test_other_chat_notice_and_jump_to_unread_page(self):
        chats = [room(i, lastReadMessage=10) for i in range(1, 7)]
        for item in chats:
            item["unreadMessages"] = 0
        r = chat([msg(10)], rooms=chats)
        for i in range(4):
            r.advance(3000)
            self.assertEqual(r.op, "updates")
            r.complete(304)
        self.assertEqual(r.op, "inbox")
        self.assertEqual(query(r)["includeLastMessage"], ["0"])
        self.assertEqual(query(r)["noStatusUpdate"], ["1"])
        chats[5]["unreadMessages"] = 3
        r.complete(200, chats)
        self.assertEqual(r.app.otherUnread, 3)
        self.assertIn("3 unread in Chats", labels(r))
        self.assertEqual(len(r.app.pendingReads), 0)
        self.assertEqual(r.app.messages[1].id, b"10")
        r.assert_bounds()
        r.tap("otherChats")
        self.assertEqual(r.op, "rooms")
        r.complete(200, chats)
        self.assertEqual(r.app.listPage, 2)
        self.assertEqual(r.app.rooms[6].unread, 3)

    def test_badge_failure_does_not_delay_normal_chat(self):
        r = chat(rooms=[room(1, lastReadMessage=12)])
        for i in range(4):
            r.advance(3000)
            r.complete(304)
        self.assertEqual(r.op, "inbox")
        r.complete(None, error="io_error")
        self.assertIsNone(r.app.reconnecting)
        r.advance(3000)
        self.assertEqual(r.op, "updates")
        r.complete(200, [msg(13)])
        self.assertEqual(r.app.messages[1].id, b"13")

    def test_paging_with_a_queued_receipt_still_checks_other_rooms(self):
        r = chat([msg(i) for i in range(10, 0, -1)])
        r.g.swipe(b"swipe_up")
        self.assertGreater(r.app.pos.row, 1)
        for i in range(4):
            r.advance(3000)
            self.assertEqual(r.op, "updates")
            self.assertEqual(query(r)["setReadMarker"], ["0"])
            r.complete(304)
        self.assertEqual(r.op, "inbox")
        r.complete(200, [room(1), {**room(2), "unreadMessages": 4}])
        self.assertEqual(r.app.otherUnread, 4)
        self.assertGreater(r.app.pos.row, 1)
        self.assertEqual(r.app.pendingReads[1].id, b"10")
