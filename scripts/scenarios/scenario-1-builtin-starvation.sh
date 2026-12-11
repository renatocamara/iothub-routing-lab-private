#!/usr/bin/env bash
# Scenario 1: messages that match a custom route no longer reach the built-in "events" endpoint.
#
# Usage: ./scripts/scenarios/scenario-1-builtin-starvation.sh [--use-cli | --apply-fix | --revert]
#
# (no option)  sends the MIX set (routing fields as application properties).
#              Expected: matched messages show up ONLY on listener/hotpath. Built-in events only gets
#              the messages that matched no route (through the fallback route).
# --use-cli    sends NewEventMessage v1 with "az iot device simulate" instead of the Python device.
# --apply-fix  enables an explicit route to "events" for HistoryUpdateMessage v1 and NewEventMessage v1,
#              so those messages are delivered to BOTH the custom endpoint and events.
# --revert     disables those routes again (back to the original layout).
set -euo pipefail
source "$(dirname "$0")/../config.sh"
MODE="${1:-}"
case "$MODE" in
  ""|--use-cli|--apply-fix|--revert) ;;
  *) echo "Unknown option: $MODE (use --use-cli, --apply-fix or --revert)" >&2; exit 1 ;;
esac

if [[ "$MODE" == "--apply-fix" || "$MODE" == "--revert" ]]; then
  enabled=$([[ "$MODE" == "--apply-fix" ]] && echo true || echo false)
  for r in route-historyupdate-v1-to-events route-newevent-v1-to-events; do
    echo "Setting $r enabled=$enabled"
    az iot hub message-route update -n "$HUB" -g "$RG" --route-name "$r" --enabled "$enabled" -o none
  done
  echo "Done. Run the scenario again (without options) and compare the consumer output."
  exit 0
fi

wait_for_consumer

if [[ "$MODE" == "--use-cli" ]]; then
  # az iot device simulate sets contentType application/json and utf-8 by default.
  az iot device simulate -n "$HUB" -d "$DEVICE_ID" --msg-count 3 --msg-interval 1 \
    --data '{"source":"az iot device simulate"}' \
    --properties "ObjectType=NewEventMessage;ObjectVersion=1;SystemGuid=$SYSTEM_GUID_TARGET;LabMode=cli"
  echo "Expected: 3 messages on [listener], none on [builtin]."
else
  "$PYTHON" "$REPO_ROOT/src/send_messages.py" --preset mix --mode props
  cat <<'TXT'

Expected in the consumer:
  [listener] HistoryUpdateMessage v1 and NewEventMessage v1 (target GUID)
  [hotpath]  HeartbeatRequest (target GUID)
  [builtin]  the other 4 messages only, delivered by the fallback route
With --apply-fix, the two listener messages also appear on [builtin].
TXT
fi
