
from TestSim import TestSim

def main():
    s = TestSim()

    print "=== PROJECT 4: SINGLE ECHO TEST ==="

    # Use our existing working multi-hop topology.
    s.loadTopo("phase3_line.topo")
    s.loadNoise("no_noise.txt")
    s.bootAll()

    # Display transport and command messages.
    s.addChannel(s.GENERAL_CHANNEL)
    s.addChannel(s.ROUTING_CHANNEL)
    s.addChannel(s.COMMAND_CHANNEL)

    # Allow neighbor discovery and routing to converge.
    s.runTime(30)

    # Start the server on Node 3, port 41.
    s.cmdStreamServer(3, 41)
    s.runTime(2)

    # Establish one client connection.
    s.cmdStreamClient(1, 10, 3, 41, 1)
    s.runTime(15)

    # Start sending the 256-byte message.
    s.cmdStreamStart(1, 10)

    # Allow time for the message and its echo.
    s.runTime(360)

    print "=== PROJECT 4: SINGLE ECHO TEST COMPLETE ==="

if __name__ == "__main__":
    main()