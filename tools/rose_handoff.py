#!/usr/bin/env python3
"""Rose Phone <-> PC handoff — PC companion (Update 7).

Stdlib only, kuch install nahi karna. Pehle Rose app me
"Phone ↔ PC" card se handoff ON karo, phir:

    export ROSE_HOST=192.168.1.5:8766
    export ROSE_TOKEN=rose_xxxx        # app me dikhne wala token

    python3 tools/rose_handoff.py status
    python3 tools/rose_handoff.py clipboard get
    python3 tools/rose_handoff.py clipboard set "hello phone"
    python3 tools/rose_handoff.py send-file photo.jpg
    python3 tools/rose_handoff.py files
    python3 tools/rose_handoff.py download <file-id> [output]
    python3 tools/rose_handoff.py inbox            # phone se aaya padho
    python3 tools/rose_handoff.py inbox send https://example.com
    python3 tools/rose_handoff.py ring             # phone bajao
    python3 tools/rose_handoff.py ring stop
    python3 tools/rose_handoff.py snapshot photo.jpg

--host / --token flags env ko override karte hain.
Sirf apne ghar ke Wi-Fi (LAN) par use karo; token kisi ko mat do.
"""

import argparse
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request


def base_url(host):
    host = host.strip().rstrip("/")
    if host.startswith("http://") or host.startswith("https://"):
        return host
    return "http://" + host


class Handoff:
    def __init__(self, host, token):
        if not host:
            sys.exit("ROSE_HOST set karo (jaise 192.168.1.5:8766) ya --host do.")
        if not token:
            sys.exit("ROSE_TOKEN set karo (Rose app > Phone ↔ PC) ya --token do.")
        self.base = base_url(host)
        self.token = token

    def request(self, method, path, body=None, headers=None, raw=False):
        url = self.base + path
        data = body
        hdrs = {"Authorization": "Bearer " + self.token}
        if headers:
            hdrs.update(headers)
        if isinstance(body, (dict, list)):
            data = json.dumps(body).encode("utf-8")
            hdrs.setdefault("Content-Type", "application/json")
        elif isinstance(body, str):
            data = body.encode("utf-8")
        req = urllib.request.Request(url, data=data, headers=hdrs, method=method)
        try:
            with urllib.request.urlopen(req, timeout=120) as resp:
                payload = resp.read()
        except urllib.error.HTTPError as e:
            detail = e.read().decode("utf-8", "replace")
            try:
                detail = json.loads(detail).get("error", detail)
            except ValueError:
                pass
            sys.exit(f"❌ HTTP {e.code}: {detail}")
        except urllib.error.URLError as e:
            sys.exit(
                f"❌ Phone se connect nahi hua ({e.reason}). "
                "Handoff ON hai? Dono same Wi-Fi par hain? IP sahi hai?"
            )
        if raw:
            return payload
        try:
            return json.loads(payload.decode("utf-8"))
        except ValueError:
            return payload.decode("utf-8", "replace")


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Rose Phone ↔ PC handoff (clipboard, file, inbox, ring, photo)"
    )
    parser.add_argument("--host", default=os.environ.get("ROSE_HOST", ""),
                        help="Phone ka IP:port (ya ROSE_HOST env)")
    parser.add_argument("--token", default=os.environ.get("ROSE_TOKEN", ""),
                        help="Handoff token (ya ROSE_TOKEN env)")
    sub = parser.add_subparsers(dest="cmd", required=True)

    sub.add_parser("status", help="Server status dekho")

    p_clip = sub.add_parser("clipboard", help="Clipboard lao / bhejo")
    clip_sub = p_clip.add_subparsers(dest="clip_cmd", required=True)
    clip_sub.add_parser("get", help="Phone ka clipboard lao (phone par confirm ho sakta hai)")
    p_set = clip_sub.add_parser("set", help="Text phone ke clipboard par bhejo")
    p_set.add_argument("text", nargs="+")

    p_send = sub.add_parser("send-file", help="File phone par bhejo (max 50 MB)")
    p_send.add_argument("path")

    sub.add_parser("files", help="Phone par offered/received files dekho")

    p_dl = sub.add_parser("download", help="Offered file download karo")
    p_dl.add_argument("file_id")
    p_dl.add_argument("output", nargs="?", default="")

    p_inbox = sub.add_parser("inbox", help="Phone se aaya padho / phone par bhejo")
    inbox_sub = p_inbox.add_subparsers(dest="inbox_cmd")
    p_inbox_send = inbox_sub.add_parser("send", help="Link/note phone par bhejo")
    p_inbox_send.add_argument("text", nargs="+")

    p_ring = sub.add_parser("ring", help="Phone bajao (find-my-phone)")
    p_ring.add_argument("action", nargs="?", default="start",
                        choices=["start", "stop"])

    p_snap = sub.add_parser("snapshot", help="Ek photo maango (phone par confirm hoga)")
    p_snap.add_argument("output", nargs="?", default="rose-photo.jpg")

    args = parser.parse_args(argv)
    h = Handoff(args.host, args.token)

    if args.cmd == "status":
        print(json.dumps(h.request("GET", "/handoff/status"), indent=2))
    elif args.cmd == "clipboard" and args.clip_cmd == "get":
        print(h.request("GET", "/handoff/clipboard").get("text", ""))
    elif args.cmd == "clipboard" and args.clip_cmd == "set":
        h.request("POST", "/handoff/clipboard", {"text": " ".join(args.text)})
        print("✓ Phone clipboard set ho gaya — paste kar lo.")
    elif args.cmd == "send-file":
        if not os.path.isfile(args.path):
            sys.exit(f"❌ File nahi mili: {args.path}")
        size = os.path.getsize(args.path)
        if size > 50 * 1024 * 1024:
            sys.exit("❌ File 50 MB se badi hai.")
        name = os.path.basename(args.path)
        with open(args.path, "rb") as fh:
            data = fh.read()
        result = h.request(
            "POST", "/handoff/file", data,
            headers={"X-Filename": urllib.parse.quote(name)},
        )
        print(f"✓ File phone par pahunch gayi: {result['file']['name']}")
    elif args.cmd == "files":
        result = h.request("GET", "/handoff/files")
        print("Phone se download ke liye offered:")
        for f in result.get("offered", []):
            print(f"  {f['id']}  {f['name']}  ({f['sizeBytes']} bytes)")
        print("Phone par received:")
        for f in result.get("received", []):
            print(f"  {f['name']}  ({f['sizeBytes']} bytes)")
    elif args.cmd == "download":
        data = h.request("GET", f"/handoff/file/{args.file_id}", raw=True)
        output = args.output or args.file_id
        with open(output, "wb") as fh:
            fh.write(data)
        print(f"✓ Download ho gayi: {output} ({len(data)} bytes)")
    elif args.cmd == "inbox" and args.inbox_cmd == "send":
        h.request("POST", "/handoff/inbox", {"text": " ".join(args.text)})
        print("✓ Phone par bhej diya.")
    elif args.cmd == "inbox":
        items = h.request("GET", "/handoff/inbox").get("items", [])
        if not items:
            print("Phone se kuch nahi aaya hai.")
        for item in items:
            print(f"[{item['time']}] {item['text']}")
    elif args.cmd == "ring":
        path = "/handoff/ring" if args.action == "start" else "/handoff/ring/stop"
        h.request("POST", path, {})
        print("🔔 Phone baj raha hai!" if args.action == "start"
              else "Band kar diya.")
    elif args.cmd == "snapshot":
        print("Phone par confirm karo…")
        data = h.request("POST", "/handoff/snapshot", {}, raw=True)
        with open(args.output, "wb") as fh:
            fh.write(data)
        print(f"📷 Photo save ho gayi: {args.output} ({len(data)} bytes)")


if __name__ == "__main__":
    main()
