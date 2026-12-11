#!/usr/bin/env bash
# Scenario 2: routing fields sent in the message BODY instead of application properties.
#
# The lab routes query application properties (ObjectType = '...'). A device that puts those
# fields only in the JSON body will not match them. Routes can query the body with $body.<field>,
# but only when the message has contentType=application/json and a UTF contentEncoding.
#
# Usage: ./scripts/scenarios/scenario-2-body-vs-properties.sh [--revert]
#   1. Adds a body based route: $body.ObjectType = 'NewEventMessage' ... -> ep-listener
#   2. Sends NewEventMessage v1 with fields in the body, WITHOUT content type/encoding (body-plain)
#   3. Sends the same message WITH application/json + utf-8 (body-json)
# --revert removes the body based route.
set -euo pipefail
source "$(dirname "$0")/../config.sh"
ROUTE=route-body-newevent-v1-to-listener
case "${1:-}" in
  ""|--revert) ;;
  *) echo "Unknown option: $1 (use --revert)" >&2; exit 1 ;;
esac

if [[ "${1:-}" == "--revert" ]]; then
  az iot hub message-route delete -n "$HUB" -g "$RG" --route-name "$ROUTE" --yes -o none
  echo "Removed $ROUTE."
  exit 0
fi

existing="$(az iot hub message-route list -n "$HUB" -g "$RG" --query "[?name=='$ROUTE'].name" -o tsv)"
if [[ -z "$existing" ]]; then
  # Single quotes keep the shell from expanding $body.
  condition='$body.ObjectType = '"'NewEventMessage'"' AND $body.ObjectVersion = '"'1'"' AND $body.SystemGuid = '"'$SYSTEM_GUID_TARGET'"
  echo "Adding route $ROUTE"
  echo "  condition: $condition"
  az iot hub message-route create -n "$HUB" -g "$RG" --route-name "$ROUTE" --endpoint-name "$EP_LISTENER" \
    --source-type devicemessages --enabled true --condition "$condition" -o none
fi

wait_for_consumer
SENDER="$REPO_ROOT/src/send_messages.py"

echo
echo "[1/2] Body only, no contentType/contentEncoding (body-plain)"
"$PYTHON" "$SENDER" --mode body-plain --object-type NewEventMessage --version 1 --guid target
echo "Expected: NOT on [listener]. The body query cannot be evaluated, so the message is treated as"
echo "unmatched and should land on [builtin] through fallback (fields=body, ct=-)."

sleep 3

echo
echo "[2/2] Body with contentType=application/json and contentEncoding=utf-8 (body-json)"
"$PYTHON" "$SENDER" --mode body-json --object-type NewEventMessage --version 1 --guid target
echo 'Expected: on [listener] (fields=body, ct=application/json), matched by the $body route.'
echo
echo "Tip: enable the 'routes' resource log category to see RouteEvaluationError / UndefinedRouteEvaluation for step 1."
