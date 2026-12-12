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
        TRANSPORT_MAX_RETRIES = 5,
        // Keep the connection around for delayed FIN retransmissions.
        TRANSPORT_TIME_WAIT_MS = 20000,
        // Send a window probe every three seconds while blocked.
        TRANSPORT_WINDOW_PROBE_MS = 3000
    };

    // Store independent connection information.
    socket_store_t sockets[MAX_NUM_OF_SOCKETS];
    
    // Keep IP packet IDs separate from transport byte positions.
    uint16_t ipPacketSeq = 0;

    //These let the compiler know that the functions are defined later in the code, so it can be used before its definition.

    // Send the next queued DATA segment when the window allows.
    error_t sendOneData(socket_t fd);

    // Allow read() to advertise freed receive-buffer space.
    error_t sendDataAck(socket_t fd);
    
    // Status of the most recent application socket operation.
    uint8_t socketStatus = SOCK_OK;

    // Retransmit outstanding DATA without advancing its sequence.
    error_t retransmitData(socket_t fd);

    // Fill the available sliding window with DATA segments.
    void fillSendWindow(socket_t fd);

    // Retransmit FIN without advancing its sequence number.
    error_t retransmitFin(socket_t fd);

    // Ask the receiver to advertise its current window.
    error_t sendWindowProbe(socket_t fd);
    // 3. Three-way handshake: server sends syn-ack
    // 2. Lost Connection: retransmitted sun allows the handshake to recover without creating another connections record
    error_t sendSynAck(socket_t fd) {
        socket_store_t *conn = &sockets[fd];
        transport_header_t tcp;
        pack packet;

        // Create the SYN-ACK transport header.
        memset(&tcp, 0, sizeof(tcp));
        tcp.srcPort = conn->local.port;
        tcp.destPort = conn->remote.port;
        // 2. lost synack: reconstructs and sends synack using og handshake seq info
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

        // Send SYN-ACK to the client.
        dbg(GENERAL_CHANNEL,
            "Node %d sending SYN-ACK to %d port %d\n",
            TOS_NODE_ID, conn->remote.addr, conn->remote.port);

        return call IP.send(packet);
    }
    // 1. Lost Connection: if inital SYN is lost, connection remains in SYN_SENT. When handsake timeout expires the retry timer calls this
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
    // 2. Three-way handshake: server recieves syn
    error_t handleSyn(pack *packet, transport_header_t *tcp) {
        uint8_t i;
        socket_t listener = NULL_SOCKET;
        socket_t fd = NULL_SOCKET;
        socket_store_t *conn;
        uint8_t pendingCount = 0;

        // 2. lost syn: prevent retransmitted SYNs from allocating duplicate socket records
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
        // 5. socket interface:
        // Project 4: Count connections waiting for acceptance.
        // Include handshakes in progress and completed handshakes.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            if (sockets[i].inUse &&
                sockets[i].listenerFd == listener &&
                (sockets[i].acceptState == ACCEPT_HANDSHAKING || // api test
                 sockets[i].acceptState == ACCEPT_READY)) {
                pendingCount++;
            }
        }

        // Do not exceed the listener's pending connection capacity.
        if (pendingCount >= SOCKET_ACCEPT_BACKLOG) {
            dbg(GENERAL_CHANNEL,
                "Node %d listener %d backlog full\n",
                TOS_NODE_ID, listener);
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

            dbg(GENERAL_CHANNEL,
                "Node %d listener %d NO_RESOURCES\n",
                TOS_NODE_ID, listener);

            return FAIL;
        }

        // Initialize a connected record, keeping the listener.
        conn = &sockets[fd];
        memset(conn, 0, sizeof(socket_store_t));

        conn->inUse = 1;
        conn->state = SYN_RCVD;

        // Project 4: Remember the listener and pending acceptance.
        conn->listenerFd = listener;
        conn->acceptState = ACCEPT_HANDSHAKING;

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
    // 4. Three-way handshake: client sends final ack
    // 4. Lost Connection: if final ack lost, server can remain waiting for handshake to finish. When server retries synack,
    // client recognizes duplicate and sends final ack again
    error_t sendHandshakeAck(socket_t fd) {
        socket_store_t *conn = &sockets[fd];
        transport_header_t tcp;
        pack packet;

        // Prepare the final handshake ACK.
        memset(&tcp, 0, sizeof(tcp));

        tcp.srcPort = conn->local.port;
        tcp.destPort = conn->remote.port;
        // 3. lost synack: send or resends the final ack using the og seq
        tcp.flags = TCP_FLAG_ACK;
        // Use the original post-SYN sequence number.
        tcp.seq = (uint16_t)(conn->initialSendSeq + 1);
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

        // Send the final handshake ACK normally.
        dbg(GENERAL_CHANNEL,
            "Node %d sending final ACK to %d\n",
            TOS_NODE_ID, conn->remote.addr);

        return call IP.send(packet);

    }
    // 5. Beginning of reliable data transfer: Send an ACK for received data aka cumulative ACK
    // 1. Lost Ack: creates ack using the next expected byte (recvNext)
    // 1. Flow control: reciever advertises how much buffer space remains (128-recvCount)
    error_t sendDataAck(socket_t fd) {
        socket_store_t *conn;
        transport_header_t tcp;
        pack packet;
        error_t result;

        // Check the connection.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse) {
            return FAIL;
        }

        conn = &sockets[fd];

        // ACK the next byte expected in order.
        memset(&tcp, 0, sizeof(tcp));

        tcp.srcPort = conn->local.port;
        tcp.destPort = conn->remote.port;
        tcp.flags = TCP_FLAG_ACK;
        tcp.seq = conn->sendNext;
        tcp.ack = conn->recvNext;
        tcp.window = SOCKET_BUFFER_SIZE - conn->recvCount;
        tcp.length = 0;

        // Create a routed IP packet.
        memset(&packet, 0, sizeof(packet));

        packet.src = TOS_NODE_ID;
        packet.dest = conn->remote.addr;
        packet.TTL = MAX_TTL;
        packet.protocol = PROTOCOL_TCP;
        packet.seq = ipPacketSeq++;

        memcpy(packet.payload, &tcp, sizeof(tcp));

        // Send the ACK through Project 2 IP.
        result = call IP.send(packet);

        dbg(GENERAL_CHANNEL,
            "Node %d socket %d ACK_TX ack=%u wnd=%u result=%d\n",
            TOS_NODE_ID,
            fd,
            (unsigned int)tcp.ack,
            (unsigned int)tcp.window,
            result);

        return result;
    }
    // 1. Lost Window: sends zero-length probe to ask the receiver for updated window information
    error_t sendWindowProbe(socket_t fd) {
        socket_store_t *conn;
        transport_header_t tcp;
        pack packet;
        error_t result;

        // Allow window probes while draining queued DATA.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse ||
            (sockets[fd].state != ESTABLISHED &&
             sockets[fd].state != CLOSE_WAIT)) {
            return FAIL;
        }

        conn = &sockets[fd];

        // Probe only when the receiver has no advertised space.
        if (conn->peerWindow != 0) {
            return FAIL;
        }

        // Do not probe while DATA is still outstanding.
        if (conn->sendUna != conn->sendNext) {
            return EBUSY;
        }

        // There must be unsent application data waiting.
        if (conn->sendNext >= conn->sendEnd) {
            return FAIL;
        }

        // Build a zero-length DATA probe.
        memset(&tcp, 0, sizeof(tcp));

        tcp.srcPort = conn->local.port;
        tcp.destPort = conn->remote.port;
        tcp.flags = TCP_FLAG_DATA; //Lost Window
        tcp.seq = conn->sendNext;
        tcp.ack = conn->recvNext;
        tcp.window = SOCKET_BUFFER_SIZE - conn->recvCount;
        tcp.length = 0;

        // Build the routed IP packet.
        memset(&packet, 0, sizeof(packet));

        packet.src = TOS_NODE_ID;
        packet.dest = conn->remote.addr;
        packet.TTL = MAX_TTL;
        packet.protocol = PROTOCOL_TCP;
        packet.seq = ipPacketSeq++;

        memcpy(packet.payload, &tcp, sizeof(tcp));

        // Send through our existing IP layer.
        result = call IP.send(packet);

        dbg(GENERAL_CHANNEL,
            "Node %d socket %d WINDOW_PROBE_TX seq=%u result=%d\n",
            TOS_NODE_ID,
            fd,
            (unsigned int)tcp.seq,
            result);

        // Probes do not consume transport sequence numbers.
        return result;
    }
    // 1. flow control: check available receive buffer space before accepting new data, increase buffer usage accordingly
    // 4. Beginning of reliable data transfer: Receives DATA and checks sequence numbers
    // 1. Lost Data: if data out of order, ignore segment, send current cumulative ACK instead of delivering the bytes incorrectly.
    error_t handleData(pack *packet, transport_header_t *tcp) {
        uint8_t i;
        uint8_t j;
        uint16_t index;
        socket_store_t *conn;

        // Reject invalid segment lengths.
        if (tcp->length == 0 ||
            tcp->length > TRANSPORT_MAX_DATA) {
            return FAIL;
        }

        // Find the connection using both addresses and ports.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            conn = &sockets[i];

            if (!conn->inUse ||
                (conn->state != ESTABLISHED &&
                 conn->state != FIN_WAIT_1 &&
                 conn->state != FIN_WAIT_2) ||
                conn->local.addr != TOS_NODE_ID ||
                conn->local.port != tcp->destPort ||
                conn->remote.addr != packet->src ||
                conn->remote.port != tcp->srcPort) {
                continue;
            }
            //Lost Data:
            // Accept only the next expected sequence number.
            if (tcp->seq != conn->recvNext) {
                // Repeated or out-of-order data is not stored.
                dbg(GENERAL_CHANNEL,
                    "Node %d DATA_IGNORED seq=%u expected=%u\n",
                    TOS_NODE_ID,
                    (unsigned int)tcp->seq,
                    (unsigned int)conn->recvNext);

                // Repeat the cumulative ACK to help the sender.
                sendDataAck(i);
                return SUCCESS;
            }
            // 1. flow control:
            // Prevent the receive buffer from overflowing.
            if (tcp->length > SOCKET_BUFFER_SIZE - conn->recvCount) {
                dbg(GENERAL_CHANNEL,
                    "Node %d DATA_IGNORED receive buffer full\n",
                    TOS_NODE_ID);

                // Advertise the remaining space without accepting bytes.
                sendDataAck(i);
                return SUCCESS;
            }

            // Keep sequence numbers within our no-wrap range.
            if ((uint32_t)conn->recvNext + tcp->length > 65535UL) {
                return FAIL;
            }

            // Store received bytes in the circular buffer.
            for (j = 0; j < tcp->length; j++) {
                index = (conn->recvHead + conn->recvCount + j)
                        % SOCKET_BUFFER_SIZE;

                conn->rcvdBuff[index] =
                    packet->payload[TRANSPORT_HEADER_SIZE + j];
            }
            // 1. flow control:
            // Advance the cumulative receive position.
            conn->recvCount += tcp->length;
            conn->recvNext += tcp->length;

            dbg(GENERAL_CHANNEL,
                "Node %d socket %d DATA_RX seq=%u len=%u buffered=%u next=%u\n",
                TOS_NODE_ID,
                i,
                (unsigned int)tcp->seq,
                (unsigned int)tcp->length,
                (unsigned int)conn->recvCount,
                (unsigned int)conn->recvNext);

            // Acknowledge all bytes received in order.
            sendDataAck(i);

            return SUCCESS;
        }

        return FAIL;
    }
    // 4. flow control: updates peerwindow, detects when window opens or reopens, and calls fillsendwindow if unsent data remains
    // 6. Beginning of reliable data transfer: Processes acknowledgements
    // 4. Sliding Window: calls fillSendWindow to send additional queued DATA
    // 2. Lost Ack: checks which bytes have already been acked and frees them
    error_t handleDataAck(pack *packet, transport_header_t *tcp) {
        uint8_t i;
        uint16_t acknowledged;
        socket_store_t *conn;
        uint8_t previousWindow;
        // Find the matching established connection.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            conn = &sockets[i];

            if (!conn->inUse ||
                (conn->state != ESTABLISHED &&
                conn->state != CLOSE_WAIT) ||
                conn->local.addr != TOS_NODE_ID ||
                conn->local.port != tcp->destPort ||
                conn->remote.addr != packet->src ||
                conn->remote.port != tcp->srcPort) {
                continue;
            }

            // Ignore ACKs outside the transmitted range.
            if (tcp->ack < conn->sendUna ||
                tcp->ack > conn->sendNext) {

                dbg(GENERAL_CHANNEL,
                    "Node %d INVALID_ACK ack=%u\n",
                    TOS_NODE_ID,
                    (unsigned int)tcp->ack);

                return FAIL;
            }
            //pause/resume
            // Remember the previously advertised window.
            previousWindow = conn->peerWindow;
            // 4. flow control:
            // Update the receiver's available buffer space.
            conn->peerWindow = tcp->window;

            // Detect when the receiver's buffer becomes full.
            if (previousWindow > 0 &&
                conn->peerWindow == 0) {

                dbg(GENERAL_CHANNEL,
                    "Node %d socket %d ZERO_WINDOW detected\n",
                    TOS_NODE_ID, i);
            }

            // Detect when the receiver advertises free space again.
            if (previousWindow == 0 &&
                conn->peerWindow > 0) {

                dbg(GENERAL_CHANNEL,
                    "Node %d socket %d WINDOW_REOPENED size=%u\n",
                    TOS_NODE_ID,
                    i,
                    (unsigned int)conn->peerWindow);
            }
            // sliding window
            // Count newly acknowledged bytes.
            acknowledged = tcp->ack - conn->sendUna;

            // Never release more bytes than we retained.
            if (acknowledged > conn->sendCount) {
                return FAIL;
            }

            if (acknowledged > 0) {

                // Remove acknowledged bytes from the circular buffer.
                conn->sendHead =
                    (conn->sendHead + acknowledged)
                    % SOCKET_BUFFER_SIZE;
                // sliding window:
                conn->sendCount -= acknowledged;
                conn->sendUna = tcp->ack;

                // A valid advancing ACK resets the retry count.
                conn->retryCount = 0;

                // Keep timing any partially unacknowledged DATA.
                if (conn->sendUna != conn->sendNext) {
                    conn->retryDeadline =
                        call RetryTimer.getNow() + TRANSPORT_RETRY_TIMEOUT;
                }

                dbg(GENERAL_CHANNEL,
                    "Node %d socket %d ACK_RX ack=%u freed=%u remaining=%u\n",
                    TOS_NODE_ID,
                    i,
                    (unsigned int)tcp->ack,
                    (unsigned int)acknowledged,
                    (unsigned int)conn->sendCount);
            }
            else {
                // A duplicate ACK does not release bytes twice.
                dbg(GENERAL_CHANNEL,
                    "Node %d socket %d DUPLICATE_ACK ack=%u\n",
                    TOS_NODE_ID,
                    i,
                    (unsigned int)tcp->ack);
            }
            // sliding window
            // Refill the window after processing the ACK.
            if (conn->sendNext < conn->sendEnd) {
                fillSendWindow(i);
            }

            return SUCCESS;
        }

        return FAIL;
    }
    // 2. Orderly connection closing: recieves and acknowledges FIN
    // 6. Lost Connection: if final ack is lost, server waits for fin ack. Retry timer retransmits fin using og seq.
    // Client acks repeated fin while in closing state
    error_t handleFin(pack *packet, transport_header_t *tcp) {
        uint8_t i;
        socket_store_t *conn;

        // Find the connection associated with this FIN.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            conn = &sockets[i];

            if (!conn->inUse ||
                conn->local.addr != TOS_NODE_ID ||
                conn->local.port != tcp->destPort ||
                conn->remote.addr != packet->src ||
                conn->remote.port != tcp->srcPort) {
                continue;
            }
            // 1. lost finack: 
            // Re-ACK duplicate FINs without consuming another byte.
            if (conn->state == CLOSE_WAIT ||
                conn->state == LAST_ACK ||
                conn->state == TIME_WAIT) {

                dbg(GENERAL_CHANNEL,
                    "Node %d socket %d DUPLICATE_FIN seq=%u\n",
                    TOS_NODE_ID,
                    i,
                    (unsigned int)tcp->seq);
                // 1. lost finack: ack dup fins without increasing recvnext again
                // Extend TIME_WAIT if another FIN arrives.
                if (conn->state == TIME_WAIT) {
                    conn->retryDeadline =
                        call RetryTimer.getNow() +
                        TRANSPORT_TIME_WAIT_MS;
                }

                sendDataAck(i);
                return SUCCESS;
            }

            // Accept FIN from an open connection or active closer.
            if (conn->state != ESTABLISHED &&
                conn->state != FIN_WAIT_2) {
                return FAIL;
            }

            // FIN must match the next expected sequence.
            if (tcp->seq != conn->recvNext) {
                dbg(GENERAL_CHANNEL,
                    "Node %d socket %d FIN_OUT_OF_ORDER seq=%u expected=%u\n",
                    TOS_NODE_ID,
                    i,
                    (unsigned int)tcp->seq,
                    (unsigned int)conn->recvNext);

                sendDataAck(i);
                return SUCCESS;
            }
            //close isolation
            // Process the cumulative DATA acknowledgment 
            // carried by FIN before changing connection state.
            if (conn->state == ESTABLISHED) {
                handleDataAck(packet, tcp);
            }

            // FIN consumes one receive sequence number.
            conn->recvNext++;

            // The peer has finished its sending direction.
            conn->peerFinReceived = 1;

            dbg(GENERAL_CHANNEL,
                "Node %d socket %d FIN_RX seq=%u\n",
                TOS_NODE_ID,
                i,
                (unsigned int)tcp->seq);

            // The active closer has now received the peer's FIN.
            if (conn->state == FIN_WAIT_2) {
                conn->state = TIME_WAIT;

                // Keep the connection for delayed duplicate FINs.
                conn->retryDeadline =
                    call RetryTimer.getNow() +
                    TRANSPORT_TIME_WAIT_MS;

                dbg(GENERAL_CHANNEL,
                    "Node %d socket %d entered TIME_WAIT\n",
                    TOS_NODE_ID, i);
            }
            else {
                // The passive closer waits for its application to close.
                conn->state = CLOSE_WAIT;

                dbg(GENERAL_CHANNEL,
                    "Node %d socket %d entered CLOSE_WAIT\n",
                    TOS_NODE_ID, i);
            }

            // Acknowledge the FIN with the updated receive sequence.
            sendDataAck(i);

            // Notify the application when the peer requests closing.
            if (conn->state == CLOSE_WAIT) {
            signal Transport.peerClosed(i);
            }

            return SUCCESS;
        }

        return FAIL;
    }
    // 3. Orderly connection closing: handles the acknowledgment of a FIN
    error_t handleFinAck(pack *packet, transport_header_t *tcp) {
        uint8_t i;
        socket_store_t *conn;

        // Find the connection waiting for its FIN acknowledgment.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            conn = &sockets[i];

            // Match the local and remote connection addresses.
            if (!conn->inUse ||
                conn->local.addr != TOS_NODE_ID ||
                conn->local.port != tcp->destPort ||
                conn->remote.addr != packet->src ||
                conn->remote.port != tcp->srcPort) {
                continue;
            }

            // Only closing connections need FIN ACK processing.
            if (conn->state != FIN_WAIT_1 &&
                conn->state != LAST_ACK) {
                continue;
            }

            // The ACK must cover the FIN sequence number.
            if (tcp->ack != conn->sendNext) {
                dbg(GENERAL_CHANNEL,
                    "Node %d socket %d INVALID_FIN_ACK ack=%u expected=%u\n",
                    TOS_NODE_ID,
                    i,
                    (unsigned int)tcp->ack,
                    (unsigned int)conn->sendNext);

                return FAIL;
            }

            // Record that the FIN has been acknowledged.
            conn->sendUna = tcp->ack;
            conn->peerWindow = tcp->window;
            conn->retryCount = 0;

            // The active closer now waits for the peer's FIN.
            if (conn->state == FIN_WAIT_1) {
                conn->state = FIN_WAIT_2;

                dbg(GENERAL_CHANNEL,
                    "Node %d socket %d FIN_ACK_RX entered FIN_WAIT_2\n",
                    TOS_NODE_ID, i);
            }
            else {
                // The passive closer has completed its FIN exchange.
                conn->state = CLOSED;

                dbg(GENERAL_CHANNEL,
                    "Node %d socket %d FIN_ACK_RX entered CLOSED\n",
                    TOS_NODE_ID, i);
                
                // Notify the application of successful closure.
                signal Transport.finished(i, SUCCESS);
            }

            return SUCCESS;
        }

        return FAIL;
    }
    // 2. Lost Window: When reciever gets window probe, respond with ack that contains current advertised recieve window
    error_t handleWindowProbe(pack *packet, transport_header_t *tcp) {
        uint8_t i;
        socket_store_t *conn;

        // Find the connection that received the probe.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            conn = &sockets[i];

            if (!conn->inUse ||
                conn->local.addr != TOS_NODE_ID ||
                conn->local.port != tcp->destPort ||
                conn->remote.addr != packet->src ||
                conn->remote.port != tcp->srcPort) {
                continue;
            }

            // Only active receiving connections respond.
            if (conn->state != ESTABLISHED &&
                conn->state != CLOSE_WAIT &&
                conn->state != FIN_WAIT_1 &&
                conn->state != FIN_WAIT_2) {
                return FAIL;
            }

            dbg(GENERAL_CHANNEL,
                "Node %d socket %d WINDOW_PROBE_RX wnd=%u\n",
                TOS_NODE_ID,
                i,
                (unsigned int)(SOCKET_BUFFER_SIZE - conn->recvCount));
            //Lost Window
            // Reply with the current cumulative ACK and window.
            return sendDataAck(i);
        }

        return FAIL;
    }
    // 5. Three-way handshake: processes incoming handshake messages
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

        // A zero-length DATA packet requests a window update.
        if (tcp.flags == TCP_FLAG_DATA &&
            tcp.length == 0) {
            return handleWindowProbe(packet, &tcp);
        }

        // Normal DATA packets contain application bytes.
        if (tcp.flags == TCP_FLAG_DATA) {
            return handleData(packet, &tcp);
        }

        // SYN, SYN-ACK, and pure ACK carry no application data.
        if (tcp.length != 0) {
            return FAIL;
        }

        // Handle an incoming FIN before normal ACK processing.
        if (tcp.flags == TCP_FLAG_FIN) {
            return handleFin(packet, &tcp);
        }

        // Server handles an incoming SYN.
        if (tcp.flags == TCP_FLAG_SYN) {
            return handleSyn(packet, &tcp);
        }

        // Client handles SYN-ACK.
        if (tcp.flags == (TCP_FLAG_SYN | TCP_FLAG_ACK)) {

            // 3. Lost Connection: 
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

                // Compare against the original SYN sequence number.
                if ((uint16_t)(tcp.seq + 1) != conn->recvNext ||
                    tcp.ack !=
                    (uint16_t)(conn->initialSendSeq + 1)) {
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

                        // Tell Node that the client connection is ready.
                        signal Transport.connected(i);

                    return SUCCESS;
                }

                return FAIL;
            }

            return FAIL;
        }

        // Process FIN acknowledgments before regular DATA ACKs.
        if (tcp.flags == TCP_FLAG_ACK) {
            if (handleFinAck(packet, &tcp) == SUCCESS) {
                return SUCCESS;
            }
        }

        // Process data ACKs on established connections.
        if (tcp.flags == TCP_FLAG_ACK) {
            if (handleDataAck(packet, &tcp) == SUCCESS) {
                return SUCCESS;
            }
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

                // Project 4: Handshake completed.
                // The server application can now accept this connection.
                conn->acceptState = ACCEPT_READY;

                dbg(GENERAL_CHANNEL,
                    "Node %d received final ACK from %d\n",
                    TOS_NODE_ID, packet->src);

                dbg(GENERAL_CHANNEL,
                    "Node %d connection ESTABLISHED\n",
                    TOS_NODE_ID);

                // Tell Node that the server connection is ready.
                signal Transport.connected(i);

                return SUCCESS;
            }
        }

        // DATA, FIN, and other ACK handling come later.
        return FAIL;
    }
    // Return the result of the most recent socket operation. api test
    command uint8_t Transport.lastStatus() {
        return socketStatus;
    }
    // 1. socket interface: scans 4-record socket table
    command socket_t Transport.socket() {
        uint8_t i;

        // Find an available socket.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            if (!sockets[i].inUse) {

                // Clear old connection information.
                memset(&sockets[i], 0,
                       sizeof(socket_store_t));

                sockets[i].inUse = 1; // api test
                sockets[i].state = CLOSED;

                socketStatus = SOCK_OK;
                return i;
            }
        }

        socketStatus = SOCK_NO_RESOURCES; // api test
        return NULL_SOCKET;
    }
    
    // 2. socket interface:
    // project 4: Bind only to this node and a valid application port.
    command error_t Transport.bind(
        socket_t fd,
        socket_addr_t *addr
    ) {
        uint8_t i;

        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse) {

            socketStatus = SOCK_BAD_FD;
            return FAIL;
        }

        if (sockets[fd].state != CLOSED ||
            sockets[fd].isBound) {

            socketStatus = SOCK_BAD_STATE;
            return FAIL;
        }

        if (addr == NULL ||
            addr->addr != TOS_NODE_ID ||
            addr->port == 0 ||
            addr->port == ROOT_SOCKET_PORT) {

            socketStatus = SOCK_BAD_ADDRESS;
            return FAIL;
        }

        // Reject another explicit bind to an occupied port. api test
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            if (i != fd &&
                sockets[i].inUse &&
                sockets[i].local.addr == addr->addr &&
                sockets[i].local.port == addr->port) {

                socketStatus = SOCK_ADDRESS_IN_USE;
                return FAIL;
            }
        }

        sockets[fd].local = *addr;
        sockets[fd].isBound = 1;

        socketStatus = SOCK_OK;
        return SUCCESS;
    }

    // 3. socket interface: 
        // project 4: Listen only on this node and a valid application port.
    command error_t Transport.listen(socket_t fd) {

        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse) {

            socketStatus = SOCK_BAD_FD;
            return FAIL;
        }

        if (!sockets[fd].isBound ||
            sockets[fd].state != CLOSED ||
            sockets[fd].local.addr != TOS_NODE_ID) {

            socketStatus = SOCK_BAD_STATE;
            return FAIL;
        }

        sockets[fd].state = LISTEN;

        call RetryTimer.startPeriodic(
            TRANSPORT_RETRY_INTERVAL);

        socketStatus = SOCK_OK;
        return SUCCESS;
    }
    
    // listener independence: Each listener can independently accept connections without affecting other listeners.
    // ACCPET_HANDSHAKE: Handshake is still in progress
    // ACCEPT_READY: handshake has finished, but the application has not accepted the connection yet.
    // 6. socket interface: when it finds one it changes acceptance state to accepted
    command socket_t Transport.accept(socket_t fd) {
        uint8_t i;

        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse) {

            socketStatus = SOCK_BAD_FD;
            return NULL_SOCKET;
        }

        if (sockets[fd].state != LISTEN) {
            socketStatus = SOCK_BAD_STATE;
            return NULL_SOCKET;
        }

        // Find a completed connection for this listener.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {
            if (sockets[i].inUse &&
                sockets[i].listenerFd == fd &&
                sockets[i].acceptState == ACCEPT_READY && // api test
                sockets[i].state == ESTABLISHED) {

                sockets[i].acceptState = ACCEPTED;

                dbg(GENERAL_CHANNEL,
                    "Node %d ACCEPT listener=%d socket=%d remote=%d port=%d\n",
                    TOS_NODE_ID,
                    fd,
                    i,
                    sockets[i].remote.addr,
                    sockets[i].remote.port);

                socketStatus = SOCK_OK;
                return i;
            }
        }

        // No connection is ready. Retry later.
        socketStatus = SOCK_WOULD_BLOCK;
        return NULL_SOCKET;
    }
    // 4. socket interface:
    // 1. Three-way handshake: client creates and sends syn
    command error_t Transport.connect(socket_t fd, socket_addr_t *addr) {
        socket_store_t *conn; // Pointer to the socket's connection information.
        transport_header_t tcp;
        pack packet;
        error_t result;

        // Validate the descriptor.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse) {

            socketStatus = SOCK_BAD_FD;
            return FAIL;
        }

        conn = &sockets[fd];

        // Validate the connection state.
        if (!conn->isBound ||
            conn->state != CLOSED ||
            conn->local.addr != TOS_NODE_ID) {

            socketStatus = SOCK_BAD_STATE;
            return FAIL;
        }

        // Reject invalid destination addresses or ports.
        if (addr == NULL ||
            addr->port == 0 ||
            addr->port == ROOT_SOCKET_PORT) {

            socketStatus = SOCK_BAD_ADDRESS;
            return FAIL;
        }

        // Save the remote endpoint.
        conn->remote = *addr;

        // Initialize this direction's sequence numbers.
        conn->initialSendSeq = 1;
        conn->sendUna = 1; // The first byte to be acknowledged.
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
            socketStatus = SOCK_CONNECTION_FAILED;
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
        
        socketStatus = SOCK_OK;

        return SUCCESS;
    }
    // 2. Beginning of reliable data transfer: Sends a DATA segment
    // 3. Sliding Window: calculates outstanding bytes: sendNext-sendUna.
    // 2. Flow Control: checks sender and reciever window, when advertised window is 0, stops sending new DATA until space available
    error_t sendOneData(socket_t fd) {
        socket_store_t *conn;
        transport_header_t tcp;
        pack packet;
        uint16_t available;
        uint16_t offset;
        uint16_t index;
        uint16_t inFlight;
        uint16_t usableWindow;
        uint8_t dataLength;
        uint8_t i;
        error_t result;

        // Allow queued DATA to finish during passive closing.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse ||
            (sockets[fd].state != ESTABLISHED &&
             sockets[fd].state != CLOSE_WAIT)) {
            return FAIL;
        }

        conn = &sockets[fd];

        // sliding window
        // Count bytes sent but not yet acknowledged.
        inFlight = conn->sendNext - conn->sendUna;

        // Use the smaller of the sender and receiver windows.
        usableWindow = conn->senderWindow;

        if (conn->peerWindow < usableWindow) {
            usableWindow = conn->peerWindow;
        }

        // Stop when the entire allowed window is occupied.
        if (inFlight >= usableWindow) {
            return EBUSY;
        }

        // Check whether new application bytes are queued.
        if (conn->sendNext >= conn->sendEnd) {
            return SUCCESS;
        }

        // A zero receive window prevents new data.
        if (conn->peerWindow == 0) {
            return EBUSY;
        }

        available = conn->sendEnd - conn->sendNext;
        dataLength = TRANSPORT_MAX_DATA;

        // Respect queued bytes and both sending windows.
        if (available < dataLength) {
            dataLength = available;
        }

        // Send only what fits in the remaining window.
        if (usableWindow - inFlight < dataLength) {
            dataLength = usableWindow - inFlight;
        }

        if (dataLength == 0) {
            return EBUSY;
        }

        // Prepare the transport header.
        memset(&tcp, 0, sizeof(tcp));

        tcp.srcPort = conn->local.port;
        tcp.destPort = conn->remote.port;
        tcp.flags = TCP_FLAG_DATA;
        tcp.seq = conn->sendNext;
        tcp.ack = 0;
        tcp.window = SOCKET_BUFFER_SIZE - conn->recvCount;
        tcp.length = dataLength;

        // Prepare a new routed IP packet.
        memset(&packet, 0, sizeof(packet));

        packet.src = TOS_NODE_ID;
        packet.dest = conn->remote.addr;
        packet.TTL = MAX_TTL;
        packet.protocol = PROTOCOL_TCP;
        packet.seq = ipPacketSeq++;

        memcpy(packet.payload, &tcp, sizeof(tcp));

        // Copy the next unsent bytes from the circular buffer.
        offset = conn->sendNext - conn->sendUna;

        for (i = 0; i < dataLength; i++) {
            index = (conn->sendHead + offset + i)
                    % SOCKET_BUFFER_SIZE;

            packet.payload[TRANSPORT_HEADER_SIZE + i] =
                conn->sendBuff[index];
        }

        // Submit the segment through Distance Vector IP routing.
        result = call IP.send(packet);

        if (result != SUCCESS) {
            return result;
        }
        // sliding window
        // Advance only after IP accepts the send request.
        conn->sendNext += dataLength;

        // Start the timer only for the first outstanding segment.
        if (inFlight == 0) {
            conn->retryCount = 0;
            conn->retryDeadline =
                call RetryTimer.getNow() + TRANSPORT_RETRY_TIMEOUT;
        }

        dbg(GENERAL_CHANNEL,
            "Node %d socket %d DATA_TX seq=%u len=%u\n",
            TOS_NODE_ID,
            fd,
            (unsigned int)tcp.seq,
            (unsigned int)dataLength);

        return SUCCESS;
    }
    // 2. flow control: stop sending when sendonedata can't transmit bc window is full or trans is temp unavailable
    // 3. Beginning of reliable data transfer: Allows multiple outstanding (in-flight) segments
    // 2. Sliding Window: calls sendOneData, stop when window full, no queued DATA
    void fillSendWindow(socket_t fd) {
        socket_store_t *conn;
        uint16_t previousNext;
        error_t result;

        // Check that the socket is valid.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse ||
            (sockets[fd].state != ESTABLISHED &&
             sockets[fd].state != CLOSE_WAIT)) {
            return;
        }

        conn = &sockets[fd];

        // Keep sending while queued bytes remain.
        while (conn->sendNext < conn->sendEnd) {

            // Remember the current sending position.
            previousNext = conn->sendNext;

            // Send the next segment if the window allows.
            result = sendOneData(fd);

            // Stop if the window is full or IP is busy.
            if (result != SUCCESS) {
                break;
            }

            // Avoid looping if no bytes were transmitted.
            if (conn->sendNext == previousNext) {
                break;
            }
        }
    }
    // 7. Beginning of reliable data transfer: Retransmits unacknowledged DATA
    // 2. Lost Data: if DATA stays unacked past the retransmission deadline, resend outstanding bytes
    error_t retransmitData(socket_t fd) {
        socket_store_t *conn;
        transport_header_t tcp;
        pack packet;
        uint16_t outstanding;
        uint16_t offset;
        uint16_t bufferIndex;
        uint8_t dataLength;
        uint8_t i;
        error_t result;

        // Check for a valid established connection.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse ||
            (sockets[fd].state != ESTABLISHED &&
             sockets[fd].state != CLOSE_WAIT)) {
            return FAIL;
        }

        conn = &sockets[fd];

        // Nothing to retransmit if all DATA is acknowledged.
        if (conn->sendUna >= conn->sendNext) {
            return FAIL;
        }
        //Lost Data:
        // Count all transmitted but unacknowledged bytes.
        outstanding = conn->sendNext - conn->sendUna;

        // Make sure the outstanding bytes are still buffered.
        if (outstanding > conn->sendCount) {
            return FAIL;
        }

        offset = 0;

        // Retransmit the outstanding DATA in sequence order.
        while (offset < outstanding) {

            dataLength = TRANSPORT_MAX_DATA;

            // Limit the final retransmission segment.
            if (outstanding - offset < dataLength) {
                dataLength = outstanding - offset;
            }

            // Rebuild the transport header.
            memset(&tcp, 0, sizeof(tcp));

            tcp.srcPort = conn->local.port;
            tcp.destPort = conn->remote.port;
            tcp.flags = TCP_FLAG_DATA;
            tcp.seq = conn->sendUna + offset; //Lost Data
            tcp.ack = 0;
            tcp.window = SOCKET_BUFFER_SIZE - conn->recvCount;
            tcp.length = dataLength;

            // Build a new routed IP packet.
            memset(&packet, 0, sizeof(packet));

            packet.src = TOS_NODE_ID;
            packet.dest = conn->remote.addr;
            packet.TTL = MAX_TTL;
            packet.protocol = PROTOCOL_TCP;
            packet.seq = ipPacketSeq++;

            memcpy(packet.payload, &tcp, sizeof(tcp));

            // Copy the outstanding bytes from the send buffer.
            for (i = 0; i < dataLength; i++) {
                bufferIndex =
                    (conn->sendHead + offset + i)
                    % SOCKET_BUFFER_SIZE;

                packet.payload[TRANSPORT_HEADER_SIZE + i] =
                    conn->sendBuff[bufferIndex];
            }

            // Send each segment through Project 2 IP routing.
            result = call IP.send(packet);

            if (result != SUCCESS) {
                dbg(GENERAL_CHANNEL,
                    "Node %d socket %d DATA_RETRY_SEND_FAILED seq=%u result=%d\n",
                    TOS_NODE_ID,
                    fd,
                    (unsigned int)tcp.seq,
                    result);

                return result;
            }

            dbg(GENERAL_CHANNEL,
                "Node %d socket %d DATA_RETRY seq=%u len=%u attempt=%u\n",
                TOS_NODE_ID,
                fd,
                (unsigned int)tcp.seq,
                (unsigned int)dataLength,
                (unsigned int)conn->retryCount);

            // Move to the next unacknowledged byte range.
            offset += dataLength;
        }

        // Keep sendNext unchanged during retransmission.
        return SUCCESS;
    }
    // 4. Orderly connection closing: Retries an unacknowledged FIN
    // 5. Lost Connection
    error_t retransmitFin(socket_t fd) {
        socket_store_t *conn;
        transport_header_t tcp;
        pack packet;
        error_t result;

        // Check for a connection waiting for its FIN ACK.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse) {
            return FAIL;
        }

        conn = &sockets[fd];

        // Only these states have an unacknowledged FIN.
        if (conn->state != FIN_WAIT_1 &&
            conn->state != LAST_ACK) {
            return FAIL;
        }

        // Rebuild the original FIN transport header.
        memset(&tcp, 0, sizeof(tcp));

        tcp.srcPort = conn->local.port;
        tcp.destPort = conn->remote.port;
        tcp.flags = TCP_FLAG_FIN;

        // FIN already consumed one sequence number.
        tcp.seq = conn->sendNext - 1;

        tcp.ack = conn->recvNext;
        tcp.window = SOCKET_BUFFER_SIZE - conn->recvCount;
        tcp.length = 0;

        // Build a new routed IP packet.
        memset(&packet, 0, sizeof(packet));

        packet.src = TOS_NODE_ID;
        packet.dest = conn->remote.addr;
        packet.TTL = MAX_TTL;
        packet.protocol = PROTOCOL_TCP;
        packet.seq = ipPacketSeq++;

        memcpy(packet.payload, &tcp, sizeof(tcp));

        // Send the FIN again through Project 2 IP routing.
        result = call IP.send(packet);

        dbg(GENERAL_CHANNEL,
            "Node %d socket %d FIN_RETRY seq=%u attempt=%u result=%d\n",
            TOS_NODE_ID,
            fd,
            (unsigned int)tcp.seq,
            (unsigned int)conn->retryCount,
            result);

        // Do not increment sendNext during retransmission.
        return result;
    }
    // 1. Beginning of reliable data transfer: Stores outgoing application data
    // 1. Sliding Window: DATA enters send buffer
    // 1. partial: increases sendCount and sendEnd, calls fillSendWindow() and returns the accepted byte count.
    command uint16_t Transport.write(
        socket_t fd,
        uint8_t *buff,
        uint16_t bufflen
    ) {
        socket_store_t *conn;
        uint16_t freeSpace;
        uint16_t accepted;
        uint16_t i;
        uint16_t index;

        // Validate the socket descriptor.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse) {

            socketStatus = SOCK_BAD_FD;
            return 0;
        }

        conn = &sockets[fd];

        // Do not accept new writes after local close starts.
        if ((conn->state != ESTABLISHED &&
             conn->state != CLOSE_WAIT) ||
            conn->closeRequested) {

            socketStatus = SOCK_BAD_STATE;
            return 0;
        }

        // A zero-length write is a successful no-op.
        if (bufflen == 0) {
            socketStatus = SOCK_OK;
            return 0;
        }

        if (buff == NULL) {
            socketStatus = SOCK_BAD_BUFFER;
            return 0;
        }
        //1. partial:
        // Count free space, including unacknowledged data. api test
        freeSpace = SOCKET_BUFFER_SIZE - conn->sendCount;

        // Accept only what fits in the buffer.
        accepted = bufflen;

        if (accepted > freeSpace) {
            accepted = freeSpace;
        }

        // Prevent logical sequence-number wraparound.
        if (accepted > 65535UL - conn->sendEnd) {
            accepted = 65535UL - conn->sendEnd;
        }

        // Copy accepted bytes into the circular buffer.
        for (i = 0; i < accepted; i++) {
            index = (conn->sendHead +
                     conn->sendCount + i) % SOCKET_BUFFER_SIZE;

            conn->sendBuff[index] = buff[i];
        }

        // Track queued application bytes.
        conn->sendCount += accepted;
        conn->sendEnd += accepted;

        dbg(GENERAL_CHANNEL,
            "Node %d socket %d WRITE accepted=%u queued=%u\n",
            TOS_NODE_ID, fd,
            (unsigned int)accepted,
            (unsigned int)conn->sendCount);

        // Fill the available window with queued DATA segments.
        if (accepted > 0) {
            fillSendWindow(fd);
        }
        if (accepted > 0) {
            socketStatus = SOCK_OK;
        }
        else if (conn->sendEnd == 65535UL) {
            socketStatus = SOCK_LIMIT;
        }
        else {
            socketStatus = SOCK_WOULD_BLOCK; // api test
        }

        return accepted;
    }
    // consumes bytes from the receive buffer and frees space for incoming data
    // 3. Flow Control: calls sendDataAck to advertise new available space
    command uint16_t Transport.read(
        socket_t fd,
        uint8_t *buff,
        uint16_t bufflen
    ) {
        socket_store_t *conn;
        uint16_t bytesToRead;
        uint16_t i;
        uint16_t index;

        // Validate the socket descriptor.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse) {

            socketStatus = SOCK_BAD_FD;
            return 0;
        }

        conn = &sockets[fd];

        // Permit reads while receiving or draining DATA.
        if (conn->state != ESTABLISHED &&
            conn->state != CLOSE_WAIT &&
            conn->state != FIN_WAIT_1 &&
            conn->state != FIN_WAIT_2 &&
            conn->state != LAST_ACK &&
            conn->state != TIME_WAIT &&
            !(conn->state == CLOSED &&
              conn->peerFinReceived)) {

            socketStatus = SOCK_BAD_STATE;
            return 0;
        }

        // A zero-length read does not indicate EOF.
        if (bufflen == 0) {
            socketStatus = SOCK_OK;
            return 0;
        }

        if (buff == NULL) {
            socketStatus = SOCK_BAD_BUFFER;
            return 0;
        }

        // Distinguish EOF from temporary lack of DATA. api test
        if (conn->recvCount == 0) {

            if (conn->peerFinReceived) {
                socketStatus = SOCK_EOF;
            }
            else {
                socketStatus = SOCK_WOULD_BLOCK;
            }

            return 0;
        }

        // Read only the bytes currently available.
        bytesToRead = bufflen;

        if (bytesToRead > conn->recvCount) {
            bytesToRead = conn->recvCount;
        }

        // Copy data from the circular receive buffer.
        for (i = 0; i < bytesToRead; i++) {
            index = (conn->recvHead + i)
                    % SOCKET_BUFFER_SIZE;

            buff[i] = conn->rcvdBuff[index];
        }
        // 2. partial: 
        // Advance the buffer head after reading.
        conn->recvHead =
            (conn->recvHead + bytesToRead)
            % SOCKET_BUFFER_SIZE;
        // 3. flow control:
        // Release the consumed receive-buffer space.
        conn->recvCount -= bytesToRead;

        if (bytesToRead > 0) {
            dbg(GENERAL_CHANNEL,
                "Node %d socket %d READ bytes=%u remaining=%u\n",
                TOS_NODE_ID,
                fd,
                (unsigned int)bytesToRead,
                (unsigned int)conn->recvCount);
                
            // Advertise freed space while the connection exists.
            if (conn->state != CLOSED) {
                sendDataAck(fd);
            }
        }

        socketStatus = SOCK_OK;
        return bytesToRead;
    }

    command error_t Transport.receive(pack *package) {
        return processTcp(package);
    }
    // 1. Orderly connection closing: Initiates FIN when all DATA is acknowledged and no unacknowledged application data remains.
    error_t tryStartFin(socket_t fd) {
        socket_store_t *conn;
        transport_header_t tcp;
        pack packet;
        error_t result;
        // Remember which closing state to enter.
        enum socket_state nextCloseState;

        // Reject invalid or inactive sockets.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse) {
            return FAIL;
        }

        conn = &sockets[fd];

        // The client can initiate a normal active close.
        if (conn->state == ESTABLISHED) {
            nextCloseState = FIN_WAIT_1;
        }
        // The server can close after receiving the client's FIN.
        else if (conn->state == CLOSE_WAIT) {
            nextCloseState = LAST_ACK;
        }
        else {
            return FAIL;
        }

        // Do not close while application DATA remains unacknowledged. close isolation
        if (conn->sendUna != conn->sendNext ||
            conn->sendNext != conn->sendEnd) {

            dbg(GENERAL_CHANNEL,
                "Node %d socket %d CLOSE_WAIT_DATA\n",
                TOS_NODE_ID, fd);

            return EBUSY;
        }

        // Prepare the FIN transport header.
        memset(&tcp, 0, sizeof(tcp));

        tcp.srcPort = conn->local.port;
        tcp.destPort = conn->remote.port;
        tcp.flags = TCP_FLAG_FIN;
        tcp.seq = conn->sendNext;
        tcp.ack = conn->recvNext;
        tcp.window = SOCKET_BUFFER_SIZE - conn->recvCount;
        tcp.length = 0;

        // Create a routed IP packet.
        memset(&packet, 0, sizeof(packet));

        packet.src = TOS_NODE_ID;
        packet.dest = conn->remote.addr;
        packet.TTL = MAX_TTL;
        packet.protocol = PROTOCOL_TCP;
        packet.seq = ipPacketSeq++;

        memcpy(packet.payload, &tcp, sizeof(tcp));

        // Send FIN through the existing IP layer.
        result = call IP.send(packet);

        if (result != SUCCESS) {
            return result;
        }

        // FIN consumes one transport sequence number. close isolation:
        conn->sendNext++;

        // Enter the appropriate client or server closing state.
        conn->closeRequested = 1;
        conn->state = nextCloseState;

        // Prepare for FIN retransmission in a later step.
        conn->retryCount = 0;
        conn->retryDeadline =
            call RetryTimer.getNow() + TRANSPORT_RETRY_TIMEOUT;

        dbg(GENERAL_CHANNEL,
            "Node %d socket %d FIN_TX seq=%u\n",
            TOS_NODE_ID,
            fd,
            (unsigned int)tcp.seq);

        return SUCCESS;
    }
    // Close Isolation: Releases only the selected socket record, making its descriptor reusable. 
    // Other sockets remain untouched.
    command error_t Transport.close(socket_t fd) {
        socket_store_t *conn;
        uint8_t i;

        // Validate the descriptor.
        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse) {

            socketStatus = SOCK_BAD_FD;
            return FAIL;
        }

        conn = &sockets[fd];

        // Close a listener without closing accepted sockets. api test
        if (conn->state == LISTEN) {

            for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {

                if (i == fd ||
                    !sockets[i].inUse ||
                    sockets[i].listenerFd != fd) {
                    continue;
                }

                // Preserve connections already accepted.
                if (sockets[i].acceptState == ACCEPTED) {
                    sockets[i].listenerFd = NULL_SOCKET;
                }
                // Abandon connections not yet accepted.
                else if (
                    sockets[i].acceptState == ACCEPT_HANDSHAKING ||
                    sockets[i].acceptState == ACCEPT_READY) {

                    memset(&sockets[i], 0,
                           sizeof(socket_store_t));
                }
            }

            memset(conn, 0, sizeof(socket_store_t));

            dbg(GENERAL_CHANNEL,
                "Node %d LISTENER_CLOSED fd=%d\n",
                TOS_NODE_ID, fd);

            socketStatus = SOCK_OK;
            return SUCCESS;
        }

        // A newly allocated, unconnected socket can be freed.
        if (conn->state == CLOSED &&
            !conn->peerFinReceived) {

            memset(conn, 0, sizeof(socket_store_t));

            socketStatus = SOCK_OK;
            return SUCCESS;
        }

        // Only connected sockets may request graceful close.
        if (conn->state != ESTABLISHED &&
            conn->state != CLOSE_WAIT) {

            socketStatus = SOCK_BAD_STATE;
            return FAIL;
        }

        // Stop accepting new writes, but preserve queued DATA. close isolation
        if (!conn->closeRequested) {
            conn->closeRequested = 1;

            dbg(GENERAL_CHANNEL,
                "Node %d socket %d CLOSE_REQUESTED queued=%u\n",
                TOS_NODE_ID,
                fd,
                (unsigned int)conn->sendCount);
        }

        // RetryTimer will send FIN after DATA drains. close isolation
        socketStatus = SOCK_OK;
        return SUCCESS;
    }
    // listener independence: Each listener can independently accept connections without affecting other listeners.
    
    // Explicitly abandons and frees the specified socket record, making its descriptor reusable. Other sockets remain unaffected.
    command error_t Transport.release(socket_t fd) {

        if (fd >= MAX_NUM_OF_SOCKETS ||
            !sockets[fd].inUse) {

            socketStatus = SOCK_BAD_FD;
            return FAIL;
        }

        // Listeners must use close() for backlog cleanup.
        if (sockets[fd].state == LISTEN) {
            socketStatus = SOCK_BAD_STATE;
            return FAIL;
        }

        // Explicitly abandon and release this socket. close isolation api test
        memset(&sockets[fd], 0, sizeof(socket_store_t));

        socketStatus = SOCK_OK;
        return SUCCESS;
    }

    event void IP.receive(pack packet) {
        // Process only transport packets delivered by IP.
        if (packet.protocol == PROTOCOL_TCP) {
            processTcp(&packet);
        }
    }

    // Periodically check for retransmissions and timeouts.
    // 10 second retransmission timeout, limit of 5 retries, 20 second TIME_WAIT.
    // 1. Failed connection: Tries handshake until reaching limit, then reports failure and clears that connection record instead of retrying indefinitely.
    // TRANSPORT_MAX_RETRIES
    event void RetryTimer.fired() {
        uint8_t i;
        uint32_t now = call RetryTimer.getNow();

        // Check each connection independently.
        for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) { //api test
            socket_store_t *conn = &sockets[i];
            error_t result;

            if (!conn->inUse) {
                continue;
            }

            // Expire TIME_WAIT after allowing delayed FIN retransmissions.
            if (sockets[i].inUse &&
                sockets[i].state == TIME_WAIT) {
                
                if ((int32_t)(call RetryTimer.getNow() -
                    sockets[i].retryDeadline) >= 0) {
                    
                    sockets[i].state = CLOSED;

                    dbg(GENERAL_CHANNEL,
                        "Node %d socket %d TIME_WAIT expired, entered CLOSED\n",
                        TOS_NODE_ID, i);

                    // Notify the application of successful closure.
                    signal Transport.finished(i, SUCCESS);
                }

                continue;
            }

            // Process an asynchronous graceful-close request.
            if (conn->closeRequested &&
                (conn->state == ESTABLISHED ||
                 conn->state == CLOSE_WAIT)) {

                // Wait until all accepted DATA is acknowledged.
                if (conn->sendUna == conn->sendNext &&
                    conn->sendNext == conn->sendEnd) {

                    // Respect the retry delay after a failed send.
                    if (conn->retryCount > 0 &&
                        (int32_t)(now -
                            conn->retryDeadline) < 0) {
                        continue;
                    }

                    // Bound repeated FIN submission failures.
                    if (conn->retryCount >=
                        TRANSPORT_MAX_RETRIES) {

                        dbg(GENERAL_CHANNEL,
                            "Node %d socket %d CLOSE_FAILED\n",
                            TOS_NODE_ID, i);

                        conn->state = CLOSED;

                        signal Transport.finished(i, FAIL);

                        if (conn->inUse) {
                            memset(conn, 0,
                                   sizeof(socket_store_t));
                        }

                        continue;
                    }

                    result = tryStartFin(i);

                    if (result != SUCCESS) {
                        conn->retryCount++;

                        conn->retryDeadline =
                            now + TRANSPORT_RETRY_TIMEOUT;
                    }

                    continue;
                }

                // Retry unsent queued bytes if IP was busy.
                if (conn->sendUna == conn->sendNext &&
                    conn->sendNext < conn->sendEnd &&
                    conn->peerWindow > 0) {

                    fillSendWindow(i);
                }
            }

            // Retransmit FIN while waiting for its acknowledgment.
            if (conn->state == FIN_WAIT_1 ||
                conn->state == LAST_ACK) {

                // Wait until the FIN retry deadline expires.
                if ((int32_t)(now - conn->retryDeadline) < 0) {
                    continue;
                }

                // Stop after too many FIN retransmissions.
                if (conn->retryCount >= TRANSPORT_MAX_RETRIES) {
                    dbg(GENERAL_CHANNEL,
                        "Node %d socket %d FIN_FAILED after %u retries\n",
                        TOS_NODE_ID,
                        i,
                        (unsigned int)conn->retryCount);

                    conn->state = CLOSED;
                    conn->closeRequested = 1;

                    // Report unsuccessful connection closing.
                    signal Transport.finished(i, FAIL);

                    if (conn->inUse) {
                        memset(conn, 0, sizeof(socket_store_t));
                    }

                    continue;
                }
                 // 2. lost finack: retransmit og fin when it ack is missing
                // Retry the original FIN sequence number.
                conn->retryCount++;
                result = retransmitFin(i);

                // Schedule another retry if no ACK arrives.
                conn->retryDeadline =
                    now + TRANSPORT_RETRY_TIMEOUT;

                continue;
            }
            // lost window: sends a probe every 3 seconds
            // probing is when you are waiting for a window to open up to send more data.
            // Check whether an established socket needs probes.
            if (conn->state == ESTABLISHED ||
                conn->state == CLOSE_WAIT) {
                // 3. Lost Window:
                // Probe only when the window is zero,
                // no DATA is outstanding, and unsent bytes remain.
                if (conn->peerWindow == 0 &&
                    conn->sendUna == conn->sendNext &&
                    conn->sendNext < conn->sendEnd) {

                    // Schedule the first probe.
                    if (conn->probeDeadline == 0) {
                        conn->probeDeadline =
                            now + TRANSPORT_WINDOW_PROBE_MS;
                    }
                    // Send another probe when its deadline arrives.
                    else if ((int32_t)(now -
                             conn->probeDeadline) >= 0) {

                        sendWindowProbe(i);

                        // Keep probing until the window reopens.
                        conn->probeDeadline =
                            now + TRANSPORT_WINDOW_PROBE_MS;
                    }

                    // No DATA retransmission is needed here.
                    continue;
                }

                // Cancel probing when conditions no longer apply.
                conn->probeDeadline = 0;
            }

            // Handle DATA retransmissions on established sockets.
            if (sockets[i].inUse &&
                (sockets[i].state == ESTABLISHED ||
                 sockets[i].state == CLOSE_WAIT) &&
                sockets[i].sendUna != sockets[i].sendNext &&
                (int32_t)(call RetryTimer.getNow() -
                    sockets[i].retryDeadline) >= 0) {

                // Stop after the maximum number of retry attempts.
                if (sockets[i].retryCount >= TRANSPORT_MAX_RETRIES) {
                    dbg(GENERAL_CHANNEL,
                        "Node %d socket %d DATA_FAILED after %u retries\n",
                        TOS_NODE_ID,
                        i,
                        (unsigned int)sockets[i].retryCount);
                    // 2. lost finack: retains the connection for 20 seconds to ack duplicate fins before entering closed, extend the deadline if another fin arrives.
                    // Report unsuccessful DATA delivery.
                    sockets[i].state = CLOSED;
                    sockets[i].closeRequested = 1;

                    signal Transport.finished(i, FAIL);

                    if (sockets[i].inUse) {
                        memset(&sockets[i], 0,
                               sizeof(socket_store_t));
                    }

                    continue;
                }
                //Lost Data:
                // Retry the same outstanding transport bytes.
                sockets[i].retryCount++;
                retransmitData(i);

                // Schedule another attempt if no ACK arrives.
                sockets[i].retryDeadline =
                    call RetryTimer.getNow() +
                    TRANSPORT_RETRY_TIMEOUT;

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
            // 1. bounded failure and cleanup: stop after 5 retries
            // Stop retrying after the configured limit.
                        if (conn->retryCount >= TRANSPORT_MAX_RETRIES) {
                dbg(GENERAL_CHANNEL,
                    "Node %d handshake FAILED: socket %d, retries exhausted\n",
                    TOS_NODE_ID, i);

                // Notify the application of a failed connection.
                conn->state = CLOSED;
                signal Transport.finished(i, FAIL);

                // Reclaim the record if the application
                // has not already released it.
                if (conn->inUse) {
                    memset(conn, 0, sizeof(socket_store_t));
                }

                continue;
            }
            // 1. lost syn: increase retrycount and updates retrydeadline
            // Retry the control packet for the current state.
            if (conn->state == SYN_SENT) {
                result = retransmitSyn(i);
            }
            else { // 1. lost SYNACK: server remains in syn_rcvd, retry sending SYNACK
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