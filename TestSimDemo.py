
# =========================================================
# CSE 160 PROJECT 2 - REQUIRED VALIDATION
# Python 2 / TinyOS / TOSSIM
#
# Run one test at a time:
#   python2 TestSim.py line
#   python2 TestSim.py alternate
#   python2 TestSim.py capacity
#   python2 TestSim.py poison
#   python2 TestSim.py loss
#   python2 TestSim.py ttl
# =========================================================

def validationWait(s, amount, reason):
    print "=== WAIT: runTime(%d) - %s ===" % (amount, reason)
    s.runTime(amount)


def validationTable(s, node):
    print "=== ROUTING TABLE: NODE %d ===" % node
    s.routeDMP(node)
    s.runTime(1)


def main():
    import sys

    # Select one test instead of running all tests.
    test = "line"

    if len(sys.argv) > 1:
        test = sys.argv[1].lower()

    configs = {
        "line": ("phase3_line.topo", "no_noise.txt"),
        "alternate": ("alternate_path.topo", "no_noise.txt"),
        "capacity": ("multipacket.topo", "no_noise.txt"),
        "poison": ("alternate_path.topo", "no_noise.txt"),
        "loss": ("phase4_lossy.topo", "lossy_noise.txt"),
        "ttl": ("phase3_line.topo", "no_noise.txt")
    }

    if test not in configs:
        print "Unknown test:", test
        print "Valid tests: line, alternate, capacity, poison, loss, ttl"
        return

    topo, noise = configs[test]

    print "======================================"
    print "CSE 160 PROJECT 2 REQUIRED VALIDATION"
    print "TEST:", test
    print "TOPOLOGY:", topo
    print "NOISE:", noise
    print "======================================"

    # Print the actual directed radio links.
    print "=== DIRECTED RADIO LINKS ==="

    with open("topo/" + topo, "r") as f:
        for line in f:
            print line.rstrip()

    # Every test starts with a fresh simulator.
    s = TestSimDemo()

    # Follow the course skeleton's boot procedure.
    print "=== BOOT SEQUENCE ==="
    print "Initial off-state simulation"
    s.runTime(1)

    print "Loading topology"
    s.loadTopo(topo)

    print "Loading noise model"
    s.loadNoise(noise)

    print "Booting all nodes"
    s.bootAll()

    print "Enabling routing debug channel"
    s.addChannel(s.ROUTING_CHANNEL)

    if test == "line":
        s.addChannel(s.FLOODING_CHANNEL)

    # =====================================================
    # TEST 1: LINE, PING, PARTITION AND RECOVERY
    # =====================================================

    if test == "line":

        validationWait(
            s, 30,
            "Initial neighbor discovery and DV convergence"
        )

        print "=== LINE: INITIAL ROUTING ==="
        validationTable(s, 1)
        validationTable(s, 4)

        print "=== LINE: PING 1 TO 4 ==="
        s.ping(1, 4, "Line")
        validationWait(s, 10, "PING and PINGREPLY")

        print "=== LINE: PING 4 TO 1 ==="
        s.ping(4, 1, "Reverse")
        validationWait(s, 10, "Reverse PING and PINGREPLY")

        print "=== PARTITION: REMOVE 2-3 ==="
        s.r.remove(2, 3)
        s.r.remove(3, 2)

        validationWait(
            s, 45,
            "Allow failure detection and route withdrawal"
        )

        print "=== PARTITION: ROUTING TABLE ==="
        validationTable(s, 1)

        print "=== PARTITION: UNREACHABLE PING ==="
        s.ping(1, 4, "Down")
        validationWait(s, 10, "Observe no-route drop")

        print "=== PARTITION: RESTORE 2-3 ==="
        s.r.add(2, 3, -54.0)
        s.r.add(3, 2, -54.0)

        validationWait(
            s, 45,
            "Allow neighbor rediscovery and DV recovery"
        )

        print "=== PARTITION: RECOVERED ROUTING ==="
        validationTable(s, 1)

        print "=== PARTITION: RECOVERY PING ==="
        s.ping(1, 4, "Restore")
        validationWait(s, 10, "Recovery PING and PINGREPLY")

    # =====================================================
    # TEST 2: ALTERNATIVE PATH
    # =====================================================

    elif test == "alternate":

        validationWait(s, 50, "Initial shortest-path convergence")

        print "=== ALTERNATE: INITIAL ROUTE ==="
        validationTable(s, 1)

        s.ping(1, 4, "Initial")
        validationWait(s, 10, "Initial PING")

        print "=== ALTERNATE: REMOVE 2-4 ==="
        s.r.remove(2, 4)
        s.r.remove(4, 2)

        validationWait(
            s, 55,
            "Detect failure and learn the alternative path"
        )

        print "=== ALTERNATE: ROUTE AFTER FAILURE ==="
        validationTable(s, 1)

        s.ping(1, 4, "Alternate")
        validationWait(s, 10, "Alternative-path PING")

        print "=== ALTERNATE: RESTORE 2-4 ==="
        s.r.add(2, 4, -54.0)
        s.r.add(4, 2, -54.0)

        validationWait(
            s, 55,
            "Restore original shortest path"
        )

        print "=== ALTERNATE: RECOVERED ROUTE ==="
        validationTable(s, 1)

        s.ping(1, 4, "Restored")
        validationWait(s, 10, "Recovered-path PING")

    # =====================================================
    # TEST 3: PACKET CAPACITY
    # =====================================================

    elif test == "capacity":

        validationWait(
            s, 150,
            "Allow the 12-node distance vector to propagate"
        )

        print "=== CAPACITY: NODE 1 TABLE ==="
        validationTable(s, 1)

        print "=== CAPACITY: NODE 6 TABLE ==="
        validationTable(s, 6)

        print "=== CAPACITY: NODE 12 TABLE ==="
        validationTable(s, 12)

        print "=== CAPACITY: MULTIPLE DV ROUNDS ==="
        validationWait(
            s, 15,
            "Observe full and partial DV packets"
        )

        print "=== CAPACITY: NODE 6 TABLE AGAIN ==="
        validationTable(s, 6)

        print "=== CAPACITY: PING 1 TO 12 ==="
        s.ping(1, 12, "To12")
        validationWait(s, 25, "Eleven-hop PING and reply")

        print "=== CAPACITY: PING 12 TO 1 ==="
        s.ping(12, 1, "To1")
        validationWait(s, 25, "Reverse eleven-hop PING and reply")

    # =====================================================
    # TEST 4: POISON REVERSE
    # =====================================================

    elif test == "poison":

        validationWait(
            s, 50,
            "Converge Node 1 route to Node 4 via Node 2"
        )

        print "=== POISON: NODE 1 ROUTING TABLE ==="
        validationTable(s, 1)

        print "=== POISON: OBSERVE DV ADVERTISEMENTS ==="
        print "Expected destination 4 to Node 2: cost 16"
        print "Expected destination 4 to Node 3: cost 2"

        validationWait(
            s, 20,
            "Observe repeated neighbor-specific DV rounds"
        )

        print "=== POISON: COMPLETE ==="

    # =====================================================
    # TEST 5: LOSSY NETWORK RECOVERY
    # =====================================================

    elif test == "loss":

        validationWait(
            s, 100,
            "Initial DV convergence under heavy noise"
        )

        print "=== LOSS: INITIAL ROUTE ==="
        validationTable(s, 1)

        print "=== LOSS: INITIAL PINGS ==="
        for i in range(3):
            s.ping(1, 4, "Lossy")
            validationWait(s, 20, "Allow ping and reply")

        print "=== LOSS: REMOVE 2-3 ==="
        s.r.remove(2, 3)
        s.r.remove(3, 2)

        validationWait(
            s, 120,
            "Allow failure detection despite interference"
        )

        print "=== LOSS: ROUTE AFTER FAILURE ==="
        validationTable(s, 1)

        print "=== LOSS: UNREACHABLE PING ==="
        s.ping(1, 4, "Down")
        validationWait(s, 20, "Observe unreachable drop")

        print "=== LOSS: RESTORE 2-3 ==="
        s.r.add(2, 3, -68.0)
        s.r.add(3, 2, -68.0)

        validationWait(
            s, 120,
            "Allow repeated successful DV exchanges"
        )

        print "=== LOSS: RECOVERED ROUTE ==="
        validationTable(s, 1)

        print "=== LOSS: RECOVERY PINGS ==="
        for i in range(3):
            s.ping(1, 4, "Recovery")
            validationWait(s, 20, "Allow recovery ping and reply")

    # =====================================================
    # TEST 6: TTL EXPIRATION
    # =====================================================

    elif test == "ttl":

        print "=== TTL: REQUIRES IP_DEFAULT_TTL = 2 ==="

        validationWait(s, 40, "Converge the four-node line")

        print "=== TTL: INITIAL ROUTING ==="
        validationTable(s, 1)

        print "=== TTL: PING 1 TO 4 ==="
        s.ping(1, 4, "TTL")

        validationWait(
            s, 15,
            "Observe packet expiration at Node 3"
        )

    print "=== VALIDATION COMPLETE:", test, "==="


if __name__ == '__main__':
    main()
