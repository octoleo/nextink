"""Full Files browser, Nextcloud reports and bounded runtime previews."""
import gzip
import unittest
from urllib.parse import parse_qs, quote, urlsplit

from test_calendar import row, xml
from test_client import BASE
from test_files import ROOT, entry, listed, start
from test_localization import LANGUAGES, PROFILES, signed_in
from test_startup import hits, labels
from test_tasks import buttons


def resource(name, parent=ROOT, uid="124", permissions=None, star=0, size=123, mime=None):
    folder = name.endswith("/") or not name
    kind = "<d:collection/>" if folder else ""
    rights = permissions if permissions is not None else ("RGDNVCK" if folder else "RGDNVW")
    fields = (f"<d:resourcetype>{kind}</d:resourcetype><oc:permissions>{rights}</oc:permissions>"
              f"<oc:favorite>{star}</oc:favorite><d:getetag>&quot;v2&quot;</d:getetag>")
    if not folder:
        fields += f"<d:getcontentlength>{size}</d:getcontentlength>"
    if uid:
        fields += f"<oc:fileid>{uid}</oc:fileid>"
    if mime:
        fields += f"<d:getcontenttype>{mime}</d:getcontenttype>"
    return row(parent + quote(name), fields)


def picture_host(r, gray=4):
    r.g.host.screen.gray_still = gray
    r.lua.execute(b"""
       host.capabilities={image_decode=true}
       host.image={decode=function(_,raw,o)
           assert(raw=="bitmap")
           decodeOpts=o
           if rejectImage then return nil,rejectImage end
           assert(not liveBitmap)
           liveBitmap=true
           return {width=o.max_w,height=o.max_h,release=function()
               assert(liveBitmap)
               liveBitmap=nil
           end}
       end}
    """)


def external_card(r):
    """Keep large card contents outside the Lua heap, as firmware does."""
    staged, books = {}, {}

    def folder(bucket):
        result = r.table({})
        result.exists = lambda _, name: name in bucket
        result.size = lambda _, name: len(bucket[name]) if name in bucket else None
        result.list = lambda _: r.table([dict(name=k, size=len(v)) for k, v in bucket.items()])

        def read(_, name, start, length):
            assert 0 < length <= 65536
            return bytes(bucket[name][start:start+length])

        def write(_, name, data):
            assert name not in bucket and len(data) <= 65536
            bucket[name] = bytearray(data)
            return True

        def append(_, name, data):
            assert name in bucket and len(data) <= 65536
            bucket[name].extend(data)
            return True

        def remove(_, name):
            bucket.pop(name, None)
            return True

        result.read, result.write, result.append, result.remove = read, write, append, remove
        return result

    private, public = folder(staged), folder(books)
    private.folder = lambda _, name: public if name == b"Pushed Books" else None
    r.g.host.files = private
    return staged, books


class CardTransfers(unittest.TestCase):
    def test_range_download_keeps_large_response_bodies_off_heap(self):
        content = b"One line of test text.\n" * 400000
        r = listed(resource("Notes.txt", size=len(content)))
        staged, books = external_card(r)
        r.tap("row1")
        r.tap("download")
        block = 4 * 1024 * 1024
        for start in range(0, len(content), block):
            stop = min(len(content), start + block)
            self.assertEqual(r.req.headers.Range, f"bytes={start}-{stop-1}".encode())
            self.assertEqual(r.req.headers[b"If-Match"], b'"v2"')
            self.assertFalse(books)
            staged[r.req.save.name] = content[start:stop]
            headers = {"content-range": f"bytes {start}-{stop-1}/{len(content)}"}
            r.g.complete(r.table(dict(ok=True, status=206, bytes=stop-start, saved=True,
                                      body="", headers=headers)))
        r.advance(150)
        self.assertEqual(list(books.values()), [content])
        self.assertFalse(staged)
        self.assertIsNone(r.g.host.state.transfer)
        r.key("back")
        r.tap("offline")
        self.assertIn("Notes.txt", labels(r))


class Navigation(unittest.TestCase):
    def test_back_and_up_restore_page_focus_with_ttl_and_explicit_refresh(self):
        r = listed(*(entry(f"Folder {i}/") for i in range(8)), classic=True)
        r.key("right")
        buttons(r, "row2")
        self.assertTrue(r.req.url.endswith(b"/Folder%206/"))
        r.complete(207, raw=xml(resource("A.md", ROOT + "Folder%206/")))
        self.assertIn("/Folder 6/", labels(r))
        buttons(r, "up")
        self.assertFalse(r.req)
        self.assertEqual((r.app.panel.index, r.app.focus), (2, b"row2"))
        buttons(r, "row2")
        self.assertIsNone(r.req)
        buttons(r, "refresh")
        self.assertTrue(r.req.url.endswith(b"/Folder%206/"))
        r.complete(207, raw=xml())
        r.key("back")
        self.assertTrue(r.req.url.endswith(b"/lea/"))
        r.complete(207, raw=xml(entry("Other/")))
        buttons(r, "row1")
        r.complete(207, raw=xml())
        r.advance(46000)
        r.key("back")
        self.assertEqual(r.op, "davFiles")

    def test_deep_paths_unicode_and_percent_encoding(self):
        r = listed(resource("旅 & #1/"))
        r.tap("row1")
        prefix = ROOT + quote("旅 & #1/")
        self.assertEqual(urlsplit(r.req.url.decode()).path, prefix)
        r.complete(207, raw=xml(resource("A? B+20% #3.md", prefix)))
        r.tap("row1")
        url = urlsplit(r.req.url.decode())
        self.assertEqual(url.path, prefix + "A%3F%20B%2B20%25%20%233.md")
        self.assertFalse(url.query or url.fragment)
        r.key("back")
        self.assertIsNone(r.req)
        self.assertIn("A? B+20% #3.md", labels(r))
        r.tap("root")
        self.assertIn("旅 & #1", labels(r))

    def test_root_and_ancestor_guards_cover_every_operation(self):
        r = start()
        dav = r.lua.eval(b'(require("lib.file_dav"))')
        root = ROOT[3:]
        for path in ["/remote.php/dav/files/other/book.txt", root + "../book.txt",
                     root + "%252e%252e/book.txt", root + "a%2f..%2fsecret.txt",
                     root + "a%5C..%5Cprivate.md", root + "a%00.txt", root + "a.txt?url=evil",
                     "https://evil.invalid" + root + "book.txt", root + "x" * 1000 + ".md"]:
            for op in ["davFiles", "davFolder", "davFileRead", "davFileSave", "davFileStar",
                       "davFilePreview", "davDownload"]:
                args = r.table(dict(root=root, path=path, w=400, h=500, star=True, create=True,
                                    body="abc", download="nextink-01234-1.part"))
                self.assertIsNone(dav.request(r.app.account, op.encode(), args, b"unit"), (path, op))
        for uid in ["", "..", "lea/admin", "lea?evil/..", r"bad\name", "%2f", "a\x00b"]:
            self.assertIsNone(dav.root(uid.encode()))
        for op in ["davFolder", "davFileSave", "davFileStar"]:
            args = r.table(dict(root=root, path=root, create=True, body="abc", star=True))
            self.assertIsNone(dav.request(r.app.account, op.encode(), args, b"unit"))

    def test_read_only_mount_and_readonly_editor(self):
        r = listed(resource("Guests/", permissions="SGM"))
        r.tap("row1")
        p = ROOT + "Guests/"
        r.complete(207, raw=xml(resource("", p, permissions="SGM"),
                                resource("Readme.md", p, permissions="SG"),
                                resource("Private.txt", p, permissions="S")))
        self.assertNotIn("new", hits(r))
        r.tap("row1")
        self.assertNotIn("download", hits(r))
        self.assertNotIn("readText", hits(r))
        self.assertIsNone(r.req)
        r.key("back")
        r.tap("row2")
        r.complete(200, raw=b"Read-only text", headers={"etag": '"new"'})
        self.assertTrue(r.app.panel.readOnly)
        self.assertNotIn("editText", hits(r))
        self.assertNotIn("addText", hits(r))
        r.tap("fileInfo")
        self.assertIn("fileQR", hits(r))

    def test_all_extensions_and_no_extension_still_present(self):
        r = listed(*(entry(f) for f in ["Archive.tar.gz", "Film.mp4", "README", ".config", "未知.xyz"]))
        self.assertEqual(len(r.app.frame.entries), 5)
        for i in range(1, 6):
            r.tap(f"row{i}")
            self.assertIsNone(r.req)
            self.assertIn("This reader can’t open this file type.", labels(r))
            self.assertIn("fileQR", hits(r))
            self.assertFalse(set(hits(r)) & {"download", "readText", "preview"})
            r.key("back")

    def test_no_cloud_names_retained_on_exit(self):
        r = listed(entry("private-file.jpg"))
        r.tap("row1")
        r.tap("fileQR")
        self.assertTrue(r.g.qrValue)
        r.g.leave()
        self.assertFalse(r.g.qrValue)
        self.assertNotIn(b"private-file.jpg", b"".join(r.files.values()))
        self.assertFalse(list(r.g.downloads.keys()))

    def test_no_overwrite_or_creation_on_refresh_or_http_failure(self):
        r = listed(entry("Any/"))
        r.tap("row1")
        r.complete(404)
        for status in [409, 404, 401, 403, 302]:
            r.g.swipe(b"swipe_down")
            self.assertEqual(r.req.method, b"PROPFIND")
            r.complete(status)
            self.assertIsNone(r.req)
        self.assertIn("root", hits(r))
        r.tap("root")
        self.assertTrue(r.req.url.endswith(b"/lea/"))


class ServerPaging(unittest.TestCase):
    def test_request_next_batch_once_with_token_and_reuse_previous(self):
        r = start()
        self.assertEqual(r.req.headers[b"X-NC-Paginate-Count"], b"51")
        r.complete(207, raw=xml(resource(""), *(resource(f"Book {i:02}.epub") for i in range(50))),
                   headers={"x-nc-paginate": "true", "x-nc-paginate-token": "TOKEN-01",
                            "x-nc-paginate-total": "57"})
        for _ in range(9):
            r.tap("nextPage")
            self.assertIsNone(r.req)
        r.tap("nextPage")
        h = r.req.headers
        self.assertEqual(h[b"X-NC-Paginate-Offset"], b"51")
        self.assertEqual(h[b"X-NC-Paginate-Count"], b"50")
        self.assertEqual(h[b"X-NC-Paginate-Token"], b"TOKEN-01")
        r.complete(207, raw=xml(*(resource(f"Book {i}.epub") for i in range(50, 56))),
                   headers={"x-nc-paginate": "true"})
        self.assertIn("11 / 12", labels(r))
        r.tap("prevPage")
        self.assertIsNone(r.req)
        self.assertIn("10 / 12", labels(r))
        r.tap("nextPage")
        self.assertIsNone(r.req)
        r.tap("nextPage")
        self.assertIn("Book 55.epub", labels(r))
        self.assertNotIn("nextPage", hits(r))
        r.tap("refresh")
        self.assertIsNone(r.req.headers[b"X-NC-Paginate-Token"])

    def test_classic_can_jump_to_a_late_page_without_scanning_in_between(self):
        r = start(classic=True)
        r.complete(207, raw=xml(resource(""), *(entry(f"Doc {i:03}.md") for i in range(50))),
                   headers={"x-nc-paginate": "true", "x-nc-paginate-token": "token",
                            "x-nc-paginate-total": "851"})
        for value in ["0", "171", "-1", "bad"]:
            buttons(r, "goPage")
            r.enter(value)
            self.assertIsNone(r.req)
        buttons(r, "goPage")
        r.enter("170")
        self.assertEqual(r.req.headers[b"X-NC-Paginate-Offset"], b"801")
        r.complete(207, raw=xml(*(entry(f"Doc {i}.md") for i in range(800, 850))),
                   headers={"x-nc-paginate": "true"})
        self.assertIn("170 / 170", labels(r))
        self.assertIn("Doc 849.md", labels(r))
        buttons(r, "goPage")
        r.enter("1")
        self.assertIsNone(r.req)
        self.assertIn("Doc 000.md", labels(r))

    def test_server_ignoring_paging_and_large_compressed_directory(self):
        r = start()
        body = xml(*(resource(f"Sheet {i:03}.ods") for i in range(430)))
        self.assertGreater(len(body), 131072)
        payload = gzip.compress(body)
        visited = []
        for batch in range(9):
            self.assertEqual(r.op, "davFiles")
            r.complete(207, raw=payload)
            self.assertLessEqual(len(r.app.panel[b"items"]), 50)
            self.assertLessEqual(len(r.app.panel.cache), 3)
            while not r.req:
                visited += [f.name.decode() for f in r.app.frame.entries.values()]
                if "nextPage" not in hits(r):
                    break
                r.tap("nextPage")
        self.assertEqual(visited, [f"Sheet {i:03}.ods" for i in range(430)])

    def test_legacy_compact_fallback_then_stat_before_transfer(self):
        r = start()
        r.complete(207, error="limit_exceeded")
        self.assertIsNone(r.req.save)
        self.assertNotIn(b"getetag", r.req.body)
        r.complete(207, raw=xml(row(ROOT + "Photo.jpg", "<d:resourcetype/>")))
        r.tap("row1")
        self.assertEqual(r.req.headers.Depth, b"0")
        self.assertNotIn(b"X-NC-Paginate", r.req.headers)
        r.complete(207, raw=xml(resource("Photo.jpg")))
        r.tap("download")
        self.assertEqual(r.req.headers[b"If-Match"], b'"v2"')

    def test_listing_over_both_limits_still_opens_folder_qr(self):
        r = start()
        for _ in range(2):
            r.complete(207, error="limit_exceeded")
        self.assertIsNone(r.req)
        r.tap("folderInfo")
        r.tap("fileQR")
        self.assertEqual(r.g.qrValue.decode(), BASE + "/index.php/apps/files/?dir=%2F")

    def test_invalid_xml_and_tampered_headers_cannot_start_writes(self):
        for reply in [b"<html>Sign in</html>", b"<d:multistatus>", b'<!DOCTYPE xml>' + xml(entry("Fake.txt"))]:
            r = start()
            r.complete(207, raw=reply)
            self.assertNotIn("new", hits(r))
            self.assertIsNone(r.req)
        r = start()
        r.complete(207, raw=xml(*(entry(f"{i}.ttf") for i in range(50))),
                   headers={"x-nc-paginate": "true", "x-nc-paginate-token": "bad\r\nheader",
                            "x-nc-paginate-total": "53"})
        for _ in range(10):
            r.tap("nextPage")
        self.assertIsNone(r.req.headers[b"X-NC-Paginate-Token"])


class Shortcuts(unittest.TestCase):
    def test_favourites_include_nested_files_but_never_other_users_or_sites(self):
        r = listed()
        r.tap("stars")
        self.assertEqual(r.req.method, b"REPORT")
        self.assertIn(b"<oc:favorite>1", r.req.body)
        self.assertIn(b"<nc:firstresult>0", r.req.body)
        r.complete(207, raw=xml(resource("Club/", ROOT + "Books/"),
                                resource("Plan.md", ROOT + "Team/2026/"),
                                resource("Secret.md", ROOT.replace("/lea/", "/other/")),
                                resource("Third.md", "https://other.invalid" + ROOT),
                                resource("Fourth.md", ROOT + "%252e%252e/")))
        self.assertEqual(len(r.app.frame.entries), 2)
        r.tap("row1")
        r.complete(207, raw=xml())
        r.key("back")
        self.assertEqual(r.app.panel.mode, b"stars")
        self.assertIsNone(r.req)
        r.tap("row2")
        r.complete(200, raw=b"Plan", headers={"etag": '"v3"'})
        r.tap("editText")
        r.enter("New plan")
        r.tap("saveFile")
        self.assertTrue(r.req.url.endswith(b"/Team/2026/Plan.md"))
        r.complete(412)
        r.tap("copyFile")
        r.enter("My version")
        r.tap("saveFile")
        self.assertTrue(r.req.url.endswith(b"/Team/2026/My%20version.md"))
        self.assertEqual(r.req.headers[b"If-None-Match"], b"*")
        r.complete(201)
        self.assertTrue(r.req.url.endswith(b"/Team/2026/"))

    def test_favourite_requires_matching_successful_propstat(self):
        r = listed(resource("Book.epub"))
        r.tap("row1")
        for status, other in [(403, False), (200, True), (200, False)]:
            r.tap("star")
            self.assertEqual(r.req.method, b"PROPPATCH")
            self.assertIn(b"<oc:favorite>1", r.req.body)
            r.complete(207, raw=xml(row(ROOT + ("Other.epub" if other else "Book.epub"),
                                        "<oc:favorite/>", status=status)))
            self.assertEqual(r.app.panel.current.star, status == 200 and not other)
        r.key("back")
        r.tap("stars")
        r.complete(207, raw=xml(resource("Book.epub", star=1)))
        r.tap("row1")
        r.tap("star")
        self.assertIn(b"<oc:favorite>0", r.req.body)
        r.complete(207, raw=xml(row(ROOT + "Book.epub", "<oc:favorite/>")))
        r.key("back")
        self.assertEqual(r.req.method, b"REPORT")
        r.complete(207, raw=xml())
        self.assertIn("No favourites yet", labels(r))

    def test_recent_preserves_order_safe_paths_etag_and_read_only_permission(self):
        r = listed()
        r.tap("recent")
        self.assertEqual(r.req.url.decode(), BASE + "/index.php/apps/files/api/v1/recent/")
        self.assertEqual(r.req.headers[b"OCS-APIRequest"], b"true")
        r.complete(200, dict(files=[
            dict(name="Z.txt", path="/Ü #1", id=34567890123, permissions=1, etag="abc", size=54),
            dict(name="A.md", path="/", id=2, permissions=3),
            dict(name="../invalid.md", path="/"),
            dict(name="Nested.md", path="/../lea"),
            dict(name="External.md", path="https://other.invalid"),
        ]), ocs=False)
        self.assertEqual([v.name for v in r.app.frame.entries.values()], [b"Z.txt", b"A.md"])
        r.tap("row1")
        self.assertEqual(r.app.panel.current.tag, b'"abc"')
        r.tap("fileQR")
        self.assertEqual(r.g.qrValue.decode(), BASE + "/index.php/f/34567890123")
        r.key("back")
        r.tap("readText")
        self.assertTrue(r.req.url.endswith(b"/%C3%9C%20%231/Z.txt"))
        r.complete(200, raw=b"Text", headers={"etag": '"abc"'})
        self.assertNotIn("editText", hits(r))

    def test_optional_recent_failure_does_not_lose_account_or_root(self):
        r = listed(entry("Data/"))
        r.tap("recent")
        r.complete(404)
        self.assertIsNone(r.req)
        r.tap("root")
        r.complete(207, raw=xml(entry("New file")))
        self.assertIn("New file", labels(r))


class Previews(unittest.TestCase):
    def test_document_preview_uses_id_and_never_downloads_original(self):
        for filename in ["paper.PDF", "test.doc", "test.docx", "test.pptx", "test.xlsx", "report.odt", "data.ods"]:
            with self.subTest(filename=filename):
                r = listed(resource(filename, uid="9876543212345", size=60000000))
                picture_host(r)
                before = dict(r.files)
                r.tap("row1")
                self.assertIsNone(r.req)
                self.assertNotIn("download", hits(r))
                r.tap("preview")
                self.assertIsNone(r.req.save)
                url = urlsplit(r.req.url.decode())
                self.assertEqual(url.path, "/nc/index.php/core/preview")
                params = parse_qs(url.query)
                self.assertEqual(params["fileId"], ["9876543212345"])
                self.assertEqual(params["forceIcon"], ["0"])
                self.assertEqual(params["mimeFallback"], ["0"])
                self.assertEqual(params["a"], ["1"])
                self.assertNotIn("file", params)
                self.assertTrue(r.req.headers.Authorization.startswith(b"Basic "))
                r.complete(200, raw=b"bitmap")
                self.assertTrue(r.g.liveBitmap)
                self.assertTrue(r.g.decodeOpts.gray)
                self.assertEqual(len([op for op in r.app.frame.ops.values() if op[1] == b"image" and op[5].gray]), 1)
                r.key("back")
                self.assertFalse(r.g.liveBitmap)
                r.tap("fileQR")
                self.assertEqual(r.g.qrValue.decode(), BASE + "/index.php/f/9876543212345")
                r.key("back")
                self.assertIsNone(r.g.qrValue)
                self.assertEqual(before, r.files)
                self.assertFalse(list(r.g.downloads.keys()))

    def test_black_white_device_and_cleanup_while_open(self):
        r = listed(resource("img.weB P", mime="image/webp"), classic=True)
        picture_host(r, 2)
        buttons(r, "row1")
        buttons(r, "preview")
        r.complete(200, raw=b"bitmap")
        self.assertFalse(r.g.decodeOpts.gray)
        self.assertTrue(r.g.liveBitmap)
        r.g.leave()
        self.assertFalse(r.g.liveBitmap)

    def test_server_refusal_never_fetches_large_original_or_follows_redirect(self):
        for status in [400, 401, 403, 404, 302, 500]:
            r = listed(resource("Photo.jpg", size=2000000))
            picture_host(r)
            r.tap("row1")
            r.tap("preview")
            r.complete(status, headers={"location": "https://other.invalid/img"})
            self.assertIsNone(r.req)
            self.assertFalse(r.app.panel.loading)
            self.assertIn("fileQR", hits(r))
            self.assertTrue(r.app.panel.previewError)
            self.assertFalse(list(r.g.downloads.keys()))

    def test_small_photo_retry_only_in_memory_then_save_original_separately(self):
        r = listed(resource("Photo #1.jpg", size=60000))
        picture_host(r)
        r.tap("row1")
        r.tap("preview")
        r.complete(404)
        self.assertTrue(r.req.url.endswith(b"/Photo%20%231.jpg"))
        self.assertEqual(r.req.headers[b"If-Match"], b'"v2"')
        self.assertIsNone(r.req.save)
        r.complete(200, raw=b"bitmap")
        r.key("back")
        self.assertEqual(list(r.g.shared[b"Pushed Images"].keys()), [])
        r.tap("download")
        self.assertEqual(r.req.save.to, b"files")
        self.assertTrue(r.req.url.endswith(b"/Photo%20%231.jpg"))

    def test_missing_decoder_or_refused_access_does_not_fetch(self):
        r = listed(resource("A.pdf"))
        r.tap("row1")
        r.tap("preview")
        self.assertIsNone(r.req)
        self.assertIn("fileQR", hits(r))
        self.assertTrue(r.app.panel.previewError)
        r = listed(resource("B.jpg", permissions="S"))
        r.tap("row1")
        self.assertNotIn("preview", hits(r))
        self.assertNotIn("download", hits(r))

    def test_limit_retry_once_and_cancel(self):
        for reason in ("limit_exceeded", "out_of_memory"):
            r = listed(resource("Archive.pdf"))
            picture_host(r)
            r.tap("row1")
            r.tap("preview")
            first = parse_qs(urlsplit(r.req.url).query)
            if reason == "limit_exceeded":
                r.complete(200, error=reason)
            else:
                r.g.rejectImage = reason.encode()
                r.complete(200, raw=b"bitmap")
            second = parse_qs(urlsplit(r.req.url).query)
            for key in (b"x", b"y"):
                self.assertEqual(int(first[key][0]) // 2, int(second[key][0]))
            r.complete(200, error="limit_exceeded")
            self.assertIsNone(r.req)
            self.assertIn("fileQR", hits(r))
            r.tap("preview")
            r.key("back")
            self.assertIsNone(r.req)
            self.assertEqual(r.app.panel.page, b"detail")
            self.assertFalse(r.g.liveBitmap)

    def test_fallback_by_path_and_non_share_qr(self):
        r = listed(resource("Books & comics/"))
        picture_host(r)
        r.tap("row1")
        r.complete(207, raw=xml(resource("New #3.odp", ROOT + "Books%20%26%20comics/", uid=None)))
        r.tap("row1")
        r.tap("preview")
        url = urlsplit(r.req.url.decode())
        self.assertEqual(url.path, "/nc/index.php/core/preview.png")
        self.assertEqual(parse_qs(url.query)["file"], ["/Books & comics/New #3.odp"])
        r.complete(404)
        r.tap("fileQR")
        url = urlsplit(r.g.qrValue.decode())
        self.assertEqual(url.path, "/nc/index.php/apps/files/")
        self.assertEqual(parse_qs(url.query), {"dir": ["/Books & comics"], "scrollto": ["New #3.odp"]})
        self.assertFalse(url.username or url.password or url.fragment)

    def test_all_file_controls_with_touch_and_buttons_across_locales(self):
        for locale in LANGUAGES:
            for model, (touch, screen) in PROFILES.items():
                with self.subTest(locale=locale, model=model):
                    r, go = signed_in(locale, touch, screen)
                    r.g.storageCard()
                    picture_host(r)
                    go("apps")
                    go("files")
                    r.complete(200, {"id": "lea"})
                    r.complete(207, raw=xml(resource("Folder/"), resource("Image.png"),
                                            resource("New.docx"), resource("Unknown.xyz")))
                    r.assert_bounds()
                    go("row1")
                    r.complete(207, raw=xml())
                    r.assert_bounds()
                    go("up")
                    self.assertIsNone(r.req)
                    go("row2")
                    r.assert_bounds()
                    go("preview")
                    r.complete(200, raw=b"bitmap")
                    r.assert_bounds()
                    r.key("back")
                    go("fileQR")
                    r.assert_bounds()
                    r.key("back")
                    r.key("back")
                    go("row3")
                    r.assert_bounds()
                    go("preview")
                    r.complete(404)
                    self.assertIn("fileQR", hits(r))
                    r.assert_bounds()
                    r.key("back")
                    go("row4")
                    r.assert_bounds()
                    r.key("back")
                    go("stars")
                    r.complete(207, raw=xml())
                    r.assert_bounds()
                    go("recent")
                    r.complete(200, {"files": []}, ocs=False)
                    r.assert_bounds()
                    go("root")
                    self.assertIn("Folder", labels(r))
