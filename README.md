# IoT Hub message routing lab

A small, disposable, fully private lab that reproduces common Azure IoT Hub message routing problems **without any physical device**. A Python script plays the device, custom routes send messages to Event Hubs endpoints, and a consumer shows exactly which endpoint received each message.

Use it to answer questions like:

- Why did messages stop arriving at the built-in `events` endpoint after I added routes?
- Why does my route never match, even though the device sends `ObjectType`?
- What does it look like when a custom endpoint goes unhealthy?

## What gets deployed

Everything is private. The lab is a spoke VNet peered to an existing hub that already has a site to site VPN to your network, and IoT Hub and Event Hubs are only reachable through private endpoints in that spoke. You run the simulator and the consumer from your own machine, over the VPN.

```mermaid
flowchart LR
    subgraph OnPrem["Your network"]
        D["Simulated device<br/>src/send_messages.py"]
        C["Consumer<br/>src/consume.py"]
    end
    subgraph Hub["Hub VNet (existing)"]
        GW["VPN gateway"]
        R["Private DNS Resolver<br/>inbound endpoint"]
    end
    subgraph Spoke["Lab spoke VNet"]
        PE1["PE IoT Hub<br/>(+ built-in events)"]
        PE2["PE Event Hubs"]
    end
    D -- "S2S VPN" --> GW
    C -- "S2S VPN" --> GW
    GW -- "peering, gateway transit" --> PE1
    GW --> PE2
    PE1 --> H["IoT Hub S1<br/>public access disabled"]
    PE2 --> E["Event Hubs Standard<br/>listener, hotpath"]
    H -- "routes, managed identity<br/>(trusted service)" --> E
```

| Resource | Purpose |
| --- | --- |
| Resource group `rg-iothub-routing-lab-<suffix>` | Holds everything the lab owns |
| Spoke VNet (default `10.40.0.0/16`, private endpoints in `10.40.0.0/24`) with `snet-private-endpoints` | Private endpoints, DNS set to the hub resolver |
| Peerings hub to spoke (gateway transit) and spoke to hub (use remote gateways) | Reach the spoke from your network through the hub VPN gateway |
| IoT Hub `iothub-routing-lab-<suffix>` (S1) with system assigned identity | Routing under test, public network access disabled |
| Device identity `sim-device-01` | Logical device used by the simulator |
| Event Hubs namespace (Standard) with event hubs `listener` and `hotpath` | Custom routing endpoints, firewall denies public traffic |
| Private endpoints for IoT Hub and Event Hubs | A records registered in the central `privatelink.azure-devices.net` and `privatelink.servicebus.windows.net` zones |

Design notes, all from the public documentation:

- Event Hubs uses the Standard tier because private endpoints are not supported in Basic.
- With the Event Hubs firewall closed, IoT Hub can only deliver to it as a **trusted Microsoft service**, which requires a managed identity on the hub with a data role on the namespace. So the custom endpoints are identity based (`--identity [system]`), not connection string based.
- The IoT Hub private endpoint also covers the built-in Event Hub compatible endpoint (the `servicebus.windows.net` FQDN), so the consumer reads `events` privately too.

### Routes

The routes mirror a typical migration: the old routes to `events` are kept but disabled, and new routes send a subset of messages, filtered by `SystemGuid`, to custom endpoints.

| Route | Condition | Endpoint | Enabled |
| --- | --- | --- | --- |
| route-historyupdate-v1-to-events | `ObjectType = 'HistoryUpdateMessage' AND ObjectVersion = '1'` | events | false |
| route-newevent-v2-to-events | `ObjectType = 'NewEventMessage' AND ObjectVersion = '2'` | events | false |
| route-systemcommandresponse-v1-to-events | `ObjectType = 'SystemCommandResponse' AND ObjectVersion = '1'` | events | false |
| route-newevent-v1-to-events | `ObjectType = 'NewEventMessage' AND ObjectVersion = '1'` | events | false |
| route-historyupdate-v1-to-listener | `... ObjectVersion = '1' AND SystemGuid = '<target guid>'` | ep-listener | true |
| route-newevent-v1-to-listener | `... ObjectVersion = '1' AND SystemGuid = '<target guid>'` | ep-listener | true |
| route-heartbeat-to-hotpath | `ObjectType = 'HeartbeatRequest' AND SystemGuid = '<target guid>'` | ep-hotpath | true |
| fallback | messages that match no route | events | true |

The `SystemGuid` values in `scripts/config.sh` are placeholders (`11111111-...` is the target system, `aaaaaaaa-...` is "some other system"). Override them with `LAB_SYSTEM_GUID` and `LAB_SYSTEM_GUID_OTHER` if you want.

## Prerequisites

Azure side:

- A hub VNet with a VPN gateway and a working site to site connection to your network
- Central private DNS zones `privatelink.azure-devices.net` and `privatelink.servicebus.windows.net`, resolvable through a Private DNS Resolver inbound endpoint (or another DNS server) in the hub
- Permissions: Contributor and User Access Administrator (for the role assignment) on the lab subscription, permission to create peerings on the hub VNet, and to write records in the central zones (for example Private DNS Zone Contributor)

Your network:

- The spoke prefix added to the remote networks of your VPN device. Without BGP the device does not learn it automatically.
- Your DNS forwarding `privatelink.azure-devices.net` and `privatelink.servicebus.windows.net` (or simply `azure-devices.net` and `servicebus.windows.net`) to the resolver inbound IP, so the public names resolve to the private endpoint IPs

Tools:

- Bash with the [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli); the deploy script installs or upgrades the `azure-iot` extension
- Python 3.9+ with `venv`

Tested with Azure CLI 2.94.1 and the `azure-iot` extension 1.0.0, from Git Bash and from WSL (Ubuntu 24.04 and 26.04).

### Running on Windows: Git Bash or WSL

Both work. Pick one and run everything (scripts, venv, consumer) from it, because each one has its own Azure CLI login and its own Python.

| | Git Bash | WSL (Ubuntu) |
| --- | --- | --- |
| Azure CLI | The Windows `az`, already signed in | A separate Linux `az`: run `az login --tenant <tenant id>` and `az account set` inside WSL |
| Path conversion | `scripts/config.sh` sets `MSYS_NO_PATHCONV=1` so `/subscriptions/...` IDs are not turned into Windows paths | Not needed |
| Python venv | `python -m venv .venv` then `source .venv/Scripts/activate` | Install venv support first: `sudo apt install python3-full python3-venv`, then `python3 -m venv .venv-wsl` and `source .venv-wsl/bin/activate` |

A venv created on Windows does not work in WSL and the other way around, so give each one its own folder (`.venv*/` is in `.gitignore`). On recent Ubuntu releases the system Python refuses `pip install` outside a venv, and without `python3-venv` the venv is created without pip.

Cost: IoT Hub S1, Event Hubs Standard and two private endpoints are billed while they exist. Run the cleanup script when you are done.

## Quick start

```bash
az login --tenant <your tenant id>
az account set --subscription <lab subscription id>

# Environment specific values (git ignored)
cp lab.local.env.example lab.local.env
#   edit lab.local.env: suffix, lab subscription, spoke prefix, hub VNet, DNS zones, resolver IP

# Python dependencies (see "Running on Windows" for the Git Bash and WSL variants)
python3 -m venv .venv
source .venv/bin/activate
pip install -r src/requirements.txt

# Make the scripts executable (only needed once, git keeps the bit after you commit it)
chmod +x scripts/*.sh scripts/scenarios/*.sh

./scripts/00-deploy-network.sh       # spoke VNet and peerings
./scripts/01-deploy-infra.sh         # IoT Hub, device, Event Hubs, role for the hub identity
./scripts/02-private-endpoints.sh    # private endpoints, DNS records, public access off
./scripts/03-configure-routing.sh    # identity based endpoints, routes, fallback
./scripts/04-export-env.sh           # .env with connection strings for the Python tools
```

Before sending anything, check from your machine that the names resolve to private IPs (the script `02-private-endpoints.sh` prints them):

```bash
nslookup iothub-routing-lab-<suffix>.azure-devices.net
nslookup ehns-routing-lab-<suffix>.servicebus.windows.net
```

`04-export-env.sh` writes a `.env` file with connection strings for the Python tools. It is in `.gitignore`, keep it out of source control.

Open a second terminal (same shell type, same folder, venv activated) and leave the consumer running. The scenario scripts pause until you press Enter, so start it first:

```bash
python3 src/consume.py --endpoint all --seconds 300
```

Each received message is printed with the endpoint that delivered it, the routing fields, and where those fields were found (`fields=app` for application properties, `fields=body` for the JSON body).

## Scenarios

### 1. Matched messages disappear from built-in events

```bash
./scripts/scenarios/scenario-1-builtin-starvation.sh
```

The script sends one message per row of the routing table above, with `ObjectType`, `ObjectVersion` and `SystemGuid` as application properties.

Expected result:

| Message | Delivered to |
| --- | --- |
| HistoryUpdateMessage v1, target guid | listener only |
| NewEventMessage v1, target guid | listener only |
| HeartbeatRequest, target guid | hotpath only |
| NewEventMessage v2, target guid | builtin (fallback) |
| SystemCommandResponse v1, target guid | builtin (fallback) |
| HistoryUpdateMessage v1, other guid | builtin (fallback) |
| HeartbeatRequest, other guid | builtin (fallback) |

Why: once any route exists, the built-in endpoint only receives what a route sends to it, plus what the fallback route catches. The fallback route only catches messages that match **no** route. So a reader of `events` stops seeing every message that now matches a custom route.

Fix and compare:

```bash
./scripts/scenarios/scenario-1-builtin-starvation.sh --apply-fix   # enables explicit routes to events
./scripts/scenarios/scenario-1-builtin-starvation.sh               # listener messages now also reach builtin
./scripts/scenarios/scenario-1-builtin-starvation.sh --revert
```

A message that matches several routes is delivered to each of their endpoints (once per endpoint), so enabling a route to `events` with the same condition makes the message go to both places.

The only options of this scenario are `--apply-fix`, `--revert` and `--use-cli` (the `--break` / `--fix` options belong to scenario 3). To send with the CLI simulator instead of Python, add `--use-cli`. It uses `az iot device simulate` with `--properties "ObjectType=...;ObjectVersion=...;SystemGuid=..."`.

### 2. Routing fields in the body instead of application properties

```bash
./scripts/scenarios/scenario-2-body-vs-properties.sh
```

The script adds a route that queries the body (`$body.ObjectType = 'NewEventMessage' AND ...`) and then sends the same message twice with the fields only in the JSON body:

| Step | Message | Expected |
| --- | --- | --- |
| 1 | body only, no `contentType` / `contentEncoding` | does not match the `$body` route; appears on builtin through fallback with `ct=-` |
| 2 | body only, `contentType=application/json`, `contentEncoding=utf-8` | matches the `$body` route; appears on listener with `ct=application/json` |

Also notice that neither message matches the original property based routes: a query on `ObjectType` reads application properties, not the body.

Routing can only evaluate body queries when the message sets content type `application/json` and a UTF content encoding (UTF-8, UTF-16 or UTF-32). With the CLI you set them as system properties:

```bash
az iot device send-d2c-message -n <hub> -d sim-device-01 \
  --props '$.ct=application/json;$.ce=utf-8' \
  --data '{"ObjectType":"NewEventMessage","ObjectVersion":"1","SystemGuid":"11111111-2222-3333-4444-555555555555"}'
```

Remove the extra route with `--revert`.

### 3. Unhealthy custom endpoint

This one needs time between the steps. Keep the consumer listening for the whole run:

```bash
python3 src/consume.py --endpoint all --seconds 1200
```

Then, in the other terminal:

```bash
./scripts/scenarios/scenario-3-unhealthy-endpoint.sh --break   # removes the Data Sender role from the hub identity
# wait 5 to 10 minutes: the role removal takes time to reach IoT Hub
./scripts/scenarios/scenario-3-unhealthy-endpoint.sh           # sends 5 heartbeats and runs diagnostics
./scripts/scenarios/scenario-3-unhealthy-endpoint.sh --fix     # grants the role again (and recreates what is missing)
```

Running `--break`, the send and `--fix` back to back usually does not reproduce anything, because IoT Hub is still sending with the permissions it had a moment ago.

Expected result:

- After the send, the heartbeats do not show up on `hotpath` nor on `builtin`. They are not redirected to `events`, because fallback only handles messages that match no route.
- `diagnostics.sh` shows `d2c.telemetry.ingress.success` growing while `d2c.telemetry.egress.success` and `d2c.endpoints.egress.eventHubs` do not. This is the reliable signal.
- After `--fix`, the messages IoT Hub was retrying are delivered to `hotpath` (it can take a few minutes).
- Endpoint health can report `unhealthy` or `dead` with a `lastKnownError`, but in our runs it stayed `unknown` the whole time, even with messages delivered. Do not rely on it alone.

Use `--break delete-event-hub` to simulate a missing destination instead of a permission problem (`--fix` recreates it; run `./scripts/04-export-env.sh` again afterwards). Losing the role or the trusted service exception after a migration is a realistic way to end up here.

## Diagnostics

```bash
./scripts/diagnostics.sh 60    # lookback in minutes
```

It prints:

1. **Endpoint health** from the [Get Endpoint Health](https://learn.microsoft.com/rest/api/iothub/iothubresource/getendpointhealth) REST API (called with `az rest`). Statuses: `healthy`, `unhealthy` (IoT Hub is retrying), `dead` (retries exhausted), `degraded`, `unknown` (no traffic yet). In this lab it often stays `unknown` even while messages flow, so read it together with the metrics below.
2. **Routing metrics**

   | Metric | Meaning |
   | --- | --- |
   | `d2c.telemetry.ingress.success` | Messages received from devices |
   | `d2c.telemetry.egress.success` | Messages delivered to endpoints |
   | `d2c.telemetry.egress.fallback` | Messages delivered through the fallback route |
   | `d2c.telemetry.egress.orphaned` | Messages that matched no route (fallback disabled) |
   | `d2c.telemetry.egress.dropped` | Messages dropped because the endpoint was dead |
   | `d2c.telemetry.egress.invalid` | Messages incompatible with the endpoint |
   | `d2c.endpoints.egress.builtIn.events` | Messages delivered to built-in events |
   | `d2c.endpoints.egress.eventHubs` | Messages delivered to Event Hub endpoints |

   Metrics can take a few minutes to appear. Comparing `ingress.success` with `egress.success` and the per endpoint egress counters is the quickest way to see messages that arrived but were not delivered.
3. Current routes and fallback state.

Other useful tools:

- Portal: **IoT Hub > Hub settings > Message routing > Test all routes** lets you paste a body, app properties and system properties and shows which routes match.
- CLI: `az iot hub message-route test` does the same from the command line.
- Diagnostic settings: enable the **Routes** resource log category to see events such as `RouteEvaluationError`, `UndefinedRouteEvaluation`, `EndpointUnhealthy` and `EndpointDead`.

## Cleanup

```bash
./scripts/99-cleanup.sh
```

Removes the private endpoint DNS records from the central zones, deletes the hub side peering and the lab resource group (asks for confirmation, use `--yes` to skip), and removes the local `.env`. Remove the spoke prefix from your VPN device afterwards.

## Repository layout

```
.
├── lab.local.env.example              template for your environment values
├── scripts/
│   ├── config.sh                      shared settings and helpers (reads lab.local.env)
│   ├── 00-deploy-network.sh           resource group, spoke VNet, peerings with the hub
│   ├── 01-deploy-infra.sh             IoT Hub with managed identity, device, Event Hubs, role
│   ├── 02-private-endpoints.sh        private endpoints, central DNS records, public access off
│   ├── 03-configure-routing.sh        identity based endpoints, routes, fallback
│   ├── 04-export-env.sh               writes .env for the Python tools
│   ├── diagnostics.sh                 endpoint health, routing metrics, routes
│   ├── 99-cleanup.sh                  DNS records, hub peering, resource group
│   └── scenarios/
│       ├── scenario-1-builtin-starvation.sh
│       ├── scenario-2-body-vs-properties.sh
│       └── scenario-3-unhealthy-endpoint.sh
└── src/
    ├── send_messages.py               simulated device (azure-iot-device)
    ├── consume.py                     reader for builtin, listener, hotpath (azure-eventhub)
    └── requirements.txt
```

## Notes

- `scripts/02-private-endpoints.sh` disables public network access on Event Hubs and keeps the trusted services exception, which is what lets IoT Hub deliver through its managed identity. The namespace may still report `defaultAction: Allow`; with public access disabled that does not open anything. The consumer authenticates with a Listen SAS rule, over the private endpoint.
- New IoT hubs created with recent Azure CLI versions have local (SAS) authentication disabled by default. `01-deploy-infra.sh` passes `--disable-local-auth false`, because the simulated device and the consumer use SAS connection strings.
- The control plane (az commands that go through Azure Resource Manager) keeps working from anywhere. Data plane calls, such as `az iot hub device-identity` or `az iot device simulate`, need the private path once public access is off.
- The consumer uses the `$Default` consumer group. If another reader uses the same group on the same endpoint, partitions are shared and each reader only sees part of the traffic. Use a dedicated consumer group per application when your Event Hubs tier allows it.
- Routed messages are limited to 256 KB.

## References

- [Use IoT Hub message routing to send device-to-cloud messages to Azure services](https://learn.microsoft.com/azure/iot-hub/iot-hub-devguide-messages-d2c)
- [IoT Hub message routing query syntax](https://learn.microsoft.com/azure/iot-hub/iot-hub-devguide-routing-query-syntax)
- [Troubleshoot message routing](https://learn.microsoft.com/azure/iot-hub/troubleshoot-message-routing)
- [Create and delete routes and endpoints by using the Azure CLI](https://learn.microsoft.com/azure/iot-hub/how-to-routing-azure-cli)
- [az iot hub message-route](https://learn.microsoft.com/cli/azure/iot/hub/message-route) and [az iot hub message-endpoint](https://learn.microsoft.com/cli/azure/iot/hub/message-endpoint)
- [az iot device simulate / send-d2c-message](https://learn.microsoft.com/cli/azure/iot/device)
- [Monitoring Azure IoT Hub data reference](https://learn.microsoft.com/azure/iot-hub/monitor-iot-hub-reference)
- [Iot Hub Resource: Get Endpoint Health](https://learn.microsoft.com/rest/api/iothub/iothubresource/getendpointhealth)
- [Choose the right IoT Hub tier](https://learn.microsoft.com/azure/iot-hub/iot-hub-scaling)
- [IoT Hub support for virtual networks with Azure Private Link](https://learn.microsoft.com/azure/iot-hub/virtual-network-support)
- [Managing public network access for your IoT hub](https://learn.microsoft.com/azure/iot-hub/iot-hub-public-network-access)
- [Allow access to Azure Event Hubs namespaces via private endpoints](https://learn.microsoft.com/azure/event-hubs/private-link-service)
- [az eventhubs namespace network-rule-set](https://learn.microsoft.com/cli/azure/eventhubs/namespace/network-rule-set)
