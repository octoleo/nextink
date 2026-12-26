"""Run with python -m unittest discover -s tests. No personal account required."""
import gzip
import json
import unittest
from urllib.parse import parse_qs, urlparse

from reader import Reader

BASE = "https://cloud.example.org:8443/nc"
FLOW = BASE + "/index.php/login/v2/flow/exampleCode"
POLL = BASE + "/login/v2/poll"
PAIR = {"login": FLOW, "poll": {"endpoint": POLL, "token": "private+a/b"}}
ACCOUNT = {"server": BASE, "loginName": "lea", "appPassword": "one-use-test"}
FEATURES = ["chat-v2", "conversation-v4", "chat-read-marker", "chat-reference-id",
            "listable-rooms", "chat-permission"]


def caps(features=FEATURES):
    return {"capabilities": {"spreed": {"features": features}}}


def room(i, **extra):
    return dict(token=f"room{i}", displayName=f"Room {i}", lastActivity=1781000000-i,
                type=1 if i == 1 else 2, unreadMessages=i, **extra)


def msg(i, text="Hello", **extra):
    return dict(id=i, timestamp=1781000000, message=text,
                actorDisplayName="Guest", actorType="users", actorId="friend", **extra)


def query(r):
    return parse_qs(urlparse(r.req.url.decode()).query)


def connect(remember=False, rooms=None, features=FEATURES):
    r = Reader()
    r.tap("address")
    r.enter(BASE + "/")
    if remember:
        r.tap("remember")
    r.tap("connect")
    r.complete(200, PAIR, ocs=False)
    r.complete(200, ACCOUNT, ocs=False)
    r.complete(200, caps(features))
    r.complete(200, rooms if rooms is not None else [room(1), room(2)])
    return r


def chat(messages=None, **kwargs):
    r = connect(**kwargs)
    r.tap("room1")
    r.complete(200, messages if messages is not None else [msg(12), msg(11)])
    return r


class Authentication(unittest.TestCase):
    def test_domain_prompt_and_optional_https_prefix(self):
        for domain in ("cloud.example.org", "https://cloud.example.org"):
            with self.subTest(domain=domain):
                r = Reader()
                for screen in ("setup", "keyboard"):
                    if screen == "keyboard":
                        r.tap("address")
                    r.assert_bounds()
                    labels = {op[6]: op for op in r.app.frame.ops.values() if op[1] == b"text_box"}
                    prompt = labels[b"Enter your Nextcloud domain"]
                    hint = labels[b"HTTPS is added automatically."]
                    self.assertLessEqual(prompt[3] + prompt[5], hint[3])
                r.enter(domain)
                r.tap("connect")
                self.assertEqual(r.req.url, b"https://cloud.example.org/index.php/login/v2")

    def test_server_names(self):
        base = Reader().lua.eval(b'require("lib.session").base')
        for raw, expected in [
            (" CLOUD.EXAMPLE.ORG:443/Nc/", "https://cloud.example.org/Nc"),
            ("[2001:db8::1]:8888/folder", "https://[2001:db8::1]:8888/folder"),
            (BASE + "/index.php/", BASE), (BASE + "/a%20b", BASE + "/a%20b"),
        ]:
            self.assertEqual(base(raw.encode()), expected.encode())
        for raw in ["", "http://cloud.example.org", "file://example", "cloud.example.org:0",
                    "a.test:65536", "https://user:secret@foo", "a.test/../two",
                    "a.test/%2e./two", "a.test/path?token=secret", "a.test/#x",
                    "a.test/abc%2fdef", "a.test\\@b.test", "a.test/path%XX"]:
            self.assertIsNone(base(raw.encode()), raw)

    def test_pairing_and_private_parameters(self):
        r = Reader()
        r.tap("address")
        r.enter(BASE)
        r.tap("connect")
        self.assertEqual(r.req.url, (BASE + "/index.php/login/v2").encode())
        self.assertIsNone(r.req.headers.Authorization)
        r.complete(200, PAIR, ocs=False)
        self.assertEqual(r.g.qrValue, FLOW.encode())
        self.assertIsNone(r.req.headers.Authorization)
        self.assertEqual(r.req.body, b"token=private%2Ba%2Fb")
        self.assertEqual(r.req.url, POLL.encode())
        r.complete(404)
        self.assertIsNone(r.req)
        r.advance(2500)
        self.assertEqual(r.op, "poll")
        r.complete(200, ACCOUNT, ocs=False)
        self.assertIsNone(r.g.qrValue)
        self.assertEqual(r.req.headers[b"OCS-APIRequest"], b"true")
        self.assertTrue(r.req.headers.Authorization.startswith(b"Basic "))
        r.complete(200, caps())
        self.assertEqual(r.op, "rooms")
        self.assertFalse(r.files)
        self.assertEqual(len(r.g.host.state), 0)

    def test_cross_server_or_installation_refused(self):
        for login, poll in [
            (FLOW.replace("example.org", "other.org"), POLL),
            (FLOW, POLL.replace("https:", "http:")),
            (FLOW, POLL.replace("/nc/", "/nextcloud/")),
            (FLOW, POLL + "?x=yes"),
            (FLOW.replace("/flow/", "/evil/"), POLL),
        ]:
            r = Reader()
            r.tap("address")
            r.enter(BASE)
            r.tap("connect")
            r.complete(200, {"login": login, "poll": {"endpoint": poll, "token": "t"}}, ocs=False)
            self.assertEqual(r.view, "setup")
            self.assertIsNone(r.req)
            self.assertIsNone(r.g.qrValue)

    def test_cancel_expired_and_wrong_account(self):
        for action in ["cancel", "expire", "wrong_server"]:
            r = Reader()
            r.tap("address")
            r.enter(BASE)
            r.tap("connect")
            r.complete(200, PAIR, ocs=False)
            if action == "cancel":
                r.key("back")
            elif action == "expire":
                r.advance(1200001)
                r.complete(404)
                r.advance(2)
            else:
                r.complete(200, {**ACCOUNT, "server": "https://elsewhere.example"}, ocs=False)
            self.assertEqual(r.view, "setup")
            self.assertIsNone(r.g.qrValue)
            self.assertIsNone(r.req)

    def test_account_optional_restorable_and_revoked(self):
        r = connect(remember=True)
        envelope = next(iter(r.files.values()))
        self.assertNotIn(b"one-use-test", envelope)
        self.assertNotIn(r.app.account.authorization, envelope)
        r.g.leave()
        r.g.open(True)
        self.assertEqual(r.op, "rooms")
        r.complete(200, [])
        self.assertEqual(r.op, "caps")
        r.complete(200, caps())
        r.tap("account")
        r.tap("logout")
        r.tap("accept")
        self.assertEqual(r.req.method, b"DELETE")
        self.assertFalse(r.files)
        r.complete(200, [])
        self.assertEqual(r.view, "setup")
        self.assertIsNone(r.app.account)

    def test_modified_or_moved_card_cannot_restore(self):
        for reason in ["changed", "moved"]:
            r = connect(remember=True)
            if reason == "changed":
                key, blob = next(iter(r.files.items()))
                r.files[key] = blob[:-1] + bytes([blob[-1] ^ 1])
            else:
                r.g.host.device.id_for_app = b"2" * 32
            r.g.leave()
            r.g.open(True)
            self.assertIsNone(r.req)
            self.assertEqual(r.view, "confirm")
            r.tap("accept")
            self.assertFalse(r.files)

    def test_missing_talk_and_expired_login(self):
        r = Reader()
        r.tap("address")
        r.enter(BASE)
        r.tap("connect")
        r.complete(200, PAIR, ocs=False)
        r.complete(200, ACCOUNT, ocs=False)
        r.complete(200, caps([]))
        self.assertEqual(r.view, "confirm")
        self.assertIsNone(r.req)
        r.tap("accept")
        r.complete(401)
        self.assertEqual(r.view, "setup")

    def test_expiration_during_composition(self):
        r = chat(remember=True)
        r.tap("reply")
        r.advance(6200)
        self.assertEqual(r.op, "updates")
        r.complete(401)
        self.assertEqual(r.view, "setup")
        self.assertIsNone(r.app.edit)
        self.assertIsNone(r.app.account)
        self.assertFalse(r.files)


class Talk(unittest.TestCase):
    def test_memberships_discovery_and_private_room(self):
        r = connect(rooms=[room(i) for i in range(12, 0, -1)])
        self.assertEqual(r.app.rooms[1].token, b"room1")
        for page in [1, 2, 3]:
            self.assertEqual(r.app.listPage, page)
            r.assert_bounds()
            if page < 3:
                r.tap("next")
        r.tap("discover")
        self.assertEqual(r.op, "discover")
        r.complete(200, [room(1), room(30, hasPassword=True)])
        self.assertEqual(len(r.app.listed), 1)
        r.tap("room1")
        self.assertEqual(r.view, "confirm")
        self.assertIsNone(r.req)
        r.tap("accept")
        r.enter("test group secret")
        self.assertEqual(r.op, "join")
        self.assertEqual(parse_qs(r.req.body)[b"force"], [b"0"])
        self.assertIn(b"password=test%20group%20secret", r.req.body)
        r.complete(200, room(30))
        self.assertEqual(r.op, "history")
        r.complete(304)
        self.assertEqual(r.view, "chat")
        self.assertEqual(r.app.room.token, b"room30")

    def test_no_discovery_when_disabled(self):
        r = connect(features=["chat-v2", "conversation-v4"])
        r.tap("account")
        self.assertFalse(any(b.id == b"discover" for b in r.app.frame.hits.values()))

    def test_read_only_and_permissions(self):
        for item in [room(1, permissions=7), room(1, readOnly=1)]:
            r = chat(rooms=[item])
            self.assertTrue(r.app.room.readonly)
            controls = {b.id for b in r.app.frame.hits.values()}
            self.assertTrue(controls.isdisjoint({b"reply", b"send", b"replyPlus"}))

    def test_gzip_long_ids_rich_objects_and_deleted(self):
        r = connect()
        r.tap("room1")
        large = 4294967303
        items = [
            msg(large-1, "removed", messageType="comment_deleted"),
            msg(large, "Hi {user1}, {file}", messageParameters={
                "user1": {"type": "user", "name": "Zoe"},
                "file": {"type": "file", "name": "list.txt"},
            }),
        ]
        raw = gzip.compress(json.dumps({"ocs": {"meta": {"statuscode": 200}, "data": items}}).encode())
        r.complete(200, raw=raw, headers={"x-chat-last-given": "4294967301"})
        self.assertEqual(r.app.messages[1].text, b"Hi @Zoe, [File] list.txt")
        self.assertEqual(r.app.messages[2].text, b"[Message deleted]")
        self.assertEqual(r.app.older, b"4294967301")
        r.advance(1000)
        self.assertEqual(r.op, "read")
        self.assertEqual(r.req.body, b"lastReadMessage=4294967303")
        r.complete(200, {})
        r.advance(4100)
        self.assertEqual(query(r)["lastKnownMessageId"], [str(large)])
        self.assertEqual(query(r)["timeout"], ["0"])
        r.complete(304)
        self.assertEqual(len(r.app.messages), 2)

    def test_no_truncated_json_and_adaptive_limits(self):
        r = connect()
        r.tap("refresh")
        r.complete(200, raw=b'{"ocs":', error="limit_exceeded")
        self.assertEqual(query(r)["includeLastMessage"], ["0"])
        r.complete(200, [room(1)])
        r.tap("room1")
        for limit in (10, 5, 2):
            self.assertEqual(query(r)["limit"], [str(limit)])
            r.complete(200, raw=b'{"ocs":', error="limit_exceeded")
        self.assertEqual(query(r)["limit"], ["1"])
        r.complete(200, [msg(12)])
        self.assertTrue(r.app.loaded)

    def test_long_unicode_page_and_resume(self):
        text = "The café serves tea. 家族 🌱 " * 230
        r = chat([msg(47, text)])
        fragments = []
        for _ in range(64):
            r.assert_bounds()
            glyph = r.lua.eval(b'require("lib.emoji_map")[0x1f331]')
            for op in r.app.frame.ops.values():
                if op[1] == b"text_box" and op[7].overflow == b"clip":
                    fragments.append(op[6])
                elif op[1] == b"image" and op[5].src:
                    cell = op[5].src
                    self.assertEqual(cell.x // 28 + cell.y // 28 * 32, glyph % 1024)
                    fragments.append("🌱".encode())
            if not r.app.frame.more:
                break
            r.tap("next")
        self.assertEqual(b"".join(fragments), text.encode())
        position = r.app.pos.byte
        r.tap("prev")
        self.assertLess(r.app.pos.byte, position)

    def test_expired_message_drops_from_view(self):
        r = chat([msg(3, "expires", expirationTimestamp=1781000003), msg(2, "normal")])
        self.assertEqual(len(r.app.messages), 2)
        r.advance(3001)
        self.assertEqual(len(r.app.messages), 1)
        self.assertEqual(r.app.messages[1].text, b"normal")

    def test_incoming_while_paging_preserves_position(self):
        r = chat([msg(i, "Page example " * 4) for i in range(10, 0, -1)])
        r.tap("next")
        first = r.app.pos.row
        self.assertGreater(first, 1)
        r.advance(6000)
        self.assertEqual(r.op, "updates")
        self.assertEqual(query(r)["markNotificationsAsRead"], ["0"])
        r.complete(200, [msg(11)])
        self.assertEqual(r.app.pos.row, first)
        self.assertEqual(r.app.newCount, 1)
        r.tap("latest")
        self.assertEqual(r.op, "history")
        r.complete(200, [msg(11), msg(10)])
        self.assertEqual(r.app.newCount, 0)
        self.assertEqual(r.app.messages[1].id, b"11")

    def test_submit_once_and_merge_concurrent_message(self):
        r = chat()
        r.tap("reply")
        r.enter("A + B & C\nPlus café")
        r.tap("send")
        req = parse_qs(r.req.body.decode())
        self.assertEqual(req["message"][0], "A + B & C\nPlus café")
        self.assertEqual(len(req["referenceId"][0]), 64)
        self.assertTrue(r.key("back"))
        self.assertEqual(r.op, "send")
        r.complete(201, msg(14, req["message"][0]))
        self.assertEqual(r.app.draft.text, b"")
        r.advance(1100)
        if r.op == "read":
            r.complete(200, [])
            r.advance(501)
        self.assertEqual(query(r)["lastKnownMessageId"], ["12"])
        r.complete(200, [msg(13), msg(14)])
        self.assertEqual([m.id for m in r.app.messages.values()], [b"14", b"13", b"12", b"11"])

    def test_lost_confirmation_never_reposts(self):
        r = chat()
        r.tap("reply")
        r.enter("Only once")
        r.tap("send")
        ref = parse_qs(r.req.body.decode())["referenceId"][0]
        r.complete(None, error="timeout")
        self.assertEqual(r.app.draft.text, b"Only once")
        r.advance(600)
        self.assertEqual(r.op, "updates")
        r.complete(200, [msg(13, "Only once", referenceId=ref)])
        self.assertFalse(r.app.draft.uncertain)
        self.assertEqual(r.app.draft.text, b"")
        self.assertIsNone(r.req)

    def test_uncertain_send_can_be_checked_before_retrying(self):
        r = chat()
        r.tap("reply")
        r.enter("Keep this text")
        r.tap("send")
        r.complete(None, error="io_error")
        r.tap("send")
        self.assertEqual(r.view, "confirm")
        self.assertIsNone(r.req)
        r.key("back")
        self.assertEqual(r.op, "history")
        r.complete(200, [msg(12)])
        self.assertEqual(r.app.draft.text, b"Keep this text")

    def test_cancel_inflight_read_for_new_chat_and_retry_busy(self):
        r = chat()
        r.advance(1000)
        self.assertEqual(r.op, "read")
        r.g.rejectBusy = True
        r.key("back")
        self.assertIsNone(r.req)
        r.advance(351)
        self.assertEqual(r.op, "rooms")
        r.complete(200, [room(2)])
        r.tap("room1")
        self.assertIn(b"/chat/room2?", r.req.url)

    def test_classic_navigation_and_draft(self):
        r = Reader(touch=False)
        self.assertEqual(r.app.focus, b"address")
        r.key("ok")
        r.enter(BASE)
        r.key("ok")
        r.complete(200, PAIR, ocs=False)
        r.complete(200, ACCOUNT, ocs=False)
        r.complete(200, caps())
        r.complete(200, [room(1), room(2)])
        r.key("down")
        r.key("ok")
        self.assertIn(b"/chat/room2?", r.req.url)
        r.complete(200, [msg(19)])
        r.key("ok")
        r.enter("Draft on Classic")
        self.assertEqual(r.app.focus, b"send")
        r.key("back")
        r.complete(200, [room(1), room(2)])
        r.key("down")
        r.key("ok")
        r.complete(200, [msg(19)])
        self.assertEqual(r.app.draft.text, b"Draft on Classic")


if __name__ == "__main__":
    unittest.main()
