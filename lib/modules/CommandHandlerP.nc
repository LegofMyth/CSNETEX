/**
 * @author UCM ANDES Lab
 * $Author: abeltran2 $
 * $LastChangedDate: 2014-08-31 16:06:26 -0700 (Sun, 31 Aug 2014) $
 *
 */

#include "../../includes/CommandMsg.h"
#include "../../includes/command.h"
#include "../../includes/channels.h"

module CommandHandlerP{
   provides interface CommandHandler;
   uses interface Receive;
   uses interface Pool<message_t>;
   uses interface Queue<message_t*>;
   uses interface Packet;
}

implementation{
    task void processCommand(){
        if(! call Queue.empty()){
            CommandMsg *msg;
            uint8_t commandID;
            uint8_t* buff;
            message_t *raw_msg;
            void *payload;

            // Pop message out of queue.
            raw_msg = call Queue.dequeue();
            payload = call Packet.getPayload(raw_msg, sizeof(CommandMsg));

            // Check to see if the packet is valid.
            if(!payload){
                call Pool.put(raw_msg);
                post processCommand();
                return;
            }
            // Change it to our type.
            msg = (CommandMsg*) payload;

            dbg(COMMAND_CHANNEL, "A Command has been Issued.\n");
            buff = (uint8_t*) msg->payload;
            commandID = msg->id;

            //Find out which command was called and call related command
            switch(commandID){
            // A ping will have the destination of the packet as the first
            // value and the string in the remainder of the payload
            case CMD_PING:
                dbg(COMMAND_CHANNEL, "Command Type: Ping\n");
                signal CommandHandler.ping(buff[0], &buff[1]);
                break;

            case CMD_NEIGHBOR_DUMP:
                dbg(COMMAND_CHANNEL, "Command Type: Neighbor Dump\n");
                signal CommandHandler.printNeighbors();
                break;

            case CMD_LINKSTATE_DUMP:
                dbg(COMMAND_CHANNEL, "Command Type: Link State Dump\n");
                signal CommandHandler.printLinkState();
                break;

            case CMD_ROUTETABLE_DUMP:
                dbg(COMMAND_CHANNEL, "Command Type: Route Table Dump\n");
                signal CommandHandler.printRouteTable();
                break;

            // case CMD_TEST_CLIENT:
            //     dbg(COMMAND_CHANNEL, "Command Type: Client\n");
            //     signal CommandHandler.setTestClient();
            //     break;

            // case CMD_TEST_SERVER:
            //     dbg(COMMAND_CHANNEL, "Command Type: Client\n");
            //     signal CommandHandler.setTestServer();
            //     break;

            case CMD_TEST_CLIENT:
                dbg(COMMAND_CHANNEL, "Command Type: Test Client\n");

                // Decode server address and transfer size.
                signal CommandHandler.setTestClient(
                    ((uint16_t)buff[0] << 8) | buff[1],
                    buff[2],
                    buff[3],
                    ((uint16_t)buff[4] << 8) | buff[5]
                );
                break;

            case CMD_TEST_SERVER:
                dbg(COMMAND_CHANNEL, "Command Type: Test Server\n");

                // Read the listening port.
                signal CommandHandler.setTestServer(buff[0]);
                break;

                        // Project 4: Start a stream echo server.
            case CMD_STREAM_SERVER:
                dbg(COMMAND_CHANNEL,
                    "Command Type: Stream Server\n");

                signal CommandHandler.setStreamServer(buff[0]);
                break;

            // Project 4: Prepare a stream client connection.
            case CMD_STREAM_CLIENT:
                dbg(COMMAND_CHANNEL,
                    "Command Type: Stream Client\n");

                signal CommandHandler.setStreamClient(
                    buff[0],
                    ((uint16_t)buff[1] << 8) | buff[2],
                    buff[3],
                    buff[4]
                );
                break;

            // Project 4: Begin a prepared client's transfer.
            case CMD_STREAM_START:
                dbg(COMMAND_CHANNEL,
                    "Command Type: Stream Start\n");

                signal CommandHandler.setStreamStart(buff[0]);
                break;
            
            case CMD_STREAM_PAUSE:

                signal CommandHandler.setStreamPause(
                    buff[0],
                    buff[1]
                );

                break;
            
            case CMD_STREAM_FOLLOWUP:

                signal CommandHandler.setStreamFollowup(
                    buff[0],
                    buff[1]
                );

                break;

            default:
                dbg(COMMAND_CHANNEL, "CMD_ERROR: \"%d\" does not match any known commands.\n", msg->id);
                break;
            }
            call Pool.put(raw_msg);
        }

        if(! call Queue.empty()){
            post processCommand();
        }
    }
    event message_t* Receive.receive(message_t* raw_msg, void* payload, uint8_t len){
        if (! call Pool.empty()){
            call Queue.enqueue(raw_msg);
            post processCommand();
            return call Pool.get();
        }
        return raw_msg;
    }
}
