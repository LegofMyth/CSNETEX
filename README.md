# CSE 160 — Computer Networks

# Introduction

This skeleton code is the basis for the CSE160 network project. Additional documentation on what is expected will be provided as the school year continues.

# General Information

## Data Structures

There are two data structures included into the project design to help with the assignment. See `dataStructures/interfaces/` for the header information of these structures.

- **Hashmap** — This is for anything that needs to retrieve a value based on a key.
- **List** — The list is designed to have pushfront and pushback capabilities. For the most part, you can stick with an array or even a QueueC (FIFO), which are more robust.

## General Libraries

`/lib/interfaces`

- **CommandHandler** — CommandHandler is what interfaces with TOSSIM. Commands are sent to this function, and based on the parameters passed, an event is fired.
- **SimpleSend** — This is a wrapper of the lower-level sender in TinyOS. The features included are a basic queuing mechanism and some small delays to prevent collisions. Do not change the delays. You can duplicate SimpleSendC to use a different AM type or possibly rewire it.
- **Transport** — There is only the interface of Transport included. The actual implementation of the Transport layer is left to the student as an exercise. For CSE160 this will be Project 3, so don't worry about it now.

## Noise

`/noise/`

This is the "noise" of the network. A heavily noised network will cause issues with packet loss.

- **no_noise.txt** — The supplied baseline noise model.
- **lossy_noise.txt** — A copy of the TinyOS `meyer-heavy.txt` noise trace used to simulate wireless interference in Project 2.

The source of the heavy-noise trace is:

`/opt/tinyos-main/tos/lib/tossim/noise/meyer-heavy.txt`

## Topography

`/topo/`

This folder contains example topographies of the network and how they are connected to each other. Be sure to try additional networks when testing your code since additional ones will be added when grading.

- **long_line.topo** — A line of 19 motes that have bidirectional links.
- **example.topo** — A slightly more complex connection.

Each line has three values: the source node, the destination node, and the gain.

A line written as:

```text
1 2 -53
```

denotes a one-way connection from 1 to 2. To make it bidirectional, also include:

```text
2 1 -53
```

# Running Simulations

The following is an example of a simulation script provided with the project.

```python
from TestSim import TestSim

def main():
    # Get simulation ready to run.
    s = TestSim();

    # Before we do anything, simulate the network off.
    s.runTime(1);

    # Load the layout of the network.
    s.loadTopo("long_line.topo");

    # Add a noise model to all motes.
    s.loadNoise("no_noise.txt");

    # Turn on all sensors.
    s.bootAll();

    # Add the main channels.
    # These channels are declared in includes/channels.h.
    s.addChannel(s.COMMAND_CHANNEL);
    s.addChannel(s.GENERAL_CHANNEL);

    # After sending a ping, simulate a little
    # to prevent collisions.
    s.runTime(1);
    s.ping(1, 2, "Hello, World");
    s.runTime(1);

    s.ping(1, 10, "Hi!");
    s.runTime(1);

if __name__ == '__main__':
    main()
```

---

# Project 2 — Distance Vector Routing

## Project Overview

Project 2 extends our Project 1 implementation of Flooding and Neighbor Discovery by adding Distance Vector routing and simplified IP forwarding.

The routing protocol uses the Bellman-Ford algorithm to calculate minimum-hop paths between nodes.

Each node maintains a routing table containing destination addresses, next hops, hop-count costs, route validity, and freshness information.

The implementation supports:

- Distance Vector advertisements.
- Bellman-Ford routing updates.
- Split horizon with poison reverse.
- Route expiration and withdrawal.
- Link-failure detection and route recovery.
- Multiple advertisement packets for larger routing tables.
- Multi-hop IP forwarding.
- Routed PING and PINGREPLY.
- TTL expiration and no-route packet dropping.

Unlike Project 1 flooding, Project 2 IP packets are forwarded only through the selected next hop.

## Project 2 Components

### Distance Vector Routing

**RouteP.nc / RouteC.nc**

Implements the Distance Vector routing protocol. RouteP maintains the routing table, processes received advertisements, updates routes using Bellman-Ford, and handles expiration, withdrawals, and poison reverse.

**Route.nc**

Provides an interface for other components to look up routing information, including the next hop and cost for a destination.

**route.h**

Defines shared routing constants and capacity limits.

### IP Forwarding

**IPP.nc / IPC.nc**

Implements simplified IP forwarding. Packets are forwarded through the next hop selected by the routing table.

The IP component preserves the original source, destination, protocol, sequence number, and payload. Intermediate nodes decrease TTL, and packets without usable routes are dropped.

**IP.nc**

Provides the interface for sending and receiving routed packets.

### Supporting Components

**NDiscovery**

Reuses Project 1 Neighbor Discovery to maintain the active one-hop neighbor list.

**Flooding**

Retains Project 1 flooding functionality independently of routed IP packets.

**SimpleSend**

Provides one-hop packet transmission using the existing queued sender.

**Node.nc / NodeC.nc**

Connect the routing, forwarding, neighbor discovery, command handling, and sending components.

## Routing Constants and Capacities

| Parameter | Value |
|---|---|
| Maximum routing table entries | 32 |
| Maximum neighbors | 20 |
| Self-route cost | 0 |
| Direct-neighbor cost | 1 |
| Maximum finite route cost | 15 |
| INFINITY | 16 |
| Routing timer interval | 1,000 ms |
| Learned-route expiration | 180,000 ms |
| Withdrawal retention | 240,000 ms |
| Maximum DV entries per packet | 9 |
| Default IP TTL | 15 |

All usable direct links have a routing cost of 1.

The routing table retains the current valid next hop when another path has the same cost.

Routes requiring 16 or more hops are considered unreachable.

## Routing Design

### Bellman-Ford Updates

When a node receives a DV advertisement from a direct neighbor, it calculates a candidate cost:

`candidateCost = min(16, advertisedCost + 1)`

A newly learned finite route is installed if no valid route exists.

An existing route is replaced when a better finite route becomes available.

Advertisements from the current next hop are processed even when their cost becomes worse or changes to INFINITY.

This prevents nodes from indefinitely retaining stale routes when their current next hop can no longer reach a destination.

### Route Expiration and Withdrawal

Neighbor Discovery continuously identifies active neighbors.

When a direct neighbor disappears, routes depending on that neighbor are invalidated.

Learned routes also expire after 180 seconds without a valid refresh from their selected next hop, even when the next hop itself remains active.

An unreachable route is temporarily retained and advertised with cost 16 for 240 seconds before its table slot can be reclaimed.

A new finite advertisement can restore the route.

### Split Horizon with Poison Reverse

Distance Vector advertisements are created separately for each direct neighbor.

If a node reaches destination D through neighbor N, it advertises destination D to N with cost 16.

Other neighbors receive the actual selected cost.

The self-route is always advertised with cost 0.

This helps prevent two-node routing loops.

### Advertisement Packetization

Each DV packet can contain up to nine destination/cost entries.

When more routes must be advertised, additional packets are sent using routing-table and neighbor cursors.

Omitting a destination from one packet does not mean the destination has become unreachable.

### IP Forwarding

IP looks up the next hop using the routing component.

A source starts with a positive TTL and transmits without decrementing it. Intermediate nodes decrement TTL before forwarding and drop packets when TTL is insufficient.

If no valid route exists, IP drops the packet without falling back to flooding.

PING and PINGREPLY both use this routing mechanism.

## Building Project 2

The implementation uses TinyOS and TOSSIM inside a Docker container.

### Compile

Open the project directory:

```bash
cd /home/cse160
```

Clean the previous build:

```bash
make clean
```

Compile for TOSSIM:

```bash
make micaz sim
```

A successful build reports that the micaz TOSSIM library was built.

### Run Simulations

Python 2 is used for the provided simulation scripts.

To run the main simulation:

```bash
python2 TestSim.py
```

To save the output:

```bash
python2 TestSim.py > simulation.log
```

Run the specific Project 2 test scripts using the commands below.

## Project 2 Simulation Files

### Test Scripts

| File | Purpose |
|---|---|
| TestSim_Project2_Final.py | Four-node routing, ping, partition, recovery |
| TestSim_Project2_Alternate.py | Alternative-path routing and recovery |
| TestSim_Project2_Multipacket.py | Twelve-node multi-packet routing |
| TestSim_Project2_Lossy.py | Lossy-network routing and recovery |
| TestSim_Project2_TTL.py | Packet TTL expiration |

`TestSim.py` remains the main simulation script.

`TestSim_working_backup.py` preserves an earlier working version of the Project 1 simulation setup.

### Topology Files

| File | Purpose |
|---|---|
| topo/phase3_line.topo | Four-node bidirectional line |
| topo/alternate_path.topo | Five-node alternative-path network |
| topo/multipacket.topo | Twelve-node bidirectional line |
| topo/phase4_lossy.topo | Four-node lossy wireless network |

### Noise Files

| File | Purpose |
|---|---|
| noise/no_noise.txt | Baseline testing |
| noise/lossy_noise.txt | Wireless interference testing |

## Test 1: Four-Node Routing, Partition, and Recovery

**Simulation Script:** `TestSim_Project2_Final.py`

**Topology:** `topo/phase3_line.topo`

**Noise Model:** `noise/no_noise.txt`

### Run Command

```bash
python2 TestSim_Project2_Final.py > project2_final_verification.log
```

### Test Configuration

The topology contains four nodes in a bidirectional line:

`1 -- 2 -- 3 -- 4`

The script allows initial route convergence, sends a normal ping, removes both directions of link 2–3, checks reachability, restores the link, and tests communication again.

The script uses `runTime(30)` before the initial route check and `runTime(45)` after each topology change, with additional intervals for pings and routing-table dumps.

These `runTime()` values control simulator event processing, not elapsed seconds. Actual simulated times are visible in the log.

### Expected Results

- Node 1 reaches Node 4 through Node 2 with cost 3.
- Node 4 reaches Node 1 through Node 3 with cost 3.
- A routed ping and reply succeed.
- Disconnecting Nodes 2 and 3 makes Node 4 unreachable from Node 1.
- Node 1 drops packets without flooding.
- Restoring the link allows routing and communication to recover.
- A reverse-direction ping succeeds.

### Observed Results

- Node 1 learned destination 4 through next hop 2 with cost 3.
- Normal PING/PINGREPLY succeeded in the verified simulation.
- After link removal, destination 4 was marked unreachable.
- Node 1 logged `dropping packet to 4: no route`.
- After restoring the link, Node 1 relearned destination 4 at cost 3.
- Recovery and reverse-direction pings successfully received replies.

**Result: PASS**

## Test 2: Alternative-Path Routing and Recovery

**Simulation Script:** `TestSim_Project2_Alternate.py`

**Topology:** `topo/alternate_path.topo`

**Noise Model:** `noise/no_noise.txt`

### Run Command

```bash
python2 TestSim_Project2_Alternate.py > project2_alternate.log
```

### Test Configuration

Five nodes are connected using these bidirectional links:

- 1–2
- 2–4
- 1–3
- 3–5
- 5–4

Every link has gain -54.0.

After initial convergence, the script removes both directions of link 2–4 while Node 2 remains active.

The link is later restored.

The script uses `runTime(50)` for initial convergence and `runTime(55)` after each topology change, plus intervals for pings and route dumps.

### Expected Results

Initially, Node 1 reaches Node 4 through Node 2 at cost 2.

After removing link 2–4, Node 1 switches to the alternative route:

`1 -- 3 -- 5 -- 4`

The new route has cost 3.

After restoring link 2–4, Node 1 should again prefer the shorter cost-2 route.

### Observed Results

| Stage | Next Hop | Cost | Ping |
|---|---|---|---|
| Initial | 2 | 2 | Reply received |
| Link removed | 3 | 3 | Reply received |
| Link restored | 2 | 2 | Reply received |

The initial PINGREPLY was received at simulated time 0:02:42.

The alternative-path PINGREPLY was received at 0:06:12.

The recovered-route PINGREPLY was received at 0:09:39.

**Result: PASS**

## Test 3: Multi-Packet Distance Vector Advertisements

**Simulation Script:** `TestSim_Project2_Multipacket.py`

**Topology:** `topo/multipacket.topo`

**Noise Model:** `noise/no_noise.txt`

### Run Command

```bash
python2 TestSim_Project2_Multipacket.py > project2_multipacket.log
```

### Test Configuration

The topology contains twelve bidirectional nodes:

`1 -- 2 -- 3 -- 4 -- 5 -- 6 -- 7 -- 8 -- 9 -- 10 -- 11 -- 12`

Every link has gain -54.0.

Since DV advertisements hold at most nine entries, the complete routing information cannot fit into a single advertisement.

The script uses `runTime(150)` before routing-table checks, followed by additional intervals for pings.

### Expected Results

- Node 1 learns Node 12 through Node 2 with cost 11.
- Node 12 learns Node 1 through Node 11 with cost 11.
- Nodes advertise larger routing tables across multiple DV packets.
- Routed PING/PINGREPLY works across eleven hops.
- Omitted entries in individual advertisements do not invalidate unrelated routes.

### Observed Results

Node 1 routing table:

```text
Dest  NextHop  Cost  State
12    2        11    VALID
```

Node 12 routing table:

```text
Dest  NextHop  Cost  State
1     11       11    VALID
```

Node 6 produced DV advertisements containing 3 through 9 entries. The full nine-entry packets and shorter packets demonstrate bounded advertisement sizes.

Node 1 successfully received a PINGREPLY from Node 12 in an earlier run.

Node 12 successfully received a PINGREPLY from Node 1 in the later run.

**Result: PASS**

## Test 4: Split Horizon with Poison Reverse

**Topology:** `topo/alternate_path.topo`

**Noise Model:** `noise/no_noise.txt`

**Recorded Log:** `poison_test.log`

### Test Configuration

Node 1 reaches Node 4 through Node 2 with cost 2.

The implementation prepares different DV advertisements for Nodes 2 and 3.

Temporary debug statements were used during testing to inspect the advertised costs.

### Expected Results

Node 1 advertises destination 4 to Node 2 with cost 16 because Node 2 is its selected next hop.

Node 1 advertises destination 4 to Node 3 with the actual route cost of 2.

### Observed Results

```text
POISON_TEST: Node 1 to 3 destination 4 advertised cost=2
POISON_TEST: Node 1 to 2 destination 4 advertised cost=16
```

These advertisements appeared repeatedly in the simulation.

The log also recorded DV advertisements received by Nodes 2 and 3 from Node 1.

**Result: PASS**

**Reproducibility note:** The detailed `POISON_TEST` debug statements were temporary and were removed from the final `RouteP.nc`. The original `poison_test.log` is retained as evidence. Reproducing the exact per-destination trace requires temporarily enabling equivalent advertisement logging; the current build still performs poison reverse without printing those extra statements.

## Test 5: Lossy-Network Routing and Recovery

**Simulation Script:** `TestSim_Project2_Lossy.py`

**Topology:** `topo/phase4_lossy.topo`

**Noise Model:** `noise/lossy_noise.txt`

### Run Command

```bash
python2 TestSim_Project2_Lossy.py > project2_lossy.log
```

### Test Configuration

Four nodes are connected in a bidirectional line:

`1 -- 2 -- 3 -- 4`

Every link uses gain -68.0.

The noise configuration uses a copy of TinyOS's `meyer-heavy.txt` trace to introduce wireless interference.

The script first checks routing and communication, then removes both directions of link 2–3.

After the network becomes disconnected, the original links are restored.

The script uses `runTime(100)` before the initial route check and `runTime(120)` after each topology change, with additional intervals for pings and route dumps.

### Expected Results

- Node 1 learns Node 4 through Node 2 at cost 3.
- Some messages may be lost under interference.
- The network detects that Node 4 is unreachable after the link failure.
- Node 1 drops pings when no route exists.
- After reconnection and successful DV exchanges, routing recovers.
- PING/PINGREPLY succeeds again.

### Observed Results

Initially, Node 1 learned destination 4 through Node 2 with cost 3.

Two of three initial pings received replies.

After disconnecting Nodes 2 and 3, Node 1 dropped a ping to Node 4 because no route existed.

After link restoration, Node 1 again learned destination 4 through Node 2 at cost 3.

All three recovery pings received replies.

The recovery routing table was observed at approximately simulated time 0:28:47.

### Additional DV Advertisement-Loss Evidence

An earlier experiment used temporary sequence-number debug statements to compare advertisements queued by Node 2 with those received by Node 3.

Recorded results:

| Measurement | Count |
|---|---|
| DV advertisements queued | 252 |
| DV advertisements received | 233 |
| Queued but not observed | 19 |

This difference corresponds to approximately 7.5% of queued advertisements.

Queue acceptance does not prove radio transmission, so these results are not an exact radio packet-loss rate.

The test showed that subsequent advertisements could still arrive and maintain valid routes despite missing earlier ones.

**Supporting Logs:**

- `project2_lossy.log`
- `phase4_dv_trace.log`

**Result: PASS**

## Test 6: TTL Expiration

**Simulation Script:** `TestSim_Project2_TTL.py`

**Topology:** `topo/phase3_line.topo`

**Noise Model:** `noise/no_noise.txt`

### Test Configuration

The four-node topology is:

`1 -- 2 -- 3 -- 4`

Reaching Node 4 from Node 1 requires three hops.

For this test, `IP_DEFAULT_TTL` in `Node.nc` was temporarily changed from 15 to 2.

### Run Commands

Temporarily set the constant in `Node.nc` to:

```c
IP_DEFAULT_TTL = 2
```

Rebuild:

```bash
make clean
make micaz sim
```

Run:

```bash
python2 TestSim_Project2_TTL.py > project2_ttl.log
```

Afterward, restore:

```c
IP_DEFAULT_TTL = 15
```

Then rebuild the final implementation:

```bash
make clean
make micaz sim
```

The TTL test script uses `runTime(40)` to allow initial convergence and `runTime(15)` after sending the ping.

### Expected Results

- Node 1 sends the ping to Node 2.
- Node 2 decreases TTL and forwards to Node 3.
- Node 3 drops the packet because TTL is insufficient for another hop.
- Node 4 does not receive the ping.
- No PINGREPLY is generated.

### Observed Results

```text
0:2:48.173828575 DEBUG (1): Routing Packet - src: 1, dest: 4, seq: 0, next hop: 2, cost: 3

0:2:48.419738901 DEBUG (2): Routing Packet - src: 1, dest: 4, seq: 0, next hop: 3, cost: 2

0:2:48.603500635 DEBUG (3): Node 3 dropping packet to 4: TTL expired
```

No PINGREPLY was observed.

The original TTL of 15 was restored, and the final implementation was successfully rebuilt.

**Result: PASS**

## Implementation Tradeoffs and Limitations

### Periodic Routing Overhead

The routing timer runs once per second and sends staged DV advertisements to neighboring nodes.

This continuously refreshes route information but creates control traffic even when the topology does not change.

Sending updates in stages reduces bursts of traffic but increases the time needed for a complete advertisement round.

### Route Expiration

The 180-second expiration interval tolerates missed control advertisements.

However, stale routing information can remain temporarily after a failure until neighbor detection, a withdrawal, or expiration invalidates it.

### Poison Reverse

Poison reverse reduces the likelihood of two-node routing loops by explicitly advertising unreachable routes back toward their selected next hops.

It does not prevent every temporary routing loop involving three or more nodes.

The routing metric is bounded by INFINITY, and packet TTL limits how far an individual packet can travel.

### Static Storage

The implementation uses fixed-size routing tables, neighbor lists, and bounded packet structures suitable for TinyOS.

When routing tables or send queues reach their capacities, additional work must be handled without overflowing memory.

### Lossy Wireless Links

Periodic advertisements allow valid routing information to be refreshed after occasional missed messages.

The routing metric is based on hop count, not measured delivery probability.

Therefore, the shortest-hop route is not necessarily the most reliable route under heavy interference.

## Project 2 Test Summary

| Test | Expected Behavior | Observed Result |
|---|---|---|
| Four-node line | Multi-hop routing and replies | PASS |
| Network partition | Invalid route and packet drop | PASS |
| Link restoration | Route and ping recovery | PASS |
| Alternative path | Cost 2 → 3 → 2 | PASS |
| Poison reverse | Cost 16 to next hop | PASS |
| Multi-packet DV | Routes beyond 9 entries | PASS |
| Lossy network | Eventual route recovery | PASS |
| TTL expiration | Packet dropped before destination | PASS |

All required functional test categories were demonstrated using TOSSIM.

## Submission Materials

The Project 2 submission should contain:

- The complete working Project 1 and Project 2 source code.
- The original project folder structure and Makefile.
- Python simulation test scripts.
- Topology and noise inputs.
- This README with build instructions and test results.
- Representative test logs or an equivalent results summary.
- The one-page routing design PDF.
- The discussion-question answers PDF.

The submission is packaged into a ZIP archive according to the course instructions.

## Conclusion

Project 2 successfully extends our Project 1 Flooding and Neighbor Discovery implementation with Distance Vector routing and simplified IP forwarding.

The implementation uses Bellman-Ford updates, poison reverse, route expiration, withdrawal handling, and selected next-hop forwarding to support multi-hop communication.

Simulation tests demonstrated shortest-path routing, alternative-path recovery, network partition handling, large routing vectors, lossy-network recovery, and TTL expiration.

The routing and forwarding components are separated to support further development in subsequent CSE 160 projects.