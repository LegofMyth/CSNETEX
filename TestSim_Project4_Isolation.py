from TestSim import TestSim

def main():
    s = TestSim()

    print "=== PROJECT 4: PAUSE/RESUME ISOLATION TEST ==="

    s.loadTopo("project4_four_node.topo")
    s.loadNoise("no_noise.txt")
    s.bootAll()

    s.addChannel(s.GENERAL_CHANNEL)
    s.addChannel(s.ROUTING_CHANNEL)
    s.addChannel(s.COMMAND_CHANNEL)

    # Allow routing to establish.
    s.runTime(30)

    # Start the listening server.
    s.cmdStreamServer(3, 41)
    s.runTime(2)

    # Establish two independent connections.
    s.cmdStreamClient(1, 10, 3, 41, 1)
    s.runTime(2)

    s.cmdStreamClient(1, 11, 3, 41, 2)
    s.runTime(30)

    # Pause only the first accepted server socket.
    s.cmdStreamPause(3, 1, 1)
    s.runTime(2)

    # Start both client transfers.
    s.cmdStreamStart(1, 10)
    s.runTime(2)

    s.cmdStreamStart(1, 11)

    # Allow the active connection to make progress.
    s.runTime(40)

    # Resume the paused server connection.
    s.cmdStreamPause(3, 1, 0)

    # Allow both transfers and closing to complete.
    s.runTime(600)

if __name__ == "__main__":
    main()
