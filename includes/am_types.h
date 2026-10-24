#include "packet.h"
#include "CommandMsg.h"

#ifndef __AM_TYPES_H__
#define __AM_TYPES_H__

enum{
    AM_FLOODING=10,
    // Project 2: One-hop Distance Vector advertisements.
    AM_DV = 11,
    AM_IP = 12
};
#endif
