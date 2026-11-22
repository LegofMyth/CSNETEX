from TestSim import TestSim

def main():
    s = TestSim()

    print "=== PROJECT 4: SCENARIO B ==="

    # Use our four-node Project 4 topology.
    s.loadTopo("project4_four_node.topo")
    s.loadNoise("no_noise.txt")
    s.bootAll()

    s.addChannel(s.GENERAL_CHANNEL)
    s.addChannel(s.ROUTING_CHANNEL)
    s.addChannel(s.COMMAND_CHANNEL)

    # Allow multi-hop routing to establish.
    s.runTime(30)

    # Start separate listening servers.
    s.cmdStreamServer(3, 41)
    s.runTime(2)

    s.cmdStreamServer(4, 41)
    s.runTime(2)

    # Connection B1: Node 1 port 10 to Node 3 port 41.
    s.cmdStreamClient(1, 10, 3, 41, 1)
    s.runTime(2)

    # Connection B2: Node 1 port 11 to Node 4 port 41.
    s.cmdStreamClient(1, 11, 4, 41, 2)

    # Both connections must establish before DATA starts.
    s.runTime(30)

    # Start each transfer using separate command deliveries.
    s.cmdStreamStart(1, 10)
    s.runTime(2)

    s.cmdStreamStart(1, 11)

    # Allow both echoes and graceful closing to complete.
    s.runTime(600)

if __name__ == "__main__":
    main()
