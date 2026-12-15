#!/usr/bin/env python3
"""Talk to a running Debug build of 知序 through its loopback control channel.

Discovery file: /tmp/zhixu-debug-control.json (written by DebugControl.swift).
"""
import argparse
import json
import sys
import urllib.error
import urllib.parse
import urllib.request

CONTROL = "/tmp/zhixu-debug-control.json"


def load():
    try:
        with open(CONTROL) as handle:
            return json.load(handle)
    except FileNotFoundError:
        sys.exit(f"control file not found: {CONTROL} (is a Debug build running?)")


def call(info, method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(
        f"http://127.0.0.1:{info['port']}{path}",
        data=data,
        method=method,
        headers={
            "Authorization": f"Bearer {info['token']}",
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        return {"httpStatus": error.code, **json.load(error)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("state", help="window, reader and page state")

    evaluate = sub.add_parser("eval", help="run a JS body in the reader page (must return)")
    evaluate.add_argument("js", nargs="?", help="JS body")
    evaluate.add_argument("--file", help="read the JS body from a file")

    toast = sub.add_parser("toast", help="show a native toast")
    toast.add_argument("text")
    toast.add_argument("--icon", default="checkmark.circle.fill")

    shot = sub.add_parser("screenshot", help="snapshot the reader web view")
    shot.add_argument("path", nargs="?", default="/tmp/zhixu-webview.png")

    press = sub.add_parser("press", help="AX-press a native control by label")
    press.add_argument("label")

    ax = sub.add_parser("ax", help="list AX elements whose title/description/value matches")
    ax.add_argument("query", nargs="?", default="")

    args = parser.parse_args()
    info = load()

    if args.command == "state":
        result = call(info, "GET", "/state")
    elif args.command == "eval":
        js = args.js
        if args.file:
            with open(args.file) as handle:
                js = handle.read()
        if not js:
            sys.exit("provide JS inline or with --file")
        result = call(info, "POST", "/eval", {"js": js})
    elif args.command == "toast":
        result = call(info, "POST", "/toast", {"text": args.text, "icon": args.icon})
    elif args.command == "screenshot":
        result = call(info, "GET", f"/screenshot?path={urllib.parse.quote(args.path)}")
    elif args.command == "press":
        result = call(info, "POST", "/press", {"label": args.label})
    elif args.command == "ax":
        result = call(info, "GET", f"/ax?q={urllib.parse.quote(args.query)}")
    else:
        sys.exit(2)

    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
