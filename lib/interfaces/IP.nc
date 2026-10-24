#include "../../includes/packet.h"

// PROJECT 2 - PHASE 3
// Interface for network-layer packet forwarding.

interface IP {

    // Submit a packet for delivery.
    // The IP module will look up the destination
    // in the Distance Vector routing table.
    command error_t send(pack packet);

    // Notify the application when a packet
    // reaches its final destination.
    event void receive(pack packet);
}
