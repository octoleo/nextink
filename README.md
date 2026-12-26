<img src="assets/cloud.png" width="88" height="88" alt="NextChat cloud with three conversation dots">

# NextChat

A text-only [Nextcloud Talk](https://nextcloud.com/talk/) client for Xteink e-readers. Read direct messages and group conversations, page through history, and write a reply without opening your phone again. NextChat connects directly to your Nextcloud server over HTTPS.

## Getting started

1. Open **NextChat** on a reader with Wi-Fi configured.
2. Under **Enter your Nextcloud domain**, select the field and type your domain, such as `cloud.example.org`. HTTPS is added automatically. You can also include `https://` yourself. Include the port and installation folder if your server uses them, as in `cloud.example.org:8443/nextcloud`.
3. For a personal reader, you can select **Stay signed in**. Leave it unchecked on a shared reader.
4. Choose **Show QR code**. Scan the code with a phone camera. Check the domain and the NextChat client name in the browser, sign in and approve access.
5. The reader opens your chats. If the link expires, choose **New code**. Keep the code private.

NextChat is an independent client. Your account needs Talk enabled and both devices need to reach the server. No extra NextChat service, OAuth registration or phone app is required.

## Controls

| Action | X4 Pro | X4 Classic |
| --- | --- | --- |
| Choose a conversation or action | Tap it | Up or Down to focus, then OK |
| Turn a page | Swipe, tap the paging controls or use the page keys | Left or Right |
| Return to chats | Tap the top-right menu in a conversation or use Back | Back |
| Compose a message | Tap the reply field, then **Send**. **Done** keeps a draft. | Select the reply field, confirm the text, then select **Send** |
| See replies while reading history | Tap the new-message count or **Latest** | Focus that control and press OK |
| Find a new group | **Find groups** on the list or account screen | Focus **Find groups**, then OK |
| Change settings or sign out | Top-right menu on the chat list | Focus the menu on the chat list, then OK |

The list shows your existing conversations in order of activity. Messages are newest first. Page down to read older ones. Open groups appear only on servers that advertise discovery. Joining requires confirmation. Private groups still need an invitation.

Refresh checks for new activity. In an open chat the reader normally checks every five seconds. Checks slow down after inactivity and on service errors. They stop when the app exits or the reader locks. There are no background notifications, calls, recordings, uploads or media downloads.

## Privacy and sign-out

- The reader turns only the server's temporary approval link into a QR code. Your primary password and second factor stay in your browser. Login links and polling tokens are never saved. NextChat refuses redirects and checks that approval, polling and authenticated requests belong to the entered HTTPS installation.
- Nextcloud issues a revocable app password. **It can grant access beyond Talk.** Anyone who can open an unlocked reader with a saved login can use the account.
- By default, credentials live in memory for one session. With **Stay signed in** enabled, NextChat stores the login in app-private card storage. It uses the firmware's AES-GCM with a fresh nonce and a key derived from the reader's app-specific device identifier. This binds the file to that app and reader. The identifier is not a hardware secret. Do not rely on this setting against physical access, another copy of the same app identity, or a compromised reader.
- Chat history and up to eight drafts stay in memory. The app saves the preview preference separately. Turn off message previews in the account menu if you share a screen.
- **Sign out** removes the saved login and drafts and asks Nextcloud to revoke the app password. Locking or exiting an unsaved session does not revoke it on the server. If offline, or if a reader is lost, remove the NextChat device under **Nextcloud → Personal settings → Security → Devices & sessions**. Check there for previous session-only logins as well.

## Compatibility and limits

This release targets XTApp Lua API **2.42** on compatible Gancao (Licorice) firmware. The first targets are X4 Pro and X4 Classic. Install a current compatible firmware before testing. The reader needs a valid clock and a trusted TLS certificate. Network policies, client restrictions, custom redirect rules and unsupported certificates can prevent sign-in.

The server must expose [Login Flow v2](https://docs.nextcloud.com/server/stable/developer_manual/client_apis/LoginFlow/index.html#login-flow-v2) and the Talk capabilities [`conversation-v4` and `chat-v2`](https://github.com/nextcloud/spreed/blob/stable35/docs/capabilities.md). The API is named `spreed`. See the official [conversation](https://github.com/nextcloud/spreed/blob/stable35/docs/conversation.md), [chat](https://github.com/nextcloud/spreed/blob/stable35/docs/chat.md) and [participant](https://github.com/nextcloud/spreed/blob/stable35/docs/participant.md) references.

- The host accepts one request at a time and keeps at most 128 KiB per HTTP response. NextChat requests gzip, retries large lists without previews where supported, and shrinks oversized history pages. Servers that still exceed the response or memory limits, and accounts with over 400 rooms, can exceed reader capacity.
- The keyboard allows up to 512 characters on Pro or 256 UTF-8 bytes on Classic, subject to server limits. Firmware font coverage varies. The current text engine does not support right-to-left layout.
- Mentions are expanded to plain text. Files and non-text items are shown as labels. **Refresh** reloads recent history to pick up server-side edits and removals.
- When delivery is uncertain, NextChat keeps the draft and checks incoming messages for a matching reference where available. It never resends automatically.

## Build and test

Open the folder containing `manifest.json` in XTApp Studio, or use the [international Studio MCP](https://github.com/linchuanXu/xtapp-studio-mcp-intl) with this checkout as the project directory. Select the appropriate device profile and run the preview. Studio packages the root Lua entry, `lib/` and the monochrome PNGs in `assets/`. The original icon drawing is in [docs/cloud.svg](docs/cloud.svg).

The tests use an isolated Lua 5.5 interpreter with deterministic reader callbacks and synthetic data. Run from this directory with Python 3.11 or later.

```sh
python -m venv .venv
.venv/bin/python -m pip install -r tests/requirements.in
.venv/bin/python -m unittest discover -s tests -v
```

See [verification notes](docs/verification.md) for the end-to-end checks and physical reader test plan.

## License

[Apache License 2.0](LICENSE)
