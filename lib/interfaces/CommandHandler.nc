interface CommandHandler{
   // Events
   event void ping(uint16_t destination, uint8_t *payload);
   event void printNeighbors();
   event void printRouteTable();
   event void printLinkState();
   event void printDistanceVector();
   // event void setTestServer();
   // event void setTestClient();

   // Start a test server on the selected port.
   event void setTestServer(uint8_t listenPort);
   
   // Connect a client to a server for a test transfer.
   event void setTestClient(
       uint16_t serverAddress,
       uint8_t srcPort,
       uint8_t destPort,
       uint16_t transferBytes
   );

   event void setAppServer();
   event void setAppClient();

      // Project 4: Stream socket application commands.
   event void setStreamServer(uint8_t listenPort);

   event void setStreamClient(
      uint8_t localPort,
      uint16_t serverNode,
      uint8_t serverPort,
      uint8_t tag
   );

   event void setStreamStart(uint8_t localPort);

   // Project 4: Pause or resume an accepted server socket.
   event void setStreamPause(uint8_t fd, uint8_t paused);

   // Project 4: Control the close-isolation test.
   event void setStreamFollowup(
       uint8_t localPort,
       uint8_t action
   );
}