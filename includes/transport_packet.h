#ifndef TRANSPORT_PACKET_H
#define TRANSPORT_PACKET_H

#include "packet.h"

// Transport control flags.
enum {
    TCP_FLAG_SYN  = 0x01, //send a connection request
    TCP_FLAG_ACK  = 0x02, //acknowledge receipt of data
    TCP_FLAG_FIN  = 0x04, //indicate that the sender has finished sending data
    TCP_FLAG_DATA = 0x08  //carry application data
};

// Header sizes and available application data.
enum {
    TRANSPORT_HEADER_SIZE = 9,
    TRANSPORT_MAX_DATA =
        PACKET_MAX_PAYLOAD_SIZE - TRANSPORT_HEADER_SIZE
};

// Transport header carried inside the IP payload.
typedef nx_struct transport_header_t {

    // Identify the two connection endpoints.
    nx_uint8_t srcPort;
    nx_uint8_t destPort;

    // Identify SYN, ACK, FIN, or DATA.
    nx_uint8_t flags;

    // Track byte positions in both directions.
    nx_uint16_t seq;
    nx_uint16_t ack;

    // Advertise available receiver buffer space.
    nx_uint8_t window;

    // Number of application bytes in this segment.
    nx_uint8_t length;

} transport_header_t;

#endif