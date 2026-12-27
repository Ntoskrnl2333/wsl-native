"""Download the WDK 7.1.0 ISO from Microsoft with resume support.

Usage: python download-wdk.py [dest-dir]
Uses Python's OpenSSL-based TLS stack so it also works where Schannel is
unavailable (e.g. a restricted token or the DSH Windows sandbox).
"""

import os
import sys
import time
import urllib.request

URL = (
    "https://download.microsoft.com/download/4/A/2/"
    "4A25C7D5-EFBE-4182-B6A9-AE6850409A78/GRMWDK_EN_7600_1.ISO"
)
EXPECTED = 649877504


def main() -> int:
    dest_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))
    os.makedirs(dest_dir, exist_ok=True)
    dest = os.path.join(dest_dir, "GRMWDK_EN_7600_1.ISO")

    have = os.path.getsize(dest) if os.path.exists(dest) else 0
    if have == EXPECTED:
        print(f"already complete: {dest}")
        return 0
    if have > EXPECTED:
        print(f"size mismatch ({have}), removing partial file")
        os.remove(dest)
        have = 0

    headers = {"User-Agent": "wsl-native-wdk-downloader/1.0"}
    if have:
        headers["Range"] = f"bytes={have}-"

    request = urllib.request.Request(URL, headers=headers)
    started = time.time()
    next_report = 0
    with urllib.request.urlopen(request, timeout=120) as response:
        mode = "ab" if have and response.status == 206 else "wb"
        if mode == "wb":
            have = 0
        total = int(response.headers.get("Content-Length", 0)) + have
        with open(dest, mode) as fh:
            while True:
                chunk = response.read(1024 * 1024)
                if not chunk:
                    break
                fh.write(chunk)
                have += len(chunk)
                if have >= next_report:
                    elapsed = time.time() - started
                    rate = (have - (0 if mode == "wb" else 0)) / max(elapsed, 0.001)
                    print(
                        f"{have / 1e6:7.1f} / {total / 1e6:.1f} MB "
                        f"({have * 100.0 / total:5.1f}%) {rate / 1e6:5.2f} MB/s",
                        flush=True,
                    )
                    next_report = have + 32 * 1024 * 1024

    size = os.path.getsize(dest)
    print(f"done: {dest} ({size} bytes, expected {EXPECTED})")
    return 0 if size == EXPECTED else 1


if __name__ == "__main__":
    raise SystemExit(main())
