#!/usr/bin/env bash
# Shared settings and helpers for every lab script. Sourced by the other scripts, do not run it directly.
# Environment specific values (subscriptions, hub network) live in lab.local.env at the repo root
# (git ignored). Copy lab.local.env.example to lab.local.env and fill it in.

# Git Bash on Windows: keep /subscriptions/... resource IDs from being converted to Windows paths
export MSYS_NO_PATHCONV=1

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ -f "$REPO_ROOT/lab.local.env" ]] && source "$REPO_ROOT/lab.local.env"

require() {
  for v in "$@"; do
    [[ -n "${!v:-}" ]] || { echo "Missing $v. Set it in lab.local.env (see lab.local.env.example)." >&2; exit 1; }
  done
}
require LAB_SUFFIX LAB_SUBSCRIPTION HUB_SUBSCRIPTION HUB_RG HUB_VNET DNS_ZONES_SUBSCRIPTION DNS_ZONES_RG

# ---- Lab (spoke) subscription ------------------------------------------------------------------
# Every lab command runs against the current az subscription, so it must be the lab one.
current_sub="$(az account show --query id -o tsv)"
if [[ "$current_sub" != "$LAB_SUBSCRIPTION" ]]; then
  echo "az is on subscription $current_sub, expected $LAB_SUBSCRIPTION. Run: az account set -s $LAB_SUBSCRIPTION" >&2
  exit 1
fi

LOCATION="${LAB_LOCATION:-eastus2}"
RG="${LAB_RG:-rg-iothub-routing-lab-$LAB_SUFFIX}"
HUB="${LAB_HUB:-iothub-routing-lab-$LAB_SUFFIX}"
# S1: private endpoints are documented for Basic/Standard hubs; Free is not used here.
HUB_SKU="${LAB_HUB_SKU:-S1}"
DEVICE_ID="${LAB_DEVICE:-sim-device-01}"

# Event Hubs Standard: the Basic tier does not support private endpoints.
EH_NS="${LAB_EH_NS:-ehns-routing-lab-$LAB_SUFFIX}"
EH_SKU="Standard"
EH_LISTENER="listener"   # plays the role of the custom "listener" endpoint
EH_HOTPATH="hotpath"     # plays the role of the custom "hot path" endpoint
EP_LISTENER="ep-listener"
EP_HOTPATH="ep-hotpath"

# ---- Spoke network ----------------------------------------------------------------------------
SPOKE_VNET="${LAB_SPOKE_VNET:-vnet-iothub-routing-lab-$LAB_SUFFIX}"
SPOKE_PREFIX="${LAB_SPOKE_PREFIX:-10.40.0.0/16}"
PE_SUBNET="snet-private-endpoints"
PE_SUBNET_PREFIX="${LAB_PE_SUBNET_PREFIX:-10.40.0.0/24}"
# DNS server for the spoke: the inbound endpoint of the Private DNS Resolver in the hub.
# Leave empty to keep Azure provided DNS (then the spoke must be linked to the zones some other way).
SPOKE_DNS_SERVER="${SPOKE_DNS_SERVER:-}"

HUB_VNET_ID="/subscriptions/$HUB_SUBSCRIPTION/resourceGroups/$HUB_RG/providers/Microsoft.Network/virtualNetworks/$HUB_VNET"
SPOKE_VNET_ID="/subscriptions/$LAB_SUBSCRIPTION/resourceGroups/$RG/providers/Microsoft.Network/virtualNetworks/$SPOKE_VNET"
PEER_HUB_TO_SPOKE="peer-$HUB_VNET-to-$SPOKE_VNET"
PEER_SPOKE_TO_HUB="peer-$SPOKE_VNET-to-$HUB_VNET"

# Central private DNS zones (ALZ style). Private endpoints register their A records here.
zone_id() { echo "/subscriptions/$DNS_ZONES_SUBSCRIPTION/resourceGroups/$DNS_ZONES_RG/providers/Microsoft.Network/privateDnsZones/$1"; }
ZONE_IOTHUB="privatelink.azure-devices.net"
ZONE_SERVICEBUS="privatelink.servicebus.windows.net"   # Event Hubs and the IoT Hub built-in endpoint

# Placeholder SystemGuid values. These are NOT real customer identifiers.
SYSTEM_GUID_TARGET="${LAB_SYSTEM_GUID:-11111111-2222-3333-4444-555555555555}"
SYSTEM_GUID_OTHER="${LAB_SYSTEM_GUID_OTHER:-aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee}"

ENV_FILE="$REPO_ROOT/.env"
PYTHON="${PYTHON:-python3}"

# ---- Helpers ----------------------------------------------------------------------------------
hub_id()      { az iot hub show -n "$HUB" -g "$RG" --query id -o tsv; }
hub_mi()      { az iot hub show -n "$HUB" -g "$RG" --query identity.principalId -o tsv; }
eh_ns_id()    { az eventhubs namespace show -n "$EH_NS" -g "$RG" --query id -o tsv; }

listen_rule_cs() {  # connection string the consumer uses to read an event hub
  az eventhubs eventhub authorization-rule keys list --name consumer-listen --eventhub-name "$1" \
    --namespace-name "$EH_NS" -g "$RG" --query primaryConnectionString -o tsv
}

create_event_hub() {  # event hub plus a Listen rule for the consumer (IoT Hub sends with its managed identity)
  az eventhubs eventhub create -n "$1" --namespace-name "$EH_NS" -g "$RG" --partition-count 2 -o none
  az eventhubs eventhub authorization-rule create -n consumer-listen --eventhub-name "$1" \
    --namespace-name "$EH_NS" -g "$RG" --rights Listen -o none
}

grant_hub_sender() {  # lets the IoT Hub managed identity send to the Event Hubs namespace
  az role assignment create --assignee-object-id "$(hub_mi)" --assignee-principal-type ServicePrincipal \
    --role "Azure Event Hubs Data Sender" --scope "$(eh_ns_id)" -o none
}

wait_for_consumer() {  # optional argument: how long the consumer should listen, in seconds
  echo "Start the consumer in another terminal first:"
  echo "  python3 src/consume.py --endpoint all --seconds ${1:-300}"
  read -r -p "Press Enter when the consumer is listening "
}
