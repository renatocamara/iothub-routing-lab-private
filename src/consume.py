"""Reads messages from the built-in events endpoint and/or the custom event hubs.

For every message it prints where the routing fields were found:
  app    as application properties
  body   only inside the JSON body
  -      not found

Examples:
  python src/consume.py --endpoint all --seconds 60
  python src/consume.py --endpoint builtin --from-start --seconds 30
"""

import argparse
import json
import os
import sys
import threading

from azure.eventhub import EventHubConsumerClient
from dotenv import load_dotenv

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENDPOINTS = {
    "builtin": "BUILTIN_EVENTS_CONNECTION_STRING",
    "listener": "LISTENER_CONNECTION_STRING",
    "hotpath": "HOTPATH_CONNECTION_STRING",
}
print_lock = threading.Lock()
counts = {}


def text(value):
    return value.decode("utf-8", "replace") if isinstance(value, (bytes, bytearray)) else str(value)


def describe(event):
    props = {text(k): text(v) for k, v in (event.properties or {}).items()}
    sysprops = {text(k): text(v) for k, v in (event.system_properties or {}).items()}
    try:
        body = json.loads(event.body_as_str(encoding="UTF-8"))
    except (ValueError, TypeError):
        body = {}
    if not isinstance(body, dict):
        body = {}

    if "ObjectType" in props:
        where, src = "app", props
    elif "ObjectType" in body:
        where, src = "body", body
    else:
        where, src = "-", {}
    return {
        "where": where,
        "ObjectType": src.get("ObjectType", "?"),
        "ObjectVersion": src.get("ObjectVersion", "?"),
        "SystemGuid": str(src.get("SystemGuid", "?"))[:8],
        "mode": props.get("LabMode", "?"),
        "contentType": sysprops.get("content-type", "-"),
        "device": sysprops.get("iothub-connection-device-id", "?"),
    }


def make_handler(name):
    def on_event(partition_context, event):
        if event is None:
            return
        d = describe(event)
        with print_lock:
            counts[name] = counts.get(name, 0) + 1
            print(f"[{name:<8}] {d['ObjectType']:<22} v{d['ObjectVersion']:<3} guid={d['SystemGuid']}.. "
                  f"fields={d['where']:<4} mode={d['mode']:<10} ct={d['contentType']}")
    return on_event


def run(name, conn, seconds, from_start):
    client = EventHubConsumerClient.from_connection_string(conn, consumer_group="$Default")
    timer = threading.Timer(seconds, client.close)
    timer.start()
    try:
        client.receive(on_event=make_handler(name), starting_position="-1" if from_start else "@latest")
    finally:
        timer.cancel()


def main():
    load_dotenv(os.path.join(ROOT, ".env"), encoding="utf-8-sig")
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--endpoint", choices=["builtin", "listener", "hotpath", "all"], default="all")
    parser.add_argument("--seconds", type=int, default=60, help="how long to listen")
    parser.add_argument("--from-start", action="store_true", help="read retained messages, not only new ones")
    args = parser.parse_args()

    names = list(ENDPOINTS) if args.endpoint == "all" else [args.endpoint]
    threads = []
    for name in names:
        conn = os.getenv(ENDPOINTS[name])
        if not conn:
            sys.exit(f"{ENDPOINTS[name]} is missing. Run scripts/04-export-env.sh first.")
        t = threading.Thread(target=run, args=(name, conn, args.seconds, args.from_start), daemon=True)
        t.start()
        threads.append(t)

    print(f"Listening on {', '.join(names)} for {args.seconds}s. Send messages from another terminal.")
    for t in threads:
        t.join()
    print("\nSummary:")
    for name in names:
        print(f"  {name:<8} {counts.get(name, 0)} message(s)")


if __name__ == "__main__":
    main()
