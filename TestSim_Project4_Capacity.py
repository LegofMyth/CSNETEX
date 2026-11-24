from TestSim import TestSim

def main():
    s = TestSim()

    print "=== PROJECT 4: API AND CAPACITY TEST ==="

    s.loadTopo("project4_four_node.topo")
    s.loadNoise("no_noise.txt")
    s.bootAll()

    s.addChannel(s.GENERAL_CHANNEL)
    s.addChannel(s.ROUTING_CHANNEL)
    s.addChannel(s.COMMAND_CHANNEL)

    s.runTime(30)

    # Run local API checks before allocating real sockets.
    s.cmdStreamFollowup(3, 41, 2)
    s.runTime(2)

    # Start the listener.
    s.cmdStreamServer(3, 41)
    s.runTime(2)

    # Pause acceptance while allowing handshakes.
    s.cmdStreamFollowup(3, 41, 3)
    s.runTime(2)

    # Establish two connections in the backlog.
    s.cmdStreamClient(1, 10, 3, 41, 1)
    s.runTime(2)

    s.cmdStreamClient(1, 11, 3, 41, 2)
    s.runTime(30)

    # A third attempt exceeds the pending backlog.
    s.cmdStreamClient(4, 10, 3, 41, 3)
    s.runTime(60)

    # Resume acceptance of the first two connections.
    s.cmdStreamFollowup(3, 41, 4)
    s.runTime(15)

    # Keep the second connection open.
    s.cmdStreamFollowup(1, 11, 0)
    s.runTime(2)

    # Transfer both original messages.
    s.cmdStreamStart(1, 10)
    s.runTime(2)

    s.cmdStreamStart(1, 11)
    s.runTime(120)

    # Retry the failed connection using reclaimed capacity.
    s.cmdStreamClient(4, 10, 3, 41, 4)
    s.runTime(30)

    s.cmdStreamStart(4, 10)
    s.runTime(120)

    # Close only the listener.
    s.cmdStreamFollowup(3, 41, 5)
    s.runTime(2)

    # Verify the remaining accepted connection still works.
    s.cmdStreamFollowup(1, 11, 1)
    s.runTime(600)

if __name__ == "__main__":
    main()
