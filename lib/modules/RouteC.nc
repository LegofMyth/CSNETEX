#include "../../includes/am_types.h"

configuration RouteC {

    // Provide the Route interface to other modules.
    provides interface Route;

    // Use the existing Neighbor Discovery service.
    uses interface NDiscovery;
}

implementation {

    // Routing implementation.
    components RouteP;

    // Timer for checking changes in direct neighbors.
    components new TimerMilliC() as RouteTimer;

    // Expose RouteP's interface through RouteC.
    Route = RouteP.Route;

    // Give RouteP access to Neighbor Discovery.
    // Pass the external Neighbor Discovery interface to RouteP.
    NDiscovery = RouteP.NDiscovery;

    // Connect RouteP to its periodic timer.
    RouteP.RouteTimer -> RouteTimer;

    // Project 2: DV advertisements use their own AM type.
    components new SimpleSendC(AM_DV) as DVSender;
    RouteP.DVSender -> DVSender;
    
    // Receive DV advertisements separately from Project 1.
    components new AMReceiverC(AM_DV) as DVReceiver;
    RouteP.DVReceive -> DVReceiver;
    
    // Read the immediate sender's radio address.
    components ActiveMessageC;
    RouteP.AMPacket -> ActiveMessageC.AMPacket;
}
