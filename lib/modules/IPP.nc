#include "../../includes/packet.h"
#include "../../includes/channels.h"
#include "../../includes/route.h"

// PROJECT 2 - PHASE 3
// Network-layer packet forwarding.

module IPP {

    provides interface IP;

    // Use the Distance Vector routing table.
    uses interface Route;

    // Send IP packets to the selected next hop.
    uses interface SimpleSend as IPSender;

    // Receive incoming IP packets.
    uses interface Receive as IPReceive;
}

implementation {

    // Send a packet to its next hop using DV routing.
    error_t forwardPacket(pack packet) {

        uint16_t nextHop;
        uint8_t cost;
        error_t result;

        // Find a valid route to the final destination.
        if (!call Route.getRoute(
                packet.dest,
                &nextHop,
                &cost)) {

            dbg(ROUTING_CHANNEL,
                "Node %d dropping packet to %d: no route\n",
                TOS_NODE_ID,
                packet.dest);

            return FAIL;
        }

        // Use the link-layer address of the next hop,
        // not the packet's final destination.
        result = call IPSender.send(packet, nextHop);

        if (result == SUCCESS) {

            dbg(ROUTING_CHANNEL,
                "Routing Packet - src: %d, dest: %d, "
                "seq: %d, next hop: %d, cost: %d\n",
                packet.src,
                packet.dest,
                packet.seq,
                nextHop,
                cost);

        } else {

            dbg(ROUTING_CHANNEL,
                "Node %d failed to submit packet to %d\n",
                TOS_NODE_ID,
                nextHop);
        }

        return result;
    }


    // Called by Ping to send a new IP packet.
    command error_t IP.send(pack packet) {

        // Only packets with positive TTL are usable.
        if (packet.TTL == 0) {
            dbg(ROUTING_CHANNEL,
                "Node %d dropping outgoing packet: TTL 0\n",
                TOS_NODE_ID);
            return FAIL;
        }

        // A packet addressed to this node stays local.
        if (packet.dest == TOS_NODE_ID) {
            signal IP.receive(packet);
            return SUCCESS;
        }

        // The source transmits its original TTL.
        return forwardPacket(packet);
    }


    // Called when a packet arrives from the radio.
    event message_t* IPReceive.receive(
        message_t* msg,
        void* payload,
        uint8_t len
    ) {

        pack packet;

        // Reject malformed packets.
        if (payload == NULL || len != sizeof(pack)) {
            return msg;
        }

        // Copy before the receive buffer is reused.
        memcpy(&packet, payload, sizeof(pack));

        // Reject packets with expired TTL.
        if (packet.TTL == 0) {
            dbg(ROUTING_CHANNEL,
                "Node %d dropping packet: TTL expired\n",
                TOS_NODE_ID);
            return msg;
        }

        // Final destination: deliver locally.
        if (packet.dest == TOS_NODE_ID) {

            dbg(ROUTING_CHANNEL,
                "Node %d received IP packet from %d seq=%d\n",
                TOS_NODE_ID,
                packet.src,
                packet.seq);

            signal IP.receive(packet);

            return msg;
        }

        // An intermediate node needs TTL > 1
        // to transmit the packet one more hop.
        if (packet.TTL <= 1) {

            dbg(ROUTING_CHANNEL,
                "Node %d dropping packet to %d: TTL expired\n",
                TOS_NODE_ID,
                packet.dest);

            return msg;
        }

        // Decrement TTL once before forwarding.
        packet.TTL--;

        // Forward toward the final destination.
        forwardPacket(packet);

        return msg;
    }
}