#!/usr/bin/env bash
# Writes a local .env file (git ignored) with the connection strings used by the Python tools.
# The hostnames in these strings resolve to the private endpoints only from the spoke, the hub or over the VPN.
set -euo pipefail
source "$(dirname "$0")/config.sh"

device_cs="$(az iot hub device-identity connection-string show -n "$HUB" -d "$DEVICE_ID" --query connectionString -o tsv)"
# Event Hub compatible connection string of the built-in "events" endpoint (includes EntityPath).
builtin_cs="$(az iot hub connection-string show -n "$HUB" --default-eventhub --policy-name service --query connectionString -o tsv)"
listener_cs="$(listen_rule_cs "$EH_LISTENER")"
hotpath_cs="$(listen_rule_cs "$EH_HOTPATH")"

for v in device_cs builtin_cs listener_cs hotpath_cs; do
  [[ -n "${!v}" ]] || { echo "Empty value for $v" >&2; exit 1; }
done

umask 077
cat > "$ENV_FILE" <<ENV
DEVICE_CONNECTION_STRING=$device_cs
BUILTIN_EVENTS_CONNECTION_STRING=$builtin_cs
LISTENER_CONNECTION_STRING=$listener_cs
HOTPATH_CONNECTION_STRING=$hotpath_cs
SYSTEM_GUID_TARGET=$SYSTEM_GUID_TARGET
SYSTEM_GUID_OTHER=$SYSTEM_GUID_OTHER
ENV
echo "Wrote $ENV_FILE (contains secrets, do not commit it)."
