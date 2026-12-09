#!/usr/bin/env python3
"""Concurrent, resumable, checksum-verified HTTP downloader (stdlib only).

Usage:
  python3 fast_download.py URL OUTPUT --parts 16 --sha256 <hex>
"""
import argparse
import hashlib
import os
import ssl
import sys
import threading
import time
import urllib.error
import urllib.request

CTX = ssl._create_unverified_context()
UA = "Win11ARM-iPad-downloader/1.0"


def log(msg):
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def resolve(url):
    req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": UA, "Accept-Encoding": "identity"})
    with urllib.request.urlopen(req, context=CTX, timeout=120) as r:
        length = r.headers.get("Content-Length")
        if length is None:
            raise RuntimeError("server did not report Content-Length; range download impossible")
        return int(length), r.geturl()


class Downloader:
    def __init__(self, url, output, parts, sha256, retries=5):
        self.url = url
        self.output = output
        self.parts = max(1, parts)
        self.sha256 = (sha256 or "").lower().strip()
        self.retries = retries
        self.total = 0
        self.lock = threading.Lock()
        self.failed = []

    def _part_path(self, i):
        return f"{self.output}.part{i:03d}"

    def _range(self, url, start, end, dest):
        existing = os.path.getsize(dest) if os.path.exists(dest) else 0
        span = end - start + 1
        if existing >= span:
            return
        current = start + existing
        mode = "ab" if existing else "wb"
        for attempt in range(1, self.retries + 1):
            try:
                req = urllib.request.Request(
                    url,
                    headers={"User-Agent": UA, "Range": f"bytes={current}-{end}", "Accept-Encoding": "identity"},
                )
                with urllib.request.urlopen(req, context=CTX, timeout=300) as r:
                    if r.status not in (200, 206):
                        raise RuntimeError(f"unexpected HTTP {r.status}")
                    if r.status == 200 and current != start:
                        # Server ignored Range: restart this part from zero.
                        mode = "wb"
                        current = start
                        with open(dest, "wb"):
                            pass
                    with open(dest, mode) as f:
                        while True:
                            chunk = r.read(1024 * 1024)
                            if not chunk:
                                break
                            f.write(chunk)
                return
            except Exception as exc:
                log(f"part {dest} attempt {attempt}/{self.retries} failed: {exc}")
                existing = os.path.getsize(dest) if os.path.exists(dest) else 0
                current = start + existing
                mode = "ab" if existing else "wb"
                time.sleep(min(2 ** attempt, 20))

        with self.lock:
            self.failed.append(dest)
        raise RuntimeError(f"part {dest} exhausted retries")

    def run(self):
        if os.path.exists(self.output):
            if self.sha256 and self._digest(self.output) == self.sha256:
                log("output already present and checksum matches, skipping")
                return
            log("output exists but checksum mismatch/not requested, rebuilding from parts")

        self.total, real_url = resolve(self.url)
        log(f"total={self.total} bytes parts={self.parts} url={real_url}")

        chunk = (self.total + self.parts - 1) // self.parts
        ranges = []
        for i in range(self.parts):
            start = i * chunk
            end = min(self.total - 1, start + chunk - 1)
            if start <= end:
                ranges.append((i, start, end))

        threads = []
        for i, start, end in ranges:
            t = threading.Thread(target=self._range, args=(real_url, start, end, self._part_path(i)), daemon=True)
            t.start()
            threads.append(t)
        for t in threads:
            t.join()

        if self.failed:
            raise RuntimeError("failed parts: " + ", ".join(self.failed))

        log("assembling parts")
        digest = hashlib.sha256()
        tmp = self.output + ".assembling"
        with open(tmp, "wb") as out:
            for i, _, _ in ranges:
                path = self._part_path(i)
                with open(path, "rb") as f:
                    while True:
                        b = f.read(4 * 1024 * 1024)
                        if not b:
                            break
                        out.write(b)
                        digest.update(b)
        os.replace(tmp, self.output)

        actual = digest.hexdigest()
        log(f"sha256={actual}")
        if self.sha256 and actual != self.sha256:
            raise RuntimeError(f"SHA256 mismatch: expected {self.sha256}, got {actual}")
        log(f"done: {self.output} ({os.path.getsize(self.output)} bytes)")

    @staticmethod
    def _digest(path):
        h = hashlib.sha256()
        with open(path, "rb") as f:
            while True:
                b = f.read(4 * 1024 * 1024)
                if not b:
                    break
                h.update(b)
        return h.hexdigest()


def main():
    p = argparse.ArgumentParser()
    p.add_argument("url")
    p.add_argument("output")
    p.add_argument("--parts", type=int, default=16)
    p.add_argument("--sha256", default="")
    args = p.parse_args()
    try:
        Downloader(args.url, args.output, args.parts, args.sha256).run()
    except Exception as exc:
        log("FATAL: " + str(exc))
        sys.exit(1)


if __name__ == "__main__":
    main()
