#!/usr/bin/env python3
"""Synthetic broadcast-style test feed (needs ffmpeg with libx264; nothing here uses the network
beyond 127.0.0.1).

  feed.py make <out.ts> [seconds]     1080i25 H.264 + AC-3 whose keyframes are recovery points:
                                      no IDR frames and no random_access_indicator, like many
                                      real TV feeds.
  feed.py push <in.ts> <engine-url>   Send it to a running engine in real time and print the link.
                                      The url ends with the engine's key, like http://127.0.0.1:1234/test

Run the engine with OUTPACE_PRIVATE_PEERS=127.0.0.1:9 so the test broadcast is never announced.
"""
import http.client
import json
import subprocess
import sys
import threading
import time
import urllib.parse

TS = 188


def packets(data):
    for at in range(0, len(data) - TS + 1, TS):
        yield data[at:at + TS]


def is_random_access(p):
    return bool(p[3] & 0x20 and p[4] and p[5] & 0x40)


def pid(p):
    return (p[1] & 31) << 8 | p[2]


def make(out, seconds):
    subprocess.run([
        "ffmpeg", "-v", "error", "-y",
        "-f", "lavfi", "-i", f"testsrc2=s=1920x1080:r=50:d={seconds}",
        "-f", "lavfi", "-i", f"sine=f=440:b=4:r=48000:d={seconds}",
        "-vf", "tinterlace=interleave_top,format=yuv420p,setfield=tff",
        "-map", "0:v", "-map", "1:a", "-map", "1:a",
        "-c:v", "libx264", "-preset", "ultrafast", "-flags", "+ildct+ilme", "-b:v", "5M",
        "-x264-params", "keyint=32:min-keyint=32:scenecut=0:open-gop=1:bframes=2:tff=1:aud=1",
        "-c:a", "ac3", "-b:a", "192k", "-ac", "2", "-f", "mpegts", out,
    ], check=True)
    data = open(out, "rb").read()
    video = 0x100
    # x264 always opens with one IDR: start at the second keyframe instead.
    keys = [i for i, p in enumerate(packets(data)) if pid(p) == video and is_random_access(p)]
    result = bytearray(data[keys[1] * TS:])
    for at in range(0, len(result) - TS + 1, TS):
        if is_random_access(result[at:at + TS]):
            result[at + 5] &= ~0x40
    open(out, "wb").write(result)
    print(f"{out}: {len(result) >> 20} MiB, {len(keys) - 1} keyframes, no IDR, no RAI")


def pcr_seconds(p):
    if p[3] & 0x20 and p[4] >= 7 and p[5] & 0x10:
        return (int.from_bytes(p[6:10], "big") << 1 | p[10] >> 7) / 90000
    return None


def paced(path):
    data = open(path, "rb").read()
    first = began = None
    chunk = bytearray()
    for p in packets(data):
        chunk += p
        now = pcr_seconds(p)
        if now is None:
            continue
        if first is None:
            first, began = now, time.monotonic()
        # ponytail: 20 s burst up front so a player can start at once, then real time
        # (modulo: the stream's 33-bit clock may wrap)
        delay = (now - first) % (2**33 / 90000) - 20 - (time.monotonic() - began)
        if delay > 0:
            time.sleep(delay)
        yield bytes(chunk)
        chunk.clear()


def push(path, engine):
    host, key = urllib.parse.urlsplit(engine)[1:3]

    def announce():
        time.sleep(2)
        c = http.client.HTTPConnection(host, timeout=10)
        c.request("GET", key + "/broadcasts")
        for b in json.load(c.getresponse())["broadcasts"]:
            if b["name"] == "testfeed":
                print("acestream://" + b["content_id"], flush=True)

    threading.Thread(target=announce, daemon=True).start()
    c = http.client.HTTPConnection(host, timeout=60)
    c.request("PUT", key + "/broadcast/testfeed", body=paced(path), encode_chunked=True,
              headers={"Transfer-Encoding": "chunked"})
    print(c.getresponse().read().decode(), flush=True)


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "make":
        make(sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 240)
    elif len(sys.argv) == 4 and sys.argv[1] == "push":
        push(sys.argv[2], sys.argv[3])
    else:
        sys.exit(__doc__)
