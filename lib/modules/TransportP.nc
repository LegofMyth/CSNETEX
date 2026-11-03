#include "../../includes/packet.h"
#include "../../includes/socket.h"
#include "../../includes/transport_packet.h"
#include <Timer.h>

module TransportP {
    provides interface Transport;
    uses interface IP;
    // Timer for connection retransmissions.
    uses interface Timer<TMilli> as RetryTimer;
}

implementation {

    enum {
    TRANSPORT_RETRY_INTERVAL = 1000,
    TRANSPORT_RETRY_TIMEOUT = 10000,
    TRANSPORT_MAX_RETRIES = 5
};

    // Store independent connection information.
    socket_store_t sockets[MAX_NUM_OF_SOCKETS];
    
    // Keep IP packet IDs separate from transport byte positions.
    uint16_t ipPacketSeq = 0;

    error_t sendSynAck(socket_t fd) {
        socket_store_t *conn = &sockets[fd];
        transport_header_t tcp;
        pack packet;

        // Create the SYN-ACK transport header.
        memset(&tcp, 0, sizeof(tcp));
        tcp.srcPort = conn->local.port;
        tcp.destPort = conn->remote.port;
        tcp.flags = TCP_FLAG_SYN | TCP_FLAG_ACK;
        tcp.seq = conn->initialSendSeq;
        tcp.ack = conn->recvNext;
        tcp.window = SOCKET_BUFFER_SIZE;
        tcp.length = 0;

        // Send the response through Project 2 IP.
        memset(&packet, 0, sizeof(packet));
        packet.src = TOS_NODE_ID;
        packet.dest = conn->remote.addr;
        packet.TTL = MAX_TTL;
        packet.protocol = PROTOCOL_TCP;
        packet.seq = ipPacketSeq++;

        memcpy(packet.payload, &tcp, sizeof(tcp));

        dbg(GENERAL_CHANNEL,
            "Node %d sending SYN-ACK to %d port %d\n",
            TOS_NODE_ID, conn->remote.addr, conn->remote.port);

        return call IP.send(packet);
    }

    error_t retransmitSyn(socket_t fd) {
        socket_store_t *conn = &sockets[fd];
        transport_header_t tcp;
        pack packet;

        // Reuse the original transport sequence number.
        memset(&tcp, 0, sizeof(tcp));

        tcp.srcPort = conn->local.port;
        tcp.destPort = conn->remote.port;
        tcp.flags = TCP_FLAG_SYN;
        tcp.seq = conn->initialSendSeq;
        tcp.window = SOCKET_BUFFER_SIZE;
        tcp.length = 0;

        // Create a new IP packet for this retransmission.
        memset(&packet, 0, sizeof(packet));

        packet.src = TOS_NODE_ID;
        packet.dest = conn->remote.addr;
        packet.TTL = MAX_TTL;
        packet.protocol = PROTOCOL_TCP;
        packet.seq = ipPacketSeq++;

        memcpy(packet.payload, &tcp, sizeof(tcp));

        dbg(GENERAL_CHANNEL,
            "Node %d retransmitting SYN to %d\n",
            TOS_NODE_ID, conn->remote.addr);

        return call IP.send(packet);
    }

    error_t handleSyn(pack *packet, transport_header_t *tcp) {
        uint8_t i;
        socket_t listener = NULL_SOCKET;
        socket_t fd = NULL_SOCKET;
        socket_store_t *conn;

        // Check whether this connection already exists.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            if (sockets[i].inUse &&
                sockets[i].local.addr == TOS_NODE_ID &&
                sockets[i].local.port == tcp->destPort &&
                sockets[i].remote.addr == packet->src &&
                sockets[i].remote.port == tcp->srcPort &&
                sockets[i].state != LISTEN) {

                // A repeated SYN must not allocate another socket.
                if (sockets[i].state == SYN_RCVD) {
                    return sendSynAck(i);
                }

                return FAIL;
            }
        }

        // Find the listening socket for this port.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            if (sockets[i].inUse &&
                sockets[i].state == LISTEN &&
                sockets[i].local.addr == TOS_NODE_ID &&
                sockets[i].local.port == tcp->destPort) {
                listener = i;
                break;
            }
        }

        if (listener == NULL_SOCKET) {
            dbg(GENERAL_CHANNEL,
                "Node %d has no listener on port %d\n",
                TOS_NODE_ID, tcp->destPort);
            return FAIL;
        }

        // Find a free socket for the new connection.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            if (!sockets[i].inUse) {
                fd = i;
                break;
            }
        }

        if (fd == NULL_SOCKET) {
            return FAIL;
        }

        // Initialize a connected record, keeping the listener.
        conn = &sockets[fd];
        memset(conn, 0, sizeof(socket_store_t));

        conn->inUse = 1;
        conn->state = SYN_RCVD;

        conn->local.addr = TOS_NODE_ID;
        conn->local.port = tcp->destPort;
        conn->remote.addr = packet->src;
        conn->remote.port = tcp->srcPort;

        // SYN consumes one sequence number in each direction.
        conn->initialRecvSeq = tcp->seq;
        conn->recvNext = tcp->seq + 1;
        conn->initialSendSeq = 1;
        conn->sendUna = 1;
        conn->sendNext = 2;
        conn->sendEnd = 2;

        conn->senderWindow = 32;
        conn->peerWindow = tcp->window;

        dbg(GENERAL_CHANNEL,
            "Node %d received SYN from %d port %d, socket %d\n",
            TOS_NODE_ID, packet->src, tcp->srcPort, fd);

        // Send SYN-ACK or release the failed connection.
        if (sendSynAck(fd) != SUCCESS) {
            memset(conn, 0, sizeof(socket_store_t));
            return FAIL;
        }

        // Start the server's handshake retry deadline.
        conn->retryCount = 0;
        conn->retryDeadline =
            call RetryTimer.getNow() + TRANSPORT_RETRY_TIMEOUT;

        return SUCCESS;
    }

    error_t sendHandshakeAck(socket_t fd) {
        socket_store_t *conn = &sockets[fd];
        transport_header_t tcp;
        pack packet;

        // Prepare the final handshake ACK.
        memset(&tcp, 0, sizeof(tcp));

        tcp.srcPort = conn->local.port;
        tcp.destPort = conn->remote.port;
        tcp.flags = TCP_FLAG_ACK;
        tcp.seq = conn->sendNext;
        tcp.ack = conn->recvNext;
        tcp.window = SOCKET_BUFFER_SIZE - conn->recvCount;
        tcp.length = 0;

        // Send through Project 2 IP routing.
        memset(&packet, 0, sizeof(packet));

        packet.src = TOS_NODE_ID;
        packet.dest = conn->remote.addr;
        packet.TTL = MAX_TTL;
        packet.protocol = PROTOCOL_TCP;
        packet.seq = ipPacketSeq++;

        memcpy(packet.payload, &tcp, sizeof(tcp));

        dbg(GENERAL_CHANNEL,
            "Node %d sending final ACK to %d\n",
            TOS_NODE_ID, conn->remote.addr);

        return call IP.send(packet);
    }

    
    error_t processTcp(pack *packet) {
        transport_header_t tcp;
        socket_store_t *conn;
        uint8_t i;
        error_t result;

        // Accept only TCP packets addressed to this node.
        if (packet == NULL ||
            packet->protocol != PROTOCOL_TCP ||
            packet->dest != TOS_NODE_ID) {
            return FAIL;
        }

        memcpy(&tcp, packet->payload, sizeof(tcp));

        // Handshake control packets contain no data.
        if (tcp.length != 0) {
            return FAIL;
        }

        // Server handles an incoming SYN.
        if (tcp.flags == TCP_FLAG_SYN) {
            return handleSyn(packet, &tcp);
        }

        // Client handles SYN-ACK.
        if (tcp.flags == (TCP_FLAG_SYN | TCP_FLAG_ACK)) {

            // Check for a repeated SYN-ACK on an established connection.
            for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
                conn = &sockets[i];

                if (!conn->inUse ||
                    conn->state != ESTABLISHED ||
                    conn->local.addr != TOS_NODE_ID ||
                    conn->local.port != tcp.destPort ||
                    conn->remote.addr != packet->src ||
                    conn->remote.port != tcp.srcPort) {
                    continue;
                }

                // Confirm this SYN-ACK matches the original handshake.
                if ((uint16_t)(tcp.seq + 1) != conn->recvNext ||
                    tcp.ack != conn->sendNext) {
                    return FAIL;
                }

                dbg(GENERAL_CHANNEL,
                    "Node %d received duplicate SYN-ACK from %d\n",
                    TOS_NODE_ID, packet->src);

                // Repeat the final ACK without creating a new connection.
                return sendHandshakeAck(i);
            }

            // Find the matching client connection.
            for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
                conn = &sockets[i];

                if (!conn->inUse ||
                    conn->state != SYN_SENT ||
                    conn->local.addr != TOS_NODE_ID ||
                    conn->local.port != tcp.destPort ||
                    conn->remote.addr != packet->src ||
                    conn->remote.port != tcp.srcPort) {
                    continue;
                }

                // SYN must be acknowledged correctly.
                if (tcp.ack != conn->sendNext) {
                    return FAIL;
                }

                // Record the server's sequence number.
                conn->initialRecvSeq = tcp.seq;
                conn->recvNext = tcp.seq + 1;
                conn->sendUna = tcp.ack;
                conn->peerWindow = tcp.window;

                dbg(GENERAL_CHANNEL,
                    "Node %d received SYN-ACK from %d\n",
                    TOS_NODE_ID, packet->src);

                // Finish the handshake.
                result = sendHandshakeAck(i);

                if (result == SUCCESS) {
                    conn->state = ESTABLISHED;

                    dbg(GENERAL_CHANNEL,
                        "Node %d connection ESTABLISHED\n",
                        TOS_NODE_ID);

                    return SUCCESS;
                }

                return FAIL;
            }

            return FAIL;
        }

        // Server handles the client's final ACK.
        if (tcp.flags == TCP_FLAG_ACK) {

            for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
                conn = &sockets[i];

                if (!conn->inUse ||
                    conn->state != SYN_RCVD ||
                    conn->local.addr != TOS_NODE_ID ||
                    conn->local.port != tcp.destPort ||
                    conn->remote.addr != packet->src ||
                    conn->remote.port != tcp.srcPort) {
                    continue;
                }

                // Verify both directions of the handshake.
                if (tcp.ack != conn->sendNext ||
                    tcp.seq != conn->recvNext) {
                    return FAIL;
                }

                conn->sendUna = tcp.ack;
                conn->peerWindow = tcp.window;
                conn->state = ESTABLISHED;

                dbg(GENERAL_CHANNEL,
                    "Node %d received final ACK from %d\n",
                    TOS_NODE_ID, packet->src);

                dbg(GENERAL_CHANNEL,
                    "Node %d connection ESTABLISHED\n",
                    TOS_NODE_ID);

                return SUCCESS;
            }
        }

        // DATA, FIN, and other ACK handling come later.
        return FAIL;
    }

    command socket_t Transport.socket() {
        uint8_t i;

        // Find an available socket.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            if (!sockets[i].inUse) {

                // Clear old connection information.
                memset(&sockets[i], 0, sizeof(socket_store_t));

                sockets[i].inUse = 1;
                sockets[i].state = CLOSED;

                return i;
            }
        }

        return NULL_SOCKET;
    }

    command error_t Transport.bind(socket_t fd, socket_addr_t *addr) {

        // Reject invalid sockets or addresses.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse ||
            addr == NULL) {
            return FAIL;
        }

        // Save this socket's local address and port.
        sockets[fd].local = *addr;

        return SUCCESS;
    }

    command error_t Transport.listen(socket_t fd) {

        // Only allocated, closed sockets can listen.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse ||
            sockets[fd].state != CLOSED) {
            return FAIL;
        }

        sockets[fd].state = LISTEN;

        // Start checking connection timeouts.
        call RetryTimer.startPeriodic(TRANSPORT_RETRY_INTERVAL);

        return SUCCESS;
    }

    command socket_t Transport.accept(socket_t fd) {
        // Connection acceptance comes with SYN handling.
        return NULL_SOCKET;
    }

    
    command error_t Transport.connect(socket_t fd, socket_addr_t *addr) {
        socket_store_t *conn;
        transport_header_t tcp;
        pack packet;
        error_t result;

        // Check the socket and destination.
        if (fd >= MAX_NUM_OF_SOCKETS || addr == NULL) {
            return FAIL;
        }

        conn = &sockets[fd];

        // Only an allocated, bound, closed socket can connect.
        if (!conn->inUse ||
            conn->state != CLOSED ||
            conn->local.addr != TOS_NODE_ID) {
            return FAIL;
        }

        // Save the remote endpoint.
        conn->remote = *addr;

        // Initialize this direction's sequence numbers.
        conn->initialSendSeq = 1;
        conn->sendUna = 1;
        conn->sendNext = 2;
        conn->sendEnd = 2;

        conn->peerWindow = 0;
        conn->senderWindow = 32;
        conn->retryCount = 0;

        // Prepare a SYN with no application data.
        memset(&tcp, 0, sizeof(tcp));

        tcp.srcPort = conn->local.port;
        tcp.destPort = conn->remote.port;
        tcp.flags = TCP_FLAG_SYN;
        tcp.seq = conn->initialSendSeq;
        tcp.ack = 0;
        tcp.window = SOCKET_BUFFER_SIZE;
        tcp.length = 0;

        // Place the transport header inside an IP packet.
        memset(&packet, 0, sizeof(packet));

        packet.src = TOS_NODE_ID;
        packet.dest = conn->remote.addr;
        packet.TTL = MAX_TTL;
        packet.protocol = PROTOCOL_TCP;
        packet.seq = ipPacketSeq++;

        memcpy(packet.payload, &tcp, sizeof(tcp));

        // Enter SYN_SENT before transmitting.
        conn->state = SYN_SENT;

        // IP selects the route to the destination.
        result = call IP.send(packet);

        if (result != SUCCESS) {
            conn->state = CLOSED;
            return FAIL;
        }

        // Start monitoring the client's SYN timeout.
        conn->retryDeadline = call RetryTimer.getNow() + TRANSPORT_RETRY_TIMEOUT;
        call RetryTimer.startPeriodic(TRANSPORT_RETRY_INTERVAL);

        dbg(GENERAL_CHANNEL,
            "Node %d sent SYN to %d port %d\n",
            TOS_NODE_ID,
            conn->remote.addr,
            conn->remote.port);

        return SUCCESS;
    }

    command uint16_t Transport.write(
        socket_t fd,
        uint8_t *buff,
        uint16_t bufflen
    ) {
        // Data transfer will be implemented later.
        return 0;
    }

    command uint16_t Transport.read(
        socket_t fd,
        uint8_t *buff,
        uint16_t bufflen
    ) {
        // Receive-buffer reading comes later.
        return 0;
    }

    command error_t Transport.receive(pack *package) {
        return processTcp(package);
    }

    command error_t Transport.close(socket_t fd) {
        // FIN handshake will be implemented later.
        return FAIL;
    }

    command error_t Transport.release(socket_t fd) {

        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse) {
            return FAIL;
        }

        // Release this connection's socket record.
        memset(&sockets[fd], 0, sizeof(socket_store_t));

        return SUCCESS;
    }

    event void IP.receive(pack packet) {
        // Process only transport packets delivered by IP.
        if (packet.protocol == PROTOCOL_TCP) {
            processTcp(&packet);
        }
    }

    
    event void RetryTimer.fired() {
        uint8_t i;
        uint32_t now = call RetryTimer.getNow();

        // Check each connection independently.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            socket_store_t *conn = &sockets[i];
            error_t result;

            if (!conn->inUse) {
                continue;
            }

            // Only incomplete handshakes need these retries.
            if (conn->state != SYN_SENT &&
                conn->state != SYN_RCVD) {
                continue;
            }

            // Wait until this connection's timeout expires.
            if ((int32_t)(now - conn->retryDeadline) < 0) {
                continue;
            }

            // Stop retrying after the configured limit.
            if (conn->retryCount >= TRANSPORT_MAX_RETRIES) {
                dbg(GENERAL_CHANNEL,
                    "Node %d handshake FAILED: socket %d, retries exhausted\n",
                    TOS_NODE_ID, i);

                memset(conn, 0, sizeof(socket_store_t));
                continue;
            }

            // Retry the control packet for the current state.
            if (conn->state == SYN_SENT) {
                result = retransmitSyn(i);
            }
            else {
                result = sendSynAck(i);
            }

            conn->retryCount++;

            // Schedule the next retry even if local submission failed.
            conn->retryDeadline =
                now + TRANSPORT_RETRY_TIMEOUT;

            dbg(GENERAL_CHANNEL,
                "Node %d socket %d retry %d/%d result=%d\n",
                TOS_NODE_ID, i,
                conn->retryCount,
                TRANSPORT_MAX_RETRIES,
                result);
        }
    }

}