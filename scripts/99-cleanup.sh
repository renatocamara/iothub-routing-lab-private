#!/usr/bin/env bash
# Deletes everything the lab created:
#   - private endpoint DNS zone groups (removes the A records from the central zones)
#   - hub -> spoke peering in the hub subscription
#   - the lab resource group (spoke VNet, private endpoints, IoT Hub, Event Hubs)
# Usage: ./scripts/99-cleanup.sh [--yes]
set -euo pipefail
source "$(dirname "$0")/config.sh"

if [[ "${1:-}" != "--yes" ]]; then
  read -r -p "Delete resource group '$RG', its private DNS records and the hub peering? (y/N) " answer
  [[ "$answer" =~ ^[yY]$ ]] || { echo "Cancelled."; exit 0; }
fi

for pe in "pe-$HUB" "pe-$EH_NS"; do
  echo "Removing DNS zone group of $pe"
  az network private-endpoint dns-zone-group delete -g "$RG" --endpoint-name "$pe" -n default -o none 2>/dev/null || true
done

echo "Removing hub peering $PEER_HUB_TO_SPOKE"
az network vnet peering delete --subscription "$HUB_SUBSCRIPTION" -g "$HUB_RG" --vnet-name "$HUB_VNET" \
  -n "$PEER_HUB_TO_SPOKE" -o none 2>/dev/null || true

az group delete -n "$RG" --yes --no-wait
rm -f "$ENV_FILE"
echo "Deletion started for $RG. Check progress with: az group show -n $RG"
echo "Remember to remove $SPOKE_PREFIX from your on-premises VPN device if you added it."
