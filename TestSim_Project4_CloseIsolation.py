from TestSim import TestSim

def main():
    s = TestSim()

    print "=== PROJECT 4: CLOSE ISOLATION TEST ==="

    s.loadTopo("project4_four_node.topo")
    s.loadNoise("no_noise.txt")
    s.bootAll()

    s.addChannel(s.GENERAL_CHANNEL)
    s.addChannel(s.ROUTING_CHANNEL)
    s.addChannel(s.COMMAND_CHANNEL)

    # Allow routing to establish.
    s.runTime(30)

    # Start one listening server.
    s.cmdStreamServer(3, 41)
    s.runTime(2)

    # Establish both client connections.
    s.cmdStreamClient(1, 10, 3, 41, 1)
    s.runTime(2)

    s.cmdStreamClient(1, 11, 3, 41, 2)
    s.runTime(30)

    # Keep the second connection open.
    s.cmdStreamFollowup(1, 11, 0)
    s.runTime(2)

    # Start both original messages.
    s.cmdStreamStart(1, 10)
    s.runTime(2)

    s.cmdStreamStart(1, 11)

    # Allow both echoes and the first connection's
    # graceful closing to complete.
    s.runTime(120)

    # Send an additional message on the surviving connection.
    s.cmdStreamFollowup(1, 11, 1)

    # Verify the additional echo and finish closing.
    s.runTime(600)

if __name__ == "__main__":
    main()
