#include "../../includes/packet.h"

// Connect the transport implementation to Project 2 IP.
configuration TransportC {
    provides interface Transport;
    uses interface IP;
}

implementation {
    components TransportP;

    // Expose transport operations to Node.
    Transport = TransportP.Transport;

    // Transport sends and receives through IP.
    IP = TransportP.IP;

    // Create a timer for transport retransmissions.
    components new TimerMilliC() as RetryTimer;
    
    // Connect the timer to TransportP.
    TransportP.RetryTimer -> RetryTimer;
}