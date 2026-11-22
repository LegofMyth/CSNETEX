# CSE 160 — Computer Networks

# Introduction


This codebase began as the CSE 160 network project skeleton and now contains the Project 1 neighbor-discovery and flooding foundation, Project 2 routing and IP forwarding, and Project 3 reliable transport implementation. The project sections below document the design and simulations for each stage.

# General Information

## Data Structures

There are two data structures included into the project design to help with the assignment. See `dataStructures/interfaces/` for the header information of these structures.

- **Hashmap** — This is for anything that needs to retrieve a value based on a key.
- **List** — The list is designed to have pushfront and pushback capabilities. For the most part, you can stick with an array or even a QueueC (FIFO), which are more robust.

## General Libraries

`/lib/interfaces`

- **CommandHandler** — CommandHandler is what interfaces with TOSSIM. Commands are sent to this function, and based on the parameters passed, an event is fired.
- **SimpleSend** — This is a wrapper of the lower-level sender in TinyOS. The features included are a basic queuing mechanism and some small delays to prevent collisions. Do not change the delays. You can duplicate SimpleSendC to use a different AM type or possibly rewire it.

- **Transport** — The transport interface is provided under `lib/interfaces/Transport.nc`. The corresponding reliable transport implementation, including connection setup, DATA delivery, flow control, and closing, is described in the Project 3 section below.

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

---

# Project 3 — Reliable Transport

## Project Overview

Project 3 extends the Project 2 Distance Vector routing and IP forwarding stack with a simplified, connection-oriented, reliable transport layer implemented in TinyOS/nesC. Transport packets are routed through the existing IP component, including across multiple hops.

The implementation includes:

- Three-way connection establishment using SYN, SYN-ACK, and ACK.
- Per-socket connection state and independent simultaneous connections.
- Reliable in-order DATA delivery using sequence numbers and cumulative acknowledgments.
- A sender sliding window and Go-Back-N-style retransmission of outstanding DATA.
- Receiver-advertised flow control, including zero-window pause and periodic window probes.
- Orderly FIN/ACK closing with TIME_WAIT and retransmission of lost FIN packets.
- Bounded retries for failed handshakes, outstanding DATA, and FIN.

**Scope:** Congestion-control extra credit was not implemented. The `senderWindow` in this project is a fixed local transmission limit, not a congestion window.

## Project 3 Components

| File or component | Responsibility |
|---|---|
| `lib/modules/TransportP.nc` | Implements sockets, the handshake, DATA transmission, cumulative ACKs, sliding windows, receive flow control, retransmissions, and FIN closing |
| `lib/modules/TransportC.nc` | Wires the transport implementation to IP and its retry timer |
| `lib/interfaces/Transport.nc` | Exposes the transport socket interface and connection notifications |
| `includes/socket.h` | Defines socket addresses, connection states, buffer sizes, and per-connection state |
| `includes/transport_packet.h` | Defines the compact transport header and transport flag values |
| `Node.nc` | Starts test clients and servers, writes a known byte pattern, reads and verifies received bytes, and requests orderly close |
| `NodeC.nc` | Wires the transport component and application test timer |
| `TestSim_Project3_Handshake.py` | Runs the four-node Project 3 TOSSIM test with two clients and one server |
| `TestSim_Project3_NoListener.py` | Runs the unavailable-listener/five-retry failure test |
| Project 2 `RouteP` and IP components | Supply multihop next-hop selection and packet forwarding beneath the transport layer |

### Packet and Socket Capacities

| Parameter | Implemented value |
|---|---|
| Transport header size | 9 bytes |
| Routed IP packet payload capacity | 20 bytes |
| Maximum application DATA per transport packet | 11 bytes |
| Maximum socket records per node | 4 |
| Send buffer per socket | 128 bytes |
| Receive buffer per socket | 128 bytes |
| Local sender window | 32 bytes |
| DATA/SYN/FIN retransmission timeout | 10,000 ms |
| Maximum retransmission attempts | 5 |
| Zero-window probe interval | 3,000 ms |
| TIME_WAIT duration | 20,000 ms |
| Test application write chunk | Up to 25 bytes per timer event |

Each socket has its own `socket_store_t` record; the four-socket limit is **per node**, not shared between all nodes in the simulation. The client test can queue data in 25-byte chunks even though each on-wire DATA packet carries at most 11 data bytes.

## Transport Design

### Connection Identification and States

The transport identifies a connection using local and remote node addresses and port numbers. In the two-client test, Node 4 listens on port 20 and maintains separate established sockets for Node 1 (source port 10) and Node 2 (source port 11).

A socket record contains its state (`CLOSED`, `LISTEN`, `SYN_SENT`, `SYN_RCVD`, `ESTABLISHED`, `FIN_WAIT_1`, `FIN_WAIT_2`, `CLOSE_WAIT`, `LAST_ACK`, or `TIME_WAIT`), endpoints, circular send/receive buffers, byte-oriented sequence numbers, advertised windows, and retry deadlines.

### Three-Way Handshake

1. The server creates and binds a socket, then calls `Transport.listen()` to enter `LISTEN`.
2. The client creates and binds its socket, then calls `Transport.connect()` to send SYN and enter `SYN_SENT`.
3. `handleSyn()` allocates or matches the server-side connection and `sendSynAck()` replies with SYN-ACK; the server-side connection is in `SYN_RCVD`.
4. The client checks the SYN-ACK and sends the final ACK through `sendHandshakeAck()`, entering `ESTABLISHED`.
5. The server receives the final ACK, enters `ESTABLISHED`, and notifies the application.

If the first SYN or SYN-ACK is lost, the retry timer resends the missing control packet. A duplicate SYN-ACK received by an already-established client triggers a repeated final ACK; validation uses the **original** SYN acknowledgment number rather than the changing DATA `sendNext` value.

### Reliable DATA, Buffers, and Sliding Window

The application queues bytes using `Transport.write()`. `fillSendWindow()` calls `sendOneData()` to transmit as much queued DATA as the available window permits. Several DATA packets can be outstanding simultaneously.

Important sequence-number fields are:

- `sendUna`: oldest unacknowledged outgoing byte.
- `sendNext`: next outgoing byte to transmit.
- `sendEnd`: end of application data currently queued for transmission.
- `recvNext`: next incoming byte expected by the receiver.

The receiver's `handleData()` accepts in-order DATA if sufficient receive-buffer space exists. Out-of-order or repeated DATA is not delivered a second time; the receiver instead sends its current cumulative ACK. When a valid ACK is processed by `handleDataAck()`, acknowledged bytes are removed from the send buffer and the available send window advances. The receiver application calls `Transport.read()` to drain its circular receive buffer.

If outstanding DATA remains unacknowledged past its retry deadline, `RetryTimer.fired()` calls `retransmitData()` to resend outstanding segments. This is a Go-Back-N-style recovery mechanism, not selective-repeat buffering of out-of-order DATA.

### Receiver Flow Control and Zero-Window Recovery

The receiver advertises free buffer space in each DATA ACK, calculated from its 128-byte receive-buffer capacity and current occupancy. The sender limits outstanding new DATA using the smaller of its local sender window and the peer's advertised window.

When the peer advertises `wnd=0`, the sender pauses new DATA transmission. When no DATA remains outstanding but new application bytes are queued, a separate 3,000-ms probe deadline causes `sendWindowProbe()` to send a zero-length DATA probe. `handleWindowProbe()` responds with an ACK containing the current advertised window. This permits recovery if a normal window-reopening update is lost.

A targeted test paused Node 4's application reads until the 128-byte buffer filled; Node 1 detected `ZERO_WINDOW`, then resumed after `WINDOW_REOPENED`. A second test suppressed read-triggered window updates, and the sender recovered by probing. These temporary test modifications were removed from the normal code.

### Orderly Closing

`Transport.close()` waits for pending outgoing DATA to be acknowledged before beginning a FIN close. In the tested normal-close sequence:

1. Client: `ESTABLISHED` → `FIN_WAIT_1`, sends FIN.
2. Server: receives FIN, sends acknowledgment, enters `CLOSE_WAIT`, and notifies the application.
3. Client: after FIN acknowledgment, enters `FIN_WAIT_2`.
4. Server application calls `Transport.close()`, sends its FIN, and enters `LAST_ACK`.
5. Client: receives the server FIN, acknowledges it, and enters `TIME_WAIT`.
6. Server: receives the final acknowledgment and enters `CLOSED`.
7. Client: exits `TIME_WAIT` and enters `CLOSED` when its deadline expires.

A FIN consumes one sequence number. Retransmitted FIN packets reuse the original sequence number. Repeated FINs are acknowledged without consuming another byte. The retry timer stops after the configured maximum retry count if FIN cannot be acknowledged.

### Per-Socket Retransmission Timer

`RetryTimer.fired()` scans the socket table and decides what action is appropriate for each active record:

- `SYN_SENT`: resend SYN after the handshake retry deadline.
- `SYN_RCVD`: resend SYN-ACK after the handshake retry deadline.
- `ESTABLISHED` with unacknowledged DATA: retransmit outstanding DATA after its deadline.
- `ESTABLISHED` blocked on a zero advertised window: issue periodic window probes when conditions permit.
- `FIN_WAIT_1` or `LAST_ACK`: retry FIN after its deadline.
- `TIME_WAIT`: move to `CLOSED` after its waiting period.

Each connection stores its own `retryDeadline`, `retryCount`, and `probeDeadline`, so two simultaneous connections are monitored independently. After five unsuccessful retransmission attempts for a handshake, DATA, or FIN, the implementation reports a failure instead of retrying forever.

## Building and Running Project 3

### Environment and Compile Command

The submission uses TinyOS/nesC, TOSSIM, and Python 2 in the existing Docker environment. Run the commands below from the project root (`/home/cse160` inside the container). Preserve the `Makefile`, `Node.nc`, `NodeC.nc`, `includes/`, `lib/`, `topo/`, and `noise/` paths when packaging.

```bash
make clean
make micaz sim
```

The Python helper `TestSim.py` uses the existing command-injection mechanism. Its Project 3 helper signatures are:

```python
s.cmdTestServer(serverAddress, listenPort)
s.cmdTestClient(clientAddress, serverAddress, srcPort, destPort, transferBytes)
```

The original test application generates exactly `transferBytes` bytes, where application byte `k` is `k % 256` starting at zero. The server checks the pattern separately on each socket and prints the number verified. Compare the reported count with the requested count; matching a repeated pattern alone is not sufficient proof of length.

The standard input files are `topo/phase3_line.topo` and `noise/no_noise.txt`. `phase3_line.topo` is the four-node bidirectional line `1 <-> 2 <-> 3 <-> 4`, with Node 2 and Node 3 forwarding traffic.

Allow the topology to converge before creating connections. The driver runs `s.runTime(30)` to advance simulated events before starting the server; `runTime()` is an event-count helper, not a wall-clock sleep. Log timestamps are TOSSIM simulated time. No explicit random-seed override is set in the supplied Project 3 driver.

### Test 1: Normal Two-Client Transfer and Graceful Closing

The server listens on Node 4 port 20. Node 1 uses source port 10 to request **512 bytes**, and Node 2 uses source port 11 to request **64 bytes**. Connections have independent sockets and complete the FIN close.

```bash
python2 TestSim_Project3_Handshake.py > project3_final_submission.log
grep -E 'connection ESTABLISHED|TEST_PASS|TEST_FAIL|TEST_MISMATCH' project3_final_submission.log
grep -E 'FIN_ACK_RX entered CLOSED|TIME_WAIT expired|DATA_FAILED|FIN_FAILED' project3_final_submission.log
```

**Observed results:**

- Node 4 reported `TEST_PASS 64 bytes verified socket=2`.
- Node 4 reported `TEST_PASS 512 bytes verified socket=1`.
- Both server sockets entered `CLOSED`.
- Both clients finished `TIME_WAIT`.

This is the reproducible standard Project 3 demonstration.

### Test 2: Required Long, Multi-Packet Baseline (1,025 Bytes)

The course requires at least 1,024 bytes and a final DATA segment shorter than the maximum 11-byte segment payload.

The tested transfer size is **1,025 bytes**, which is not divisible by 11. The saved run also shows a short final DATA segment. Keep Node 2's independent 64-byte transfer enabled.

To create a repeatable driver without overwriting the normal demonstration:

```bash
cp TestSim_Project3_Handshake.py TestSim_Project3_1025.py
sed -i 's/s.cmdTestClient(1, 4, 10, 20, 512)/s.cmdTestClient(1, 4, 10, 20, 1025)/' TestSim_Project3_1025.py
python2 TestSim_Project3_1025.py > project3_recheck_1025.log
grep -E 'TEST_PASS|TEST_FAIL|FIN_ACK_RX entered CLOSED|TIME_WAIT expired' project3_recheck_1025.log
```

**Observed in saved evidence:** `project3_final_1025.log` contains:

- `TEST_PASS 1025 bytes verified socket=1`
- `TEST_PASS 64 bytes verified socket=2`

`fillSendWindow()` permits several outstanding DATA segments while the 32-byte sender window and receiver-advertised window allow it.

Inspect sequence numbers and cumulative acknowledgments using:

```bash
grep -E 'DATA_TX|DATA_RX|ACK_TX|DATA_RETRY|DATA_IGNORED' project3_final_1025.log | head -70
```

### Test 3: Lossy Multi-Hop Network

Use a copy of the normal script to preserve the original noise setting:

```bash
cp TestSim_Project3_Handshake.py TestSim_Project3_Lossy.py
sed -i 's/s.loadNoise("no_noise.txt")/s.loadNoise("lossy_noise.txt")/' TestSim_Project3_Lossy.py
python2 TestSim_Project3_Lossy.py > project3_recheck_lossy.log
grep -E 'TEST_PASS|TEST_FAIL|DATA_RETRY|DATA_IGNORED|FIN_FAILED' project3_recheck_lossy.log | tail -45
```

**Previously observed:** In `project3_phase7_lossy_test.log`, the 512-byte and 64-byte transfers both passed in the presence of retransmissions and rejected out-of-order DATA.

The simulation uses `noise/lossy_noise.txt` on the same multi-hop route.

### Test 4: Failure Cleanup — Unavailable Listener

This separate driver starts Node 4's listener on **port 20**, but Node 1 attempts **port 21**.

Node 2 still connects on port 20 and transfers 64 bytes.

```bash
python2 TestSim_Project3_NoListener.py > project3_final_no_listener.log
grep -E 'retry [0-9]|handshake FAILED|TEST_PASS' project3_final_no_listener.log
```

**Observed:**

- Node 1 retried SYN five times.
- Node 1 reported `handshake FAILED: socket 0, retries exhausted`.
- Node 2 remained independent and verified 64 bytes.

The timeout path clears the failed socket record in the transport implementation. This log verifies bounded failure reporting, while a separate post-failure socket-reuse test would provide stronger direct evidence of reuse.

### Tests 5–9: Targeted Loss and Flow-Control Experiments

The following scenarios were run during development with temporary, precisely targeted packet drops or receiver pauses.

Their event logs are included with the development materials.

The temporary source changes were removed from the ordinary build, so running `TestSim_Project3_Handshake.py` alone does not reproduce these forced losses.

To rerun any forced-loss scenario, the corresponding test-only drop or pause instrumentation must be reinstated, the simulator rebuilt, and the same test driver rerun. Then restore the normal source and rebuild.

| Required scenario | Temporary test setup and observed behavior | Historical evidence |
|---|---|---|
| Selected DATA loss | At the Node 4 receiver, drop the first Node 1 DATA segment at sequence number 13. Observe `DATA_IGNORED`, `DATA_RETRY`, and final exact 1,025-byte verification | `project3_final_data_loss.log` |
| Selected DATA ACK loss | Suppress the first Node 4 → Node 1 DATA acknowledgment with `ack=13`. A later cumulative ACK (`ack=24`) permits progress without duplicate application delivery | `project3_final_ack_loss.log` |
| Receiver pause / zero window | Pause Node 4 application reads until its 128-byte receive buffer fills, observe `ZERO_WINDOW`, then resume and observe `WINDOW_REOPENED` and complete 1,025-byte delivery | `project3_flow_control_test.log` |
| Lost reopening update | Suppress the initial window-reopening notification. Node 1 probes periodically, Node 4 responds with its current window, and transfer completes | `project3_window_probe_test.log` |
| Lost SYN | Drop Node 1's first SYN at Node 4; retransmission recovers without creating duplicate connections | `project3_lost_syn_test.log` |
| Lost SYN-ACK | Drop the first SYN-ACK from Node 4 to Node 1; handshake recovers | `project3_lost_synack_test.log` |
| Lost final handshake ACK | Suppress Node 1's first final ACK; Node 4 retransmits SYN-ACK and Node 1 resends its final ACK | `project3_lost_final_ack_v3.log` |
| Lost final close ACK | Suppress Node 1's first ACK to Node 4's FIN; Node 4 retries FIN, Node 1 acknowledges the duplicate, and both sides close | `project3_final_close_ack_loss.log` |

Useful commands for examining saved results:

```bash
grep -E 'TEST_DROP_DATA|DATA_IGNORED|DATA_RETRY|TEST_PASS' project3_final_data_loss.log
grep -E 'TEST_DROP_ACK|ACK_TX|TEST_PASS' project3_final_ack_loss.log | tail -30
grep -E 'ZERO_WINDOW|WINDOW_REOPENED|TEST_PASS' project3_flow_control_test.log
grep -E 'WINDOW_PROBE_TX|WINDOW_PROBE_RX|WINDOW_REOPENED|TEST_PASS' project3_window_probe_test.log | tail -35
grep -E 'TEST_DROP_FIRST_SYN|TEST_PASS' project3_lost_syn_test.log
grep -E 'TEST_DROP_FIRST_SYNACK|TEST_PASS' project3_lost_synack_test.log
grep -E 'TEST_DROP_FIRST_FINAL_ACK|TEST_PASS' project3_lost_final_ack_v3.log
grep -E 'TEST_DROP_FINAL_CLOSE_ACK|FIN_RETRY|DUPLICATE_FIN|entered CLOSED' project3_final_close_ack_loss.log
```

**Repeatability limitation:** These experimental scenarios are supported by saved logs, not by self-contained enabled test scripts in the normal submission snapshot.

Fully reproducing each forced-loss run would require preserving the corresponding disabled-by-default test hook, test configuration, or a source patch per scenario and documenting how to activate it.

No packet-loss hook is intentionally enabled in ordinary operation.

### Tests 10–12: Retry Exhaustion — Intentional Failures

Historical development tests deliberately suppressed every SYN, DATA, or FIN from one endpoint while a second connection continued independently.

The retry timer stopped after five attempts and reported a bounded failure.

These tests also require temporary targeted-drop instrumentation to reproduce; normal scripts do not intentionally fail.

```bash
grep -E 'TEST_DROP_ALL_SYN|retry [0-9]|handshake FAILED|TEST_PASS' project3_retry_limit_test.log
grep -E 'DATA_RETRY|DATA_FAILED|TEST_PASS' project3_data_retry_limit_test.log
grep -E 'FIN_RETRY|FIN_FAILED|TEST_PASS' project3_fin_retry_limit_test.log
```

### Final Clean-Source Verification

```bash
make clean
make micaz sim

python2 TestSim_Project3_Handshake.py > project3_final_submission.log

grep -E 'ESTABLISHED|TEST_PASS|TEST_FAIL|DATA_FAILED|FIN_FAILED|handshake FAILED|entered CLOSED' project3_final_submission.log

grep -n -E 'TEST_DROP_|testDropped|testDropFinalCloseAckOnce|p7DropFirst' lib/modules/TransportP.nc
```

The final `grep` should print nothing if those temporary test hooks remain absent.

The normal compiled Project 3 source is the version to submit.

## Project 3 Validation Summary

| Category | Verified result |
|---|---|
| Clean multi-hop transport | Two-client 512-byte and 64-byte transfers, four established endpoints, orderly closing |
| Long baseline and short final segment | 1,025-byte transfer completed; 64-byte second client also completed |
| Sliding-window transmission | Multiple DATA segments outstanding; cumulative ACK and retransmission logs |
| Noisy routing | Both transfers completed using `lossy_noise.txt` |
| Forced DATA loss and ACK loss | Recovery and correct 1,025-byte verification in targeted historical runs |
| Flow control | Full 128-byte receive buffer, zero window, reopening, probe recovery |
| Control-packet loss | SYN, SYN-ACK, final handshake ACK, and closing ACK recovery observed |
| Resource exhaustion/failure | Unavailable listener triggers five retries and handshake failure; deliberate DATA and FIN retry exhaustion also logged |

**Important evidence distinction:** A successful `TEST_PASS` checks byte contents. For completeness, compare the reported received total against the client's expected transfer length and confirm the appropriate `CLOSED` transitions.

Saved forced-loss tests represent development evidence; the normal source does not contain their temporary drop rules.

## Representative Logs

| File | Evidence |
|---|---|
| `project3_final_submission.log` | Clean two-client 512/64-byte handshakes, successful delivery, graceful closing |
| `project3_final_1025.log` | Baseline 1,025-byte transfer and independent 64-byte transfer |
| `project3_phase7_lossy_test.log` | Noisy multi-hop transfer with recovery |
| `project3_final_data_loss.log` | Selected DATA segment lost, recovery and correct delivery |
| `project3_final_ack_loss.log` | Selected DATA ACK lost, cumulative-ACK recovery |
| `project3_flow_control_test.log` | Receive-buffer pressure, zero window and reopening |
| `project3_window_probe_test.log` | Lost window-update recovery using probes |
| `project3_lost_syn_test.log` | First SYN loss and handshake recovery |
| `project3_lost_synack_test.log` | First SYN-ACK loss and handshake recovery |
| `project3_lost_final_ack_v3.log` | Final handshake ACK loss and recovery |
| `project3_final_close_ack_loss.log` | Lost final closing ACK, duplicate FIN handling |
| `project3_final_no_listener.log` | Unavailable listener, bounded failure, second client passes |
| `project3_retry_limit_test.log` | Intentional SYN retry exhaustion |
| `project3_data_retry_limit_test.log` | Intentional DATA retry exhaustion |
| `project3_fin_retry_limit_test.log` | Intentional FIN retry exhaustion |

Only representative logs are needed in the hand-in archive; development logs and backups can remain archived outside the submission copy.

## Implementation Tradeoffs and Limitations

### Bounded Memory and Connection Count

TinyOS uses fixed-size storage: four socket records per node and 128-byte send and receive buffers for each connection.

These limits bound memory consumption but also limit concurrency and queued data.

### In-Order Receiver and Go-Back-N Retransmission

The receiver accepts only the next expected DATA sequence number instead of buffering arbitrary out-of-order segments.

This simplifies the receiver but can trigger duplicate ACKs and retransmission of several outstanding segments after loss.

### Timeout-Based Reliability

The transport uses fixed 10-second retransmission timeouts rather than a dynamically estimated round-trip timeout.

The per-socket retry limit prevents unlimited retransmissions but can terminate a connection on a persistently unreliable path.

### Sequence-Number Range

Transport sequence numbers are 16-bit values.

The current implementation includes a no-wrap-range guard in receive processing rather than implementing general sequence-number wraparound support for indefinitely long transfers.

### Flow Control Versus Congestion Control

Receiver flow control protects the destination's application buffer. It is **not** network congestion control.

The optional congestion-control extension, such as slow start and congestion avoidance, is outside this implementation's scope.

### Application Verification

The test application generates a deterministic byte pattern and checks it per receiving socket.

The server reports success after FIN and after draining the currently available receive data.

Because the server is not independently given the client's requested transfer length, the observed byte total must be compared with the request to verify completeness.

## Project 3 Documentation and Submission

Project 3 builds upon the existing Project 1 and Project 2 network stack.

Preserve the cumulative source, Makefile, simulation generator/consumer, and topology and noise dependencies; do not submit only the transport module.

Project 4 code belongs in the separate Project 4 version/branch, not in this Project 3 submission snapshot.

**CatCourses hand-in:** One ZIP archive, named `Student1-Student2-proj3.zip` or an equivalent team-based filename, containing:

1. Complete Project 1–3 source and build files, including `Node.nc`, `NodeC.nc`, `includes/`, `lib/`, routing and forwarding components, `Makefile`, and necessary support files.
2. The Python 2/TOSSIM test generator and consumer, working Project 3 driver scripts, necessary topology/noise inputs, and repeatability details.
3. This `README.md`, with implementation details, helper signatures, build/run instructions, fixed capacities and timer constants, 16-bit sequence-range limitations, validation commands, and concise expected/observed results.
4. **`Project 3 Transport design.pdf`** — The one-page connection-state, packet, ACK/retry, window, and cleanup design overview. The assignment also asks this page to explain preparation for Project 4's socket interface.
5. **`Project 3 Questions.pdf`** — Concise answers to all six Project 3 discussion questions. A separate PDF is allowed; alternatively, the answers can be appended after the one-page design section of a combined PDF.
6. Representative log files or a concise results summary for the required tests.

Do not accidentally submit a Project 4 working tree in place of this Project 3 snapshot.

Keep archived development logs/backups and `.git/`, generated `.pyc` files, and `simbuild/` compiled products out of the clean submission ZIP unless your TA explicitly requests them.

Test the packaged snapshot before submitting.

### Preparation for Project 4

The Project 3 per-connection `socket_store_t`, transport `socket()` / `bind()` / `listen()` / `connect()` / `write()` / `read()` / `close()` operations, independent receive/send buffers, and `Transport.connected()` event provide the foundation for the subsequent stream-socket layer.

Project 4 adds application-level `accept()` semantics, distinct error/EOF reporting, partial I/O, echo handling, and concurrent endpoint demonstrations.

Those additions are not required as code in the Project 3 submission.

## Project 3 Conclusion

Project 3 adds a reliable transport layer above the previously implemented multihop routing and IP forwarding stack.

Successful TOSSIM tests demonstrated independent simultaneous connections, correct transfer lengths, cumulative acknowledgments, sliding-window DATA, receiver flow control, zero-window recovery, retransmissions under packet loss, bounded failure handling, and orderly FIN closing.

Congestion-control extra credit is intentionally excluded.
