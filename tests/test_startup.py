"""Saved-account regressions caused by treating a network error as a blocking sign-in."""
import unittest

from test_client import FEATURES, caps, connect, msg, room


def reopen(offline=False, touch=True, settings=True):
    r = connect(remember=True)
    r.g.leave()
    r.g.offline = offline
    r.g.noSettings = not settings
    r.g.open(touch)
    return r


def labels(r):
    return [op[6].decode() for op in r.app.frame.ops.values() if op[1] == b"text_box"]


def hits(r):
    return [hit.id.decode() for hit in r.app.frame.hits.values()]


class Startup(unittest.TestCase):
    def test_saved_session_goes_directly_to_conversations(self):
        r = reopen()
        self.assertEqual(r.view, "list")
        self.assertEqual(r.op, "rooms")
        self.assertIn(b"spreed/api/v4/room?", r.req.url)
        self.assertEqual(r.req.timeout_ms, 30000)
        self.assertIn("Wi-Fi connected", labels(r))
        self.assertFalse(any(k.startswith((b"emoji", b"mini")) for k in r.g.decoded))
        r.complete(200, [room(1, lastMessage=msg(2, "Hello 😊"))])
        self.assertIn("room1", hits(r))
        self.assertTrue(any(k.startswith(b"mini") for k in r.g.decoded))
        self.assertEqual(r.op, "caps")
        r.complete(200, caps(FEATURES + ["reactions"]))
        r.tap("room1")
        r.complete(200, [msg(2)])
        self.assertIn("react2", hits(r))
        self.assertEqual(r.app.pendingReads[1].id, b"2")

    def test_repeated_network_errors_with_connected_radio_never_block(self):
        r = reopen()
        saved = dict(r.files)
        for i in range(12):
            self.assertEqual(r.op, "rooms")
            r.complete(None, error="no_network")
            self.assertEqual(r.view, "list")
            self.assertIsNone(r.req)
            self.assertIn("Wi-Fi connected", labels(r))
            self.assertNotIn("Reconnecting to Wi-Fi…", labels(r))
            self.assertIn("retryConnection", hits(r))
            self.assertIn("wifiSettings", hits(r))
            self.assertIn("account", hits(r))
            self.assertIn("back", hits(r))
            r.assert_bounds()
            r.advance(min(30000, 800 * (2**i)))
        self.assertEqual(saved, r.files)
        self.assertEqual(r.req.headers.Connection, b"close")
        r.complete(200, [room(1)])
        self.assertIsNone(r.app.connection)
        self.assertEqual(r.op, "caps")
        r.complete(200, caps())
        # After more than two minutes idle, the list polls every 12 seconds.
        r.advance(11999)
        self.assertIsNone(r.req)
        r.advance(1)
        self.assertEqual(r.op, "rooms")

    def test_wifi_returns_during_backoff(self):
        r = reopen(offline=True)
        for delay in (800, 1600, 3200, 6400):
            r.complete(None, error="no_network")
            self.assertIn("Waiting for Wi-Fi", labels(r))
            r.advance(delay)
        r.complete(None, error="no_network")
        r.g.offline = False
        r.advance(4000)
        self.assertEqual(r.op, "rooms")
        r.complete(200, [room(1)])
        r.complete(200, caps())
        self.assertIn("room1", hits(r))

    def test_try_again_and_wifi_settings_preserve_login(self):
        r = reopen(offline=True)
        saved = dict(r.files)
        r.complete(None, error="no_network")
        r.tap("retryConnection")
        self.assertEqual(r.op, "rooms")
        r.advance(800)
        self.assertEqual(r.op, "rooms")
        r.tap("wifiSettings")
        self.assertEqual(r.g.opened, b"settings.wifi")
        r.g.leave()
        r.g.offline = False
        r.g.open(True)
        self.assertEqual(r.op, "rooms")
        self.assertEqual(saved, r.files)

    def test_missing_settings_and_dpad(self):
        r = reopen(offline=True, settings=False, touch=False)
        r.complete(None, error="no_network")
        self.assertNotIn("wifiSettings", hits(r))
        self.assertIn("retryConnection", hits(r))
        r.assert_bounds()
        r.key("back")
        self.assertTrue(r.g.quit)

    def test_stalled_request_is_cancelled_and_replaced(self):
        r = reopen()
        r.advance(31999)
        self.assertTrue(r.app.busy)
        r.advance(1)
        self.assertIsNone(r.req)
        self.assertFalse(r.app.busy)
        self.assertTrue(r.app.connection.waiting)
        r.advance(800)
        r.complete(200, [room(1)])
        self.assertIn("room1", hits(r))
        # A stuck features request must release its slot too.
        r.advance(10000)
        self.assertIsNone(r.req)
        r.advance(6000)
        self.assertEqual(r.op, "rooms")

    def test_account_navigation_and_sign_out_during_outage(self):
        r = reopen()
        r.complete(None, error="no_network")
        r.tap("account")
        r.advance(900)
        self.assertIsNone(r.req)
        r.key("back")
        self.assertEqual(r.op, "rooms")
        r.tap("account")
        r.tap("logout")
        r.tap("accept")
        self.assertEqual(r.op, "logout")
        r.complete(None, error="no_network")
        self.assertFalse(r.files)
        self.assertEqual(r.view, "setup")
        r.advance(90000)
        self.assertIsNone(r.req)

    def test_optional_check_cannot_block_first_chat(self):
        r = reopen()
        r.complete(200, [room(1, permissions=128)])
        self.assertEqual(r.op, "caps")
        r.tap("room1")
        self.assertEqual(r.op, "history")
        r.complete(200, [msg(8)])
        self.assertEqual(r.op, "caps")
        self.assertIn("reply", hits(r))
        r.complete(200, caps(FEATURES + ["reactions", "react-permission"]))
        self.assertNotIn("react8", hits(r))
        self.assertEqual(r.app.pendingReads[1].id, b"8")

    def test_retry_after_honored_across_radio_and_account_changes(self):
        r = reopen(offline=True)
        r.complete(429, headers={"retry-after": "20"})
        self.assertNotIn("retryConnection", hits(r))
        r.g.offline = False
        r.advance(5000)
        r.tap("account")
        r.key("back")
        r.advance(14999)
        self.assertIsNone(r.req)
        r.advance(1)
        self.assertEqual(r.op, "rooms")

    def test_expired_session_does_not_reconnect(self):
        r = reopen()
        r.complete(401)
        self.assertEqual(r.view, "setup")
        self.assertFalse(r.files)
        r.advance(90000)
        self.assertIsNone(r.req)
