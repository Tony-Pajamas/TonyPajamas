#!/usr/bin/env python3

"""Python 3 Simple HTTP Server With Upload feature.

This builds on the standard library ``http.server`` module. It serves files
from the current directory and its subdirectories (the normal GET/HEAD
behaviour) and additionally accepts file uploads via multipart/form-data
POST requests, so you get an "upload" form on every directory listing.

Uploads stream to disk in chunks (so large files don't sit in memory), accept
several files in one request, and never overwrite: a name that already exists
is saved as "name (1).ext", "name (2).ext", and so on.

Python 2 original by Tony Pajamas; ported to Python 3 / http.server.
"""

import argparse
import html
import http.server
import io
import os
import re
import socket
import socketserver
import sys
from urllib.parse import quote, unquote

__version__ = "3.0"
__all__ = ["SimpleHTTPRequestHandler"]
__author__ = "Tony Pajamas"
__home_page__ = "https://youtube.com/"

# Read body in 64 KiB chunks.
CHUNK = 64 * 1024

# Per-file upload cap in bytes; 0 means unlimited. Set from --max-size.
MAX_UPLOAD = 0


class _Null:
    """A write sink that discards everything (for non-file form fields)."""

    def write(self, data):
        return len(data)


class _BodyReader:
    """Buffered, length-bounded reader over the request body.

    Gives line reads for the small multipart headers and a streaming
    ``copy_until`` for the (potentially huge) part bodies, so an upload is
    never held in memory all at once.
    """

    def __init__(self, rfile, remain):
        self._f = rfile
        self._remain = remain
        self._buf = b""

    def _fill(self):
        """Pull one more chunk from the socket into the buffer."""
        if self._remain <= 0:
            return False
        data = self._f.read(min(CHUNK, self._remain))
        if not data:
            self._remain = 0
            return False
        self._remain -= len(data)
        self._buf += data
        return True

    def readline(self):
        """Return the next line including its trailing newline (or b'' at end)."""
        while b"\n" not in self._buf and self._fill():
            pass
        idx = self._buf.find(b"\n")
        if idx == -1:
            line, self._buf = self._buf, b""
        else:
            line, self._buf = self._buf[: idx + 1], self._buf[idx + 1 :]
        return line

    def copy_until(self, delim, out):
        """Stream body bytes to ``out`` until ``delim``, which is consumed.

        Returns (found, written). ``found`` is False if the stream ended
        before the delimiter, or the per-file size cap was exceeded.
        """
        written = 0
        keep = len(delim) - 1
        while True:
            idx = self._buf.find(delim)
            if idx != -1:
                out.write(self._buf[:idx])
                written += idx
                self._buf = self._buf[idx + len(delim) :]
                return True, written

            # Delimiter not yet in buffer: flush all but a tail that could be
            # the start of the delimiter spanning the next chunk.
            if len(self._buf) > keep:
                emit = self._buf[: len(self._buf) - keep]
                out.write(emit)
                written += len(emit)
                self._buf = self._buf[len(self._buf) - keep :]

            if MAX_UPLOAD and written > MAX_UPLOAD:
                return False, written

            if not self._fill():
                out.write(self._buf)
                written += len(self._buf)
                self._buf = b""
                return False, written


def _parse_size(text):
    """Parse a size like '500M', '2G', '1048576' into bytes."""
    text = text.strip().upper()
    mult = 1
    if text and text[-1] in ("K", "M", "G"):
        mult = {"K": 1024, "M": 1024 ** 2, "G": 1024 ** 3}[text[-1]]
        text = text[:-1]
    return int(float(text) * mult)


def _safe_name(raw):
    """Reduce a client-supplied filename to a safe basename, or '' if unusable."""
    # Windows clients may send backslash paths.
    name = raw.replace("\\", "/")
    name = os.path.basename(name).strip()
    if name in ("", ".", ".."):
        return ""
    return name


def _open_unique(directory, name):
    """Open ``name`` in ``directory`` for writing without overwriting.

    Uses O_EXCL so the no-clobber check and the create are atomic, which is
    also safe across the server's threads. Returns (final_path, file_object).
    """
    base, ext = os.path.splitext(name)
    candidate = name
    attempt = 1
    while True:
        path = os.path.join(directory, candidate)
        try:
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
            return path, os.fdopen(fd, "wb")
        except FileExistsError:
            candidate = "%s (%d)%s" % (base, attempt, ext)
            attempt += 1


class SimpleHTTPRequestHandler(http.server.SimpleHTTPRequestHandler):
    """HTTP request handler with GET/HEAD/POST commands.

    GET/HEAD are inherited unchanged from the standard library handler.
    POST accepts a multipart/form-data upload and saves each file part into
    the directory named by the request path.
    """

    server_version = "Tony v" + __version__ + " ~"

    def do_POST(self):
        """Serve a POST request (file upload)."""
        ok, info = self.deal_post_data()
        print(ok, info, "by: ", self.client_address)

        success = (
            "<strong>Success:</strong>\n"
            if ok
            else "<strong>Failed! Something went wrong and you suck.:</strong>\n"
        )
        referer = self.headers.get("referer", "/")
        page = (
            '\n<!DOCTYPE html PUBLIC "-//W3C//DTD HTML 3.2 Final//EN">\n'
            "<html>\n"
            "<head>\n"
            "<title>Upload Result Page</title>\n"
            "<style>\n"
            ".power {\n"
            "    position:absolute;\n"
            "    bottom:6px;\n"
            "    right:8px;\n"
            "}\n"
            "</style>\n"
            "</head>\n"
            '<body style="background-color:#333333" text="#d9d9d9" a link="#00e6e6" vlink="#008080">\n'
            "<h2>Upload Result Page</h2>\n"
            "<hr>\n"
            + success
            + "        " + html.escape(info) + "\n"
            + '        <br><a href="' + html.escape(referer) + '">back</a>\n'
            + "        <hr>\n"
            '        <small class="power">Powered By: Tony Pajamas | '
            '<a href="http://youtube.com/" target="_blank" >Smash that like</a>.</small>\n'
            "</body>\n"
            "</html>\n"
        )

        encoded = page.encode("utf-8", "surrogateescape")
        self.send_response(200)
        self.send_header("Content-type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)

    def deal_post_data(self):
        """Parse a multipart/form-data body and write each uploaded file.

        Returns a (success, message) tuple. Handles multiple file parts and
        does not depend on the order of the headers within a part.
        """
        content_type = self.headers.get("content-type", "")
        match = re.search(r'boundary=(?:"([^"]+)"|([^;]+))', content_type)
        if not match:
            return (False, "Can't find the multipart boundary")
        boundary = (match.group(1) or match.group(2)).strip().encode("latin-1")

        try:
            remain = int(self.headers["content-length"])
        except (KeyError, ValueError):
            return (False, "Missing or bad Content-Length")

        reader = _BodyReader(self.rfile, remain)
        delim = b"--" + boundary
        body_delim = b"\r\n" + delim

        # The body opens with the first boundary line.
        first = reader.readline()
        if delim not in first:
            return (False, "Content does not begin with boundary")

        directory = self.translate_path(self.path)
        saved = []

        while True:
            # Part headers (small): read until the blank line.
            disposition = ""
            while True:
                line = reader.readline()
                if line in (b"\r\n", b"\n", b""):
                    break
                decoded = line.decode("utf-8", "surrogateescape")
                if decoded[:20].lower().startswith("content-disposition"):
                    disposition = decoded

            fn_match = re.search(r'filename="([^"]*)"', disposition)

            if not fn_match or not _safe_name(fn_match.group(1)):
                # Not a file part (form field, or unusable name): discard its
                # body up to the next boundary.
                found, _ = reader.copy_until(body_delim, _Null())
            else:
                name = _safe_name(fn_match.group(1))
                path, out = _open_unique(directory, name)
                try:
                    found, written = reader.copy_until(body_delim, out)
                finally:
                    out.close()

                if not found and MAX_UPLOAD and written > MAX_UPLOAD:
                    os.remove(path)
                    return (
                        False,
                        "File '%s' exceeds the %d byte limit; aborted."
                        % (os.path.basename(path), MAX_UPLOAD),
                    )
                if not found:
                    os.remove(path)
                    return (False, "Unexpected end of data while saving '%s'." % name)
                saved.append(os.path.basename(path))

            # After the delimiter: "\r\n" means another part, "--\r\n" ends.
            suffix = reader.readline()
            if suffix.startswith(b"--"):
                break
            if suffix == b"":
                break

        if not saved:
            return (False, "No file part found in the upload")
        return (True, "Upload success: " + ", ".join(saved))

    def list_directory(self, path):
        """Produce a styled directory listing with an upload form."""
        try:
            entries = os.listdir(path)
        except OSError:
            self.send_error(404, "No permission to list directory")
            return None
        entries.sort(key=lambda a: a.lower())

        displaypath = html.escape(unquote(self.path))
        f = io.BytesIO()
        f.write(b'<!DOCTYPE html PUBLIC "-//W3C//DTD HTML 3.2 Final//EN">\n')
        f.write(
            (
                "<html>\n<head>\n<title>Directory listing for %s</title>\n"
                "<style>\n.power {\n    position:absolute;\n    bottom:6px;\n"
                "    right:8px;\n}\n</style>\n</head>\n" % displaypath
            ).encode("utf-8")
        )
        f.write(
            (
                '<body style="background-color:#333333" text="#d9d9d9" a link="#00e6e6" '
                'vlink="#009999">\n<h2>Directory listing for %s</h2>\n' % displaypath
            ).encode("utf-8")
        )
        f.write(b"<hr>\n")
        f.write(b'<form ENCTYPE="multipart/form-data" method="post">')
        f.write(b'<input name="file" type="file" multiple/>')
        f.write(b'<input type="submit" value="upload"/></form>\n')
        f.write(b"<hr>\n<ul>\n")
        for name in entries:
            fullname = os.path.join(path, name)
            displayname = linkname = name
            if os.path.isdir(fullname):
                displayname = name + "/"
                linkname = name + "/"
            if os.path.islink(fullname):
                displayname = name + "@"
            f.write(
                (
                    '<li><a href="%s">%s</a>\n'
                    % (quote(linkname), html.escape(displayname))
                ).encode("utf-8")
            )
        f.write(b'</ul>\n<hr>\n<small class="power">Powered By: Tony Pajamas | ')
        f.write(b'<a href="http://youtube.com/" target="_blank">')
        f.write(b"Smash that like</a>.</small>\n</body>\n</html>\n")

        length = f.tell()
        f.seek(0)
        self.send_response(200)
        self.send_header("Content-type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(length))
        self.end_headers()
        return f


class ThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True


def _local_ips():
    """Best-effort list of this host's IPv4 addresses, primary one first."""
    ips = []
    # The address used to reach the internet is the one worth showing first.
    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        probe.connect(("1.1.1.1", 80))
        ips.append(probe.getsockname()[0])
    except OSError:
        pass
    finally:
        probe.close()

    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            addr = info[4][0]
            if addr not in ips:
                ips.append(addr)
    except socket.gaierror:
        pass

    return [ip for ip in ips if not ip.startswith("127.")] or ips or ["127.0.0.1"]


def _print_grabs(bind, port):
    """Print download one-liners for each interface to save typing on targets."""
    hosts = [bind] if bind not in ("0.0.0.0", "", "::") else _local_ips()
    f = "FILE"
    print("\nDownload one-liners (replace FILE):")
    for host in hosts:
        base = "http://%s:%d/%s" % (host, port, f)
        print("  # %s" % host)
        print("  wget %s" % base)
        print("  curl -O %s" % base)
        print("  iwr -Uri %s -OutFile %s" % (base, f))
        print("  certutil -urlcache -split -f %s %s" % (base, f))
        print("  curl -F f=@%s http://%s:%d/   # upload back" % (f, host, port))
    print("")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "port", action="store", default=8000, type=int, nargs="?",
        help="bind to this port (default: 8000)",
    )
    parser.add_argument(
        "--bind", "-b", default="0.0.0.0", metavar="ADDRESS",
        help="bind to this address (default: all interfaces)",
    )
    parser.add_argument(
        "--directory", "-d", default=os.getcwd(),
        help="serve this directory (default: current directory)",
    )
    parser.add_argument(
        "--max-size", "-m", default="0", metavar="SIZE",
        help="per-file upload cap, e.g. 500M, 2G (default: unlimited)",
    )
    args = parser.parse_args()

    global MAX_UPLOAD
    try:
        MAX_UPLOAD = _parse_size(args.max_size)
    except ValueError:
        parser.error("bad --max-size: %r" % args.max_size)

    handler = lambda *a, **k: SimpleHTTPRequestHandler(
        *a, directory=args.directory, **k
    )
    with ThreadingHTTPServer((args.bind, args.port), handler) as httpd:
        host, port = httpd.socket.getsockname()[:2]
        print("Serving HTTP on %s port %d (http://%s:%d/) ..." % (host, port, host, port))
        _print_grabs(args.bind, port)
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            print("\nKeyboard interrupt received, shutting down.")
            sys.exit(0)


if __name__ == "__main__":
    main()
