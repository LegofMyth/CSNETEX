#ANDES Lab - University of California, Merced
#Author: UCM ANDES Lab
#$Author: abeltran2 $
#$LastChangedDate: 2014-08-31 16:06:26 -0700 (Sun, 31 Aug 2014) $
#! /usr/bin/python
import sys
from TOSSIM import *
from CommandMsg import *

class TestSim:
    moteids=[]
    # COMMAND TYPES
    CMD_PING = 0
    CMD_NEIGHBOR_DUMP = 1
    CMD_ROUTE_DUMP=3
    # Project 3 transport test commands.
    CMD_TEST_CLIENT = 4
    CMD_TEST_SERVER = 5

    # Project 4 stream socket commands.
    CMD_STREAM_SERVER = 10
    CMD_STREAM_CLIENT = 11
    CMD_STREAM_START = 12
    CMD_STREAM_PAUSE = 13
    CMD_STREAM_FOLLOWUP = 14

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
    
    # project 3 transport test commands.
    def cmdTestServer(self, serverAddress, listenPort):
        # Start listening on the specified server node.
        payload = chr(listenPort)

        self.sendCMD(
            self.CMD_TEST_SERVER,
            serverAddress,
            payload
        )

    def cmdTestClient(self, clientAddress, serverAddress,
                      srcPort, destPort, transferBytes):

        # Encode the server address using two bytes.
        payload = chr((serverAddress >> 8) & 0xFF)
        payload += chr(serverAddress & 0xFF)

        # Add the source and destination ports.
        payload += chr(srcPort)
        payload += chr(destPort)

        # Encode the requested transfer length.
        payload += chr((transferBytes >> 8) & 0xFF)
        payload += chr(transferBytes & 0xFF)

        # Send the connection command to the client node.
        self.sendCMD(
            self.CMD_TEST_CLIENT,
            clientAddress,
            payload
        )

        # PROJECT 4: Start a stream echo server.
    def cmdStreamServer(self, serverNode, listenPort):
        payload = chr(listenPort)

        self.sendCMD(
            self.CMD_STREAM_SERVER,
            serverNode,
            payload
        )

    # PROJECT 4: Prepare an independent stream client.
    def cmdStreamClient(self, clientNode, localPort,
                        serverNode, serverPort, tag):

        # Client's local port.
        payload = chr(localPort)

        # Server's 16-bit node address.
        payload += chr((serverNode >> 8) & 0xFF)
        payload += chr(serverNode & 0xFF)

        # Server port and connection tag.
        payload += chr(serverPort)
        payload += chr(tag)

        self.sendCMD(
            self.CMD_STREAM_CLIENT,
            clientNode,
            payload
        )

    # PROJECT 4: Start a prepared client transfer.
    def cmdStreamStart(self, clientNode, localPort):
        payload = chr(localPort)

        self.sendCMD(
            self.CMD_STREAM_START,
            clientNode,
            payload
        )

    # PROJECT 4: Pause or resume an accepted server socket.
    def cmdStreamPause(self, serverNode, fd, paused):
        payload = chr(fd)
        payload += chr(paused)

        self.sendCMD(
            self.CMD_STREAM_PAUSE,
            serverNode,
            payload
        )

    # PROJECT 4: Defer closing or send a follow-up message.
    def cmdStreamFollowup(self, clientNode, localPort, action):
        payload = chr(localPort)
        payload += chr(action)

        self.sendCMD(
            self.CMD_STREAM_FOLLOWUP,
            clientNode,
            payload
        )

    def addChannel(self, channelName, out=sys.stdout):
        print 'Adding Channel', channelName;
        self.t.addChannel(channelName, out);

def main():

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

    
    
    s = TestSim()

    # FINAL PROJECT 2 REGRESSION TEST
    s.loadTopo("phase3_line.topo")
    s.loadNoise("no_noise.txt")
    s.bootAll()

    s.addChannel(s.ROUTING_CHANNEL)
    s.addChannel(s.FLOODING_CHANNEL)

    # TEST 1: Routing convergence
    s.runTime(30)

    print "=== TEST 1: INITIAL ROUTING ==="
    s.routeDMP(1)
    s.runTime(1)

    # TEST 2: Multi-hop PING and PINGREPLY
    print "=== TEST 2: NORMAL PING ==="
    s.ping(1, 4, "Final test ping")
    s.runTime(10)

    # TEST 3: Network partition
    print "=== TEST 3: LINK FAILURE ==="
    s.r.remove(2, 3)
    s.r.remove(3, 2)

    s.runTime(45)

    s.routeDMP(1)
    s.runTime(1)

    print "=== TEST 3: UNREACHABLE PING ==="
    s.ping(1, 4, "Should be dropped")
    s.runTime(10)

    # TEST 4: Restore network
    print "=== TEST 4: RESTORE LINK ==="
    s.r.add(2, 3, -54.0)
    s.r.add(3, 2, -54.0)

    s.runTime(45)

    s.routeDMP(1)
    s.runTime(1)

    print "=== TEST 4: RECOVERY PING ==="
    s.ping(1, 4, "Recovered ping")
    s.runTime(10)

    # TEST 5: Reverse-direction ping
    print "=== TEST 5: REVERSE PING ==="
    s.ping(4, 1, "Reverse ping")
    s.runTime(10)

    print "=== FINAL TEST COMPLETE ==="



if __name__ == '__main__':

    main()
