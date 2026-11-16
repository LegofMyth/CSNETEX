from TestSim import TestSim

def main():
    s = TestSim()

    print "=== PROJECT 3: HANDSHAKE TEST ==="

    # Use the four-node Project 2 topology.
    s.loadTopo("phase3_line.topo")
    s.loadNoise("no_noise.txt")
    s.bootAll()

    # Show transport, routing, and command events.
    s.addChannel(s.GENERAL_CHANNEL)
    s.addChannel(s.ROUTING_CHANNEL)
    s.addChannel(s.COMMAND_CHANNEL)

    # Allow neighbor discovery and DV convergence.
    print "=== WAIT FOR ROUTING ==="
    s.runTime(30)

    print "=== CHECK NODE 1 ROUTING ==="
    s.routeDMP(1)
    s.runTime(1)

    # Start a server on Node 4, port 20.
    print "=== START SERVER ==="
    s.cmdTestServer(4, 20)
    s.runTime(2)

    # Start two clients connecting to the same server.
    print "=== START CLIENT ==="

    # Start Node 1 with a 512-byte transfer.
    s.cmdTestClient(1, 4, 10, 21, 512)

    # Allow the simulator to process the first command.
    s.runTime(5)

    # Start Node 2 with a separate 64-byte transfer.
    s.cmdTestClient(2, 4, 11, 20, 64)

    # Allow time for DATA, FIN, and TIME_WAIT expiration.
    print "=== WAIT FOR HANDSHAKE ==="
    s.runTime(360)

    print "=== HANDSHAKE TEST COMPLETE ==="


if __name__ == "__main__":
    main()