<p align="center">
  <a href="docs/store/cover.png"><img src="docs/store/cover.png" width="100%" alt="Nextink — Nextcloud for Xteink readers"></a>
</p>

<p align="center">
  <a href="#getting-started">Get started</a> ·
  <a href="#devices-and-languages">Devices and languages</a> ·
  <a href="#artwork">Artwork</a> ·
  <a href="#build-and-test">Build and test</a>
</p>

# Nextink

Read a message, check today’s tasks or save a book for later on your Xteink reader. Sign in once with a QR code to connect directly to your Nextcloud server over HTTPS.

[Talk](#talk) · [Calendar](#calendar) · [Tasks](#tasks) · [Notes](#notes-and-reading-clips) · [Files](#files) · [Mail](#mail)

Availability depends on the apps and permissions on your server.

## Devices and languages

Nextink 0.6.2 targets **X4 Pro, X4 Classic, NEO and X6** running Gancao (Licorice) firmware with XTApp API 2.40 or later. Use touch on X4 Pro, NEO and X6. X4 Classic works with direction keys, OK and Back. Desk widgets depend on the reader's Dynamic Desk support.

The interface follows the reader's system language. The package includes English, 简体中文 (Simplified Chinese), 繁體中文 (Traditional Chinese), Русский, Français, Nederlands, Deutsch, 日本語, Español, Italiano and Svenska. Other languages fall back to English. Change the language in the reader settings and reopen Nextink. Open Calendar and Tasks to refresh saved previews. Your account stays paired. Keyboard layouts and fonts depend on the firmware.

The sign-in screen and **Account** show the installed Nextink version in the upper-right corner. You can check a pushed update without signing out.

[X4 Pro sign-in](docs/screens/start-pro.png) · [X4 Classic sign-in](docs/screens/start-classic.png)

## Getting started

1. Open **Nextink** on a reader with Wi-Fi configured. Upgrading from NextChat keeps the same XTApp identity and saved-login format. Install over the existing app to keep your settings. Uninstalling it deletes its private storage.
2. Enter your Nextcloud domain, such as `cloud.example.org`. HTTPS is automatic. An explicit `https://`, port and installation folder also work, for example `https://cloud.example.org:8443/nextcloud`.
3. For a personal reader, enable **Stay signed in** to reopen recent data offline and enable Home and sleep updates. You can also enable it later in Account. Leave it unchecked on a shared reader.
4. Choose **Show QR code** and scan it with your phone camera. Check the domain and client name in the browser, sign in and approve. Keep the code private. If the link expires, choose **New code**.
5. Choose **Apps** on the chat list or **Calendar → ☰ → Nextink apps** to switch sections. Accounts without Talk start in Calendar. **Tasks** also has a shortcut on Calendar.
6. On a touch reader, tap buttons and swipe to turn pages. On a Classic, use Up or Down to focus, OK to select, Left or Right to turn pages and Back to return. In the new list screens you can also select **Refresh** or pull down.

Nextink is an independent client. Both devices need to reach the Nextcloud server. No additional service, OAuth registration or mobile app is required for sign-in.

## Tasks

**Today** shows unfinished tasks due or started by today, including overdue items. **All open** includes future and undated tasks. Calendar visibility and task list membership are separate.

1. Choose **+ Task**, type a title and confirm. Today and your last writable list are selected by default. Choose **Tomorrow** or **Choose** for another date. If you have no writable list, **+ List** offers to create a Nextink list.
2. Choose **Add task**. Open the title to see the due date and list. Tick the box or choose **Mark done** inside the task.
3. **Undo** restores the most recent completion when the server confirmed the saved revision. Repeating tasks and read-only lists can be viewed. Complete repeating tasks in Nextcloud.

While the list is open it checks for changes about once a minute. A fresh server revision is required for completion. After a conflicting edit the reader reloads the list. It verifies uncertain writes before offering another change.

## Notes and reading clips

Use **Notes → Find a note** to search titles and categories. Favorites appear first, then recent notes. Open a note to read it by page. Choose **+ Note** to start writing. Its first line suggests a title. You can change the title, set a category and append more text before saving.

With an editable note, **Edit** opens the draft. For longer notes use **Add text**. If another device changed it, save a copy to keep both versions. **+ Task** prepares a task with just the title. Check the destination list before saving, especially if it is shared.

In the Xteink reader, select a word or passage and choose **Clip for Nextink Notes**. In **Notes → Clips**, review it and choose **+ Note**. The reader adds the book title when available. A clip stays in the reader inbox until you save its note or explicitly remove it. Clips belong to the reader and can remain across sign-ins. Review them before sending to a different account.

## Files

**Files** opens at the root of your Nextcloud account. Browse folders, incoming shares and external storage mounted in Files. Your server controls what you can see and change. If a folder named `Nextink` already exists, it behaves like any other folder. The app leaves it untouched and never creates one automatically.

- **All files** returns to the root. **Up** opens the parent folder. **Back** takes you to the previous view and restores your place. Swipe left or right, use the page controls or press Left and Right on Classic. For lists over ten pages, select the page number to jump directly to a page.
- **Favourites** lists starred files and folders across your account. Open **Details** to add or remove a favourite when the server supplies that setting. **Recent** shows up to 100 recently changed items from Nextcloud.
- **Refresh** or a downward swipe reloads the listing. Nextink fetches one folder at a time. It keeps up to three batches of metadata in memory for 45 seconds while Files is open. Leaving Files clears that history.
- **Preview** asks Nextcloud for a reduced image. A reader with image decoding shows four shades of gray where available and black and white on other panels. A small compatible picture can also be previewed directly in memory. Previewing never places a copy on the card.
- PDF, Word, spreadsheet, presentation and OpenDocument previews depend on the server’s [preview providers](https://docs.nextcloud.com/server/stable/admin_manual/configuration_files/previews_configuration.html). A provider may return only the first page. **Show QR code** opens the file in Nextcloud on a phone. Sign in there with an account that has access. The link contains no app password and creates no public share.
- Unrecognized files remain visible. Open one to see the reader limitation and its QR code. To create a folder, choose **+ New → New folder** in a writable directory.

Choose **+ New → New text file**. Enter a name for a Markdown file, or use a `.txt` extension for plain text. **Edit page** changes only the displayed part. **+ Text** appends to the end. Select **Save** to upload. A new name must be unused. An existing file must match the server version you opened. If versions differ, **Save as…** keeps both.

Select a supported file and confirm **Save** to copy that version from Nextcloud to the card. The original stays on the server. Nextink uses a short identifier in the card filename to distinguish versions.

| Type | Card folder | Next step |
| --- | --- | --- |
| EPUB, TXT, XTC, XTCH, XTCZ | Pushed Books | Choose **Read** or open the shelf. **Files → Books** finds local copies offline. |
| BMP, PNG, JPG, JPEG, XTG, XTH | Pushed Images | Choose the picture in the reader's sleep settings if supported. |
| TTF | Pushed Fonts | Open font settings to select it. |
| XTApp package | Downloads | Install manually through the reader. Only install packages you trust. |

The firmware determines which formats it can display. Downloads stage in the app folder and need space for the staged data and the final copy. **Public copies stay on the card after sign-out.** They are available outside the PIN and may be accessible to other apps. Removing them is a separate action in the reader's file manager.

## Mail

Set up accounts in [Nextcloud Mail](https://github.com/nextcloud/mail) first. Select the address above the inbox to switch accounts. The reader shows a plain-text version of mail, including readable text extracted from HTML, without loading remote images or attachments. Opening a message leaves the server's read flag alone.

Choose **Reply**, review the sender account, single recipient, subject and text, then **Send** on the last page. Check the address if Reply-To differs from the sender. Use Nextcloud Mail for encrypted mail, multiple recipients or an ambiguous recipient. If delivery is uncertain, check Sent and Outbox before trying again. **+ Task** copies only the subject to a new draft.

## Calendar

**Refresh** checks for changes before fetching events. An unchanged calendar usually needs just one request, shared across all selected calendars. Nextink downloads appointments again for changed calendars and for any server that omits reliable change tags. Refreshing again while the same check is in progress keeps the existing request running. Notifications and widget drawing happen after the events are available.

<p>
  <img src="docs/screens/week.png" width="30%" alt="Week agenda with today's date highlighted">
  <img src="docs/screens/day.png" width="30%" alt="Day agenda showing appointment times, names, places and response status">
  <img src="docs/screens/invitation.png" width="30%" alt="An invitation with organizer, location and a Respond button">
</p>

- **Choose calendars** from the Calendar menu. Select at least one and choose **Apply**. The selection also controls Live Home, widgets and sleep pages. Save the login to keep the selection between sessions.
- **Month**, **Week** and **Day** share the selected date. Dots show busy dates. Select a date or a week row to see the day, then select an appointment to open it. Use the arrows or swipe left and right to change the period. **Today** returns to the current date. Pull down or choose **Refresh** to sync now. The calendar checks automatically about every two minutes while visible. Updates checks about once a minute.
- On a button-only reader, Up and Down move the focus. OK selects. In a month grid the arrows move by one day or a whole week. Use the previous and next controls to turn months. In the time picker, select an hour, then minutes, then confirm. Back returns to the previous view.
- Choose **+ Event** for a personal appointment. Enter a title, select a writable calendar, set the start and end and add a location or notes. A timed appointment starts with a one-hour duration. **All day** uses an inclusive last day. The form shows the reader's current UTC offset.
- Open a personal event to **Edit** or **Delete** it. Deletion requires confirmation. For a recurring event these actions change only the selected occurrence. Existing alarms and unrelated event properties are preserved. If another device changed the event, refresh before editing again. A lost write response is never automatically replayed.
- Select **Invitations** to see unanswered meetings in the selected month. Open an invitation and choose **Respond**, then **Accept**, **Maybe** or **Decline**. Confirm to send the response to the organizer. You can change a response from the meeting. A series invitation applies to the whole series.
- Read-only and subscribed calendars are viewable. Use Nextcloud on a phone or computer to organize meetings, add participants, set alarms, create recurrence rules, change a whole series or edit an unsupported exception. The reader handles replies where Nextcloud manages scheduling and provides a matching attendee address.

## Calendar and task updates outside the app

Enable **Stay signed in**, open **Calendar** and **Tasks** once, then select **Apps → Widgets and sleep**. Choose the displays you want. Live Home and the sleep screen each need a separate confirmation on the reader.

| Display | How to enable it | When it changes |
| --- | --- | --- |
| Live Home | Choose **Set as system home screen** and confirm. | While Home is visible, Nextink checks Nextcloud about every minute. Switch between **Updates**, **Day**, **Week**, **Month** and **Tasks** without opening private details. Tap the panel to open its private view or **Nextink** to open Chats. |
| Sleep screen | Open **Sleep screens**, pick **Tasks** or a calendar view, choose a Wi-Fi interval, preview it and select **Set as sleep screen**. | An independent sleep session can check Nextcloud every **5**, **15** or **60 minutes**. The default is 15. **Off** uses saved data only. |
| Dynamic Desk on X4 Pro | Enable **Show desk widgets**. In the Xteink phone app's Dynamic Desk editor, place **Next event**, **Today**, **This week**, **This month**, **Calendar updates** or **Today's tasks** (2×1 or 2×2). | The firmware advances saved timelines with the clock while Nextink is closed. Calendar, Tasks and Live Home publish fresh data. The tasks tile expires at local midnight. Select **Update previews** to publish manually. Tap a tile to enter its view. |

<p>
  <img src="docs/screens/sleep-updates.png" width="30%" alt="Locked Updates page with a reminder and last sync time">
  <img src="docs/screens/sleep-month.png" width="30%" alt="Locked month grid and reminder">
</p>

See the [Updates widget](docs/screens/widget-updates.png), [Month widget](docs/screens/widget-month.png) and [Live Home in Month view](docs/screens/live-month.png).

**Updates** shows recent calendar reminders, meetings starting soon or underway, invitations and changes to upcoming events, followed by the next appointments. Nextink checks the Nextcloud Notifications API where available. It matches Nextcloud DAV reminders to selected events and leaves notifications unread. Scheduled start times also work without the Notifications app.

**Firmware limits matter.** A desk tile cannot make network requests. Its timeline advances through the events it already knows about. A changed appointment or new invitation needs a new sync. For network updates outside the private app, choose Live Home when awake and the Nextink sleep screen when asleep. Live Home replaces the normal home page until you choose **Clear system home screen**. The full reader and other apps do not run Nextink in the background. A sleep session cannot republish desk tiles.

A sleeping reader checks on timer wakes. Alerts can appear at the next successful check. There is no instant server push or guaranteed alarm delivery. A reading cover can take priority over a sleep page. Timed checks require firmware wake support and a saved Wi-Fi network. Below 20% battery without charging, or after three Wi-Fi connection failures in a sleep period, the firmware can skip network access. A failed refresh keeps the last successful preview and its timestamp. Stale data expires. More checks use more battery.

## Optional app lock

From **Chats → ☰ → App lock** or **Calendar → ☰ → Account and app lock → App lock**, choose **Set PIN or password**. Enter at least six characters twice. The [app lock](docs/screens/locked.png) is off by default. **Lock now** closes the private session. With Nextink selected as the sleep screen and a saved login, **Lock and sleep** also puts the reader to sleep. The power key works normally.

- Opening the app or tapping a desk tile requires the code. Live Home and sleep updates continue independently. After three incorrect entries the reader adds a delay. Changing or disabling the code requires the current code.
- Separate switches for event and task titles outside the app are off by default. Anyone who can see the reader can still see busy dates, times, counts and reminder notices. Enabling titles makes them visible without the app PIN. Events marked private or confidential always show **Busy** outside the app. Private task titles appear as **Private task**. Message text and event notes stay off public previews.
- **Forgot PIN or password?** asks for confirmation before clearing the local login and previews. Sign in again by QR and revoke the previous login in Nextcloud Security. Your server data stays in place.
- This is a local privacy lock. It stores a salted, device-bound verifier. It cannot protect against physical access to the storage card or modified firmware. Use your device's security settings too.

## Talk

<p>
  <img src="docs/screens/chat.png" width="30%" alt="Chat with a link, reactions, read receipts and an audio file">
  <img src="docs/screens/picker.png" width="30%" alt="A heart selected on the first page of reactions">
</p>

| Action | X4 Pro, NEO and X6 | X4 Classic |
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
| Find a new group | **Find groups** on the chat list | Focus **Find groups**, then OK |
| Change settings or sign out | Top-right menu on the chat list | Focus the menu on the chat list, then OK |

The list shows your existing conversations in order of activity. Messages are newest first. Page down to read older ones. From an older page, swipe down or press Left to move back one page. Open groups appear only on servers that advertise discovery. Joining requires confirmation. Private groups still need an invitation.

## Reading and reacting

- **Reactions** appear under the message. A black tile means you reacted with that emoji. An outlined tile shows a reaction from others. Each count includes everyone who chose that emoji. With message previews enabled, the chat list can also show counts for the latest message.
- **React** lets you choose from 32 common emoji on two pages when Talk allows reactions. Existing reactions can add more choices. Select a black tile in the picker to remove yours. You return to the chat immediately. **Saving…** or **Checking…** appears beside your choice until Talk confirms. **Unconfirmed** means the reader could not verify the result. Refresh before trying again.
- **Links** open a [QR code](docs/screens/qr.png) on the reader. Check the address on your phone before opening it. Some private file links require a Nextcloud login on the phone. Nextink handles HTTP and HTTPS URLs and adds HTTPS to addresses starting with `www.`. It can offer up to 32 codes per message for URLs of up to 1,024 bytes each.
- **Attachments** show a label such as `[Audio]`, `[Video]`, `[Image]` or `[File]`, plus the filename and a link when Talk provides one. Calls, recording, playback, uploads and media downloads are outside this text client.
- **Unread** marks incoming text ahead of your last read position. Nextink tells Talk when the newest message is visible. Messages arriving behind a QR code or reaction picker wait until you bring them into view. Selecting the unread notice opens the list at an unread chat and leaves it unread until you open it.
- **Sent** shows one tick on outgoing messages. **Read** shows two when Talk shares read status and the conversation's shared read marker reaches that message. Privacy settings may hide read status. In groups, one participant reading may not advance the shared marker.

## Staying connected

Configure a Wi-Fi network on the reader. With **Stay signed in** enabled, opening Nextink asks the firmware to reconnect and returns to Chats or Calendar. If you set a PIN, unlock the private app first. The first real request wakes the saved network. Nextink asks the firmware to keep Wi-Fi on for the full active session, including Live Home. This uses more battery. A sleep screen wakes separately for its scheduled checks. If the connection stalls, the Chats screen shows whether Wi-Fi is connected and retries automatically. You can choose **Try again**, open **Wi-Fi settings** where supported, or exit. Without a saved account, the first request starts when you ask for a sign-in code.

While using Talk, Nextink usually checks an open chat every three seconds and the chat list every six seconds. While you read a chat, it also checks for unread messages in other conversations about every twelve seconds. Allow for network time. After two minutes without input the intervals double. Nextink periodically reloads the latest messages to catch missed reactions and edits. If a connection drops, the app keeps the current messages visible and retries with increasing delays. Chat polling stops when the app closes or the reader locks.

## Fast reopening and offline access

With **Stay signed in**, Nextink can display the last saved data while Wi-Fi connects. It checks the current server permissions and collection tags on refresh. A saved time shows when the data was last checked.

| Data | Reader cache |
| --- | --- |
| Calendar | The current month with boundary weeks stays pinned. Other months use a temporary window. A new month or UTC offset requires a fresh window. |
| Tasks | Up to 192 open tasks from 32 lists. The reader recalculates Today from local dates. A partial sync is never saved as a complete list. |
| Talk | With previews on, up to 20 recent rooms and 6 message excerpts per chat for the last 4 conversations, for up to 24 hours. Password-protected and expiring messages are excluded. Saved messages cannot trigger read receipts, replies, links or reactions until live history returns. |

**Account → Clear cache** removes the local snapshots, including widget previews, while retaining the login and copied files. When the reader is online, opening each section repopulates its cache. Turn off **Show message previews** to clear the Talk cache and prevent further chat caching.

## Privacy and sign-out

- Both sign-in and message QR codes are generated locally. Nextink never opens a message link or sends it to a QR service. Your primary password and second factor stay in your browser. Login links and polling tokens are never saved. Nextink refuses redirects and checks that approval, polling and authenticated requests belong to the entered HTTPS installation.
- Nextcloud issues a revocable app password. **The login can grant wider access than the features you use in Nextink.** Use the app lock on personal readers and avoid saving the login on shared devices.
- By default, credentials live in memory for one session. With **Stay signed in** enabled, Nextink stores the login in app-private card storage. It uses the firmware's AES-GCM with a fresh nonce and a key derived from the reader's app-specific device identifier. This binds the file to that app and reader. The identifier is not a hardware secret. Do not rely on this setting against physical access, another copy of the same app identity, or a compromised reader.
- The app binds its encrypted month, tasks, chat and connection caches to the reader and saved account. Discovery can be reused for up to six hours. Separate previews hold display times, counts, change information and permitted titles. The firmware's widget snapshots contain the visible preview data.
- Mail bodies, fetched notes, edited text, pending read markers and up to eight chat drafts stay in memory. The reader's clipping inbox and manually saved files are separate. Turning off **Stay signed in** clears the saved login and caches, including previews and desk snapshots.
- **Sign out** removes the saved login and drafts and asks Nextcloud to revoke the app password. Locking or exiting an unsaved session does not revoke it on the server. If offline, or if a reader is lost, remove the Nextink device or its original NextChat entry under **Nextcloud → Personal settings → Security → Devices & sessions**. Check there for previous session-only logins as well.

## Compatibility and limits

Install compatible firmware before testing. The reader needs a valid clock and a trusted TLS certificate. Network policies, client restrictions, custom redirect rules and unsupported certificates can prevent sign-in.

The server must expose [Login Flow v2](https://docs.nextcloud.com/server/stable/developer_manual/client_apis/LoginFlow/index.html#login-flow-v2). Calendar uses [CalDAV](https://www.rfc-editor.org/rfc/rfc4791) at the installation’s `remote.php/dav/`. For chat, enable the Talk capabilities [`conversation-v4` and `chat-v2`](https://github.com/nextcloud/spreed/blob/stable35/docs/capabilities.md). The API is named `spreed`. See the official [conversation](https://github.com/nextcloud/spreed/blob/stable35/docs/conversation.md), [chat](https://github.com/nextcloud/spreed/blob/stable35/docs/chat.md) and [participant](https://github.com/nextcloud/spreed/blob/stable35/docs/participant.md) references.

- Tasks uses CalDAV VTODO. The [Notes app](https://github.com/nextcloud/notes) must support the v1 API. Mail needs the OCS account, mailbox and message APIs, tested with Mail 5.9.3. No IMAP or SMTP credentials are entered on the reader. Files uses WebDAV under the authenticated user ID.
- Files uses Nextcloud’s WebDAV pagination in batches of 50 entries with five visible rows. Sorting is local to each batch. Servers without pagination may exceed the response limit even after the compact listing retry. Very long paths are subject to the reader’s 1,024-byte URL limit. Oversized or unsafe paths can result in a partial listing.
- UTF-8 Markdown and plain text can be read up to 128 KiB and edited up to 64 KiB. Notes allow up to 24 KiB of editable content. Files over 8 MiB need HTTP byte ranges and a strong ETag, with a 128 MiB maximum. Mail lists at most 120 messages per inbox. A message or note that exceeds response limits may need to be opened in Nextcloud.
- Calendar displays timed events using the reader's current UTC offset. Nextcloud expands recurring events. All-day dates stay fixed. Check times across daylight-saving transitions and after travel. The reader does not have a database of future local time-zone rules.
- The reader can list up to 32 calendars and handle up to 320 expanded events per calendar window, subject to memory and size limits. Oversized reports split into smaller ranges. Select fewer calendars if you see partial results. The external preview keeps up to 96 events around the current week with summary counts for the month. Very busy schedules show a limited view. Desk timelines expire when their available data runs out.
- The host accepts one request at a time and keeps at most 128 KiB per HTTP response. Nextink requests gzip, retries large lists without previews where supported, and shrinks oversized history pages. Servers that still exceed the response or memory limits, and accounts with over 400 rooms, can exceed reader capacity.
- The keyboard allows up to 512 characters on Pro or 256 UTF-8 bytes on Classic, subject to server limits. Firmware font coverage varies. The current text engine does not support right-to-left layout.
- Mentions expand to plain text. Built-in monochrome symbols distinguish direct chats, groups, public rooms and notes. Nextink uses these in place of downloading profile pictures.
- The app bundles 1,379 monochrome emoji glyphs. Skin tones and many combined sequences use one base symbol. Country flags appear as letter codes. Some newer emoji use a text fallback.
- When delivery is uncertain, Nextink keeps the draft and checks incoming messages for a matching reference where available. It never resends automatically.

## Artwork

<p align="center">
  <a href="docs/store/icon.png"><img src="docs/store/icon.png" width="192" alt="Nextink icon with three linked white octagons on blue"></a>
</p>
<p align="center">
  <a href="docs/cloud.svg">Vector icon</a> ·
  <a href="docs/store/icon.png">512 × 512 icon</a> ·
  <a href="docs/store/cover.png">1200 × 675 banner</a> ·
  <a href="docs/store/cover.svg">Editable banner</a> ·
  <a href="assets/cloud.png">Reader icon</a> ·
  <a href="assets/wordmark.png">Sign-in logo</a>
</p>

The [SVG source](docs/cloud.svg) defines three hollow octagons joined by short bars. The launcher, sign-in screen, chat headers and Live Home all use this mark. To rebuild the PNGs and reader icons, install Inkscape, Noto Sans and ImageMagick and run `python tools/brand.py`.

## Build and test

Open the folder containing `manifest.json` in [InkApp Studio](https://inkapp.xteink.com/studio). If you use the [Studio MCP](https://github.com/linchuanXu/xtapp-studio-mcp-intl), set `XTAPP_STUDIO_CONTROL_URL=https://inkapp.xteink.com` in the plugin environment and use this checkout as the project directory. Open your session on that same domain, select the reader profile and run the preview. Keep the session URL and your local project binding private.

Studio packages `index.lua`, `lock.lua`, `lib/`, `widgets/`, `lang/`, the monochrome images in `assets/` and the localized guides and font license in `data/`. The screenshots and store artwork in `docs/` stay out of the reader package.

The bitmap sheets and Lua glyph index are checked in. To regenerate them, install Pillow with FreeType and fontTools, download the [monochrome variable Noto Emoji font](https://github.com/google/fonts/tree/main/ofl/notoemoji), and run `python tools/build_icons.py /path/to/NotoEmoji.ttf`. The script checks the font version by SHA-256.

The tests use an isolated Lua 5.5 interpreter with deterministic reader callbacks and synthetic data. Run from this directory with Python 3.11 or later.

```sh
python -m venv .venv
.venv/bin/python -m pip install -r tests/requirements.in
.venv/bin/python -m unittest discover -s tests -v
```

See [verification notes](docs/verification.md) for the end-to-end checks and physical reader test plan.

## License

Nextink source and original artwork use the [Apache License 2.0](LICENSE). The emoji glyphs are derived from Noto Emoji, copyright 2013 Google LLC, under the [SIL Open Font License 1.1](data/NotoEmoji-OFL.txt).
