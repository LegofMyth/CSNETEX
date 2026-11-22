from TestSim import TestSim

def main():
    s = TestSim()

    print "=== PROJECT 4: SCENARIO A ==="

    # Four-node topology with Node 2 as the router.
    s.loadTopo("project4_four_node.topo")
    s.loadNoise("no_noise.txt")
    s.bootAll()

    s.addChannel(s.GENERAL_CHANNEL)
    s.addChannel(s.ROUTING_CHANNEL)
    s.addChannel(s.COMMAND_CHANNEL)

    # Allow routing to establish.
    s.runTime(30)

    # One listening server on Node 3, port 41.
    s.cmdStreamServer(3, 41)
    s.runTime(2)

        # Create the first connection from Node 1, port 10.
    s.cmdStreamClient(1, 10, 3, 41, 1)
    s.runTime(2)

    # Create the second connection from Node 1, port 11.
    s.cmdStreamClient(1, 11, 3, 41, 2)

    # Allow BOTH connections to establish before sending.
    s.runTime(30)

    # Start the first client's transfer.
    s.cmdStreamStart(1, 10)
    s.runTime(2)

    # Start the second client's transfer.
    s.cmdStreamStart(1, 11)

    # Allow both streams and graceful closing to complete.
    s.runTime(600)

if __name__ == "__main__":
    main()
