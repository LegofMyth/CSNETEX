
#ifndef ROUTE_H
#define ROUTE_H

#include "packet.h"

// Shared constants for Project 2 Distance Vector Routing.
enum {

    // RIP-style maximum metric.
    // Costs 0 through 15 are reachable.
    // Cost 16 means unreachable.
    ROUTE_INFINITY = 16,

    // Static routing table capacity.
    ROUTE_MAX_ROUTES = 32,

    // Matches the Project 1 neighbor Hashmap capacity.
    ROUTE_MAX_NEIGHBORS = 20,

    // DV payload format:
    // Byte 0 = number of entries
    // Remaining bytes = destination/cost pairs.
    DV_HEADER_SIZE = 1,

    // Each destination and cost uses one byte.
    DV_ENTRY_SIZE = 2,

    // Maximum entries fitting inside a packet.
    DV_MAX_ENTRIES_PER_PACKET =
        (PACKET_MAX_PAYLOAD_SIZE - DV_HEADER_SIZE)
        / DV_ENTRY_SIZE
};

#endif
