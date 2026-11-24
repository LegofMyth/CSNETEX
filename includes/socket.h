#ifndef __SOCKET_H__
#define __SOCKET_H__

enum {
    // Four slots allow a listener and multiple connections.
    MAX_NUM_OF_SOCKETS = 4,
    SOCKET_ACCEPT_BACKLOG = 2, //project 4: Maximum number of pending connections for a listener.
    ROOT_SOCKET_ADDR = 255,
    ROOT_SOCKET_PORT = 255,
    SOCKET_BUFFER_SIZE = 128,
    NULL_SOCKET = 255
};

// Connection states for setup, transfer, and closing.
enum socket_state {
    CLOSED,
    LISTEN,
    SYN_SENT,
    SYN_RCVD,
    ESTABLISHED,
    FIN_WAIT_1,
    FIN_WAIT_2,
    CLOSE_WAIT,
    LAST_ACK,
    TIME_WAIT
};

typedef nx_uint8_t nx_socket_port_t;
typedef uint8_t socket_port_t;
typedef uint8_t socket_t;

// Identify an endpoint using its address and port.
typedef nx_struct socket_addr_t {
    nx_socket_port_t port;
    nx_uint16_t addr;
} socket_addr_t;

// Project 4: Explicit socket operation results.
enum socket_status {
    SOCK_OK,
    SOCK_WOULD_BLOCK,
    SOCK_EOF,
    SOCK_BAD_FD,
    SOCK_BAD_STATE,
    SOCK_BAD_ADDRESS,
    SOCK_ADDRESS_IN_USE,
    SOCK_NO_RESOURCES,
    SOCK_CONNECTION_FAILED,
    SOCK_BAD_BUFFER,
    SOCK_LIMIT
};

// Project 4: Track whether an incoming connection has been accepted.
enum socket_accept_state {
    ACCEPT_NONE,
    ACCEPT_HANDSHAKING,
    ACCEPT_READY,
    ACCEPTED
};

// Store the state of one independent connection.
typedef struct socket_store_t {
    uint8_t inUse;
    uint8_t isBound;// project 4: Track whether the socket has been bound to a port.
    enum socket_state state;

    // Identify both connection endpoints.
    socket_addr_t local;
    socket_addr_t remote;
    
    // Project 4: Track the listener that owns this connection.
    socket_t listenerFd;
    // Project 4: Track whether accept() has returned this connection.
    uint8_t acceptState;

    // Each connection has separate data buffers.
    uint8_t sendBuff[SOCKET_BUFFER_SIZE];
    uint8_t rcvdBuff[SOCKET_BUFFER_SIZE];

    // Track initial sequence numbers for each direction.
    uint16_t initialSendSeq;
    uint16_t initialRecvSeq;

    // Track acknowledged, transmitted, and queued bytes.
    uint16_t sendUna;
    uint16_t sendNext;
    uint16_t sendEnd;

    // Track the next expected received byte.
    uint16_t recvNext;

    // Track buffer locations and occupancy.
    uint8_t sendHead;
    uint8_t sendCount;
    uint8_t recvHead;
    uint8_t recvCount;

    // Limit data transmission using both windows.
    uint8_t senderWindow;
    uint8_t peerWindow;

    // Track retransmission timeouts and retries.
    uint32_t retryDeadline;
    uint8_t retryCount;

    // Remember when the application requests closing.
    uint8_t closeRequested;

    // Remember whether the peer has finished sending.
    uint8_t peerFinReceived;

    // Track when to send the next zero-window probe.
    uint32_t probeDeadline;

} socket_store_t;

#endif

// #ifndef __SOCKET_H__
// #define __SOCKET_H__

// enum{
//     MAX_NUM_OF_SOCKETS = 10,
//     ROOT_SOCKET_ADDR = 255,
//     ROOT_SOCKET_PORT = 255,
//     SOCKET_BUFFER_SIZE = 128,
// };

// enum socket_state{
//     CLOSED,
//     LISTEN,
//     ESTABLISHED,
//     SYN_SENT,
//     SYN_RCVD,
// };


// typedef nx_uint8_t nx_socket_port_t;
// typedef uint8_t socket_port_t;

// // socket_addr_t is a simplified version of an IP connection.
// typedef nx_struct socket_addr_t{
//     nx_socket_port_t port;
//     nx_uint16_t addr;
// }socket_addr_t;


// // File descripter id. Each id is associated with a socket_store_t
// typedef uint8_t socket_t;

// // State of a socket. 
// typedef struct socket_store_t{
//     uint8_t flag;
//     enum socket_state state;
//     socket_port_t src;
//     socket_addr_t dest;

//     // This is the sender portion.
//     uint8_t sendBuff[SOCKET_BUFFER_SIZE];
//     uint8_t lastWritten;
//     uint8_t lastAck;
//     uint8_t lastSent;

//     // This is the receiver portion
//     uint8_t rcvdBuff[SOCKET_BUFFER_SIZE];
//     uint8_t lastRead;
//     uint8_t lastRcvd;
//     uint8_t nextExpected;

//     uint16_t RTT;
//     uint8_t effectiveWindow;
// }socket_store_t;

// #endif