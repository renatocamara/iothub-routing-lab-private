"""Simulated device that sends routing test messages to IoT Hub.

Three ways to carry the routing fields (ObjectType, ObjectVersion, SystemGuid):

  props       As application properties (what the routes in this lab query).
  body-plain  Only in a JSON body, WITHOUT contentType/contentEncoding.
              IoT Hub cannot evaluate $body queries on these messages.
  body-json   Only in a JSON body, WITH contentType=application/json and
              contentEncoding=utf-8. $body queries work on these messages.

Examples:
  python src/send_messages.py --preset mix
  python src/send_messages.py --mode props --object-type HeartbeatRequest --guid target --count 3
  python src/send_messages.py --mode body-plain --object-type NewEventMessage --version 1
"""

import argparse
import json
import os
import sys
import uuid
from datetime import datetime, timezone

from azure.iot.device import IoTHubDeviceClient, Message
from dotenv import load_dotenv

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# One message per route in the lab, plus messages that must fall through to "events".
MIX = [
    # object_type,            version, guid,     expected destination
    ("HistoryUpdateMessage",   "1",    "target", "ep-listener"),
    ("NewEventMessage",        "1",    "target", "ep-listener"),
    ("HeartbeatRequest",       "1",    "target", "ep-hotpath"),
    ("NewEventMessage",        "2",    "target", "events (fallback, legacy v2 route is disabled)"),
    ("SystemCommandResponse",  "1",    "target", "events (fallback, legacy route is disabled)"),
    ("HistoryUpdateMessage",   "1",    "other",  "events (fallback, SystemGuid does not match)"),
    ("HeartbeatRequest",       "1",    "other",  "events (fallback, SystemGuid does not match)"),
]


def build_message(mode, object_type, version, system_guid, seq):
    fields = {"ObjectType": object_type, "ObjectVersion": version, "SystemGuid": system_guid}
    body = {
        "seq": seq,
        "sentAt": datetime.now(timezone.utc).isoformat(),
        "payload": {"temperature": 21.5},
    }

    if mode == "props":
        msg = Message(json.dumps(body))
        msg.content_type = "application/json"
        msg.content_encoding = "utf-8"
        for key, value in fields.items():
            msg.custom_properties[key] = value
    elif mode == "body-plain":
        body.update(fields)
        msg = Message(json.dumps(body))  # no content type / encoding on purpose
    elif mode == "body-json":
        body.update(fields)
        msg = Message(json.dumps(body))
        msg.content_type = "application/json"
        msg.content_encoding = "utf-8"
    else:
        raise ValueError(f"unknown mode {mode}")

    msg.message_id = str(uuid.uuid4())
    # Not used by any route. It only helps you match sent and received messages.
    msg.custom_properties["LabMode"] = mode
    return msg


def main():
    load_dotenv(os.path.join(ROOT, ".env"), encoding="utf-8-sig")
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--preset", choices=["mix"], help="send one message per row of the MIX table")
    parser.add_argument("--mode", choices=["props", "body-plain", "body-json"], default="props")
    parser.add_argument("--object-type", default="NewEventMessage")
    parser.add_argument("--version", default="1")
    parser.add_argument("--guid", choices=["target", "other"], default="target")
    parser.add_argument("--count", type=int, default=1)
    args = parser.parse_args()

    conn = os.getenv("DEVICE_CONNECTION_STRING")
    if not conn:
        sys.exit("DEVICE_CONNECTION_STRING is missing. Run scripts/04-export-env.sh first.")
    guids = {"target": os.getenv("SYSTEM_GUID_TARGET"), "other": os.getenv("SYSTEM_GUID_OTHER")}

    if args.preset == "mix":
        plan = [(args.mode, ot, v, g, dest) for ot, v, g, dest in MIX]
    else:
        plan = [(args.mode, args.object_type, args.version, args.guid, "?")] * args.count

    client = IoTHubDeviceClient.create_from_connection_string(conn)
    client.connect()
    try:
        print(f"{'#':>3}  {'mode':<10} {'ObjectType':<22} {'Ver':<4} {'SystemGuid':<7} expected")
        for seq, (mode, object_type, version, guid_key, dest) in enumerate(plan, start=1):
            msg = build_message(mode, object_type, version, guids[guid_key], seq)
            client.send_message(msg)
            print(f"{seq:>3}  {mode:<10} {object_type:<22} {version:<4} {guid_key:<7} {dest}")
    finally:
        client.shutdown()
    print(f"Sent {len(plan)} message(s).")


if __name__ == "__main__":
    main()
