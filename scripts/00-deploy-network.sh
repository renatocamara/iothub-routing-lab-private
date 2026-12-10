#!/usr/bin/env bash
# Creates the lab spoke and peers it with the existing hub:
#   - resource group and spoke VNet with a private endpoint subnet
#   - spoke DNS pointing to the hub Private DNS Resolver (SPOKE_DNS_SERVER)
#   - hub -> spoke peering with gateway transit (written in the HUB subscription)
#   - spoke -> hub peering using the hub VPN gateway
set -euo pipefail
source "$(dirname "$0")/config.sh"

echo "Resource group: $RG ($LOCATION)"
az group create -n "$RG" -l "$LOCATION" -o none

echo "Spoke VNet: $SPOKE_VNET $SPOKE_PREFIX (subnet $PE_SUBNET $PE_SUBNET_PREFIX)"
dns_args=()
[[ -n "$SPOKE_DNS_SERVER" ]] && dns_args=(--dns-servers "$SPOKE_DNS_SERVER")
az network vnet create -g "$RG" -n "$SPOKE_VNET" -l "$LOCATION" --address-prefixes "$SPOKE_PREFIX" \
  --subnet-name "$PE_SUBNET" --subnet-prefixes "$PE_SUBNET_PREFIX" ${dns_args[@]+"${dns_args[@]}"} -o none

echo "Peering hub -> spoke (subscription $HUB_SUBSCRIPTION, allow gateway transit)"
az network vnet peering create --subscription "$HUB_SUBSCRIPTION" -g "$HUB_RG" --vnet-name "$HUB_VNET" \
  -n "$PEER_HUB_TO_SPOKE" --remote-vnet "$SPOKE_VNET_ID" \
  --allow-vnet-access --allow-forwarded-traffic --allow-gateway-transit -o none

echo "Peering spoke -> hub (use remote gateways)"
az network vnet peering create -g "$RG" --vnet-name "$SPOKE_VNET" \
  -n "$PEER_SPOKE_TO_HUB" --remote-vnet "$HUB_VNET_ID" \
  --allow-vnet-access --allow-forwarded-traffic --use-remote-gateways -o none

az network vnet peering list -g "$RG" --vnet-name "$SPOKE_VNET" \
  --query "[].{name:name, state:peeringState, useRemoteGateways:useRemoteGateways}" -o table
echo
echo "Reminder: without BGP, add $SPOKE_PREFIX to the remote networks of your on-premises VPN device."
echo "Next: ./scripts/01-deploy-infra.sh"
