
#include "../../includes/packet.h"
#include "../../includes/channels.h"
#include "../../includes/route.h"

module RouteP {

    provides interface Route;

    // Use the existing Project 1 neighbor discovery service.
    uses interface NDiscovery;

    // Periodically check the current direct neighbors.
    uses interface Timer<TMilli> as RouteTimer;

    // Project 2: Send Distance Vector advertisements.
    uses interface SimpleSend as DVSender;

    // Receive Distance Vector advertisements.
    uses interface Receive as DVReceive;

    // Obtain the actual one-hop sender from the radio header.
    uses interface AMPacket;
}

implementation {

    enum {
        // ROUTE_INFINITY = 16,
        // MAX_ROUTES = 32,
        // MAX_NEIGHBORS = 20,
        // ROUTE_CHECK_INTERVAL = 1000,
        // NO_NEXT_HOP = 0xFFFF
        // these now belong in route.h

        ROUTE_CHECK_INTERVAL = 1000,
        // PART 2: DISTANCE VECTOR ROUTING
        // Expire learned routes that have not received
        // an update from their selected next hop.
        ROUTE_EXPIRATION_MS = 180000, // need more time to find path
        ROUTE_WITHDRAWAL_MS = 240000UL, // need more time to withdraw routes
        NO_NEXT_HOP = 0xFFFF
    };

    // One entry in the routing table.
    typedef struct {
        uint16_t destination;
        uint16_t nextHop;
        uint8_t cost;

        bool valid; // whether the route can currently be used
        bool direct; // whether the destination is directly connected

        // Time when this route was last refreshed.
        uint32_t lastUpdatedMs;
    } route_entry_t;

    route_entry_t routingTable[ROUTE_MAX_ROUTES];

    uint8_t routeCount = 0;
    bool started = FALSE;

    // PART 2: DISTANCE VECTOR ROUTING
    // Sequence number for our DV advertisements.
    uint16_t dvSequenceNumber = 0;

    // Track which neighbor receives the next advertisement.
    uint8_t dvNeighborCursor = 0;

    // Track the next routing-table entry to advertise.
    uint8_t dvRouteCursor = 0;

    // Forward declaration for Bellman-Ford route processing.
    // The function is implemented later in this file.
    void processDVEntry(
        uint16_t neighborID,
        uint16_t destination,
        uint8_t advertisedCost
    );

    // Find an existing destination in the routing table.
    // Return -1 if the destination is not known.
    int16_t findRoute(uint16_t destination) {
        uint8_t i;

        for (i = 0; i < routeCount; i++) {
            if (routingTable[i].destination == destination) {
                return i;
            }
        }

        return -1;
    }


    // Check whether a node appears in the current neighbor list.
    bool inNeighborList( uint16_t nodeID, uint16_t* neighbors, uint8_t count) {
        uint8_t i;

        for (i = 0; i < count; i++) {
            if (neighbors[i] == nodeID) {
                return TRUE;
            }
        }

        return FALSE;
    }


    // Synchronize direct routes with Neighbor Discovery.
    void updateDirectNeighbors() {

        uint16_t neighbors[ROUTE_MAX_NEIGHBORS];
        uint8_t neighborCount;
        uint8_t i;

        int16_t routeIndex;
        uint16_t neighborID;
        uint32_t now;

        // Track routes that depend on a failed neighbor.
        uint8_t j;
        uint16_t failedNeighborID;

        neighborCount = call NDiscovery.getNeighbors(
            neighbors,
            ROUTE_MAX_NEIGHBORS
        ); // Get the list of current neighbors from the Neighbor Discovery module.

        now = call RouteTimer.getNow();

        // First, check whether any direct neighbor disappeared.

        // PART 1: LOCAL ROUTING STATE
        // Detect when a direct neighbor disappears.
        for (i = 0; i < routeCount; i++) {

            if (routingTable[i].direct &&
                routingTable[i].valid &&
                !inNeighborList(
                    routingTable[i].destination,
                    neighbors,
                    neighborCount
                )) {
                
                failedNeighborID = routingTable[i].destination;

                // Invalidate the direct route
                routingTable[i].valid = FALSE;
                routingTable[i].cost = ROUTE_INFINITY;
                routingTable[i].nextHop = NO_NEXT_HOP;
                routingTable[i].lastUpdatedMs = now;

                dbg(ROUTING_CHANNEL,
                    "Node %d lost direct route to %d\n",
                    TOS_NODE_ID,
                    routingTable[i].destination);

                // =============================================
                // PART 2: DISTANCE VECTOR ROUTING
                // Invalidate every learned route that depends
                // on the neighbor that just disappeared.
                // =============================================
    
                for (j = 0; j < routeCount; j++) {
                
                    if (routingTable[j].valid &&
                        !routingTable[j].direct &&
                        routingTable[j].nextHop == failedNeighborID) {
                        
                        routingTable[j].valid = FALSE;
                        routingTable[j].cost = ROUTE_INFINITY;
                        routingTable[j].nextHop = NO_NEXT_HOP;
                        routingTable[j].lastUpdatedMs = now;
    
                        dbg(ROUTING_CHANNEL,
                            "Node %d invalidated route to %d "
                            "because next hop %d failed\n",
                            TOS_NODE_ID,
                            routingTable[j].destination,
                            failedNeighborID);
                    }
                }
            }
        }

        // Next, add or refresh currently active neighbors.
        for (i = 0; i < neighborCount; i++) {

            neighborID = neighbors[i];

            if (neighborID == TOS_NODE_ID) {
                continue;
            }
            // checks whether that neighbor already has an entry
            routeIndex = findRoute(neighborID);

            if (routeIndex >= 0) {

                // Existing neighbor or recovered direct link.
                if (!routingTable[routeIndex].valid ||
                    !routingTable[routeIndex].direct ||
                    routingTable[routeIndex].cost != 1) {

                    dbg(ROUTING_CHANNEL,
                        "Node %d restored direct route to %d\n",
                        TOS_NODE_ID,
                        neighborID);
                }
                // if the route already exists, it refreshes it with the current information
                routingTable[routeIndex].nextHop = neighborID;
                routingTable[routeIndex].cost = 1;
                routingTable[routeIndex].valid = TRUE;
                routingTable[routeIndex].direct = TRUE;
                routingTable[routeIndex].lastUpdatedMs = now;

            } else {

                // Do not write outside our routing table.
                if (routeCount >= ROUTE_MAX_ROUTES) {

                    dbg(ROUTING_CHANNEL,
                        "Node %d routing table full\n",
                        TOS_NODE_ID);

                    continue;
                }

                routingTable[routeCount].destination = neighborID;
                routingTable[routeCount].nextHop = neighborID;
                routingTable[routeCount].cost = 1;
                routingTable[routeCount].valid = TRUE;
                routingTable[routeCount].direct = TRUE;
                routingTable[routeCount].lastUpdatedMs = now;

                routeCount++;

                dbg(ROUTING_CHANNEL,
                    "Node %d added direct route to %d cost=1\n",
                    TOS_NODE_ID,
                    neighborID);
            }
        }
    }

    // PART 2: DISTANCE VECTOR ROUTING
    // Learned-Route Expiration
    // Remove learned routes that have not received
    // fresh information within the timeout.

    void expireLearnedRoutes() {

        uint8_t i;
        uint32_t now;

        now = call RouteTimer.getNow();

        for (i = 0; i < routeCount; i++) {

            // Never expire our own route.
            if (routingTable[i].destination == TOS_NODE_ID) {
                continue;
            }

            // Direct neighbors are managed separately
            // by Local Routing State.
            if (routingTable[i].direct) {
                continue;
            }

            // Ignore routes already marked unreachable.
            if (!routingTable[i].valid) {
                continue;
            }

            // Check how long since the last valid update.
            if ((uint32_t)(now - routingTable[i].lastUpdatedMs)
                >= ROUTE_EXPIRATION_MS) {

                routingTable[i].valid = FALSE;
                routingTable[i].cost = ROUTE_INFINITY;
                routingTable[i].nextHop = NO_NEXT_HOP;
                routingTable[i].lastUpdatedMs = now;

                dbg(ROUTING_CHANNEL,
                    "Node %d expired stale route to %d\n",
                    TOS_NODE_ID,
                    routingTable[i].destination);
            }
        }
    }

    
    // PART 2: DISTANCE VECTOR ROUTING
    // Reclaim unreachable routes after the withdrawal period.
    // Until then, they remain in advertisements with cost INF.

    void reclaimWithdrawnRoutes() {
        uint8_t i = 0;
        uint8_t j;
        uint32_t now = call RouteTimer.getNow();

        while (i < routeCount) {

            if (!routingTable[i].valid &&
                routingTable[i].cost >= ROUTE_INFINITY &&
                (uint32_t)(now - routingTable[i].lastUpdatedMs)
                    >= ROUTE_WITHDRAWAL_MS) {

                dbg(ROUTING_CHANNEL,
                    "Node %d reclaimed withdrawn route to %d\n",
                    TOS_NODE_ID,
                    routingTable[i].destination);

                // Keep the advertisement cursor aligned.
                if (i < dvRouteCursor && dvRouteCursor > 0) {
                    dvRouteCursor--;
                }

                // Shift remaining entries into the freed slot.
                for (j = i; j + 1 < routeCount; j++) {
                    routingTable[j] = routingTable[j + 1];
                }

                routeCount--;

                // Recheck this index after shifting.
                continue;
            }

            i++;
        }
    }

    // DISTANCE VECTOR ADVERTISEMENT SENDING
    // Send one packet of routing information to one
    // direct neighbor during each routing timer tick.

    void sendNextDVAdvertisement() {

        uint16_t neighbors[ROUTE_MAX_NEIGHBORS];
        uint8_t neighborCount;
        uint16_t neighborID;

        uint8_t routePos;
        uint8_t entryCount;
        uint8_t advertisedCost;

        pack advertisement;
        error_t result;

        // Get currently active direct neighbors.
        neighborCount = call NDiscovery.getNeighbors(
            neighbors,
            ROUTE_MAX_NEIGHBORS
        );

        if (neighborCount == 0) {
            dvNeighborCursor = 0;
            dvRouteCursor = 0;
            return;
        }

        // Handle changes in the number of neighbors.
        if (dvNeighborCursor >= neighborCount) {
            dvNeighborCursor = 0;
            dvRouteCursor = 0;
        }

        if (dvRouteCursor >= routeCount) {
            dvRouteCursor = 0;
        }

        neighborID = neighbors[dvNeighborCursor];

        // Clear the packet before filling its fields.
        memset(&advertisement, 0, sizeof(pack));

        advertisement.src = TOS_NODE_ID;
        advertisement.dest = neighborID;
        advertisement.seq = dvSequenceNumber++;
        advertisement.TTL = 1;
        advertisement.protocol = PROTOCOL_DV;

        entryCount = 0;

        // Pack as many routing entries as will fit.
        for (routePos = dvRouteCursor;
             routePos < routeCount &&
             entryCount < DV_MAX_ENTRIES_PER_PACKET;
             routePos++) {

            // Project 2 supports node IDs up to 255.
            if (routingTable[routePos].destination > 255) {
                dbg(ROUTING_CHANNEL,
                    "Node %d cannot advertise destination %d\n",
                    TOS_NODE_ID,
                    routingTable[routePos].destination);
                continue;
            }

            // Advertise unreachable entries as infinity.
            if (routingTable[routePos].valid) {
                advertisedCost = routingTable[routePos].cost;
            } else {
                advertisedCost = ROUTE_INFINITY;
            }

            // Self-route must always have cost 0.
            if (routingTable[routePos].destination == TOS_NODE_ID) {
                advertisedCost = 0;
            }

            // Split horizon with poison reverse:
            // Never recommend a neighbor's own route
            // back to that same neighbor.
            // infinite cost is advertised instead.
            else if (routingTable[routePos].valid &&
                     routingTable[routePos].nextHop == neighborID) {

                advertisedCost = ROUTE_INFINITY;
            }

            if (advertisedCost > ROUTE_INFINITY) {
                advertisedCost = ROUTE_INFINITY;
            }

            // Store destination and advertised cost.
            advertisement.payload[1 + 2 * entryCount] =
                (uint8_t)routingTable[routePos].destination;

            advertisement.payload[2 + 2 * entryCount] =
                advertisedCost;

            entryCount++;
        }

        // First payload byte stores the entry count.
        advertisement.payload[0] = entryCount;

        if (entryCount == 0) {
            dvRouteCursor = 0;
            dvNeighborCursor =
                (dvNeighborCursor + 1) % neighborCount;
            return;
        }

        // Send directly to this neighbor, not broadcast.
        result = call DVSender.send(advertisement, neighborID);

        if (result == SUCCESS) {
            dbg(ROUTING_CHANNEL,
                "Node %d sending DV to %d with %d entries\n",
                TOS_NODE_ID,
                neighborID,
                entryCount);

            // Advance only after the sender accepts it.
            dvRouteCursor = routePos;

            // Finished this neighbor's complete vector.
            if (dvRouteCursor >= routeCount) {

                dvRouteCursor = 0;

                dvNeighborCursor =
                    (dvNeighborCursor + 1) % neighborCount;
            }

        } else {

            dbg(ROUTING_CHANNEL,
                "Node %d DV send request failed to %d\n",
                TOS_NODE_ID,
                neighborID);
        }
    }

    // Initialize Local Routing State.
    command void Route.start() {

        if (started) {
            return;
        }

        started = TRUE;
        routeCount = 0;

        // A node always has a route to itself with cost 0.
        routingTable[0].destination = TOS_NODE_ID;
        routingTable[0].nextHop = TOS_NODE_ID;
        routingTable[0].cost = 0;
        routingTable[0].valid = TRUE;
        routingTable[0].direct = FALSE;
        routingTable[0].lastUpdatedMs = 0;

        routeCount = 1;

        dbg(ROUTING_CHANNEL,
            "Node %d initialized routing table\n",
            TOS_NODE_ID);

        call RouteTimer.startPeriodic(ROUTE_CHECK_INTERVAL);

        updateDirectNeighbors();
    }

    // Periodically check for neighbor changes.
    event void RouteTimer.fired() {
        // PART 1: LOCAL ROUTING STATE
        // Refresh direct neighbors and detect failures.
        updateDirectNeighbors();

        // PART 2: DISTANCE VECTOR ROUTING
        // Expire routes that have stopped receiving updates.
        expireLearnedRoutes();
    
        // Advertise our current routing information,
        // including any newly expired routes as INF.
        sendNextDVAdvertisement();

        // Free entries whose withdrawal period has ended.
        reclaimWithdrawnRoutes();
    }

    // Project 2: Receive one-hop DV advertisements.
    event message_t* DVReceive.receive(
        message_t* msg,
        void* payload,
        uint8_t len
    ) {
        pack* receivedPacket;

        uint16_t neighborID;
        uint16_t destination;

        uint8_t entryCount;
        uint8_t advertisedCost;
        uint8_t i;

        // Reject packets with an incorrect size.
        if (len != sizeof(pack)) {
            return msg;
        }

        receivedPacket = (pack*)payload;

        // Process only Distance Vector packets.
        if (receivedPacket->protocol != PROTOCOL_DV) {
            return msg;
        }

        // A DV advertisement is one-hop unicast.
        if (receivedPacket->dest != TOS_NODE_ID) {
            return msg;
        }

        // Use the actual radio sender's address.
        neighborID = call AMPacket.source(msg);

        // Only accept advertisements from active neighbors.
        if (!call NDiscovery.isNeighbor(neighborID)) {
            return msg;
        }

        // Read number of destination/cost entries.
        entryCount = receivedPacket->payload[0];

        // Prevent reading beyond the DV payload.
        if (entryCount == 0 ||
            entryCount > DV_MAX_ENTRIES_PER_PACKET) {
            return msg;
        }

        // Validate all advertised costs before updating.
        for (i = 0; i < entryCount; i++) {
            advertisedCost = receivedPacket->payload[2 + 2 * i];

            if (advertisedCost > ROUTE_INFINITY) {
                dbg(ROUTING_CHANNEL,
                    "Node %d rejected malformed DV from %d\n",
                    TOS_NODE_ID,
                    neighborID);
                return msg;
            }
        }

        dbg(ROUTING_CHANNEL,
            "Node %d received DV advertisement from neighbor %d\n",
            TOS_NODE_ID,
            neighborID);

        // Process each advertised destination.
        for (i = 0; i < entryCount; i++) {

            destination =
                receivedPacket->payload[1 + 2 * i];

            advertisedCost =
                receivedPacket->payload[2 + 2 * i];

            processDVEntry(
                neighborID,
                destination,
                advertisedCost
            );
        }

        // Bellman-Ford processing is complete for this packet.
        return msg;
    }

    // PART 2: DISTANCE VECTOR ROUTING
    // Bellman-Ford Route Updates

    void processDVEntry(
        uint16_t neighborID,
        uint16_t destination,
        uint8_t advertisedCost
    ) {
        int16_t routeIndex;
        uint8_t candidateCost;
        uint32_t now;

        // Never replace our own route (cost 0).
        if (destination == TOS_NODE_ID) {
            return;
        }

        // Reject invalid advertised costs.
        if (advertisedCost > ROUTE_INFINITY) {
            return;
        }

        // Bellman-Ford:
        // Cost to neighbor (1) + neighbor's cost.
        // Cap the result at INFINITY (16).
        if (advertisedCost >= ROUTE_INFINITY - 1) {
            candidateCost = ROUTE_INFINITY;
        } else {
            candidateCost = advertisedCost + 1;
        }

        now = call RouteTimer.getNow();
        routeIndex = findRoute(destination);

        // Destination already exists in our routing table.
        if (routeIndex >= 0) {

            // A confirmed direct route is already optimal.
            if (routingTable[routeIndex].direct &&
                routingTable[routeIndex].valid) {
                return;
            }

            // An update from our selected next hop must
            // be accepted even if the cost gets worse.
            if (routingTable[routeIndex].valid &&
                routingTable[routeIndex].nextHop == neighborID) {

                if (candidateCost >= ROUTE_INFINITY) {

                    routingTable[routeIndex].valid = FALSE;
                    routingTable[routeIndex].cost = ROUTE_INFINITY;
                    routingTable[routeIndex].nextHop = NO_NEXT_HOP;
                    routingTable[routeIndex].direct = FALSE;
                    routingTable[routeIndex].lastUpdatedMs = now;

                    dbg(ROUTING_CHANNEL,
                        "Node %d route to %d became unreachable\n",
                        TOS_NODE_ID,
                        destination);

                } else {

                    if (routingTable[routeIndex].cost != candidateCost) {
                        dbg(ROUTING_CHANNEL,
                            "Node %d updated route to %d via %d cost=%d\n",
                            TOS_NODE_ID,
                            destination,
                            neighborID,
                            candidateCost);
                    }

                    routingTable[routeIndex].cost = candidateCost;
                    routingTable[routeIndex].valid = TRUE;
                    routingTable[routeIndex].direct = FALSE;
                    routingTable[routeIndex].lastUpdatedMs = now;
                }

                return;
            }
            //Bellman-Ford
            // Install a better route or restore an
            // unreachable destination.
            if (candidateCost < ROUTE_INFINITY &&
                (!routingTable[routeIndex].valid ||
                 candidateCost < routingTable[routeIndex].cost)) {

                routingTable[routeIndex].nextHop = neighborID;
                routingTable[routeIndex].cost = candidateCost;
                routingTable[routeIndex].valid = TRUE;
                routingTable[routeIndex].direct = FALSE;
                routingTable[routeIndex].lastUpdatedMs = now;

                dbg(ROUTING_CHANNEL,
                    "Node %d learned route to %d via %d cost=%d\n",
                    TOS_NODE_ID,
                    destination,
                    neighborID,
                    candidateCost);
            }

            return;
        }
        //Bellman-Ford
        // Destination is new.
        // Do not install unreachable destinations.
        if (candidateCost >= ROUTE_INFINITY) {
            return;
        }

        if (routeCount >= ROUTE_MAX_ROUTES) {

            dbg(ROUTING_CHANNEL,
                "Node %d routing table full\n",
                TOS_NODE_ID);

            return;
        }

        routingTable[routeCount].destination = destination;
        routingTable[routeCount].nextHop = neighborID;
        routingTable[routeCount].cost = candidateCost;
        routingTable[routeCount].valid = TRUE;
        routingTable[routeCount].direct = FALSE;
        routingTable[routeCount].lastUpdatedMs = now;

        routeCount++;

        dbg(ROUTING_CHANNEL,
            "Node %d learned route to %d via %d cost=%d\n",
            TOS_NODE_ID,
            destination,
            neighborID,
            candidateCost);
    }

    // Return the selected next hop and cost for a destination.
    command bool Route.getRoute(
        uint16_t destination,
        uint16_t* nextHop,
        uint8_t* cost
    ) {
        int16_t routeIndex;

        if (nextHop == NULL || cost == NULL) {
            return FALSE;
        }

        *nextHop = NO_NEXT_HOP;
        *cost = ROUTE_INFINITY;

        routeIndex = findRoute(destination);

        if (routeIndex < 0) {
            return FALSE;
        }

        if (!routingTable[routeIndex].valid ||
            routingTable[routeIndex].cost >= ROUTE_INFINITY) {
            return FALSE;
        }

        *nextHop = routingTable[routeIndex].nextHop;
        *cost = routingTable[routeIndex].cost;

        return TRUE;
    }

    // Print the local routing table.
    command void Route.printRoutingTable() {

        uint8_t i;

        dbg(ROUTING_CHANNEL,
            "Node %d Routing Table:\n",
            TOS_NODE_ID);

        dbg(ROUTING_CHANNEL,
            "Dest  NextHop  Cost  State\n");

        for (i = 0; i < routeCount; i++) {

            if (routingTable[i].valid) {

                dbg(ROUTING_CHANNEL,
                    "%d     %d        %d     VALID\n",
                    routingTable[i].destination,
                    routingTable[i].nextHop,
                    routingTable[i].cost);

            } else {

                dbg(ROUTING_CHANNEL,
                    "%d     -        INF    UNREACHABLE\n",
                    routingTable[i].destination);
            }
        }

        dbg(ROUTING_CHANNEL,
            "--------------------------------------\n");
    }
}
