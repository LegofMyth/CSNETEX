/*
 * ANDES Lab - University of California, Merced
 * This class provides the basic functions of a network node.
 *
 * @author UCM ANDES Lab
 * @date   2013/09/03
 *
 */
#include <Timer.h>
#include "includes/command.h"
#include "includes/packet.h"
#include "includes/CommandMsg.h"
#include "includes/sendInfo.h"
#include "includes/channels.h"
#include "includes/socket.h"

module Node{
   uses interface Boot;

   uses interface SplitControl as AMControl;
   uses interface Receive;

   uses interface SimpleSend as Sender;

   uses interface CommandHandler;
   //add this qaz
   uses interface NDiscovery;

   uses interface Flooding;

   // Project 2: Access the local routing table.
   uses interface Route;

   // Project 2: Network-layer forwarding.
   uses interface IP;

   // Project 3: Reliable transport.
   uses interface Transport;
}

implementation{
   pack sendPackage;

   // Phase 3: Default TTL for routed packets.
   enum {
       IP_DEFAULT_TTL = 15
   };

   // Unique sequence number for outgoing pings.
   uint16_t pingSequence = 0;

   // Prototypes tells the compiler that this helper function exists later in the file
   void makePack(pack *Package, uint16_t src, uint16_t dest, uint16_t TTL, uint16_t Protocol, uint16_t seq, uint8_t *payload, uint8_t length);
   
   // When node boots, start radio
   event void Boot.booted(){
      call AMControl.start();

      // dbg(GENERAL_CHANNEL, "Booted\n");
   }

   // This event is called when the radio is turned on.
   event void AMControl.startDone(error_t err){
      if(err == SUCCESS){
         // dbg(GENERAL_CHANNEL, "Radio On\n"); // dbg = debug
         call NDiscovery.start(); // add this qaz
         // Project 2: Initialize the routing table.
         call Route.start();
      }else{
         //Retry until successful
         call AMControl.start();
      }
   }
   // This event is called when the radio is turned off.
   event void AMControl.stopDone(error_t err){}
   // This event is called when the radio receives a packet.
   event message_t* Receive.receive(message_t* msg, void* payload, uint8_t len){
      // dbg(GENERAL_CHANNEL, "Packet Received\n");
      if(len==sizeof(pack)){
         pack* myMsg=(pack*) payload;
         call NDiscovery.receive(*myMsg); //added this qaz
         call Flooding.receive(*myMsg); 
         // dbg(GENERAL_CHANNEL, "Package Payload: %s\n", myMsg->payload);
         return msg;
      }
      dbg(GENERAL_CHANNEL, "Unknown Packet Type %d\n", len);
      return msg;
   }

   // PROJECT 2 - PHASE 3
   // Called when an IP packet reaches this node.
   // event void IP.receive(pack packet) {

   //    dbg(ROUTING_CHANNEL,
   //       "Node %d delivered IP packet: "
   //       "src=%d dest=%d protocol=%d seq=%d\n",
   //       TOS_NODE_ID,
   //       packet.src,
   //       packet.dest,
   //       packet.protocol,
   //       packet.seq);
   // }

   
   // PROJECT 2 - PHASE 3
   // Process IP packets delivered to this node.
   event void IP.receive(pack packet) {

      // A routed PING request reached its destination.
      if (packet.protocol == PROTOCOL_PING) {

         pack reply;
         error_t result;

         dbg(ROUTING_CHANNEL,
            "Node %d received PING from %d seq=%d\n",
            TOS_NODE_ID,
            packet.src,
            packet.seq);

         // Prepare a reply addressed to the original sender.
         makePack(
            &reply,
            TOS_NODE_ID,
            packet.src,
            IP_DEFAULT_TTL,
            PROTOCOL_PINGREPLY,
            packet.seq,
            (uint8_t*)packet.payload,
            PACKET_MAX_PAYLOAD_SIZE
         );

         dbg(ROUTING_CHANNEL,
            "Node %d sending routed PINGREPLY to %d\n",
            TOS_NODE_ID,
            packet.src);

         // The reply also uses Distance Vector routing.
         result = call IP.send(reply);

         if (result != SUCCESS) {
            dbg(ROUTING_CHANNEL,
               "Node %d could not send PINGREPLY to %d\n",
               TOS_NODE_ID,
               packet.src);
         }

      }
      // A routed PING reply reached its original sender.
      else if (packet.protocol == PROTOCOL_PINGREPLY) {

         dbg(ROUTING_CHANNEL,
            "Node %d received PINGREPLY from %d seq=%d\n",
            TOS_NODE_ID,
            packet.src,
            packet.seq);
      }
      else if (packet.protocol == PROTOCOL_TCP) {
         // TransportP also receives this packet through IPC.IP.
      }
      else {
          dbg(ROUTING_CHANNEL,
              "Node %d received unknown IP protocol %d\n",
              TOS_NODE_ID,
              packet.protocol);
      }
   }


   // This event is called when the radio receives a packet.
   // event void CommandHandler.ping(uint16_t destination, uint8_t *payload){
   //    dbg(GENERAL_CHANNEL, "PING EVENT \n");
   //    // Create a new packet to send.
   //    makePack(&sendPackage,
   //       TOS_NODE_ID,
   //       destination,
   //       0,
   //       PROTOCOL_PING,
   //       0,
   //       payload,
   //       PACKET_MAX_PAYLOAD_SIZE);
   //    call Flooding.send(sendPackage);
   // }

   
   // PROJECT 2 - PHASE 3
   // Send a PING using IP routing instead of flooding.
   event void CommandHandler.ping(
      uint16_t destination,
      uint8_t *payload
   ) {
      error_t result;

      makePack(
         &sendPackage,
         TOS_NODE_ID,
         destination,
         IP_DEFAULT_TTL,
         PROTOCOL_PING,
         pingSequence++,
         payload,
         PACKET_MAX_PAYLOAD_SIZE
      );

      dbg(ROUTING_CHANNEL,
         "Node %d starting routed PING to %d seq=%d\n",
         TOS_NODE_ID,
         destination,
         sendPackage.seq);

      // IP looks up the next hop in the DV routing table.
      result = call IP.send(sendPackage);

      if (result != SUCCESS) {
         dbg(ROUTING_CHANNEL,
            "Node %d could not send PING to %d\n",
            TOS_NODE_ID,
            destination);
      }
   }

   event void CommandHandler.printNeighbors(){
      call NDiscovery.printNeighbors();
   }

   event void CommandHandler.printRouteTable(){
      call Route.printRoutingTable(); // project 2: print routing table
   }

   event void CommandHandler.printLinkState(){}

   event void CommandHandler.printDistanceVector(){}

   // event void CommandHandler.setTestServer(){}
   // event void CommandHandler.setTestClient(){}

   event void CommandHandler.setTestServer(uint8_t listenPort) {
      socket_t fd;
      socket_addr_t local;

      // Allocate a socket for the listener.
      fd = call Transport.socket();

      if (fd == NULL_SOCKET) {
         dbg(GENERAL_CHANNEL, "Node %d: no free server socket\n",
             TOS_NODE_ID);
         return;
      }

      // Bind the server to its address and port.
      local.addr = TOS_NODE_ID;
      local.port = listenPort;

      if (call Transport.bind(fd, &local) != SUCCESS) {
         call Transport.release(fd);
         return;
      }

      // Keep listening for incoming SYN packets.
      if (call Transport.listen(fd) != SUCCESS) {
         call Transport.release(fd);
         return;
      }

      dbg(GENERAL_CHANNEL,
          "Node %d SERVER LISTENING port=%d socket=%d\n",
          TOS_NODE_ID, listenPort, fd);
   }

   event void CommandHandler.setTestClient(
      uint16_t serverAddress,
      uint8_t srcPort,
      uint8_t destPort,
      uint16_t transferBytes
   ) {
      socket_t fd;
      socket_addr_t local;
      socket_addr_t remote;

      // Allocate an independent client socket.
      fd = call Transport.socket();

      if (fd == NULL_SOCKET) {
         dbg(GENERAL_CHANNEL, "Node %d: no free client socket\n",
             TOS_NODE_ID);
         return;
      }

      // Identify the client's local endpoint.
      local.addr = TOS_NODE_ID;
      local.port = srcPort;

      // Identify the server's endpoint.
      remote.addr = serverAddress;
      remote.port = destPort;

      if (call Transport.bind(fd, &local) != SUCCESS) {
         call Transport.release(fd);
         return;
      }

      dbg(GENERAL_CHANNEL,
          "Node %d CLIENT connecting to %d:%d bytes=%d\n",
          TOS_NODE_ID, serverAddress, destPort, transferBytes);

      // Start the three-way handshake through IP.
      if (call Transport.connect(fd, &remote) != SUCCESS) {
         dbg(GENERAL_CHANNEL,
             "Node %d failed to start connection\n",
             TOS_NODE_ID);

         call Transport.release(fd);
         return;
      }

      // Data generation begins in Phase 3.
      dbg(GENERAL_CHANNEL,
          "Node %d client SYN initiated socket=%d\n",
          TOS_NODE_ID, fd);
   }

   event void CommandHandler.setAppServer(){}

   event void CommandHandler.setAppClient(){}

   // fill in packet header
   void makePack(pack *Package, uint16_t src, uint16_t dest, uint16_t TTL, uint16_t protocol, uint16_t seq, uint8_t* payload, uint8_t length){
      Package->src = src;
      Package->dest = dest;
      Package->TTL = TTL;
      Package->seq = seq;
      Package->protocol = protocol;
      memcpy(Package->payload, payload, length); // copy actual app message bytes into packet payload
   }
}
