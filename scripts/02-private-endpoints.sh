#!/usr/bin/env bash
# Makes the lab private:
#   - private endpoint for IoT Hub (group iotHub). Its DNS zone group registers both the hub FQDN
#     (privatelink.azure-devices.net) and the built-in Event Hub compatible endpoint
#     (privatelink.servicebus.windows.net) in the central zones.
#   - private endpoint for the Event Hubs namespace (group namespace)
#   - IoT Hub public network access disabled
#   - Event Hubs firewall: deny by default, no IP rules, trusted Microsoft services allowed
#     (IoT Hub reaches the namespace as a trusted service with its managed identity)
set -euo pipefail
source "$(dirname "$0")/config.sh"

create_pe() {  # name resource_id group_id zone...
  local name="$1" rid="$2" group="$3"; shift 3
  echo "Private endpoint $name ($group)"
  az network private-endpoint create -g "$RG" -n "$name" -l "$LOCATION" \
    --vnet-name "$SPOKE_VNET" --subnet "$PE_SUBNET" \
    --private-connection-resource-id "$rid" --group-id "$group" --connection-name "$name-conn" -o none
  local first=1
  for zone in "$@"; do
    local verb=add; [[ $first -eq 1 ]] && verb=create
    echo "  DNS zone group: $zone"
    az network private-endpoint dns-zone-group "$verb" -g "$RG" --endpoint-name "$name" -n default \
      --private-dns-zone "$(zone_id "$zone")" --zone-name "${zone//./-}" -o none
    first=0
  done
}

create_pe "pe-$HUB"   "$(hub_id)"   iotHub    "$ZONE_IOTHUB" "$ZONE_SERVICEBUS"
create_pe "pe-$EH_NS" "$(eh_ns_id)" namespace "$ZONE_SERVICEBUS"

echo "IoT Hub: public network access Disabled"
az iot hub update -n "$HUB" -g "$RG" --set properties.publicNetworkAccess=Disabled -o none

echo "Event Hubs: default action Deny, trusted Microsoft services allowed"
az eventhubs namespace network-rule-set update -g "$RG" --namespace-name "$EH_NS" \
  --public-network-access Disabled --default-action Deny --enable-trusted-service-access true -o none

echo
echo "A records registered by the private endpoints:"
for pe in "pe-$HUB" "pe-$EH_NS"; do
  az network private-endpoint dns-zone-group show -g "$RG" --endpoint-name "$pe" -n default \
    --query "privateDnsZoneConfigs[].recordSets[].{fqdn:fqdn, ip:ipAddresses[0]}" -o table
done
echo
echo "From your network (over the VPN), these names must resolve to the private IPs above."
echo "Next: ./scripts/03-configure-routing.sh"
