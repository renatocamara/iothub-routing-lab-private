#!/usr/bin/env bash
# Scenario 3: a custom endpoint becomes unhealthy (for example after a migration that lost permissions).
#
# Usage: ./scripts/scenarios/scenario-3-unhealthy-endpoint.sh [--break [remove-role|delete-event-hub] | --fix]
#
# --break remove-role       (default) removes the "Azure Event Hubs Data Sender" role from the IoT Hub
#                           managed identity, so IoT Hub can no longer send to ep-listener / ep-hotpath.
# --break delete-event-hub  deletes the "hotpath" event hub, so ep-hotpath points to nothing.
# (no option)               sends HeartbeatRequest messages and shows endpoint health.
# --fix                     recreates what is missing (event hub and/or role assignment).
#
# Recommended sequence (the consumer listening with --seconds 1200 in another terminal):
#   1. --break, then WAIT 5 to 10 minutes (the role removal takes time to apply)
#   2. no option: send heartbeats; they do not show up on [hotpath] or [builtin]
#   3. --fix: the messages IoT Hub was holding are delivered to [hotpath] once it can send again
# Messages for an unhealthy endpoint are retried by IoT Hub. They do not go to events or to fallback.
# The endpoint health API can stay "unknown"; compare d2c.telemetry.ingress.success with
# d2c.telemetry.egress.success and d2c.endpoints.egress.eventHubs in diagnostics.sh instead.
set -euo pipefail
source "$(dirname "$0")/../config.sh"

case "${1:-}" in
  --break)
    method="${2:-remove-role}"
    if [[ "$method" == "remove-role" ]]; then
      echo "Removing Azure Event Hubs Data Sender from the IoT Hub identity on $EH_NS"
      az role assignment delete --assignee "$(hub_mi)" --role "Azure Event Hubs Data Sender" --scope "$(eh_ns_id)"
    elif [[ "$method" == "delete-event-hub" ]]; then
      echo "Deleting event hub $EH_HOTPATH"
      az eventhubs eventhub delete -n "$EH_HOTPATH" --namespace-name "$EH_NS" -g "$RG"
    else
      echo "Unknown method: $method (use remove-role or delete-event-hub)" >&2; exit 1
    fi
    echo "Broken. Wait 5 to 10 minutes before sending: the role removal takes time to reach IoT Hub."
    echo "Then run this script without options to send heartbeats."
    ;;
  --fix)
    exists="$(az eventhubs eventhub list --namespace-name "$EH_NS" -g "$RG" --query "[?name=='$EH_HOTPATH'].name" -o tsv)"
    if [[ -z "$exists" ]]; then
      echo "Recreating event hub $EH_HOTPATH and its Listen rule"
      create_event_hub "$EH_HOTPATH"
      echo "Run ./scripts/04-export-env.sh again so the consumer gets the new key."
    fi
    roles="$(az role assignment list --assignee "$(hub_mi)" --scope "$(eh_ns_id)" \
      --query "[?roleDefinitionName=='Azure Event Hubs Data Sender'].id" -o tsv)"
    if [[ -z "$roles" ]]; then
      echo "Granting Azure Event Hubs Data Sender to the IoT Hub identity again"
      grant_hub_sender
    fi
    echo "Fixed. Messages IoT Hub was holding should now arrive on [hotpath] (it can take a few minutes)."
    ;;
  "")
    echo "Sending 5 HeartbeatRequest messages for the target SystemGuid..."
    "$PYTHON" "$REPO_ROOT/src/send_messages.py" --mode props --object-type HeartbeatRequest --guid target --count 5
    echo
    "$(dirname "$0")/../diagnostics.sh" 30
    echo
    echo "Signals of a broken endpoint:"
    echo "  - the heartbeats do not appear on [hotpath] nor on [builtin] (fallback only covers messages that match no route)"
    echo "  - d2c.telemetry.ingress.success grows but d2c.telemetry.egress.success / d2c.endpoints.egress.eventHubs do not"
    echo "  - endpoint health may show unhealthy or dead with a lastKnownError, but it can also stay unknown"
    ;;
  *)
    echo "Unknown option: $1" >&2; exit 1 ;;
esac
