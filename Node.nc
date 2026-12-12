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

   uses interface Timer<TMilli> as Project3TestTimer;

   // Project 4: Periodically service stream sockets.
   uses interface Timer<TMilli> as Project4AppTimer;
}

implementation{
   pack sendPackage;

   // Phase 3: Default TTL for routed packets.
   enum {
       IP_DEFAULT_TTL = 15
   };

   // Project 3: Reliable transport application test.
   enum {
       P3_TEST_TOTAL = 1025,
       P3_TEST_CHUNK = 25
   };

   // Track the client connection and outgoing data.
   socket_t p3ClientFd = NULL_SOCKET;
   uint8_t p3ClientReady = 0;
   uint8_t p3WaitTicks = 0;
   uint16_t p3BytesQueued = 0;
   // Number of application bytes requested by the test command.
   uint16_t p3TransferTotal = P3_TEST_TOTAL;

    // Track received data independently for each socket.
    uint16_t p3ReceivedCount[MAX_NUM_OF_SOCKETS] = {0};
    uint8_t p3DataFailed[MAX_NUM_OF_SOCKETS] = {0};
    uint8_t p3TestReported[MAX_NUM_OF_SOCKETS] = {0};

   // Track the client's FIN.
   uint8_t p3ClientFinSent = 0;

    // Track server closing separately for each connection.
    uint8_t p3ServerClosePending[MAX_NUM_OF_SOCKETS] = {0};
    uint8_t p3ServerFinSent[MAX_NUM_OF_SOCKETS] = {0};

      // Project 3: Remember whether this node started a test server.
      uint8_t p3ServerEnabled = 0;

       // PROJECT 4: Stream echo application settings.
   enum {
       P4_MESSAGE_LENGTH = 256,
       P4_WRITE_CHUNK = 31,
       P4_READ_CHUNK = 19,
       P4_ECHO_CHUNK = 32,
       P4_TIMER_INTERVAL = 250,
       P4_EXTRA_LENGTH = 8
   };

   // Independent application state for each client socket.
   // scenario c: Stores each client's independent application state, including how many bytes have been queued, verified and expected
   typedef struct {
       uint8_t active;
       uint8_t connected;
       uint8_t started;
       uint8_t closeStarted;
       uint8_t tag;

       uint8_t localPort;
       uint16_t remoteNode;
       uint8_t remotePort;

       uint16_t bytesQueued; //c
       uint16_t bytesVerified; //c
       uint8_t echoFailed;
       uint8_t writeBlockedSeen;
       uint8_t holdClose; //c
       uint16_t targetBytes;//c
   } p4_client_state_t;

   // Independent application state for each accepted server socket.
   // scenerio c: Stores each accepted server connection's pending echo DATA, receive counters, message parsing and pause and closing flags.
   typedef struct {
       uint8_t active;
       uint8_t paused;
       uint8_t peerClosed;
       uint8_t eofSeen;
       uint8_t closeStarted;

       uint8_t pending[P4_ECHO_CHUNK];//c
       uint8_t pendingLength; //c
       uint8_t pendingOffset; //c

       uint16_t bytesReceived;
       uint16_t bytesEchoQueued;

       // Track newline-terminated messages independently.
       uint16_t lineBytes; //c
       uint16_t messageCount; //c
   } p4_server_state_t; 

   // Project 4: One listener and separate per-socket records.
   socket_t p4ListenerFd = NULL_SOCKET;

   // Project 4: Temporarily pause application acceptance.
   uint8_t p4AcceptPaused = 0;

   p4_client_state_t p4Clients[MAX_NUM_OF_SOCKETS] = {0};
   p4_server_state_t p4Servers[MAX_NUM_OF_SOCKETS] = {0};
    // 1. Partial Reads, Partial Writes and Echo Verification
   // Project 4: Generate one expected message byte.
   // Format: T + two hexadecimal tag digits + ':' +
   // printable letters + final newline.
   uint8_t p4MessageByte(uint8_t tag, uint16_t position) {
       uint8_t digit;

       if (position == 0) {
           return 'T';
       }

       if (position == 1 || position == 2) {
           if (position == 1) {
               digit = (tag >> 4) & 0x0F;
           }
           else {
               digit = tag & 0x0F;
           }

           if (digit < 10) {
               return '0' + digit;
           }

           return 'A' + (digit - 10);
       }

       if (position == 3) {
           return ':';
       }

       if (position == P4_MESSAGE_LENGTH - 1) {
           return '\n';
       }

       return 'A' + ((position - 4 + tag) % 26);
   }
    // 2. Partial Reads, Partial Writes and Echo Verification
    // Project 4: Generate bytes across both messages.
   uint8_t p4StreamByte(uint8_t tag, uint16_t position) {

       // Original 256-byte message.
       if (position < P4_MESSAGE_LENGTH) {
           return p4MessageByte(tag, position);
       }

       // Position within the additional 8-byte message.
       position -= P4_MESSAGE_LENGTH;

       // Reuse the original connection tag.
       if (position < 4) {
           return p4MessageByte(tag, position);
       }

       switch (position) {
           case 4:
               return 'O';

           case 5:
               return 'K';

           case 6:
               return '!';

           case 7:
               return '\n';

           default:
               return 0;
       }
   }

   // Unique sequence number for outgoing pings.
   uint16_t pingSequence = 0;

   // Prototypes tells the compiler that this helper function exists later in the file
   void makePack(pack *Package, uint16_t src, uint16_t dest, uint16_t TTL, uint16_t Protocol, uint16_t seq, uint8_t *payload, uint8_t length);
   
   // When node boots, start radio
   event void Boot.booted(){
      call AMControl.start();


   }

   // This event is called when the radio is turned on.
   event void AMControl.startDone(error_t err){
      if(err == SUCCESS){

         call NDiscovery.start();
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

      if(len==sizeof(pack)){
         pack* myMsg=(pack*) payload;
         call NDiscovery.receive(*myMsg); //added this qaz
         call Flooding.receive(*myMsg); 
         return msg;
      }
      dbg(GENERAL_CHANNEL, "Unknown Packet Type %d\n", len);
      return msg;
   }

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
      // Enable the Project 3 test application on this node.
      p3ServerEnabled = 1;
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

      // Remember the client socket and requested transfer size.
      p3ClientFd = fd;
      p3TransferTotal = transferBytes;

      // Data generation begins in Phase 3.
      dbg(GENERAL_CHANNEL,
          "Node %d client SYN initiated socket=%d\n",
          TOS_NODE_ID, fd);
   }

   event void CommandHandler.setAppServer(){}

   event void CommandHandler.setAppClient(){}
    // scenario c: Creates, binds and starts a listening socket, saves its descriptor and starts the application timer.
      // Project 4: Start a stream echo server.
   event void CommandHandler.setStreamServer(uint8_t listenPort) {
       socket_t fd;
       socket_addr_t local;

       // Prevent creating a second listener on this node.
       if (p4ListenerFd != NULL_SOCKET) {
           dbg(GENERAL_CHANNEL,
               "Node %d P4_SERVER_ALREADY_RUNNING fd=%d\n",
               TOS_NODE_ID, p4ListenerFd);
           return;
       }

       // Allocate a socket for the server.
       fd = call Transport.socket();

       if (fd == NULL_SOCKET) {
           dbg(GENERAL_CHANNEL,
               "Node %d P4_SERVER_NO_SOCKET\n",
               TOS_NODE_ID);
           return;
       }

       // Bind the socket to this node and listening port.
       local.addr = TOS_NODE_ID;
       local.port = listenPort;

       if (call Transport.bind(fd, &local) != SUCCESS) {
           dbg(GENERAL_CHANNEL,
               "Node %d P4_SERVER_BIND_FAILED port=%d\n",
               TOS_NODE_ID, listenPort);

           call Transport.release(fd);
           return;
       }

       // Start accepting incoming connections.
       if (call Transport.listen(fd) != SUCCESS) {
           dbg(GENERAL_CHANNEL,
               "Node %d P4_SERVER_LISTEN_FAILED port=%d\n",
               TOS_NODE_ID, listenPort);

           call Transport.release(fd);
           return;
       }

       // Remember the listening descriptor.
       p4ListenerFd = fd;

       // Begin periodic Project 4 application processing.
       call Project4AppTimer.startPeriodic(P4_TIMER_INTERVAL);

       dbg(GENERAL_CHANNEL,
           "Node %d P4_SERVER_LISTENING fd=%d port=%d\n",
           TOS_NODE_ID, fd, listenPort);
   }
    // scenario c: Creates and binds an independent client socket, initializes its application record, sets the target to 256 bytes and initiates the connection.
      // Project 4: Prepare an independent stream client.
   event void CommandHandler.setStreamClient(
       uint8_t localPort,
       uint16_t serverNode,
       uint8_t serverPort,
       uint8_t tag
   ) {
       socket_t fd;
       socket_addr_t local;
       socket_addr_t remote;

       // Allocate an independent socket for this client.
       fd = call Transport.socket();

       if (fd == NULL_SOCKET) {
           dbg(GENERAL_CHANNEL,
               "Node %d P4_CLIENT_NO_SOCKET\n",
               TOS_NODE_ID);
           return;
       }

       // Prepare local and remote endpoints.
       local.addr = TOS_NODE_ID;
       local.port = localPort;

       remote.addr = serverNode;
       remote.port = serverPort;

       // Every client connection must have a bound local port.
       if (call Transport.bind(fd, &local) != SUCCESS) {
           dbg(GENERAL_CHANNEL,
               "Node %d P4_CLIENT_BIND_FAILED port=%d\n",
               TOS_NODE_ID, localPort);

           call Transport.release(fd);
           return;
       }

       // Initialize this client's independent application record.
       memset(&p4Clients[fd], 0, sizeof(p4_client_state_t));

       p4Clients[fd].active = 1;
       p4Clients[fd].localPort = localPort;
       p4Clients[fd].remoteNode = serverNode;
       p4Clients[fd].remotePort = serverPort;
       p4Clients[fd].tag = tag;
       p4Clients[fd].targetBytes = P4_MESSAGE_LENGTH;
       p4Clients[fd].holdClose = 0;

       // Begin the asynchronous three-way handshake.
       if (call Transport.connect(fd, &remote) != SUCCESS) {
           dbg(GENERAL_CHANNEL,
               "Node %d P4_CLIENT_CONNECT_FAILED fd=%d\n",
               TOS_NODE_ID, fd);

           memset(&p4Clients[fd], 0, sizeof(p4_client_state_t));
           call Transport.release(fd);
           return;
       }

       // Start the application timer for future client processing.
       call Project4AppTimer.startPeriodic(P4_TIMER_INTERVAL);

       dbg(GENERAL_CHANNEL,
           "Node %d P4_CLIENT_CONNECTING fd=%d local=%d remote=%d:%d tag=%d\n",
           TOS_NODE_ID,
           fd,
           localPort,
           serverNode,
           serverPort,
           tag);
   }
    // 1. Pause/Resume Isolation and Fair Scheduling
    // Project 4: Pause or resume one accepted server socket.
   event void CommandHandler.setStreamPause(
       uint8_t fd,
       uint8_t paused
   ) {

       // Reject invalid socket descriptors.
       if (fd >= MAX_NUM_OF_SOCKETS) {
           dbg(GENERAL_CHANNEL,
               "Node %d P4_PAUSE_FAILED invalid fd=%d\n",
               TOS_NODE_ID, fd);
           return;
       }

       // Only allow active accepted server connections.
       if (!p4Servers[fd].active ||
           p4Servers[fd].closeStarted ||
           paused > 1) {

           dbg(GENERAL_CHANNEL,
               "Node %d P4_PAUSE_FAILED fd=%d\n",
               TOS_NODE_ID, fd);
           return;
       }

       // Change only this pause flag connection's application read state. pause/resume
       p4Servers[fd].paused = paused;

       if (paused) {
           dbg(GENERAL_CHANNEL,
               "Node %d P4_SERVER_PAUSED fd=%d received=%u\n",
               TOS_NODE_ID,
               fd,
               (unsigned int)p4Servers[fd].bytesReceived);
       } else {
           dbg(GENERAL_CHANNEL,
               "Node %d P4_SERVER_RESUMED fd=%d received=%u\n",
               TOS_NODE_ID,
               fd,
               (unsigned int)p4Servers[fd].bytesReceived);
       }
   }

   // Project 4: Print the result of an API test.
   void p4ApiCheck(const char *name, uint8_t passed) {

       dbg(GENERAL_CHANNEL,
           "Node %d P4_API_CHECK %s result=%s\n",
           TOS_NODE_ID,
           name,
           passed ? "PASS" : "FAIL");
   }
    //API test
   // Run local socket API tests before starting the server.
   void p4RunApiChecks() {

       socket_t fds[MAX_NUM_OF_SOCKETS];
       socket_t extra;
       socket_addr_t addr;
       error_t result;
       uint8_t i;
       uint8_t j;
       uint8_t byteValue;
       uint16_t count;

       // Test an invalid descriptor.
       count = call Transport.read(
           NULL_SOCKET, &byteValue, 1);

       p4ApiCheck("INVALID_DESCRIPTOR", //API test
           count == 0 &&
           call Transport.lastStatus() == SOCK_BAD_FD);

       // Allocate every available descriptor.
       for (i = 0; i < MAX_NUM_OF_SOCKETS; i++) {

           fds[i] = call Transport.socket();

           if (fds[i] == NULL_SOCKET) {

               p4ApiCheck("ALLOCATE_ALL", 0);

               for (j = 0; j < i; j++) {
                   call Transport.release(fds[j]);
               }

               return;
           }
       }

       p4ApiCheck("ALLOCATE_ALL", 1);

       // Another allocation must fail safely.
       extra = call Transport.socket();

       p4ApiCheck("NO_RESOURCES", //API test
           extra == NULL_SOCKET &&
           call Transport.lastStatus() == SOCK_NO_RESOURCES);

       // Bind the first allocated socket.
       addr.addr = TOS_NODE_ID;
       addr.port = 41;

       result = call Transport.bind(fds[0], &addr);

       p4ApiCheck("VALID_BIND",
           result == SUCCESS &&
           call Transport.lastStatus() == SOCK_OK);

       // Try binding another socket to the same port.
       result = call Transport.bind(fds[1], &addr);

       p4ApiCheck("ADDRESS_IN_USE",
           result != SUCCESS &&
           call Transport.lastStatus() ==
               SOCK_ADDRESS_IN_USE);

       // Attempt to bind a reserved port.
       addr.port = 0;

       result = call Transport.bind(fds[1], &addr);

       p4ApiCheck("BAD_ADDRESS",
           result != SUCCESS &&
           call Transport.lastStatus() == SOCK_BAD_ADDRESS);

       // accept() is invalid on a non-listening socket.
       extra = call Transport.accept(fds[0]);

       p4ApiCheck("BAD_STATE",
           extra == NULL_SOCKET &&
           call Transport.lastStatus() == SOCK_BAD_STATE);

       // Start listening.
       result = call Transport.listen(fds[0]);

       p4ApiCheck("VALID_LISTEN",
           result == SUCCESS &&
           call Transport.lastStatus() == SOCK_OK);

       // No incoming connection is waiting.
       extra = call Transport.accept(fds[0]);

       p4ApiCheck("ACCEPT_WOULD_BLOCK",
           extra == NULL_SOCKET &&
           call Transport.lastStatus() == SOCK_WOULD_BLOCK);

       // Close the empty listener.
       result = call Transport.close(fds[0]);

       p4ApiCheck("LISTENER_CLOSE",
           result == SUCCESS &&
           call Transport.lastStatus() == SOCK_OK);

       // Its old descriptor must no longer be valid.
       extra = call Transport.accept(fds[0]);

       p4ApiCheck("CLOSED_DESCRIPTOR",
           extra == NULL_SOCKET &&
           call Transport.lastStatus() == SOCK_BAD_FD);

       // Release the remaining test descriptors.
       for (i = 1; i < MAX_NUM_OF_SOCKETS; i++) {
           call Transport.release(fds[i]);
       }
   }
    // 1. Close Isolation: sets holdClose to prevent auto closing. 
    // targetBytes goes from 256 to 264 because of 8 extra test bytes after the original message has been sent and verifed.
    // Project 4: Control deferred close and additional messages.
   event void CommandHandler.setStreamFollowup(
       uint8_t localPort,
       uint8_t action
   ) {
       socket_t fd;

       // Action 2: Run local socket API checks.
       if (action == 2) {
           p4RunApiChecks();
           return;
       }

       // Action 3: Pause application acceptance.
       if (action == 3) {

           p4AcceptPaused = 1;

           dbg(GENERAL_CHANNEL,
               "Node %d P4_ACCEPT_PAUSED\n",
               TOS_NODE_ID);

           return;
       }

       // Action 4: Resume application acceptance.
       if (action == 4) {

           p4AcceptPaused = 0;

           dbg(GENERAL_CHANNEL,
               "Node %d P4_ACCEPT_RESUMED\n",
               TOS_NODE_ID);

           return;
       }

       // Action 5: Close only the listening socket.
       if (action == 5) {

           if (p4ListenerFd != NULL_SOCKET &&
               call Transport.close(p4ListenerFd)
                   == SUCCESS) {

               p4ListenerFd = NULL_SOCKET;

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_LISTENER_CLOSED\n",
                   TOS_NODE_ID);
           }
           else {

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_LISTENER_CLOSE_FAILED\n",
                   TOS_NODE_ID);
           }

           return;
       }

       for (fd = 0; fd < MAX_NUM_OF_SOCKETS; fd++) {

           if (!p4Clients[fd].active ||
               p4Clients[fd].localPort != localPort) {
               continue;
           }

           if (!p4Clients[fd].connected ||
               p4Clients[fd].closeStarted ||
               p4Clients[fd].echoFailed) {

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_FOLLOWUP_FAILED fd=%d\n",
                   TOS_NODE_ID, fd);
               return;
           }

           // Action 0: Keep the connection open. close: prevents the connection from being closed while the application is paused
           if (action == 0 &&
               !p4Clients[fd].started) {

               p4Clients[fd].holdClose = 1; 

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_CLIENT_HOLD_CLOSE fd=%d tag=%d\n",
                   TOS_NODE_ID,
                   fd,
                   p4Clients[fd].tag);

               return;
           }
            //close: ensures that the connection is not closed prematurely while waiting for verification
           // Action 1: Send an additional message only 
           // after the original echo has been verified.
           if (action == 1 &&
               p4Clients[fd].holdClose &&
               p4Clients[fd].targetBytes == P4_MESSAGE_LENGTH &&
               p4Clients[fd].bytesQueued == P4_MESSAGE_LENGTH &&
               p4Clients[fd].bytesVerified == P4_MESSAGE_LENGTH) {

               p4Clients[fd].targetBytes =
                   P4_MESSAGE_LENGTH + P4_EXTRA_LENGTH;

               p4Clients[fd].holdClose = 0;

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_EXTRA_STARTED fd=%d tag=%d bytes=%d\n",
                   TOS_NODE_ID,
                   fd,
                   p4Clients[fd].tag,
                   P4_EXTRA_LENGTH);

               return;
           }

           dbg(GENERAL_CHANNEL,
               "Node %d P4_FOLLOWUP_FAILED fd=%d action=%d\n",
               TOS_NODE_ID, fd, action);

           return;
       }

       dbg(GENERAL_CHANNEL,
           "Node %d P4_FOLLOWUP_FAILED port=%d not found\n",
           TOS_NODE_ID, localPort);
   }
    // scenario c: Finds the selected client by its local port, checks that it is connected and enables application DATA transmission.
    // connected means handshake complete. started means the app is allowed to begin generating data
   // Project 4: Start a prepared client's DATA transfer.
   event void CommandHandler.setStreamStart(uint8_t localPort) {
       socket_t fd;

       // Find the Project 4 client using this local port.
       for (fd = 0; fd < MAX_NUM_OF_SOCKETS; fd++) {

           if (!p4Clients[fd].active ||
               p4Clients[fd].localPort != localPort) {
               continue;
           }

           // Do not start sending before the handshake finishes.
           if (!p4Clients[fd].connected) {
               dbg(GENERAL_CHANNEL,
                   "Node %d P4_CLIENT_NOT_READY fd=%d port=%d\n",
                   TOS_NODE_ID, fd, localPort);
               return;
           }

           // Ignore duplicate start commands.
           if (p4Clients[fd].started) {
               return;
           }

           // Allow this specific client to begin sending.
           p4Clients[fd].started = 1;

           dbg(GENERAL_CHANNEL,
               "Node %d P4_CLIENT_STARTED fd=%d port=%d tag=%d\n",
               TOS_NODE_ID,
               fd,
               localPort,
               p4Clients[fd].tag);

           return;
       }

       dbg(GENERAL_CHANNEL,
           "Node %d P4_CLIENT_START_NOT_FOUND port=%d\n",
           TOS_NODE_ID, localPort);
   }

   // fill in packet header
   void makePack(pack *Package, uint16_t src, uint16_t dest, uint16_t TTL, uint16_t protocol, uint16_t seq, uint8_t* payload, uint8_t length){
      Package->src = src;
      Package->dest = dest;
      Package->TTL = TTL;
      Package->seq = seq;
      Package->protocol = protocol;
      memcpy(Package->payload, payload, length); // copy actual app message bytes into packet payload
   }
    // scenario c: Notifies the application that the handshake has completed and marks the corresponding client as connected.
   event void Transport.connected(socket_t fd) {

      uint8_t testByte = 0;
      uint16_t testCount;

      // The three-way handshake has finished.
      dbg(GENERAL_CHANNEL,
         "Node %d transport connection ready: socket %d\n",
         TOS_NODE_ID, fd);

      // Mark the client connection as ready to send.
      if (fd == p3ClientFd) {
          p3ClientReady = 1;
      }

            // Project 4: Mark this specific client as connected.
      if (fd < MAX_NUM_OF_SOCKETS &&
          p4Clients[fd].active) {

          p4Clients[fd].connected = 1;

       // Project 4: Verify nonblocking stream behavior
       // before the application starts sending DATA.

       testCount = call Transport.read(fd, &testByte, 1);

       dbg(GENERAL_CHANNEL,
           "Node %d P4_IO_CHECK READ_WOULD_BLOCK fd=%d result=%s\n",
           TOS_NODE_ID, fd,
           (testCount == 0 &&
            call Transport.lastStatus() == SOCK_WOULD_BLOCK)
               ? "PASS" : "FAIL");

       testCount = call Transport.read(fd, &testByte, 0);

       dbg(GENERAL_CHANNEL,
           "Node %d P4_IO_CHECK ZERO_READ fd=%d result=%s\n",
           TOS_NODE_ID, fd,
           (testCount == 0 &&
            call Transport.lastStatus() == SOCK_OK)
               ? "PASS" : "FAIL");

       testCount = call Transport.write(fd, &testByte, 0);

       dbg(GENERAL_CHANNEL,
           "Node %d P4_IO_CHECK ZERO_WRITE fd=%d result=%s\n",
           TOS_NODE_ID, fd,
           (testCount == 0 &&
            call Transport.lastStatus() == SOCK_OK)
               ? "PASS" : "FAIL");

          dbg(GENERAL_CHANNEL,
              "Node %d P4_CLIENT_ESTABLISHED fd=%d local=%d remote=%d:%d tag=%d\n",
              TOS_NODE_ID,
              fd,
              p4Clients[fd].localPort,
              p4Clients[fd].remoteNode,
              p4Clients[fd].remotePort,
              p4Clients[fd].tag);
      }

      // Only start the Project 3 test timer for Project 3 demos.
      if (p3ServerEnabled || fd == p3ClientFd) {
          call Project3TestTimer.startPeriodic(500);
      }
   }

// 3. closed isolation: recieves notification that transport closed succeeded or failed, 
//checks the final applicaiton results, clears the application record and calls Transport.release().
      // Project 4: Handle asynchronous connection completion.
   event void Transport.finished(socket_t fd, error_t result) {

       uint8_t extraByte;
       uint16_t extraRead;

       if (fd >= MAX_NUM_OF_SOCKETS) {
           return;
       }

       // Handle completion of a Project 4 client. close isolation
       if (p4Clients[fd].active) {

           // Confirm that no unexpected echo bytes remain.
           if (result == SUCCESS) {

               extraRead = call Transport.read(
                   fd, &extraByte, 1);

               if (extraRead != 0 ||
                   call Transport.lastStatus() != SOCK_EOF) {

                   p4Clients[fd].echoFailed = 1;

                   dbg(GENERAL_CHANNEL,
                       "Node %d P4_ECHO_FAIL fd=%d unexpected final data\n",
                       TOS_NODE_ID, fd);
               }
           }

           if (result == SUCCESS &&
               !p4Clients[fd].echoFailed &&
               p4Clients[fd].bytesQueued ==
                   p4Clients[fd].targetBytes &&
               p4Clients[fd].bytesVerified ==
                   p4Clients[fd].targetBytes) {

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_CLIENT_CLOSE_COMPLETE fd=%d tag=%d verified=%u\n",
                   TOS_NODE_ID,
                   fd,
                   p4Clients[fd].tag,
                   (unsigned int)p4Clients[fd].bytesVerified);

           } else {

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_CLIENT_FAILED fd=%d tag=%d\n",
                   TOS_NODE_ID,
                   fd,
                   p4Clients[fd].tag);
           }

           // Clear the application record. close isolation
           memset(&p4Clients[fd], 0,
                  sizeof(p4_client_state_t));

           // Explicitly release the finished socket.
           call Transport.release(fd);

           dbg(GENERAL_CHANNEL,
               "Node %d P4_SOCKET_RELEASED fd=%d role=client\n",
               TOS_NODE_ID, fd);

           return;
       }

       // Handle completion of a Project 4 server connection.
       if (p4Servers[fd].active) {

           dbg(GENERAL_CHANNEL,
               "Node %d P4_SERVER_COMPLETE fd=%d received=%u echoed=%u result=%d\n",
               TOS_NODE_ID,
               fd,
               (unsigned int)p4Servers[fd].bytesReceived,
               (unsigned int)p4Servers[fd].bytesEchoQueued,
               result);

           // Clear only this accepted connection.
           memset(&p4Servers[fd], 0,
                  sizeof(p4_server_state_t));

           // Release its transport record.
           call Transport.release(fd);

           dbg(GENERAL_CHANNEL,
               "Node %d P4_SOCKET_RELEASED fd=%d role=server\n",
               TOS_NODE_ID, fd);

           return;
       }
        // 2. bounded failure and cleanup:
        // Clear legacy Project 3 application state on failure.
       if (result != SUCCESS) {

           if (fd == p3ClientFd) {
               p3ClientReady = 0;
               p3ClientFd = NULL_SOCKET;
           }

           p3ServerClosePending[fd] = 0;
       }

       // Preserve successful Project 3 closing behavior.
   }
   // 2. Close Isolation: notifies the application when remote endpoint has finished sending.
   // it sets peerclosed flag for the corresponding socket server connection.
   event void Transport.peerClosed(socket_t fd) {

       // Reject invalid socket numbers.
       if (fd >= MAX_NUM_OF_SOCKETS) {
           return;
       }
        //  close: marks the connection as peer-closed to prevent further reads from the remote endpoint
       // Project 4: An accepted server connection received FIN.
       if (p4Servers[fd].active) {

           p4Servers[fd].peerClosed = 1;

           dbg(GENERAL_CHANNEL,
               "Node %d P4_SERVER_PEER_CLOSED fd=%d\n",
               TOS_NODE_ID, fd);

           return;
       }

       // Project 4: Handle a client-side FIN separately.
       if (p4Clients[fd].active) {

           dbg(GENERAL_CHANNEL,
               "Node %d P4_CLIENT_PEER_CLOSED fd=%d\n",
               TOS_NODE_ID, fd);

           return;
       }

       // Project 3: Remember which connection received FIN.
       p3ServerClosePending[fd] = 1;

       dbg(GENERAL_CHANNEL,
           "Node %d socket %d PEER_CLOSE_REQUESTED\n",
           TOS_NODE_ID, fd);
   }
   // 3. Pause/Resume Isolation and Fair Scheduling
    // 3. Partial Reads, Partial Writes and Echo Verification
   // Project 4: Periodically service all stream sockets.
   event void Project4AppTimer.fired() {
       socket_t fd;
       uint16_t received;
       uint16_t offered;
       uint16_t written;
       uint8_t i;
       uint8_t messageBytes[P4_WRITE_CHUNK];

       // A server may accept one completed connection per tick.
        if (p4ListenerFd != NULL_SOCKET &&
           !p4AcceptPaused) {

           fd = call Transport.accept(p4ListenerFd); // partial

           if (fd != NULL_SOCKET && fd < MAX_NUM_OF_SOCKETS) {

               // Initialize this accepted connection's state. partial
               memset(&p4Servers[fd], 0,
                      sizeof(p4_server_state_t));

               p4Servers[fd].active = 1;

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_SERVER_ACCEPTED listener=%d fd=%d\n",
                   TOS_NODE_ID,
                   p4ListenerFd,
                   fd);
           }
       }
        // 7. Partial Reads, Partial Writes and Echo Verification: each socket is processed independently without waiting for another to finish
        // runs every 250ms to accept connections, write, read and echo data, verify mmessages and request closing
       // Project 4: Echo pending DATA on its original connection.
       for (fd = 0; fd < MAX_NUM_OF_SOCKETS; fd++) {
        // pause/resume: skips reading from the paused connection while allowing others to continue
           if (!p4Servers[fd].active || 
               p4Servers[fd].pendingLength == 0) {
               continue;
           }

           // Offer only the bytes not yet accepted by write(). partial
           offered = p4Servers[fd].pendingLength -
                     p4Servers[fd].pendingOffset;

           written = call Transport.write(
               fd,
               &p4Servers[fd].pending[p4Servers[fd].pendingOffset],
               offered
           );

           if (written > 0) {

               // Advance only by bytes successfully queued. partial
               p4Servers[fd].pendingOffset += written;
               p4Servers[fd].bytesEchoQueued += written;

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_SERVER_ECHO fd=%d accepted=%u total=%u\n",
                   TOS_NODE_ID,
                   fd,
                   (unsigned int)written,
                   (unsigned int)p4Servers[fd].bytesEchoQueued);
           }

           // All bytes from this chunk have been queued. partial
           if (p4Servers[fd].pendingOffset == 
               p4Servers[fd].pendingLength) {

               p4Servers[fd].pendingLength = 0;
               p4Servers[fd].pendingOffset = 0;
           }
       }
            // 2. Pause/Resume Isolation and Fair Scheduling
              // Project 4: Read DATA independently from accepted sockets.
       for (fd = 0; fd < MAX_NUM_OF_SOCKETS; fd++) {

           // Only service active, unpaused server connections.
           if (!p4Servers[fd].active ||
               p4Servers[fd].paused) {
               continue;
           }

           // Do not overwrite bytes waiting to be echoed.
           if (p4Servers[fd].pendingLength > 0) {
               continue;
           }

           // Read up to 19 bytes into this socket's pending buffer. partial
           received = call Transport.read(
               fd,
               p4Servers[fd].pending,
               P4_READ_CHUNK
           );
           // EOF is valid only after all incoming bytes
           // have been consumed.
           if (received == 0 &&
               call Transport.lastStatus() == SOCK_EOF &&
               !p4Servers[fd].eofSeen) {

               p4Servers[fd].eofSeen = 1;

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_SERVER_EOF fd=%d received=%u\n",
                   TOS_NODE_ID,
                   fd,
                   (unsigned int)p4Servers[fd].bytesReceived);
           }

           if (received > 0) {
                // 8. Partial Reads, Partial Writes and Echo Verification
               // Retain these bytes until the echo is queued.
               p4Servers[fd].pendingLength = (uint8_t)received;
               p4Servers[fd].pendingOffset = 0;

               // Track bytes received on this connection. partial
               p4Servers[fd].bytesReceived += received;

               // Track message boundaries across partial reads.
               for (i = 0; i < received; i++) {

                   p4Servers[fd].lineBytes++;

                   if (p4Servers[fd].pending[i] == '\n') {

                       p4Servers[fd].messageCount++;

                       dbg(GENERAL_CHANNEL,
                           "Node %d P4_MESSAGE_END fd=%d message=%u bytes=%u\n",
                           TOS_NODE_ID,
                           fd,
                           (unsigned int)p4Servers[fd].messageCount,
                           (unsigned int)p4Servers[fd].lineBytes);

                       // Begin tracking the next message.
                       p4Servers[fd].lineBytes = 0;
                   }
               }
                // 6. Partial Reads, Partial Writes and Echo Verification
               // Project 4: Print actual received text.
               // Use the returned length because stream data
               // is not guaranteed to be null-terminated.
               dbg(GENERAL_CHANNEL,
                   "Node %d P4_SERVER_TEXT fd=%d offset=%u len=%u text=\"%.*s\"\n",
                   TOS_NODE_ID,
                   fd,
                   (unsigned int)(
                       p4Servers[fd].bytesReceived - received),
                   (unsigned int)received,
                   (int)received,
                   (char *)p4Servers[fd].pending);

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_SERVER_READ fd=%d bytes=%u total=%u\n",
                   TOS_NODE_ID,
                   fd,
                   (unsigned int)received,
                   (unsigned int)p4Servers[fd].bytesReceived);
           }
       }

         // Project 4: Close server sockets after finishing their echoes.
       for (fd = 0; fd < MAX_NUM_OF_SOCKETS; fd++) {

           if (!p4Servers[fd].active ||
               !p4Servers[fd].peerClosed ||
               !p4Servers[fd].eofSeen ||
               p4Servers[fd].closeStarted ||
               p4Servers[fd].pendingLength > 0 ||
               p4Servers[fd].bytesEchoQueued !=
                   p4Servers[fd].bytesReceived) {
               continue;
           }

           // Gracefully close only this accepted connection.
           if (call Transport.close(fd) == SUCCESS) {

               p4Servers[fd].closeStarted = 1;

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_SERVER_CLOSE_STARTED fd=%d received=%u echoed=%u\n",
                   TOS_NODE_ID,
                   fd,
                   (unsigned int)p4Servers[fd].bytesReceived,
                   (unsigned int)p4Servers[fd].bytesEchoQueued);
           }
       }
      // Project 4: Send one chunk from each started client.
       for (fd = 0; fd < MAX_NUM_OF_SOCKETS; fd++) {

           if (!p4Clients[fd].active ||
               !p4Clients[fd].connected ||
               !p4Clients[fd].started ||
               p4Clients[fd].closeStarted ||
               p4Clients[fd].bytesQueued >= p4Clients[fd].targetBytes) {
               continue;
           }

           // Offer up to 31 bytes each timer activation.
           offered = p4Clients[fd].targetBytes -
                     p4Clients[fd].bytesQueued;

           if (offered > P4_WRITE_CHUNK) {
               offered = P4_WRITE_CHUNK;
           }
            // partial
           // Generate the next section of this client's text.
           for (i = 0; i < offered; i++) {
               messageBytes[i] = p4StreamByte(
                   p4Clients[fd].tag,
                   p4Clients[fd].bytesQueued + i
               );
           }

           // Queue DATA through the socket interface.
           written = call Transport.write(
               fd,
               messageBytes,
               offered
           );

           // Verify temporary send-buffer exhaustion.
           if (written == 0 &&
               !p4Clients[fd].writeBlockedSeen &&
               call Transport.lastStatus() == SOCK_WOULD_BLOCK) {

               p4Clients[fd].writeBlockedSeen = 1;

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_IO_CHECK WRITE_WOULD_BLOCK fd=%d result=PASS\n",
                   TOS_NODE_ID, fd);
           }
            // 4. Partial Reads, Partial Writes and Echo Verification
           // Advance only by bytes accepted into send storage.
           if (written > 0 && written <= offered) {
               p4Clients[fd].bytesQueued += written;

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_CLIENT_WRITE fd=%d tag=%d accepted=%u total=%u\n",
                   TOS_NODE_ID,
                   fd,
                   p4Clients[fd].tag,
                   (unsigned int)written,
                   (unsigned int)p4Clients[fd].bytesQueued);

               if (p4Clients[fd].bytesQueued ==
                   p4Clients[fd].targetBytes) {

                   dbg(GENERAL_CHANNEL,
                       "Node %d P4_CLIENT_ALL_QUEUED fd=%d tag=%d bytes=%u\n",
                       TOS_NODE_ID,
                       fd,
                       p4Clients[fd].tag,
                       (unsigned int)p4Clients[fd].bytesQueued);
               }
           }
         }

         // Project 4: Read and verify each client's echoed DATA.
         for (fd = 0; fd < MAX_NUM_OF_SOCKETS; fd++) {

            // Project 4: Close only after the complete echo is verified.
           // Retry on a later timer tick if close cannot start yet. close isolation
            if (p4Clients[fd].active &&
               p4Clients[fd].connected &&
               p4Clients[fd].bytesQueued == p4Clients[fd].targetBytes &&
               p4Clients[fd].bytesVerified == p4Clients[fd].targetBytes &&
               !p4Clients[fd].echoFailed &&
               !p4Clients[fd].holdClose &&
               !p4Clients[fd].closeStarted) {

               if (call Transport.close(fd) == SUCCESS) { //close isolation
                   p4Clients[fd].closeStarted = 1;

                   dbg(GENERAL_CHANNEL,
                       "Node %d P4_CLIENT_CLOSE_STARTED fd=%d tag=%d\n",
                       TOS_NODE_ID,
                       fd,
                       p4Clients[fd].tag);
               }
           }

            if (!p4Clients[fd].active ||
               !p4Clients[fd].connected ||
               !p4Clients[fd].started ||
               p4Clients[fd].echoFailed) {
               continue;
           }

           // Read up to 19 echoed bytes from this connection.
           received = call Transport.read(
               fd,
               messageBytes,
               P4_READ_CHUNK
           );

           if (received == 0 || received > P4_READ_CHUNK) {
               continue;
           }

           // Compare every byte against the original message. partial
           for (i = 0; i < received; i++) {

               if (p4Clients[fd].bytesVerified >= p4Clients[fd].targetBytes || 
                   messageBytes[i] != p4StreamByte( 
                       p4Clients[fd].tag,
                       p4Clients[fd].bytesVerified)) {

                   p4Clients[fd].echoFailed = 1;

                   dbg(GENERAL_CHANNEL,
                       "Node %d P4_ECHO_FAIL fd=%d tag=%d position=%u\n",
                       TOS_NODE_ID,
                       fd,
                       p4Clients[fd].tag,
                       (unsigned int)p4Clients[fd].bytesVerified);

                   break;
               }

               // Advance only after verifying the byte.
               p4Clients[fd].bytesVerified++;
           }

           if (!p4Clients[fd].echoFailed) {

               dbg(GENERAL_CHANNEL,
                   "Node %d P4_CLIENT_READ fd=%d tag=%d received=%u verified=%u\n",
                   TOS_NODE_ID,
                   fd,
                   p4Clients[fd].tag,
                   (unsigned int)received,
                   (unsigned int)p4Clients[fd].bytesVerified);
                // 9. Partial Reads, Partial Writes and Echo Verification
               // The complete 256-byte echo matches.
                // The complete expected echo matches.
               if (p4Clients[fd].bytesVerified ==
                   p4Clients[fd].targetBytes) {

                   if (p4Clients[fd].targetBytes ==
                       P4_MESSAGE_LENGTH) {

                       dbg(GENERAL_CHANNEL,
                           "Node %d P4_ECHO_OK fd=%d tag=%d bytes=%u\n",
                           TOS_NODE_ID,
                           fd,
                           p4Clients[fd].tag,
                           (unsigned int)p4Clients[fd].bytesVerified);

                   } else {

                       dbg(GENERAL_CHANNEL,
                           "Node %d P4_EXTRA_ECHO_OK fd=%d tag=%d bytes=%u total=%u\n",
                           TOS_NODE_ID,
                           fd,
                           p4Clients[fd].tag,
                           (unsigned int)P4_EXTRA_LENGTH,
                           (unsigned int)p4Clients[fd].bytesVerified);
                   }
               }
           }
         }
      }

   event void Project3TestTimer.fired() {
       uint8_t testBytes[P3_TEST_CHUNK];
       uint8_t readBytes[P3_TEST_CHUNK];
       uint8_t fd;
       uint8_t i;
       uint16_t offered;
       uint16_t written;
       uint16_t received;

       // Keep feeding data until all 1025 bytes are queued.
       if (p3ClientReady && p3BytesQueued < p3TransferTotal) {

           // Give the connection a short settling period.
           if (p3WaitTicks < 4) {
               p3WaitTicks++;
           }
           else {

               // Offer up to 25 new bytes each timer tick.
               offered = p3TransferTotal - p3BytesQueued;

               if (offered > P3_TEST_CHUNK) {
                   offered = P3_TEST_CHUNK;
               }

               // Continue the same byte pattern across writes.
               for (i = 0; i < offered; i++) {
                   testBytes[i] =
                       (uint8_t)((p3BytesQueued + i) & 0xFF);
               }

               // Accept only what the send buffer can hold.
               written = call Transport.write(
                   p3ClientFd, testBytes, offered);

               // Advance by accepted bytes, not offered bytes.
               p3BytesQueued += written;

               if (written > 0) {
                   dbg(GENERAL_CHANNEL,
                       "Node %d TEST_WRITE accepted=%u queuedTotal=%u\n",
                       TOS_NODE_ID,
                       (unsigned int)written,
                       (unsigned int)p3BytesQueued);
               }

               if (written > 0 &&
                   p3BytesQueued == p3TransferTotal) {

                   dbg(GENERAL_CHANNEL,
                       "Node %d TEST_ALL_QUEUED total=%u\n",
                       TOS_NODE_ID,
                       (unsigned int)p3BytesQueued);
               }
           }
       }

      
       // Read received data independently from each socket.
       for (fd = 0; fd < MAX_NUM_OF_SOCKETS; fd++) {

           received = call Transport.read(
               fd, readBytes, sizeof(readBytes));

           // Verify the byte pattern for this specific socket.
           for (i = 0; i < received; i++) {
            if (readBytes[i] !=
                (uint8_t)(p3ReceivedCount[fd] & 0xFF)) {

                   p3DataFailed[fd] = 1;

                   dbg(GENERAL_CHANNEL,
                       "Node %d socket %d TEST_MISMATCH position=%u actual=%u\n",
                       TOS_NODE_ID,
                       fd,
                       (unsigned int)p3ReceivedCount[fd],
                       (unsigned int)readBytes[i]);
               }

               // Advance only this socket's received count.
               p3ReceivedCount[fd]++;
           }

           if (received > 0) {
               dbg(GENERAL_CHANNEL,
                   "Node %d socket %d TEST_READ bytes=%u total=%u\n",
                   TOS_NODE_ID,
                   fd,
                   (unsigned int)received,
                   (unsigned int)p3ReceivedCount[fd]);
           }

         // Report results after FIN and after draining received data.
         if (p3ServerClosePending[fd] &&
             !p3TestReported[fd] &&
             received == 0) {

               p3TestReported[fd] = 1; 
               // Verify the received byte pattern.
               if (!p3DataFailed[fd]) {   
                   dbg(GENERAL_CHANNEL,
                       "Node %d TEST_PASS %u bytes verified socket=%d\n",
                       TOS_NODE_ID,
                       (unsigned int)p3ReceivedCount[fd],
                       fd);
               }
               else {
                   dbg(GENERAL_CHANNEL,
                       "Node %d TEST_FAIL data mismatch socket=%d\n",
                       TOS_NODE_ID,
                       fd);
               }
            }

       }
      // Client starts closing after queueing all application bytes.
      if (p3ClientReady &&
          p3BytesQueued == p3TransferTotal &&
          !p3ClientFinSent) {
         
          // close() waits until all outgoing DATA is acknowledged.
          if (call Transport.close(p3ClientFd) == SUCCESS) {
              p3ClientFinSent = 1;

              dbg(GENERAL_CHANNEL,
                  "Node %d CLIENT_CLOSE_STARTED socket=%d\n",
                  TOS_NODE_ID, p3ClientFd);
          }
      }

       // Close each server connection independently.
       for (fd = 0; fd < MAX_NUM_OF_SOCKETS; fd++) {

           // Wait until this socket receives FIN and verifies data.
           if (p3ServerClosePending[fd] &&
               !p3ServerFinSent[fd] &&
               p3TestReported[fd] &&
               !p3DataFailed[fd]) {

               // Send FIN for this specific socket.
               if (call Transport.close(fd) == SUCCESS) {
                   p3ServerFinSent[fd] = 1;

                   dbg(GENERAL_CHANNEL,
                       "Node %d SERVER_CLOSE_STARTED socket=%d\n",
                       TOS_NODE_ID, fd);
               }
           }
       }

   }

}
