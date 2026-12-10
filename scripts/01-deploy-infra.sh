#!/usr/bin/env bash
# Creates the lab services (still reachable publicly until 02-private-endpoints.sh locks them down):
#   - IoT Hub (S1) with a system assigned managed identity, and one simulated device identity
#   - Event Hubs namespace (Standard) with event hubs "listener" and "hotpath" and Listen rules
#   - "Azure Event Hubs Data Sender" role for the IoT Hub identity on the namespace
set -euo pipefail
source "$(dirname "$0")/config.sh"

echo "Making sure the azure-iot extension is installed and current..."
az extension add --name azure-iot --upgrade --only-show-errors

echo "IoT Hub: $HUB ($HUB_SKU)"
az iot hub create -n "$HUB" -g "$RG" -l "$LOCATION" --sku "$HUB_SKU" --partition-count 2 --disable-local-auth false -o none
echo "IoT Hub system assigned managed identity"
az iot hub identity assign -n "$HUB" -g "$RG" --system-assigned -o none

# Created now, while the hub data plane is still public, so this step works from anywhere.
echo "Device identity: $DEVICE_ID"
az iot hub device-identity create -n "$HUB" -d "$DEVICE_ID" -o none

echo "Event Hubs namespace: $EH_NS ($EH_SKU)"
az eventhubs namespace create -n "$EH_NS" -g "$RG" -l "$LOCATION" --sku "$EH_SKU" -o none
for eh in "$EH_LISTENER" "$EH_HOTPATH"; do
  echo "Event hub: $eh"
  create_event_hub "$eh"
done

echo "Role: Azure Event Hubs Data Sender for the IoT Hub identity"
grant_hub_sender

echo
echo "Services ready. Next: ./scripts/02-private-endpoints.sh"
