#!/usr/bin/env bash
# Recreates the routing layout being investigated:
#   - four "legacy" routes to the built-in events endpoint, all DISABLED
#   - two routes for HistoryUpdateMessage v1 and NewEventMessage v1, filtered by SystemGuid, to ep-listener
#   - one route for HeartbeatRequest filtered by SystemGuid to ep-hotpath
#   - fallback route ENABLED
# Endpoints are identity based ([system] managed identity), required when Event Hubs denies public access.
set -euo pipefail
source "$(dirname "$0")/config.sh"

eh_uri="sb://$EH_NS.servicebus.windows.net"
for pair in "$EP_LISTENER:$EH_LISTENER" "$EP_HOTPATH:$EH_HOTPATH"; do
  ep="${pair%%:*}"; eh="${pair##*:}"
  echo "Endpoint $ep -> $eh_uri/$eh (identity based)"
  az iot hub message-endpoint create eventhub -n "$HUB" -g "$RG" --endpoint-name "$ep" \
    --endpoint-uri "$eh_uri" --entity-path "$eh" --identity "[system]" -o none
done

create_route() {  # name endpoint enabled condition
  printf 'Route %-42s -> %-12s enabled=%s\n' "$1" "$2" "$3"
  az iot hub message-route create -n "$HUB" -g "$RG" --route-name "$1" --endpoint-name "$2" \
    --source-type devicemessages --enabled "$3" --condition "$4" -o none
}

create_route route-historyupdate-v1-to-events         events false \
  "ObjectType = 'HistoryUpdateMessage' AND ObjectVersion = '1'"
create_route route-newevent-v2-to-events              events false \
  "ObjectType = 'NewEventMessage' AND ObjectVersion = '2'"
create_route route-systemcommandresponse-v1-to-events events false \
  "ObjectType = 'SystemCommandResponse' AND ObjectVersion = '1'"
create_route route-newevent-v1-to-events              events false \
  "ObjectType = 'NewEventMessage' AND ObjectVersion = '1'"
create_route route-historyupdate-v1-to-listener "$EP_LISTENER" true \
  "ObjectType = 'HistoryUpdateMessage' AND ObjectVersion = '1' AND SystemGuid = '$SYSTEM_GUID_TARGET'"
create_route route-newevent-v1-to-listener      "$EP_LISTENER" true \
  "ObjectType = 'NewEventMessage' AND ObjectVersion = '1' AND SystemGuid = '$SYSTEM_GUID_TARGET'"
create_route route-heartbeat-to-hotpath         "$EP_HOTPATH"  true \
  "ObjectType = 'HeartbeatRequest' AND SystemGuid = '$SYSTEM_GUID_TARGET'"

echo "Fallback route: enabled"
az iot hub message-route fallback set -n "$HUB" -g "$RG" --enabled true -o none

echo
az iot hub message-route list -n "$HUB" -g "$RG" \
  --query "[].{name:name, endpoint:endpointNames[0], enabled:isEnabled, condition:condition}" -o table
echo
echo "Routing configured. Next: ./scripts/04-export-env.sh"
