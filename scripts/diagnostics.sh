#!/usr/bin/env bash
# Diagnostics for message routing:
#   1. Endpoint health (REST "Get Endpoint Health" through az rest)
#   2. Routing metrics: received, delivered, fallback, orphaned, dropped, incompatible, per endpoint egress
#   3. Current routes and fallback state
# Usage: ./scripts/diagnostics.sh [lookback_minutes]   (default 60)
set -euo pipefail
source "$(dirname "$0")/config.sh"
LOOKBACK="${1:-60}"

hub_id="$(az iot hub show -n "$HUB" -g "$RG" --query id -o tsv)"

echo "=== Endpoint health ==="
# Statuses: healthy, unhealthy (IoT Hub is retrying), dead (retries exhausted), degraded, unknown (no traffic yet).
az rest --method get \
  --url "https://management.azure.com${hub_id}/routingEndpointsHealth?api-version=2023-06-30" \
  --query "value[].{endpoint:endpointId, status:healthStatus, lastKnownError:lastKnownError, lastSuccess:lastSuccessfulSendAttemptTime}" \
  -o table

echo
echo "=== Routing metrics, last $LOOKBACK minutes (Total) ==="
echo "Metrics can take a few minutes to show up after messages are sent."
start="$(date -u -d "-$LOOKBACK minutes" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-"$LOOKBACK"M +%Y-%m-%dT%H:%M:%SZ)"
for m in \
  d2c.telemetry.ingress.success \
  d2c.telemetry.egress.success \
  d2c.telemetry.egress.fallback \
  d2c.telemetry.egress.orphaned \
  d2c.telemetry.egress.dropped \
  d2c.telemetry.egress.invalid \
  d2c.endpoints.egress.builtIn.events \
  d2c.endpoints.egress.eventHubs; do
  total="$(az monitor metrics list --resource "$hub_id" --metric "$m" --start-time "$start" \
    --interval PT1H --aggregation Total \
    --query "sum(value[0].timeseries[0].data[?total != null].total)" -o tsv 2>/dev/null || true)"
  printf '%-40s %s\n' "$m" "${total:-0}"
done

echo
echo "=== Routes ==="
az iot hub message-route list -n "$HUB" -g "$RG" \
  --query "[].{name:name, endpoint:endpointNames[0], enabled:isEnabled}" -o table
echo
echo "=== Fallback ==="
az iot hub message-route fallback show -n "$HUB" -g "$RG" \
  --query "{enabled:isEnabled, endpoint:endpointNames[0]}" -o table
