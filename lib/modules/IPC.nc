#include "../../includes/am_types.h"

// PROJECT 2 - PHASE 3
// Connect the IP forwarding module to the
// link layer and Distance Vector routing table.

configuration IPC {

    provides interface IP;

    // Routing table supplied by RouteC.
    uses interface Route;
}

implementation {

    components IPP;

    // Separate AM type for routed IP traffic.
    components new SimpleSendC(AM_IP) as IPSendC;

    components new AMReceiverC(AM_IP) as IPReceiveC;

    // Expose IP services to Node.nc.
    IP = IPP.IP;

    // Allow IPP to query the routing table.
    Route = IPP.Route;

    // Send packets to their selected next hop.
    IPP.IPSender -> IPSendC;

    // Receive routed packets from the radio.
    IPP.IPReceive -> IPReceiveC;
}