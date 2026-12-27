"""Full WebDAV navigation, conditional text edits and explicit device copies."""
import unittest
from urllib.parse import quote

from test_calendar import row, xml
from test_client import BASE
from test_startup import hits, labels
from test_tasks import buttons, launch

ROOT = "/nc/remote.php/dav/files/lea/"


def entry(name, size=42, parent=ROOT, tag="rev"):
    kind = "<d:collection/>" if name.endswith("/") else ""
    props = (f"<d:resourcetype>{kind}</d:resourcetype><d:getcontentlength>{size}</d:getcontentlength>"
             + (f"<d:getetag>&quot;{tag}&quot;</d:getetag>" if tag else ""))
    return row(parent + quote(name), props)


def start(classic=False, uid="lea"):
    r = launch("apps", classic=classic)
    r.g.storageCard()
    if classic:
        buttons(r, "files")
    else:
        r.tap("files")
    assert r.op == "ncUser"
    r.complete(200, {"id": uid})
    assert r.op == "davFiles" and r.req.headers.Depth == b"1"
    assert r.req.url.decode() == BASE + "/remote.php/dav/files/" + quote(uid) + "/"
    return r


def listed(*records, classic=False):
    r = start(classic)
    r.complete(207, raw=xml(*records))
    r.assert_bounds()
    return r


def download(r, body, status=200, headers=None):
    assert r.req.method == b"GET" and r.req.save.to == b"files"
    r.g.saveDownloaded(r.req.save.name, body)
    r.g.complete(r.table(dict(ok=True, status=status, bytes=len(body), body="", saved=True, headers=headers or {})))
    r.advance(120)
    r.assert_bounds()


class Folders(unittest.TestCase):
    def test_root_is_never_created_and_old_folder_is_ordinary(self):
        r = listed(entry("Nextink/"), entry("Albums/"), entry("Tape.webm"))
        self.assertEqual([f.name for f in r.app.frame.entries.values()],
                         [b"Albums", b"Nextink", b"Tape.webm"])
        r.tap("row2")
        self.assertEqual(r.req.method, b"PROPFIND")
        self.assertTrue(r.req.url.endswith(b"/lea/Nextink/"))
        r.complete(404)
        self.assertIsNone(r.req)
        r.key("back")
        # A denied/missing resource invalidates cached directory contents.
        self.assertEqual(r.req.method, b"PROPFIND")
        self.assertTrue(r.req.url.endswith(b"/lea/"))
        r.complete(207, raw=xml(entry("Other folder/")))
        self.assertNotIn("Nextink", labels(r))
        self.assertIn("Other folder", labels(r))
        self.assertIsNone(r.req)
        for status in [401, 403, 404, 302]:
            r = start()
            r.complete(status, headers={"location": "https://other.invalid/other/"})
            self.assertIsNone(r.req)
            self.assertIn("refresh", hits(r))

    def test_variants_of_escaped_username_and_no_cross_account_reads(self):
        r = start(uid="lea@example.org")
        alt = ROOT.replace("/lea/", "/lea@example.org/")
        r.complete(207, raw=xml(entry("Alt.txt", parent=alt), entry("Other.txt"),
                                entry("Tree.txt", parent="https://other.invalid" + alt),
                                entry("More.txt", parent=alt + "sub/"), entry("Escaped.txt", parent=alt + "%2e%2e/"),
                                entry("Unsafe.txt", parent=alt + "%2f"), entry("Nested.md", parent=alt + "../"),
                                entry("Font.unknown", parent=alt)))
        self.assertEqual(len(r.app.frame.entries), 2)
        r.tap("row1")
        r.tap("readText")
        self.assertEqual(r.req.url.decode(), BASE + "/remote.php/dav/files/lea%40example.org/Alt.txt")

    def test_new_folder_then_markdown_with_classic_keys(self):
        r = listed(classic=True)
        buttons(r, "new")
        buttons(r, "makeFolder")
        r.enter("Study group")
        self.assertEqual(r.req.method, b"MKCOL")
        self.assertTrue(r.req.url.endswith(b"/lea/Study%20group/"))
        r.complete(201)
        r.complete(207, raw=xml())
        buttons(r, "new")
        buttons(r, "makeText")
        r.enter("Lecture notes")
        r.enter("# River\nRain")
        self.assertIsNone(r.req)
        buttons(r, "saveFile")
        self.assertEqual(r.req.method, b"PUT")
        self.assertTrue(r.req.url.endswith(b"/Study%20group/Lecture%20notes.md"))
        self.assertEqual(r.req.headers[b"If-None-Match"], b"*")
        self.assertTrue(r.req.headers[b"Content-Type"].startswith(b"text/markdown"))
        self.assertEqual(r.req.body, b"# River\nRain")
        r.complete(201)
        r.complete(207, raw=xml(entry("Lecture notes.md", parent=ROOT + "Study%20group/")))
        self.assertIn("Lecture notes.md", labels(r))
        buttons(r, "up")
        self.assertTrue(r.req.url.endswith(b"/lea/"))

    def test_long_multibyte_edit_by_page_conflict_save_as(self):
        data = b"\xef\xbb\xbf" + ("Rivière 水\r\n" * 179).encode()
        r = listed(entry("Read.md", len(data)))
        r.tap("row1")
        r.complete(200, raw=data, headers={"etag": '"read-tag"'})
        r.tap("nextPage")
        b = r.app.panel
        before = b.text[:b.offsets[2]-1]
        after = b.text[b.offsets[3]-1:]
        r.tap("editText")
        r.assert_bounds()
        r.enter("Updated line\n")
        r.tap("saveFile")
        expected = b"\xef\xbb\xbf" + (before + b"Updated line\n" + after).replace(b"\n", b"\r\n")
        self.assertEqual(r.req.body, expected)
        self.assertEqual(r.req.headers[b"If-Match"], b'"read-tag"')
        r.complete(412)
        r.tap("copyFile")
        r.enter("Saved draft.txt")
        self.assertIsNone(r.req)
        r.tap("saveFile")
        self.assertEqual(r.req.body, expected)
        self.assertEqual(r.req.headers[b"If-None-Match"], b"*")
        self.assertTrue(r.req.url.endswith(b"/Saved%20draft.txt"))

    def test_readonly_without_tag_and_disallowed_names(self):
        r = listed(entry("Read.md"))
        r.tap("row1")
        r.complete(200, raw=b"# Title")
        self.assertNotIn("editText", hits(r))
        r.key("back")
        r.tap("new")
        for name in ["../Exit", "path/file", "folder\\unsafe", ".private", ""]:
            r.tap("makeText")
            r.enter(name)
            self.assertIsNone(r.req)
            self.assertEqual(r.app.panel.page, b"new")


class Transfer(unittest.TestCase):
    def test_explicit_native_handoff_no_edit_no_auto_execution(self):
        for name, data, dest, screen in [
            ("Novel.epub", b"PK\x03\x04mimetypeapplication/epub+zip", b"Pushed Books", b"book"),
            ("Book.XTCH", b"XTCH...", b"Pushed Books", b"book"),
            ("Sleep.jpg", b"\xff\xd8\xff...", b"Pushed Images", b"files"),
            ("Cover.png", b"\x89PNG\r\n\x1a\n...", b"Pushed Images", b"files"),
            ("Serif.ttf", b"\x00\x01\x00\x00...", b"Pushed Fonts", b"settings.font"),
            ("Reader.xtapp", b"XTAP" + b"\0" * 128, b"Downloads", b"files"),
        ]:
            with self.subTest(ext=name):
                r = listed(entry(name, len(data)))
                r.tap("row1")
                self.assertIsNone(r.req)
                self.assertNotIn("readText", hits(r))
                self.assertNotIn("editText", hits(r))
                self.assertIn(dest.decode(), labels(r))
                r.tap("download")
                self.assertEqual(r.req.headers[b"If-Match"], b'"rev"')
                download(r, data)
                self.assertIsNone(r.g.opened)
                self.assertFalse(list(r.g.downloads.keys()))
                self.assertEqual(list(r.g.shared[dest].values()), [data])
                self.assertIsNone(r.g.host.state.transfer)
                self.assertNotIn("download", hits(r))
                r.tap("openFile")
                self.assertEqual(r.g.opened, screen)

    def test_large_range_rejects_wrong_response_and_cleans_partial(self):
        r = listed(entry("Long.epub", 9812390))
        r.tap("row1")
        r.tap("download")
        self.assertEqual(r.req.headers.Range, b"bytes=0-4194303")
        download(r, b"PK\x03\x04mimetypeapplication/epub+zip", status=206,
                 headers={"content-range": "bytes 0-31/9812390"})
        self.assertFalse(list(r.g.downloads.keys()))
        self.assertFalse(list(r.g.books.keys()))
        self.assertIn("download", hits(r))
        r.tap("download")
        r.key("back")
        self.assertIsNone(r.req)
        self.assertIsNone(r.g.host.state.transfer)
        r = listed(entry("Larger.epub", 140000000))
        r.tap("row1")
        self.assertNotIn("download", hits(r))

    def test_invalid_or_changed_book_never_copied(self):
        r = listed(entry("Name.epub", 6))
        r.tap("row1")
        r.tap("download")
        download(r, b"<html>")
        self.assertFalse(list(r.g.books.keys()))
        self.assertFalse(list(r.g.downloads.keys()))
        r.tap("download")
        r.complete(412)
        self.assertFalse(list(r.g.books.keys()))
        self.assertIn("File changed. Refresh first.", labels(r))

    def test_saved_book_reopens_offline_and_survives_signout(self):
        r = listed(entry("Note.txt", 6), classic=True)
        buttons(r, "row1")
        buttons(r, "download")
        download(r, b"Hello!")
        buttons(r, "openFile")
        r.g.leave()
        r.g.open(False)
        self.assertEqual(r.view, "files")
        buttons(r, "offline")
        buttons(r, "row1")
        buttons(r, "openFile")
        self.assertEqual(r.g.opened, b"book")
        self.assertIsNone(r.req)
        r.key("back")
        buttons(r, "apps")
        buttons(r, "account")
        buttons(r, "saveLogin")
        self.assertFalse(r.files)
        self.assertEqual(list(r.g.books.values()), [b"Hello!"])

    def test_existing_incomplete_public_copy_never_overwritten(self):
        r = listed(entry("Copy.txt", 5))
        original = r.app.frame.entries[1].copy
        r.g.books[original] = b"Ab"
        r.tap("refresh")
        r.complete(207, raw=xml(entry("Copy.txt", 5)))
        self.assertNotEqual(original, r.app.frame.entries[1].copy)
        r.tap("row1")
        r.tap("download")
        download(r, b"Added")
        self.assertEqual(r.g.books[original], b"Ab")
        self.assertIn(b"Added", list(r.g.books.values()))

    def test_interrupted_staging_only_removes_our_temporary_file(self):
        r = listed(entry("Name.epub", 55))
        r.tap("row1")
        r.tap("download")
        name = r.req.save.name
        r.g.saveDownloaded(name, b"temporary")
        r.g.saveDownloaded(b"other.txt", b"unrelated")
        r.g.leave()
        r.g.open(True)
        self.assertIsNone(r.g.host.state.transfer)
        self.assertEqual(list(r.g.downloads.keys()), [b"other.txt"])
