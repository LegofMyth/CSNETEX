from TestSim import TestSim

def main():
    s = TestSim()

    print "=== PROJECT 4: SCENARIO C ==="

    # Use the four-node Project 4 topology.
    s.loadTopo("project4_four_node.topo")
    s.loadNoise("no_noise.txt")
    s.bootAll()

    s.addChannel(s.GENERAL_CHANNEL)
    s.addChannel(s.ROUTING_CHANNEL)
    s.addChannel(s.COMMAND_CHANNEL)

    # Allow multi-hop routing to establish.
    s.runTime(30)

    # One listening server: Node 3, port 41.
    s.cmdStreamServer(3, 41)
    s.runTime(2)

    # Connection C1: Node 1 port 10 to Node 3 port 41.
    s.cmdStreamClient(1, 10, 3, 41, 1)
    s.runTime(2)

    # Connection C2: Node 4 port 10 to Node 3 port 41.
    # Same local port, but a different client node.
    s.cmdStreamClient(4, 10, 3, 41, 2)

    # Allow BOTH connections to establish before DATA starts.
    s.runTime(30)

    # Start Node 1's transfer.
    s.cmdStreamStart(1, 10)
    s.runTime(2)

    # Start Node 4's transfer.
    s.cmdStreamStart(4, 10)

    # Allow both echoes and graceful closing to complete.
    s.runTime(600)

if __name__ == "__main__":
    main()
