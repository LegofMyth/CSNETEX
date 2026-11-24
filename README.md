# CSE 160 — Computer Networks

# Introduction


This codebase began as the CSE 160 network project skeleton and now contains the Project 1 neighbor-discovery and flooding foundation, Project 2 routing and IP forwarding, Project 3 reliable transport, and Project 4 stream sockets and concurrent connections. The project sections below document the design, implementation, and simulations for each stage.

# General Information

## Data Structures

There are two data structures included into the project design to help with the assignment. See `dataStructures/interfaces/` for the header information of these structures.

- **Hashmap** — This is for anything that needs to retrieve a value based on a key.
- **List** — The list is designed to have pushfront and pushback capabilities. For the most part, you can stick with an array or even a QueueC (FIFO), which are more robust.

## General Libraries

`/lib/interfaces`

- **CommandHandler** — CommandHandler is what interfaces with TOSSIM. Commands are sent to this function, and based on the parameters passed, an event is fired.
- **SimpleSend** — This is a wrapper of the lower-level sender in TinyOS. The features included are a basic queuing mechanism and some small delays to prevent collisions. Do not change the delays. You can duplicate SimpleSendC to use a different AM type or possibly rewire it.

- **Transport** — The transport interface is provided under `lib/interfaces/Transport.nc`. The reliable transport implementation, including connection setup, DATA delivery, flow control, and graceful closing, is described in the Project 3 section. Project 4 extends this interface with stream sockets, concurrent connections, application-level echoing, explicit status codes, and descriptor management.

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

In Project 4, completed server-side connections are also marked as ready for acceptance. The application retrieves each connection through `Transport.accept()` without replacing the original listener.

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

Project 4 extends the read and write operations with explicit status reporting through `Transport.lastStatus()`. The underlying circular buffers, cumulative acknowledgments, sliding window, and retransmission mechanisms remain unchanged in principle.

### Receiver Flow Control and Zero-Window Recovery

The receiver advertises free buffer space in each DATA ACK, calculated from its 128-byte receive-buffer capacity and current occupancy. The sender limits outstanding new DATA using the smaller of its local sender window and the peer's advertised window.

When the peer advertises `wnd=0`, the sender pauses new DATA transmission. When no DATA remains outstanding but new application bytes are queued, a separate 3,000-ms probe deadline causes `sendWindowProbe()` to send a zero-length DATA probe. `handleWindowProbe()` responds with an ACK containing the current advertised window. This permits recovery if a normal window-reopening update is lost.

A targeted test paused Node 4's application reads until the 128-byte buffer filled; Node 1 detected `ZERO_WINDOW`, then resumed after `WINDOW_REOPENED`. A second test suppressed read-triggered window updates, and the sender recovered by probing. These temporary test modifications were removed from the normal code.

### Orderly Closing

`Transport.close()` preserves pending outgoing DATA before beginning a FIN close. In Project 4, this operation was extended to record close requests asynchronously, reject new application writes, and allow previously queued DATA to finish before transmitting FIN. In the tested normal-close sequence:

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
- `ESTABLISHED` or `CLOSE_WAIT` with unacknowledged DATA: retransmit outstanding DATA after its deadline.
- `ESTABLISHED` or `CLOSE_WAIT` blocked on a zero advertised window: issue periodic window probes when conditions permit.
- `FIN_WAIT_1` or `LAST_ACK`: retry FIN after its deadline.
- `TIME_WAIT`: move to `CLOSED` after its waiting period.

Each connection stores its own `retryDeadline`, `retryCount`, and `probeDeadline`, so two simultaneous connections are monitored independently. After five unsuccessful retransmission attempts for a handshake, DATA, or FIN, the implementation reports a failure instead of retrying forever.

Project 4 extends the retry timer to process asynchronous close requests, drain queued outgoing DATA before transmitting FIN, and notify the application of connection completion or retry exhaustion through `Transport.finished()`.

## Building and Running Project 3

The implementation uses TinyOS/nesC and TOSSIM in the existing Docker environment. Run the following **inside** the `cse160` container, from the repository root:

```bash
cd /home/cse160
make clean
make micaz sim
```

The existing Project 3 test script uses Python 2:

```bash
python2 TestSim_Project3_Handshake.py > project3_final_clean.log
```

Its normal test setup uses `phase3_line.topo`, `no_noise.txt`, routing convergence before client setup, and a Node 4 server listening on port 20. The four-node topology is:

`1 -- 2 -- 3 -- 4`

The verified two-client configuration starts Node 1 (source port 10, 512 bytes), runs the simulator briefly to process the first command, and starts Node 2 (source port 11, 64 bytes). The simulation continues to allow DATA delivery, FIN closing, and TIME_WAIT expiration.

To test a different length, edit the requested size in `s.cmdTestClient(...)` in `TestSim_Project3_Handshake.py`. The client honors the supplied `transferBytes` argument. The receiver checks the byte pattern independently for each socket and logs the received count when FIN indicates the transfer has finished. For that reason, a `TEST_PASS` should also be checked against the requested byte count.

To test with a noise trace, temporarily change the script's `s.loadNoise("no_noise.txt")` to `s.loadNoise("lossy_noise.txt")`, then run it and restore `no_noise.txt` afterward. The script's `loadNoise` helper resolves those filenames using its configured noise directory.

### Quick Log Checks

Check establishment, delivery, and closing:

```bash
grep -E 'ESTABLISHED|TEST_ALL_QUEUED|TEST_PASS|TEST_FAIL|TEST_MISMATCH|DATA_FAILED|FIN_FAILED|handshake FAILED|entered CLOSED' project3_final_clean.log
```

Inspect DATA and cumulative ACKs:

```bash
grep -E 'DATA_TX|DATA_RX|ACK_TX|DATA_RETRY' project3_final_clean.log | head -45
```

Check for temporary packet-drop test hooks in the transport source:

```bash
grep -n -E 'TEST_DROP_|p7DropFirst' lib/modules/TransportP.nc
```

The last command should produce no output in the normal build.

## Project 3 Test Results

The following tests were performed during development using TOSSIM. **Test-only packet drops, paused reads, and suppressed window-update ACKs were reverted after their corresponding tests**; the special-case logs are retained as historical evidence. Ordinary runs use the normal transport source.

| Test | Configuration and observation | Result |
|---|---|---|
| Normal two-client regression | Node 1 and Node 2 established separate connections with Node 4, transferred 512 and 64 bytes, and both sides reached `CLOSED` | PASS |
| Variable-size transfers | Node 4 verified 512 bytes on one socket and 64 bytes on another; an earlier 1,025-byte single-client test also passed | PASS |
| Sliding-window DATA and cumulative ACKs | Multiple DATA segments transmitted before ACKs; receiver logged increasing `ack` values and advertised free space | PASS |
| Lossy-network two-client regression | Under `lossy_noise.txt`, DATA retries and out-of-order rejections occurred; Node 4 verified all 512 and 64 bytes without reported mismatches | PASS |
| Zero-window flow control | Pausing Node 4 reads filled its 128-byte buffer; `wnd=0`, `ZERO_WINDOW`, and `WINDOW_REOPENED` were observed; 1,025-byte transfer completed | PASS |
| Lost window-reopening update | Read-triggered window updates were temporarily suppressed; repeated probes elicited the current window (`wnd=50`) and delivery resumed | PASS |
| Lost initial SYN | First SYN from Node 1 ignored; client resent SYN and completed connection, transfer, and close | PASS |
| Lost initial SYN-ACK | First SYN-ACK to Node 1 suppressed; SYN/SYN-ACK recovery completed connection, transfer, and close | PASS |
| Lost final handshake ACK | Final ACK suppressed; server resent SYN-ACK, client recognized duplicate, resent final ACK, and both sides established | PASS |
| Handshake retry exhaustion | All SYN packets from Node 1 ignored; exactly five retry attempts, then `handshake FAILED`; Node 2 still completed | PASS (intentional failure) |
| DATA retry exhaustion | All Node 1 DATA ignored; outstanding segments retried five times, then `DATA_FAILED`; Node 2 still completed | PASS (intentional failure) |
| FIN retry exhaustion | All Node 1 FIN packets ignored; five retries at the original FIN sequence number, then `FIN_FAILED`; Node 2 still completed | PASS (intentional failure) |
| Final no-noise clean regression | Both clients established, Node 4 verified 64 and 512 bytes, all connections closed, and no temporary packet-drop hooks remained | PASS |

### Regression After Project 4

After completing Project 4, the original Project 3 handshake simulation was rerun to verify backward compatibility.

- 64-byte transfer: PASS.
- 512-byte transfer: PASS.
- Graceful closing on both connections: PASS.
- TIME_WAIT expiration: PASS.
- Closing with previously queued outgoing DATA: PASS.

Final regression log: `project3_final_regression.log`.

Asynchronous close validation log: `project3_regression_async_close.log`.

The original Project 3 fault-injection results document historical testing. The final Project 4 regression verifies the normal two-client Project 3 simulation; not every historical fault-injection test was repeated after Project 4.

### Representative Project 3 Logs

| Log file | Evidence |
|---|---|
| `project3_phase7_final.log` | Final normal two-client test; handshake, DATA/ACK, verification, and FIN states |
| `project3_phase7_lossy_test.log` | Two-client transfer with DATA retransmissions under loss |
| `project3_flow_control_test.log` | Receiver-buffer filling, zero window, reopening, and 1,025-byte verification |
| `project3_window_probe_test.log` | Recovery using zero-window probes when normal reopening updates were suppressed |
| `project3_lost_syn_test.log` | Lost SYN recovery |
| `project3_lost_synack_test.log` | Lost SYN-ACK recovery |
| `project3_lost_final_ack_v3.log` | Lost final handshake ACK recovery |
| `project3_retry_limit_test.log` | Bounded handshake failure |
| `project3_data_retry_limit_test.log` | Bounded DATA failure |
| `project3_fin_retry_limit_test.log` | Bounded FIN failure |

Some of these logs were created using temporary test instrumentation that is **not** present in the final working source. They document observed recovery behavior and should not be interpreted as commands that the normal test script recreates automatically.

## Implementation Tradeoffs and Limitations

### Bounded Memory and Connection Count

TinyOS uses fixed-size storage: four socket records per node and 128-byte send and receive buffers for each connection. These limits bound memory consumption but also limit concurrency and queued data.

### In-Order Receiver and Go-Back-N Retransmission

The receiver accepts only the next expected DATA sequence number instead of buffering arbitrary out-of-order segments. This simplifies the receiver but can trigger duplicate ACKs and retransmission of several outstanding segments after loss.

### Timeout-Based Reliability

The transport uses fixed 10-second retransmission timeouts rather than a dynamically estimated round-trip timeout. The per-socket retry limit prevents unlimited retransmissions but can terminate a connection on a persistently unreliable path.

### Sequence-Number Range

Transport sequence numbers are 16-bit values. The current implementation includes a no-wrap-range guard in receive processing rather than implementing general sequence-number wraparound support for indefinitely long transfers.

### Flow Control Versus Congestion Control

Receiver flow control protects the destination's application buffer. It is **not** network congestion control. The optional congestion-control extension (for example, slow start and congestion avoidance) is outside this implementation's scope.

### Application Verification

The test application generates a deterministic byte pattern and checks it per receiving socket. The server reports success after FIN and after draining the currently available receive data. Because the server is not independently given the client's requested transfer length, the observed byte total must be compared with the request to verify completeness.

## Project 3 Documentation and Submission Notes

The repository retains Project 1 and Project 2 functionality because Project 3 builds on their forwarding and routing components. Keep the Makefile, source directory structure, simulation scripts, topology files, and noise traces together so the test can be rerun.

**Submission requirements still to confirm from the Project 3 assignment:** the exact required filenames, whether a one-page transport design PDF and separate written discussion answers are required, and the requested archive format. Project 2's submission instructions above refer to Project 2 only and should not be treated as verified Project 3 instructions.

## Project 3 Conclusion

Project 3 adds a reliable transport layer above the previously implemented multihop routing and IP forwarding stack. Successful TOSSIM tests demonstrated independent simultaneous connections, correct transfer lengths, cumulative acknowledgments, sliding-window DATA, receiver flow control, zero-window recovery, retransmissions under packet loss, bounded failure handling, and orderly FIN closing. Congestion-control extra credit is intentionally excluded.


---

# Project 4 — Stream Sockets and Concurrent Connections

## Project Overview

Project 4 extends the reliable transport layer implemented in Project 3 by providing a stream-socket interface that supports concurrent connections and a simple text echo application.

The implementation supports:

- Independent socket descriptors and connection records.
- Socket creation, binding, listening, accepting, and connecting.
- Concurrent client and server connections.
- Partial application reads and writes.
- Incremental text echoing and newline parsing.
- Explicit socket status and error reporting.
- Receiver flow control and connection isolation.
- Asynchronous graceful closing.
- Descriptor cleanup and reuse.
- Bounded pending-connection backlog.
- Independent listener and accepted-socket lifecycles.

The existing Project 3 reliability mechanisms and Project 2 routing functionality are reused.

## Project 4 Components

| File or component | Responsibility |
|---|---|
| `Node.nc` | Implements the stream echo application and independent client/server application state |
| `NodeC.nc` | Wires the application and transport components and timers |
| `lib/modules/TransportP.nc` | Implements socket operations, acceptance, status reporting, closing, and resource management |
| `lib/interfaces/Transport.nc` | Declares the socket interface and asynchronous notifications |
| `includes/socket.h` | Defines socket records, capacities, acceptance states, and status codes |
| `includes/command.h` | Defines Project 4 command identifiers |
| `lib/interfaces/CommandHandler.nc` | Declares stream application command events |
| `lib/modules/CommandHandlerP.nc` | Processes incoming application commands |
| `TestSim.py` | Provides simulation command helpers |

## Socket Interface

| Operation | Return type | Description |
|---|---|---|
| `socket()` | socket_t | Allocate an available descriptor |
| `bind(fd, addr)` | error_t | Associate a socket with a local endpoint |
| `listen(fd)` | error_t | Listen for connections with a fixed backlog |
| `accept(fd)` | socket_t | Return one completed incoming connection |
| `connect(fd, addr)` | error_t | Start an asynchronous connection |
| `write(fd, buff, bufflen)` | uint16_t | Queue available application bytes |
| `read(fd, buff, bufflen)` | uint16_t | Consume available received bytes |
| `close(fd)` | error_t | Request graceful closure or close a listener |
| `release(fd)` | error_t | Explicitly release a descriptor |
| `lastStatus()` | uint8_t | Return the most recent socket operation status |

The implementation provides three asynchronous events:

- `connected(fd)`: Connection establishment completed.
- `peerClosed(fd)`: The remote endpoint finished sending.
- `finished(fd, result)`: Connection closure completed or a connection failure occurred.

A successful connect request starts the handshake. It does not indicate that the connection is already established.

## Socket Status and Error Handling

| Status | Meaning |
|---|---|
| SOCK_OK | Operation succeeded |
| SOCK_WOULD_BLOCK | Temporarily unable to make progress |
| SOCK_EOF | Peer finished sending and the receive buffer is empty |
| SOCK_BAD_FD | Invalid or unallocated descriptor |
| SOCK_BAD_STATE | Operation is invalid in the current state |
| SOCK_BAD_ADDRESS | Invalid endpoint or port |
| SOCK_ADDRESS_IN_USE | Local port is already occupied |
| SOCK_NO_RESOURCES | Descriptor table is exhausted |
| SOCK_CONNECTION_FAILED | Connection initiation failed |
| SOCK_BAD_BUFFER | Invalid application buffer |
| SOCK_LIMIT | Logical sequence-number limit reached |

The application calls `lastStatus()` immediately after an operation when its result requires additional interpretation.

The `socket()` and `accept()` operations return NULL_SOCKET when no descriptor can be returned. Operations returning error_t use SUCCESS or an error result. Read and write operations return the number of bytes transferred through the socket interface.

A positive-length read on an open connection with no available bytes returns zero with SOCK_WOULD_BLOCK.

EOF is reported only after the peer sends FIN and all buffered incoming bytes have been consumed.

A zero-length read or write on a valid connected socket returns zero with SOCK_OK.

Asynchronous connection failures are reported through `finished(fd, FAIL)`.

## Socket Capacities

| Parameter | Implemented value |
|---|---|
| Maximum socket descriptors and records per node | 4 |
| Maximum pending connections per listener | 2 |
| Maximum accepted connections with one listener | 3 |
| Send buffer per socket | 128 bytes |
| Receive buffer per socket | 128 bytes |
| Local sender window | 32 bytes |
| Transport header | 9 bytes |
| Maximum DATA payload per packet | 11 bytes |
| Client application write chunk | 31 bytes |
| Application read chunk | 19 bytes |
| Server pending echo buffer | 32 bytes |
| Project 4 application timer interval | 250 ms |
| Maximum retransmission attempts | 5 |
| Retransmission timeout | 10 seconds |
| TIME_WAIT duration | 20 seconds |

The `listen(fd)` interface uses the fixed SOCKET_ACCEPT_BACKLOG constant rather than accepting a separate backlog argument.

## Socket Design

### Connection Identification

Each connected endpoint is identified using:

- Local node address.
- Local port.
- Remote node address.
- Remote port.

Socket descriptors are local to each node.

Multiple accepted connections can share the same server port because their complete endpoint tuples are different.

### Listener and Acceptance Design

The listener occupies a separate descriptor from its accepted connections.

Incoming connection records use the following acceptance states:

- ACCEPT_NONE
- ACCEPT_HANDSHAKING
- ACCEPT_READY
- ACCEPTED

When a handshake completes, the connection becomes ready for application acceptance.

The `accept()` operation scans the connection table and returns a completed connection that has not previously been accepted.

The listener remains active and can accept additional connections.

If no completed connection is available, `accept()` returns NULL_SOCKET with SOCK_WOULD_BLOCK.

Handshaking and ready-to-accept connections share a bounded backlog of two pending connections.

## Stream Echo Application

### Message Construction

Each client generates a distinct 256-byte message containing:

- A four-byte connection tag prefix, such as T01: or T02:.
- 251 printable body characters.
- One final ASCII newline character.

The body character at positions 4 through 254 is generated using:

```c
'A' + ((position - 4 + tag) % 26)
```

Position 255 contains the newline character.

The terminating NUL character of a C string is not transmitted.

An additional eight-byte message is used during close-isolation testing:

```text
T02:OK!\n
```

The complete stream length for that connection is therefore 264 bytes.

### Partial Writes

The client offers up to 31 bytes during each application timer activation.

If the transport accepts fewer bytes than requested, the application advances its message offset only by the accepted count.

The remaining bytes are offered during a later timer activation.

The server retains partially accepted echo data in its pending buffer until all of those bytes have been queued.

### Partial Reads and Newline Parsing

The server reads up to 19 available bytes at a time and echoes those bytes through the same accepted socket.

Each accepted socket maintains independent message-length and message-count variables.

A newline marks the end of an application message, regardless of where it appears within a read.

The client independently checks every echoed byte against its expected message, verifies the total byte count, and checks for unexpected extra data.

Final client success is reported after exact echo verification and graceful connection completion.

### Fair Application Scheduling

`Project4AppTimer.fired()` visits active sockets independently.

Each connection receives a bounded opportunity to read, write, or echo data during a timer activation.

A connection that would block does not prevent other connections from progressing.

## Graceful Closing and Resource Cleanup

Calling `close()` records an asynchronous closing request and prevents new application writes.

Previously accepted outgoing DATA remains available for transmission and retransmission.

`RetryTimer.fired()` calls `tryStartFin()` after all queued application data has been acknowledged.

The existing Project 3 FIN exchange performs graceful closing.

The `finished()` event reports successful completion or failure.

The Project 4 application verifies completion, clears its application record, and explicitly releases the descriptor.

Unread incoming data remains accessible during orderly closing until consumed or explicitly abandoned.

Calling `release()` invalidates the descriptor and abandons any remaining data.

Closing a listener:

- Stops new acceptance.
- Discards pending, unaccepted connections.
- Preserves previously accepted connections.
- Makes the listener descriptor available for reuse.

## Building Project 4

Build inside the existing TinyOS Docker environment:

```bash
make micaz sim
```

Run simulation scripts using Python 2 and TOSSIM.

## Project 4 Test Topology

The concurrent tests use:

- `topo/project4_four_node.topo`
- `noise/no_noise.txt`

The physical topology is:

```text
Node 1 ---- Node 2 ---- Node 3
               |
             Node 4
```

All links are bidirectional with gain -54.0.

Node 2 provides intermediate routing between the communicating endpoints.

The single-connection test uses `phase3_line.topo`.

## Simulation Command Helpers

| Command | Purpose |
|---|---|
| `cmdStreamServer(node, port)` | Start an echo server |
| `cmdStreamClient(node, localPort, serverNode, serverPort, tag)` | Configure and connect a client |
| `cmdStreamStart(node, localPort)` | Start the client's message transfer |
| `cmdStreamPause(node, fd, paused)` | Pause or resume one accepted server connection |
| `cmdStreamFollowup(node, localPort, action)` | Configure additional validation behavior |

The follow-up action values are:

| Action | Purpose |
|---|---|
| 0 | Keep the client connection open |
| 1 | Send the additional eight-byte message |
| 2 | Run local socket API checks |
| 3 | Pause application acceptance |
| 4 | Resume application acceptance |
| 5 | Close only the listening socket |

Actions 2 through 5 do not use the localPort argument.

Simulation commands are separated by simulator processing intervals to allow each command to be handled independently.

## Test 1: Single Stream Echo

**Simulation Script:** `TestSim_Project4_EchoSingle.py`

```bash
python2 TestSim_Project4_EchoSingle.py > project4_final_single.log
```

Node 1 connects to Node 3 and sends a 256-byte message.

The server incrementally receives and echoes the message.

The client verifies all 256 bytes and completes graceful closing.

**Result: PASS**

## Test 2: Scenario A — One Client Node and One Server Node

**Simulation Script:** `TestSim_Project4_ScenarioA.py`

```bash
python2 TestSim_Project4_ScenarioA.py > project4_final_scenarioA.log
```

### Connection Configuration

| Client | Server | Tag |
|---|---|---|
| Node 1:10 | Node 3:41 | 1 |
| Node 1:11 | Node 3:41 | 2 |

Both connections are established before application transfers begin.

### Observed Results

- Node 1 maintained two independent client descriptors.
- Node 3 accepted two independent connections.
- Both connections shared server port 41.
- Both connections made overlapping progress.
- Both clients verified 256 echoed bytes.
- Both connections completed graceful closing.

Partial-write evidence:

```text
P4_CLIENT_WRITE fd=0 tag=1 accepted=31 total=124
P4_CLIENT_WRITE fd=0 tag=1 accepted=4 total=128
P4_CLIENT_WRITE fd=0 tag=1 accepted=11 total=139
```

The application advanced by the accepted byte count rather than the requested byte count.

**Result: PASS**

## Test 3: Scenario B — One Client Node and Two Server Nodes

**Simulation Script:** `TestSim_Project4_ScenarioB.py`

```bash
python2 TestSim_Project4_ScenarioB.py > project4_final_scenarioB.log
```

### Connection Configuration

| Client | Server | Tag |
|---|---|---|
| Node 1:10 | Node 3:41 | 1 |
| Node 1:11 | Node 4:41 | 2 |

### Observed Results

- Node 1 established connections to two separate server nodes.
- Both connections made concurrent application progress.
- Each server received and echoed 256 bytes.
- Both clients verified the expected message.
- Both connections closed successfully.

**Result: PASS**

## Test 4: Scenario C — Two Client Nodes and One Server Node

**Simulation Script:** `TestSim_Project4_ScenarioC.py`

```bash
python2 TestSim_Project4_ScenarioC.py > project4_final_scenarioC.log
```

### Connection Configuration

| Client | Server | Tag |
|---|---|---|
| Node 1:10 | Node 3:41 | 1 |
| Node 4:10 | Node 3:41 | 2 |

### Observed Results

- Both clients used local port 10.
- Node 3 distinguished connections using their complete endpoint tuples.
- Both connections made concurrent application progress.
- Both clients verified 256 echoed bytes.
- Both connections completed graceful closing.

**Result: PASS**

## Test 5: Pause and Resume Isolation

**Simulation Script:** `TestSim_Project4_Isolation.py`

```bash
python2 TestSim_Project4_Isolation.py > project4_final_isolation.log
```

The server pauses application reads on one accepted connection while allowing the other connection to continue.

### Observed Results

- The paused connection filled its receive buffer.
- The sender detected ZERO_WINDOW.
- Window probes maintained flow-control recovery.
- The unaffected connection completed its transfer and closed.
- Resuming the paused connection reopened its advertised window.
- The previously paused connection completed its transfer and closed.

Both clients verified 256 echoed bytes.

**Result: PASS**

## Test 6: Close Isolation

**Simulation Script:** `TestSim_Project4_CloseIsolation.py`

```bash
python2 TestSim_Project4_CloseIsolation.py > project4_final_close_isolation.log
```

One client connection closes after its original 256-byte echo while the second connection remains open.

The remaining connection then sends an additional eight-byte message.

### Observed Results

- Both original messages were verified.
- The first connection closed successfully.
- The second connection remained established.
- The additional eight-byte message was echoed correctly.
- The second connection verified a total of 264 bytes.
- Both connections completed graceful closing.

**Result: PASS**

## Test 7: Connection Failure and Recovery

**Simulation Script:** `TestSim_Project4_FailureRecovery.py`

```bash
python2 TestSim_Project4_FailureRecovery.py > project4_final_failure_recovery.log
```

A client attempts to connect before the server begins listening.

### Observed Results

- The initial handshake exhausted its retry limit.
- The application received a failure notification.
- The failed client descriptor was released.
- The server began listening.
- A replacement connection reused the same descriptor and local port.
- The replacement connection verified 256 echoed bytes and closed successfully.

**Result: PASS (intentional initial connection failure)**

## Test 8: API, Backlog, Capacity, and Descriptor Reuse

**Simulation Script:** `TestSim_Project4_Capacity.py`

```bash
python2 TestSim_Project4_Capacity.py > project4_final_capacity.log
```

### Local API Checks

| Check | Result |
|---|---|
| Invalid descriptor | PASS |
| Allocate all descriptors | PASS |
| Descriptor exhaustion | PASS |
| Valid bind | PASS |
| Address already in use | PASS |
| Invalid address | PASS |
| Invalid socket state | PASS |
| Valid listen | PASS |
| Accept would-block | PASS |
| Listener closure | PASS |
| Closed descriptor invalidation | PASS |

### Additional Observed Results

- Two handshakes completed while application acceptance was paused.
- A third connection attempt was rejected because the backlog was full.
- The rejected connection exhausted its retries and released its descriptor.
- Both pending connections were accepted after acceptance resumed.
- A completed server descriptor was released and reused.
- Three successful connections verified their messages.
- Closing the listener did not close an existing accepted connection.
- The remaining accepted connection exchanged an additional eight bytes after listener closure.

**Result: PASS**

## Additional Stream I/O Checks

The Project 4 application also verified:

| Check | Result |
|---|---|
| READ_WOULD_BLOCK | PASS |
| WRITE_WOULD_BLOCK | PASS |
| Zero-length read | PASS |
| Zero-length write | PASS |
| EOF after incoming data is consumed | PASS |
| Partial writes | PASS |
| Independent newline parsing | PASS |
| Exact echo verification | PASS |

## Project 3 Regression

```bash
python2 TestSim_Project3_Handshake.py > project3_final_regression.log
```

After implementing Project 4, the original Project 3 two-client test was rerun.

### Observed Results

- Node 4 verified the 64-byte transfer.
- Node 4 verified the 512-byte transfer.
- Both server connections entered CLOSED.
- Both client connections completed TIME_WAIT.

Additional asynchronous-close testing demonstrated that requesting close while outgoing DATA remained queued did not prevent the complete transfer.

**Result: PASS**

## Quick Log Checks

Check connection establishment, acceptance, message verification, and closure:

```bash
grep -E 'P4_CLIENT_ESTABLISHED|P4_SERVER_ACCEPTED|P4_ECHO_OK|P4_CLIENT_CLOSE_COMPLETE|P4_SERVER_COMPLETE' project4_final_scenarioA.log
```

Check partial writes:

```bash
grep 'P4_CLIENT_WRITE' project4_final_scenarioA.log | head -25
```

Check pause and resume isolation:

```bash
grep -E 'P4_SERVER_PAUSED|ZERO_WINDOW|P4_SERVER_RESUMED|WINDOW_REOPENED|P4_CLIENT_CLOSE_COMPLETE' project4_final_isolation.log
```

Check close isolation:

```bash
grep -E 'P4_ECHO_OK|P4_EXTRA_STARTED|P4_EXTRA_ECHO_OK|P4_CLIENT_CLOSE_COMPLETE' project4_final_close_isolation.log
```

Check API status and descriptor reuse:

```bash
grep -E 'P4_API_CHECK|backlog full|P4_SOCKET_RELEASED|P4_SERVER_ACCEPTED|P4_LISTENER_CLOSED|P4_EXTRA_ECHO_OK' project4_final_capacity.log
```

## Project 4 Test Summary

| Test | Successful connections | Result |
|---|---|---|
| Single echo | 1 | PASS |
| Scenario A | 2 | PASS |
| Scenario B | 2 | PASS |
| Scenario C | 2 | PASS |
| Pause and resume isolation | 2 | PASS |
| Close isolation | 2 | PASS |
| Failure recovery | 1 | PASS |
| API and capacity | 3 | PASS |
| Total | 15 | PASS |

Two intentional handshake failures occurred during the failure-recovery and capacity tests.

All 15 successful connections completed exact echo verification and graceful closure.

The Project 3 regression also passed.

## Implementation Tradeoffs and Limitations

### Bounded Storage

The implementation uses a fixed descriptor table and bounded send and receive buffers.

The fixed backlog limits pending connections but avoids dynamic memory allocation.

### Acceptance Table Scanning

The transport layer scans a small connection table through `Transport.accept()` instead of maintaining a separate dynamically allocated acceptance queue.

This simplifies resource management and prevents duplicate acceptance.

### Nonblocking Application Processing

Each application timer activation performs bounded work on individual connections.

This allows concurrent progress without blocking other connections or transport events.

### Transport Limitations

The implementation retains the Project 3 finite logical sequence-number range, fixed retransmission timeout, and bounded retry count.

Abandoning pending connections does not transmit a TCP reset packet.

General half-close, desktop socket features, and congestion control are outside the implemented scope.

The tests demonstrate the required concurrent scenarios and selected error conditions, but do not exhaustively test every possible failure sequence.

## Project 4 Submission Materials

The Project 4 submission includes:

- Complete cumulative Project 1 through Project 4 source code.
- Original source directory structure and build files.
- Project 4 simulation scripts.
- Required topology and noise files.
- This cumulative README.
- Representative validation logs or results summary.
- One-page socket design PDF.
- Discussion-question answers PDF.

The materials are packaged into one ZIP archive according to the assignment instructions.

## Project 4 Conclusion

Project 4 successfully extends the existing reliable transport implementation with a nonblocking stream-socket interface and concurrent text echo application.

The simulations demonstrated independent connection state, partial reads and writes, exact message verification, newline parsing, receiver flow control, connection isolation, graceful closing, bounded backlog management, and descriptor reuse.

All three required concurrent connection scenarios passed, and the existing Project 3 transport test continued to operate successfully.