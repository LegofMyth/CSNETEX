#ANDES Lab - University of California, Merced
#Author: UCM ANDES Lab
#$Author: abeltran2 $
#$LastChangedDate: 2014-08-31 16:06:26 -0700 (Sun, 31 Aug 2014) $
#! /usr/bin/python
import sys
from TOSSIM import *
from CommandMsg import *
# grep -E '===|received PINGREPLY|Routing Packet|VALID' validation_line.log
# grep -E '===|received PINGREPLY|Routing Packet|VALID' validation_alternate.log
# grep -E '===|received PINGREPLY|dropping packet|VALID|UNREACHABLE|INFINITY' validation_partition.log
# grep -E '===|POISON_TEST|VALID' validation_poison.log
# grep -E '===|received PINGREPLY|VALID|with 9 entries' validation_capacity.log
# grep -E '===|received PINGREPLY|dropping packet|VALID|UNREACHABLE' validation_loss.log
# grep -E '===|Routing Packet|TTL expired|received PINGREPLY' validation_ttl.log

class TestSim:
    moteids=[]
    # COMMAND TYPES
    CMD_PING = 0
    CMD_NEIGHBOR_DUMP = 1
    CMD_ROUTE_DUMP=3

    # CHANNELS - see includes/channels.h
    COMMAND_CHANNEL="command";
    GENERAL_CHANNEL="general";

    # Project 1
    NEIGHBOR_CHANNEL="neighbor";
    FLOODING_CHANNEL="flooding";

    # Project 2
    ROUTING_CHANNEL="routing";

    # Project 3
    TRANSPORT_CHANNEL="transport";

    # Personal Debuggin Channels for some of the additional models implemented.
    HASHMAP_CHANNEL="hashmap";

    # Initialize Vars
    numMote=0

    def __init__(self):
        self.t = Tossim([])
        self.r = self.t.radio()

        #Create a Command Packet
        self.msg = CommandMsg()
        self.pkt = self.t.newPacket()
        self.pkt.setType(self.msg.get_amType())

    # Load a topo file and use it.
    def loadTopo(self, topoFile):
        print 'Creating Topo!'
        # Read topology file.
        topoFile = 'topo/'+topoFile
        f = open(topoFile, "r")
        self.numMote = int(f.readline());
        print 'Number of Motes', self.numMote
        for line in f:
            s = line.split()
            if s:
                print " ", s[0], " ", s[1], " ", s[2];
                self.r.add(int(s[0]), int(s[1]), float(s[2]))
                if not int(s[0]) in self.moteids:
                    self.moteids=self.moteids+[int(s[0])]
                if not int(s[1]) in self.moteids:
                    self.moteids=self.moteids+[int(s[1])]

    # Load a noise file and apply it.
    def loadNoise(self, noiseFile):
        if self.numMote == 0:
            print "Create a topo first"
            return;

        # Get and Create a Noise Model
        noiseFile = 'noise/'+noiseFile;
        noise = open(noiseFile, "r")
        for line in noise:
            str1 = line.strip()
            if str1:
                val = int(str1)
            for i in self.moteids:
                self.t.getNode(i).addNoiseTraceReading(val)

        for i in self.moteids:
            print "Creating noise model for ",i;
            self.t.getNode(i).createNoiseModel()

    def bootNode(self, nodeID):
        if self.numMote == 0:
            print "Create a topo first"
            return;
        self.t.getNode(nodeID).bootAtTime(1333*nodeID);

    def bootAll(self):
        i=0;
        for i in self.moteids:
            self.bootNode(i);

    def moteOff(self, nodeID):
        self.t.getNode(nodeID).turnOff();

    def moteOn(self, nodeID):
        self.t.getNode(nodeID).turnOn();

    def run(self, ticks):
        for i in range(ticks):
            self.t.runNextEvent()

    # Rough run time. tickPerSecond does not work.
    def runTime(self, amount):
        self.run(amount*1000)

    # Generic Command
    def sendCMD(self, ID, dest, payloadStr):
        self.msg.set_dest(dest);
        self.msg.set_id(ID);
        self.msg.setString_payload(payloadStr)

        self.pkt.setData(self.msg.data)
        self.pkt.setDestination(dest)
        self.pkt.deliver(dest, self.t.time()+5)

    def ping(self, source, dest, msg):
        self.sendCMD(self.CMD_PING, source, "{0}{1}".format(chr(dest),msg));

    def neighborDMP(self, destination):
        self.sendCMD(self.CMD_NEIGHBOR_DUMP, destination, "neighbor command");

    def routeDMP(self, destination):
        self.sendCMD(self.CMD_ROUTE_DUMP, destination, "routing command");

    def addChannel(self, channelName, out=sys.stdout):
        print 'Adding Channel', channelName;
        self.t.addChannel(channelName, out);

#def main():

    # s = TestSim()

    # # Small controlled topology:
    # #
    # # 1 <-> 2 <-> 3      4
    # #
    # # s.loadTopo("long_line.topo")
    # s.loadTopo("project1.topo")

    # # Node 4 is intentionally isolated, so loadTopo()
    # # will not automatically place it in moteids.
    # # if 4 not in s.moteids:
    # #     s.moteids.append(4)

    # s.loadNoise("no_noise.txt")
    # s.bootAll()

    # # Project 1 debug channels.
    # # s.addChannel(s.NEIGHBOR_CHANNEL)
    # # s.addChannel(s.FLOODING_CHANNEL)
    # s.addChannel(s.ROUTING_CHANNEL)

    # s.runTime(1);
    # s.ping(2,15,"Hi");
    # s.runTime(20);
    # s.neighborDMP(5);
    # s.runTime(1);
    # s.moteOff(4);
    # s.runTime(20);
    # s.neighborDMP(3);
    # s.runTime(1);

    
    
    #s = TestSim()
#
    ## FINAL PROJECT 2 REGRESSION TEST
    #s.loadTopo("project1.topo")
    #s.loadNoise("no_noise.txt")
    #s.bootAll()
#
    #s.addChannel(s.ROUTING_CHANNEL)
    #s.addChannel(s.FLOODING_CHANNEL)
#
    ## TEST 1: Routing convergence
    #s.runTime(30)
#
    #print "=== TEST 1: INITIAL ROUTING ==="
    #s.routeDMP(1)
    #s.runTime(1)
#
    ## TEST 2: Multi-hop PING and PINGREPLY
    #print "=== TEST 2: NORMAL PING ==="
    #s.ping(1, 4, "Final test ping")
    #s.runTime(10)
#
    ## TEST 3: Network partition
    #print "=== TEST 3: LINK FAILURE ==="
    #s.r.remove(2, 3)
    #s.r.remove(3, 2)
#
    #s.runTime(45)
#
    #s.routeDMP(1)
    #s.runTime(1)
#
    #print "=== TEST 3: UNREACHABLE PING ==="
    #s.ping(1, 4, "Should be dropped")
    #s.runTime(10)
#
    ## TEST 4: Restore network
    #print "=== TEST 4: RESTORE LINK ==="
    #s.r.add(2, 3, -54.0)
    #s.r.add(3, 2, -54.0)
#
    #s.runTime(45)
#
    #s.routeDMP(1)
    #s.runTime(1)
#
    #print "=== TEST 4: RECOVERY PING ==="
    #s.ping(1, 4, "Recovered ping")
    #s.runTime(10)
#
    ## TEST 5: Reverse-direction ping
    #print "=== TEST 5: REVERSE PING ==="
    #s.ping(4, 1, "Reverse ping")
    #s.runTime(10)
#
    #print "=== FINAL TEST COMPLETE ==="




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
    s = TestSim()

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
