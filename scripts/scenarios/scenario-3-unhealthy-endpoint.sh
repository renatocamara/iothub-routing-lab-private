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
# Messages for an unhealthy endpoint are retried by IoT Hub. They do not go to events or to fallback.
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
    echo "Broken. Now run this script without options to send traffic and watch the health change."
    echo "The status can take several minutes to move from healthy to unhealthy (role changes also take time to apply)."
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
    echo "Fixed. The endpoint goes back to healthy after IoT Hub retries successfully."
    ;;
  "")
    echo "Sending 5 HeartbeatRequest messages for the target SystemGuid..."
    "$PYTHON" "$REPO_ROOT/src/send_messages.py" --mode props --object-type HeartbeatRequest --guid target --count 5
    echo
    "$(dirname "$0")/../diagnostics.sh" 30
    echo
    echo "Look for an endpoint with status unhealthy or dead and a lastKnownError (for example Unauthorized or NotFound)."
    echo "Those heartbeats will not appear on [builtin]: fallback only covers messages that match no route."
    ;;
  *)
    echo "Unknown option: $1" >&2; exit 1 ;;
esac
