#!/usr/bin/env python3
"""Prints the gist of an iOS crash report (.ips, the JSON that macOS writes for simulator apps): the exception, the
termination reason, the application-specific information, and the crashed thread's first frames. For the
annotations of ios-ui-test.sh, whose job log cannot be read from where this project is developed.
  ios-crash-summary.py REPORT.ips
"""
import json
import sys


def main():
    text = open(sys.argv[1], encoding="utf-8", errors="replace").read()
    header, _, body = text.partition("\n")
    try:
        report = json.loads(body)
    except ValueError:
        print(text[:3000])
        return
    try:
        meta = json.loads(header)
        print("app: %s %s" % (meta.get("app_name", "?"), meta.get("timestamp", "")))
    except ValueError:
        pass
    exception = report.get("exception") or {}
    if exception:
        print("exception: %s %s %s %s" % (exception.get("type", ""), exception.get("signal", ""),
                                        exception.get("subtype", ""), exception.get("codes", "")))
    termination = report.get("termination") or {}
    if termination:
        print("termination: %s %s %s %s" % (termination.get("namespace", ""), termination.get("code", ""),
                                           termination.get("indicator", ""), termination.get("reasons", "")))
    for key in ("asi", "ktriageinfo", "vmregioninfo"):
        if report.get(key):
            print("%s: %s" % (key, json.dumps(report[key])[:1500]))
    images = report.get("usedImages") or []
    threads = report.get("threads") or []
    faulting = report.get("faultingThread", -1)
    for index, thread in enumerate(threads):
        if index != faulting and not thread.get("triggered"):
            continue
        print("thread %d %s %s" % (index, thread.get("name", ""), thread.get("queue", "")))
        for frame in (thread.get("frames") or [])[:28]:
            image = images[frame["imageIndex"]].get("name", "?") if 0 <= frame.get("imageIndex", -1) < len(images) else "?"
            if frame.get("symbol"):
                print("  %s %s + %s" % (image, frame["symbol"], frame.get("symbolLocation", 0)))
            else:
                print("  %s + 0x%x" % (image, frame.get("imageOffset", 0)))
    backtrace = report.get("lastExceptionBacktrace") or []
    if backtrace:
        print("last exception backtrace:")
        for frame in backtrace[:15]:
            print("  %s" % (frame.get("symbol") or hex(frame.get("imageOffset", 0))))


if __name__ == "__main__":
    main()
