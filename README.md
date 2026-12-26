<img src="assets/cloud.png" width="88" height="88" alt="NextChat cloud with three conversation dots">

# NextChat

A text-only [Nextcloud Talk](https://nextcloud.com/talk/) client for Xteink e-readers. Read direct messages and group conversations, page through history, and write a reply without opening your phone again. NextChat connects directly to your Nextcloud server over HTTPS.

<p>
  <img src="docs/screens/list.png" width="30%" alt="Conversation list with monochrome icons and unread counts">
  <img src="docs/screens/chat.png" width="30%" alt="Chat with a link, reactions, read receipts and an audio file">
  <img src="docs/screens/picker.png" width="30%" alt="A heart selected on the first page of reactions">
</p>

*X4 Pro preview with example conversations.*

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
| Check for updates | Swipe down at the top of Chats or the newest messages, or tap **Refresh** | Press Left at the top, or focus **Refresh** and press OK |
| Turn a page | Swipe, tap the paging controls or use the page keys | Left or Right |
| Return to chats | Tap the top-right menu in a conversation or use Back | Back |
| Compose a message | Tap the reply field, then **Send**. **Done** keeps a draft. | Select the reply field, confirm the text, then select **Send** |
| React to a message | Tap **React** or the reaction counts, then choose an emoji | Focus **React**, press OK, choose an emoji and press OK |
| Open a web link | Tap the underlined link or **QR** and scan it with your phone | Focus the link and press OK |
| See replies while reading history | Tap the new-message count or **Latest** | Focus that control and press OK |
| Find unread messages in other chats | Tap **unread in Chats** | Focus the unread count and press OK |
| Find a new group | **Find groups** on the list or account screen | Focus **Find groups**, then OK |
| Change settings or sign out | Top-right menu on the chat list | Focus the menu on the chat list, then OK |

The list shows your existing conversations in order of activity. Messages are newest first. Page down to read older ones. From an older page, swipe down or press Left to move back one page. Open groups appear only on servers that advertise discovery. Joining requires confirmation. Private groups still need an invitation.

## Reading and reacting

- **Reactions** appear under the message. A black tile means you reacted with that emoji. An outlined tile shows a reaction from others. Each count includes everyone who chose that emoji. With message previews enabled, the chat list can also show counts for the latest message.
- **React** lets you choose from 32 common emoji on two pages when Talk allows reactions. Existing reactions can add more choices. Select a black tile in the picker to remove yours. You return to the chat immediately. **Saving…** or **Checking…** appears beside your choice until Talk confirms. **Unconfirmed** means the reader could not verify the result. Refresh before trying again.
- **Links** open a [QR code](docs/screens/qr.png) on the reader. Check the address on your phone before opening it. Some private file links require a Nextcloud login on the phone. NextChat handles HTTP and HTTPS URLs and adds HTTPS to addresses starting with `www.`. It can offer up to 32 codes per message for URLs of up to 1,024 bytes each.
- **Attachments** show a label such as `[Audio]`, `[Video]`, `[Image]` or `[File]`, plus the filename and a link when Talk provides one. Calls, recording, playback, uploads and media downloads are outside this text client.
- **Unread** marks incoming text ahead of your last read position. NextChat tells Talk when the newest message is visible. Messages arriving behind a QR code or reaction picker wait until you bring them into view. Selecting the unread notice opens the list at an unread chat and leaves it unread until you open it.
- **Sent** shows one tick on outgoing messages. **Read** shows two when Talk shares read status and the conversation's shared read marker reaches that message. Privacy settings may hide read status. In groups, one participant reading may not advance the shared marker.

## Staying connected

Configure a Wi-Fi network on the reader. With **Stay signed in** enabled, opening NextChat asks the firmware to reconnect and loads your chats first. If the connection stalls, the Chats screen shows whether Wi-Fi is connected and retries automatically. You can choose **Try again**, open **Wi-Fi settings** where supported, or exit. Without a saved account, the first request starts when you ask for a sign-in code.

While active, NextChat usually checks an open chat every three seconds and the chat list every six seconds. While you read a chat, it also checks for unread messages in other conversations about every twelve seconds. Allow for network time. After two minutes without input the intervals double. NextChat periodically reloads the latest messages to catch missed reactions and edits. If a connection drops, the app keeps the current messages visible and retries with increasing delays. Keeping Wi-Fi active uses more battery. Updates and notices stop when the app closes or the reader locks.

## Privacy and sign-out

- Both sign-in and message QR codes are generated locally. NextChat never opens a message link or sends it to a QR service. Your primary password and second factor stay in your browser. Login links and polling tokens are never saved. NextChat refuses redirects and checks that approval, polling and authenticated requests belong to the entered HTTPS installation.
- Nextcloud issues a revocable app password. **It can grant access beyond Talk.** Anyone who can open an unlocked reader with a saved login can use the account.
- By default, credentials live in memory for one session. With **Stay signed in** enabled, NextChat stores the login in app-private card storage. It uses the firmware's AES-GCM with a fresh nonce and a key derived from the reader's app-specific device identifier. This binds the file to that app and reader. The identifier is not a hardware secret. Do not rely on this setting against physical access, another copy of the same app identity, or a compromised reader.
- Chat history, pending read markers, reactions and up to eight drafts stay in memory. The app saves the preview preference separately. Turn off message previews in the account menu if you share a screen.
- **Sign out** removes the saved login and drafts and asks Nextcloud to revoke the app password. Locking or exiting an unsaved session does not revoke it on the server. If offline, or if a reader is lost, remove the NextChat device under **Nextcloud → Personal settings → Security → Devices & sessions**. Check there for previous session-only logins as well.

## Compatibility and limits

This release targets XTApp Lua API **2.42** on compatible Gancao (Licorice) firmware. The first targets are X4 Pro and X4 Classic. Install a current compatible firmware before testing. The reader needs a valid clock and a trusted TLS certificate. Network policies, client restrictions, custom redirect rules and unsupported certificates can prevent sign-in.

The server must expose [Login Flow v2](https://docs.nextcloud.com/server/stable/developer_manual/client_apis/LoginFlow/index.html#login-flow-v2) and the Talk capabilities [`conversation-v4` and `chat-v2`](https://github.com/nextcloud/spreed/blob/stable35/docs/capabilities.md). The API is named `spreed`. See the official [conversation](https://github.com/nextcloud/spreed/blob/stable35/docs/conversation.md), [chat](https://github.com/nextcloud/spreed/blob/stable35/docs/chat.md) and [participant](https://github.com/nextcloud/spreed/blob/stable35/docs/participant.md) references.

- The host accepts one request at a time and keeps at most 128 KiB per HTTP response. NextChat requests gzip, retries large lists without previews where supported, and shrinks oversized history pages. Servers that still exceed the response or memory limits, and accounts with over 400 rooms, can exceed reader capacity.
- The keyboard allows up to 512 characters on Pro or 256 UTF-8 bytes on Classic, subject to server limits. Firmware font coverage varies. The current text engine does not support right-to-left layout.
- Mentions expand to plain text. Built-in monochrome symbols distinguish direct chats, groups, public rooms and notes. NextChat uses these in place of downloading profile pictures.
- The app bundles 1,379 monochrome emoji glyphs. Skin tones and many combined sequences use one base symbol. Country flags appear as letter codes. Some newer emoji use a text fallback.
- When delivery is uncertain, NextChat keeps the draft and checks incoming messages for a matching reference where available. It never resends automatically.

## Build and test

Open the folder containing `manifest.json` in XTApp Studio, or use the [international Studio MCP](https://github.com/linchuanXu/xtapp-studio-mcp-intl) with this checkout as the project directory. Select the appropriate device profile and run the preview. Studio packages the root Lua entry, `lib/`, the monochrome PNGs in `assets/` and the font license in `data/`. The original icon drawing is in [docs/cloud.svg](docs/cloud.svg).

The bitmap sheets and Lua glyph index are checked in. To regenerate them, install Pillow with FreeType and fontTools, download the [monochrome variable Noto Emoji font](https://github.com/google/fonts/tree/main/ofl/notoemoji), and run `python tools/build_icons.py /path/to/NotoEmoji.ttf`. The script checks the font version by SHA-256.

The tests use an isolated Lua 5.5 interpreter with deterministic reader callbacks and synthetic data. Run from this directory with Python 3.11 or later.

```sh
python -m venv .venv
.venv/bin/python -m pip install -r tests/requirements.in
.venv/bin/python -m unittest discover -s tests -v
```

See [verification notes](docs/verification.md) for the end-to-end checks and physical reader test plan.

## License

NextChat source and original artwork use the [Apache License 2.0](LICENSE). The emoji glyphs are derived from Noto Emoji, copyright 2013 Google LLC, under the [SIL Open Font License 1.1](data/NotoEmoji-OFL.txt).
