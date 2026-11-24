from TestSim import TestSim

def main():
    s = TestSim()

    print "=== PROJECT 4: FAILURE RECOVERY TEST ==="

    s.loadTopo("project4_four_node.topo")
    s.loadNoise("no_noise.txt")
    s.bootAll()

    s.addChannel(s.GENERAL_CHANNEL)
    s.addChannel(s.ROUTING_CHANNEL)
    s.addChannel(s.COMMAND_CHANNEL)

    s.runTime(30)

    # Attempt a connection without a listening server.
    s.cmdStreamClient(1, 10, 3, 41, 1)

    # Allow handshake retries to be exhausted.
    s.runTime(60)

    # Start the server after the failed attempt.
    s.cmdStreamServer(3, 41)
    s.runTime(2)

    # Reuse the original client's local port.
    s.cmdStreamClient(1, 10, 3, 41, 2)
    s.runTime(30)

    # Verify that the replacement connection works.
    s.cmdStreamStart(1, 10)
    s.runTime(600)

if __name__ == "__main__":
    main()
