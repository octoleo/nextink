# Verifying Nextink

## Automated tests

Run the commands in the [README](../README.md). The test harness loads the production Lua modules with Lupa and supplies host callbacks for HTTPS, timers, input, storage and typography. It has no network connection to a Nextcloud account. The host fixture has a non-Lua extension so Studio does not package it.

The suite covers login origin checks, custom installation paths, approval and expiration, saved sessions, damaged or moved card data, revocation, unsupported servers, group discovery, read-only rooms, text rendering, long IDs, paging, dropped connections and Classic controls. The font approximation is for pagination assertions. Use Studio or a reader for actual typography.

## Version 0.6.0

The file browser tests exercise the production controllers, request builders, display lists and input handlers. The tests include all 11 locales and four reader profiles. They cover path validation, cross-account responses, conditional writes, star updates, Recent, cache eviction, page jumps, compact listings, QR links and cancellation. The host adapter keeps large card files outside the 2 MiB script heap. An image stub checks decoder arguments and release of runtime images.

A separate integration run used an isolated Nextcloud 32.0.15 instance over HTTPS. It used real server responses and a simulated reader with a 2 MiB Lua limit. The following checks passed.

- Touch and Classic button navigation both opened the account root, browsed nested folders, added and removed a favourite, read Recent, created a folder and edited Markdown. Paths included Unicode, spaces, an ampersand and a number sign.
- A second account opened a read-only share without getting creation or edit controls. A concurrent change returned HTTP 412 and **Save as…** preserved both drafts.
- Listings of 124 and 850 files paged forward without duplicates and back to the start. With the 850-file folder open, jumping from page 1 to 170 required one more request. Returning to the cached first page required none.
- The default server provided a PNG and an OpenDocument spreadsheet preview. An unavailable PDF preview left the browser link accessible. With PDF and Office providers enabled on the disposable server, a PDF, DOCX, XLSX and PPTX each returned a decodable PNG. The host adapter verified the image bytes and dimensions. Physical contrast and refresh speed still need a reader check.
- An EPUB reached the simulated shelf. A 9,600,000-byte text file matched the original after three byte ranges. Cancelling after one range left no staged file or partial book. The offline book list showed the completed copy.

### Reader checks

1. Install over the existing app and verify **0.6.0** on **Account**. Confirm a remembered login survives. Browse the root, a shared folder and an existing folder named `Nextink` if present.
2. Use the keys on Classic and touch on Pro. Check page jumps, Back, Up and Refresh. Compare Favourites and Recent with Nextcloud in a browser.
3. Preview a photograph and a PDF. Check the QR code on a phone. Verify the phone must have access, and opening a preview leaves the card unchanged.
4. Save one book and one picture, then verify the original stays on Nextcloud and the copy appears in the intended reader folder. Check offline reading, sleep image selection and transfer cancellation.

## Version 0.5.0

The localization tests run the production Lua with 11 reader languages at all four target profiles. They compare the version on sign-in and Account against the package manifest. They check QR sign-in, touch and direction-key navigation, the Apps menu, Notes, task entry, the date picker and untranslated user content. Calendar tests check localized actions, desktop timelines and a private event appearing as a translated busy slot on the sleep screen. Separate checks enforce the 32 KiB language file limit, equal key sets and placeholders, input and reader action byte limits, language fallback, plural forms and date labels.

Studio runs on the X4 Pro, X4 Classic, NEO and X6 profiles used the same API 2.40 package. The Classic check used Down to move focus, and the three touch checks opened the domain editor. The NEO check exposed an example that touched the input field with the keyboard open. The hint now uses the space remaining above the field. A regression test covers the shorter keyboard layout in every language.

To add a language, copy `lang/en.tsv` and `data/guide.en.json`, use the matching XTApp locale tag and translate the values. Preserve placeholders in the TSV. Longer guidance is loaded on demand without interpolation. Declare the guide in `manifest.json`, add app, reader action and widget names, then update `tests/test_localization.py`. Keep server paths, protocols, user titles and folder names unchanged.

For a device check, set the reader language before opening Nextink. Verify the sign-in screen or your remembered account, check the four Calendar actions, switch between apps and create a task with a due date. Refresh previews and check a widget where available. On X4 Classic, repeat with the keys. On X6, use touch and Back only. Check keyboard support and font coverage separately from the interface translations.

## Version 0.4.2

The 173 automated tests include complete task creation, date selection, completion and undo using only direction, OK and Back keys. They check conditional updates, unauthorized access, calendar filters, large reports, widget privacy, midnight expiration, offline restarts, account cleanup and chat history that cannot mark messages read. They also cover reading clips, multi-page Unicode edits, metadata paging, mail account switching, reply confirmation, range errors and native storage destinations.

For the integration checks the production Lua modules ran against a disposable Nextcloud 32.0.15 installation over local HTTPS. A host adapter implemented the reader callbacks with a 2 MiB Lua heap. The accounts, IMAP folders and SMTP destination were confined to the test environment.

| Check | Result |
| --- | --- |
| Tasks 0.18.1 | Created a VTODO, checked it off, checked the server's completed status, restored its original resource with Undo and confirmed it was open again. |
| Home, widget and sleep | A second client changed a task. Live Home and its desk snapshot picked up the change. A further change appeared in a network-enabled sleep session and remained available on an offline wake. The sleep session left the desk snapshot alone. |
| Calendar and task caches | Both displayed saved entries on a cold offline restart with a remembered login. The current month survived a visit to a different month. Turning off the saved login removed the cached data. |
| Notes 5.0.2 | Read existing notes, searched by title, created and edited a categorized note, and saved a copy after a second client changed the original. The other client's edit remained intact. |
| Mail 5.9.3 | Listed two accounts. A failed IMAP connection on one account did not block the other inbox. Read plain and HTML mail there. A text reply reached an isolated mail sink with one recipient and the original message reference. |
| Nextcloud Files | Opened a folder by name, created subfolders, edited Markdown and saved a TXT copy following an edit conflict. A sample EPUB reached the simulated shelf intact and remained readable offline. |
| Large transfer | A 9,500,022-byte file matched the original after three range responses. Cancelling after the first range and a simulated timeout on the second left neither a public copy nor a staged file. |
| XTApp Studio | The release started on X4 Pro and X4 Classic without diagnostics. The app declared six desktop widgets, including the 2×1 and 2×2 task layouts. Studio showed the unpopulated widgets without a signed-in account. |

### Reader checks for this version

1. Update over the previous install. Check the new octagons in the launcher and sign-in view. Verify a remembered account still opens. On Classic, reach every Apps tile with the keys.
2. Add a task, finish it, undo and refresh from a second client. Compare Today with All open. Check that a private title never appears on the desktop, Live Home or sleep screen.
3. Leave Live Home visible while changing a task from another device. Then test a timer wake with the Tasks sleep page selected. Check actual Wi-Fi latency and battery use on each model.
4. Use a small EPUB, image and trusted package from the Nextink folder. Check the physical shelf, image picker and Downloads. A file copy does not confirm that a specific firmware can decode or install that file.
5. Reopen Calendar offline, then reconnect. Confirm fresh data replaces the cached month. Check that clearing the cache and signing out leave intentionally copied files intact.

## Version 0.3.2

The Lua test harness limits the interpreter to a 2 MiB script heap. It simulates Wi-Fi going offline and coming back, missing network callbacks, a busy HTTP slot, rate limits, navigation mid-request and repeated taps. A large-calendar test processes 292 events in four slices on three consecutive refreshes. Cancelled parses cannot replace the next month. The tests also check masking, reminder delivery after an event update, storage cleanup, and saved data from a different login, time zone or calendar selection.

### Refresh measurements

The comparison used the production Lua client from commit 48ed00d and the revised client, a local HTTPS adapter, Nextcloud 32.0.15 and the same four enabled calendars. Each version started with a fresh calendar session and a saved test login. Five rounds each included a manual refresh with no change and a manual refresh after an edit on a second client. Times below are medians from the start of the first HTTP exchange until the client had the events available for display. The adapter used a new TLS connection per exchange. These times exclude physical Wi-Fi association, panel latency and subsequent optional work.

| Calendar refresh | Previous requests | New requests | Previous median | New median |
| --- | ---: | ---: | ---: | ---: |
| No changes | 8 | 1 | 2.68 s | 0.36 s |
| One changed calendar | 8 | 2 | 2.62 s | 0.76 s |

The first sync still discovers the account, lists the calendars and fetches the selected month. A saved route avoids the first two requests on a later launch. Full private event data is downloaded after reopening. On the same date, when all four calendars supplied usable change tags, an unchanged Live Home or sleep check made two requests including notifications. Changing a single calendar required three. Missing change tags, an incomplete preview, changed privacy settings, or a new date can require a full download.

The integration checks also created, edited and deleted a disposable appointment. Separate remote edits reached the calendar, then Live Home with its desk widgets, then a network-enabled sleep session. A later offline sleep session kept the latest data. The sleep script never published desk widgets. Home published the new widget on its next start.

### Device checks

1. Update the existing installation on a reader with a saved network. Reopen the app and leave Calendar visible past the old 90-second idle interval. Select Refresh or pull down. Try a second press while a request is running.
2. Edit one appointment on a phone. Refresh on the reader and check the day, event title and time. Interrupt Wi-Fi, return it to range, and watch for recovery without signing in again.
3. Choose Live Home and check an edit on the next minute tick. Then test the sleep page with a short interval while charged. Restore the preferred interval after testing. Check that the PIN still gates private details and that private events stay masked.

## Version 0.3.0

The 104 automated tests exercise Talk, Calendar, app entry and public displays. The new checks include calendar discovery, installation paths, cross-origin rejection, role-specific actions, invitation filtering by month, calendar selection, time zones, all-day boundaries, oversized reports, conflicting edits and lost write confirmations. They also cover the masked PIN workflow, cooldown, local reset, sign-out cleanup, timeline sizes, offline wake behavior, changing privacy settings and independent home and sleep sessions.

The integration checks used disposable accounts on an isolated HTTPS installation of Nextcloud 32.0.15 with Calendar 6.6.8 and Talk 22.0.9. A host adapter supplied test credentials at the Login Flow callback and sent the Lua client's subsequent requests to Nextcloud. No personal account or physical reader was used.

- Calendar discovery found writable and read-only collections. A month query returned all-day dates and expanded recurring events from Europe/Berlin and America/New_York.
- The form created timed and all-day appointments. An edit appeared in a separate GET. A conflicting edit made on another client kept its value after the reader attempted to save an older copy. A fresh read and confirmed deletion removed only the intended resource. Conditional writes and deletes with stale ETags returned 412.
- Editing and removing individual instances of weekly events left the other occurrences intact. This covered UTC events, New York local time and all-day dates.
- The second account sent a meeting invitation. Its organizer copy showed ACCEPTED, TENTATIVE and DECLINED following each confirmed reply.
- A new event, a remote edit and a change to private visibility reached the Lua sleep script after the interactive session ended. A wake with networking disabled used saved data. A real Nextcloud DAV reminder appeared under its event name with titles enabled, and as Busy with titles hidden. Reading it left the server notification in place.
- On unchanged collection tags, the sleep session still checked reminders and skipped downloading the event bodies. Live Home fetched a remote edit while the app was locked. Entering Chats still required the code.
- A separate 2 MiB Lua heap test loaded 292 synthetic appointments across four report slices on three consecutive refreshes. Real capacities depend on event size, the firmware and available memory.
- XTApp Studio rendered all five native widgets on the X4 Pro profile. The touch and key checks used fictional examples, including selecting a day and a meeting and using the Classic time picker. The sleep previews exercise the production drawing code. The release entry contains no preview fixtures.

### Checks on a reader

1. Update over a saved NextChat installation. Open Nextink and check the saved login. Open Calendar and compare Month, Week and Day against Nextcloud in a browser. Hide a calendar and check that it also disappears from the other displays.
2. Enable a lock. On a personal reader, opt into Live Home and the Updates sleep page. Return to Home, change an event on a second device and check the next sync. Try each panel, then select a private detail and check for the PIN.
3. Set the sleep interval to five minutes, keep the reader charged and in Wi-Fi range, and sleep it. Set a reminder and edit an event from the second client. Check the next timer wake and the sync time. Repeat with Wi-Fi off, then reconnect. Allow for the firmware's battery, wake timer and reading cover rules.
4. Check that private appointments still show Busy with public titles enabled. Turn titles off and confirm the same behavior for ordinary appointments. Check that entering a desk tile requires the PIN. Compare a scheduled transition on Dynamic Desk with a new server event, which requires a fresh publication.
5. Restore the previous home page and sleep screen and check the original settings. Measure overnight battery use before choosing a frequent check interval.

## Version 0.2.1

The 69 automated tests include repeated network failures with a connected radio, missing HTTP callbacks, expired logins, a delayed capabilities check, unread changes in other rooms and both refresh shortcuts. They also check reaction counts on short and multi-page messages, lost confirmations and peer reactions. Timers and failures are simulated.

The release checks used two disposable accounts on an isolated HTTPS server running Nextcloud 32.0.15 and Talk 22.0.9. A test adapter ran the production Lua client and supplied the reader callbacks.

- After an offline start with a saved login, the reader recovered and displayed chats before it refreshed optional capabilities. The sender saw the reader's read marker advance.
- The test dropped the response to adding a heart and the next reaction lookup. Reading the original message confirmed the heart. The other user's thumbs-up appeared alongside it and survived removal of the heart. The peer's reaction to a message sent from the reader appeared on that message too.
- A message in a separate group raised the notice in an open direct chat. Selecting the notice opened the list. The group stayed unread until the reader opened it. A downward swipe fetched another message, and Left refreshed the list.
- The Studio previews used fictional data on X4 Pro and X4 Classic. The button-only check opened a conversation, refreshed it, paged through the picker and selected a reaction. The message showed the pending choice and then both users' confirmed reactions. The production entry was restored and compared with Studio before packaging.

These checks cover the client behavior. They do not establish why a particular physical reader lost its connection. A successful Studio push confirms a download was queued. Verify installation and radio behavior on the reader itself.

## Version 0.2.0

The new tests exercise Wi-Fi recovery on startup and while reading, dropped HTTP responses, server rate limits, pending read markers across navigation, read privacy, other devices reading ahead, message expiry, reaction permissions, changing reaction counts, URL handling, media labels and long runs of emoji. The read and send tests keep the message cursor separate from local echoes so sending cannot skip an incoming reply.

The release checks used an isolated HTTPS installation of Nextcloud 32.0.15 with Talk 22.0.9. Two disposable accounts exercised the production Lua request and response handlers. The test adapter supplied authenticated test credentials for these checks. It reset HTTP cookies between requests. Network errors were injected at the reader boundary.

- A new peer message appeared in an open conversation and on the conversation list. After a simulated transport failure on the first history request, the chat recovered automatically.
- With the first read request interrupted, the next eligible poll supplied the visible cursor. The sender's common read marker advanced and the reader's unread count cleared. The explicit read request also succeeded. Leaving a chat immediately after viewing a message retained its marker on the list.
- The server received a thumbs-up with its response deliberately dropped. A follow-up GET found one reaction. A heart added by the other account appeared on the original message. Removing the thumbs-up preserved the heart.
- The peer shared an Ogg audio file and an MP4 video through Talk. The reader rendered both media labels and preserved both original file URLs for phone access.
- The X4 Pro preview showed synthetic chats, both reaction pages and a link QR code. An independent decoder read the full example address and query string from the Studio screenshot. The release entry was restored before packaging. The production entry started on both X4 Pro and Classic preview profiles.

## Repeating the live checks

A development test used Nextcloud 32.0.15 and Talk 22.0.9 with two disposable accounts on a local HTTPS server. A test adapter passed the Lua client's requests to the server and delivered HTTP responses to the same callbacks used by the app.

The exchange passed with both a root installation and an installation under `/nextcloud` on a custom port. The test browser was mobile-sized. The login link was encoded and decoded by software. These steps verify the protocol independently of the reader's camera-to-screen readability, firmware TLS implementation and physical keyboard.

To repeat the test, use disposable accounts on a server you control.

1. Sign in to Talk as a second test user. Start a direct conversation, invite the reader account to a group and create a different group open to regular users. Put more than ten messages in one conversation.
2. On the reader, enter the HTTPS server address, select **Stay signed in** and request a QR code. Verify the server receives an unauthenticated Login Flow v2 request. A pending poll normally returns HTTP 404.
3. Scan the code with a phone, check the host and client name, then approve. A successful poll returns HTTP 200 once. Confirm that the app shows the existing conversations, with unread counts.
4. Close and reopen the app. It should load chats without asking for another code. Check that a read-only conversation has no composer.
5. Read an older page. Post from the second test account. Check that the page remains in place until you select the new-message count. Continue through at least one additional history request, then return to the latest messages.
6. Send a message containing accents, spaces, `+` and `&` in both a direct and a group conversation. Check the text on the second account, send a reply and look for exactly one copy of each message on the reader. An idle poll can return HTTP 304.
7. Select **Find groups**, confirm membership and verify that the new group appears on the main list.
8. With read-status sharing enabled on both accounts, open a new message. Confirm that the reader's unread count clears on another client and the sender sees the read status. Repeat while quickly returning to the list. Open an older page or a QR code and verify that newer, hidden messages stay unread.
9. Select **React**, add a thumbs-up, and check the peer account. Have the peer add a heart. Open the counts and select your black thumbs-up tile to remove only that reaction. Verify a conversation without reaction permission has no **React** action.
10. Send a link with a query string, a file and a voice message. Scan the link code, check the destination and return to the same message. Check the media labels and any attached links.
11. Sign out. Check that the reader's login disappears from the Nextcloud security page and a request using the revoked app password fails with HTTP 401. Do not put login responses or passwords into test output.

## Reader checks before wider distribution

- Scan the code in both light and dark modes, including from a dimly lit screen. It must remain black on white.
- Try a wrong hostname and a server with an untrusted certificate. Check the error and recover without restarting.
- Test the X4 Pro keyboard and all actions using X4 Classic Up, Down, OK and Back. Swipe down or press Left on the newest page and verify a refresh. On an older page, the same gesture or button should return one page without opening a row.
- In a direct chat, send a message to a separate group from a second account. Check the unread notice and select it. The list should show the group as unread until opened.
- With a saved login and known Wi-Fi network, start with Wi-Fi off. Verify that launching the app reconnects. Interrupt Wi-Fi with both the list and the conversation visible in turn, then restore it. Both should recover without manual refresh.
- Interrupt Wi-Fi around a send. Verify that the draft remains available and delivery is checked before a retry.
- Leave the app idle. Check power use and message arrival time. Lock the device, verify that Talk polling ends and confirm the chosen sign-in behavior on return.
- Check a large account. If a compact conversation list still exceeds reader limits the app must report it, never parse truncated data.
