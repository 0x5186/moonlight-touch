#include "../Limelight/ViewControllers/NeuralM2Protocol.h"
#include <assert.h>

int main(void) {
    assert(NeuralM2PrivateIPv4(0x0a000002));
    assert(NeuralM2PrivateIPv4(0xac100001));
    assert(NeuralM2PrivateIPv4(0xac1fffff));
    assert(NeuralM2PrivateIPv4(0xc0a80001));
    assert(!NeuralM2PrivateIPv4(0xac200001));
    assert(!NeuralM2PrivateIPv4(0x7f000001));
    assert(!NeuralM2PrivateIPv4(0x08080808));
    uint8_t tag[32]={0,0,0x27,0x11};
    assert(NeuralM2PIN(tag)==1);
    memset(tag,0xff,sizeof(tag));
    assert(NeuralM2PIN(tag)==7295);
    assert(NeuralM2ValidPIN("0001"));
    assert(!NeuralM2ValidPIN("12345"));
    assert(!NeuralM2ValidPIN("12a4"));
    uint8_t server[16]={1}, client[16]={2}, auth[NeuralM2AuthMessageSize];
    NeuralM2AuthMessage(server,client,auth);
    assert(!memcmp(auth,"M2C1",4) && auth[4]==1 && auth[20]==2);
    for (unsigned key=0;key<256;key++) {
        bool expected=key==1 || key==2 || key==4 || key==5 || key==6 ||
                      (key>=0x70 && key<=0x7b) || (key>=0xa0 && key<=0xa5);
        assert(NeuralM2ValidTriggerKey(key)==expected);
    }
    assert(!NeuralM2ValidTriggerKey(256));
    uint8_t keyauth[NeuralM2KeyAuthMessageSize], keyauth2[NeuralM2KeyAuthMessageSize];
    NeuralM2KeyAuthMessage(server,client,5,keyauth);
    NeuralM2KeyAuthMessage(server,client,6,keyauth2);
    assert(!memcmp(keyauth,"M2K1",4) && keyauth[4]==1 && keyauth[20]==2 && keyauth[36]==5);
    assert(!memcmp(keyauth,keyauth2,36) && keyauth2[36]==6);
    assert(!NeuralM2TagEqual(keyauth,keyauth2,sizeof(keyauth)));
    assert(NeuralM2KeyClientPacketSize==49);
    uint8_t packet[9]={0,0,0,0,0,0,0,1,1}, tagged[NeuralM2StateMessageSize];
    NeuralM2StateMessage(server,client,packet,tagged);
    assert(!memcmp(tagged,"M2S1",4) && !memcmp(tagged+36,packet,9));
    uint64_t sequence=0;
    bool pressed=false;
    assert(NeuralM2ParseState(packet,0,&sequence,&pressed) && sequence==1 && pressed);
    assert(!NeuralM2ParseState(packet,1,&sequence,&pressed));
    packet[7]=2; packet[8]=0;
    assert(NeuralM2ParseState(packet,1,&sequence,&pressed) && sequence==2 && !pressed);
    packet[8]=3;
    assert(!NeuralM2ParseState(packet,1,&sequence,&pressed));
    assert(NeuralM2TagEqual(server,server,sizeof(server)));
    assert(!NeuralM2TagEqual(server,client,sizeof(server)));
    NeuralM2Trigger trigger={0};
    assert(NeuralM2TriggerUpdate(&trigger,true,true)==NeuralM2NoChange);
    assert(!trigger.held);
    assert(NeuralM2TriggerUpdate(&trigger,true,false)==NeuralM2NoChange);
    assert(trigger.ready);
    assert(NeuralM2TriggerUpdate(&trigger,true,true)==NeuralM2Begin);
    assert(NeuralM2TriggerUpdate(&trigger,true,true)==NeuralM2NoChange);
    assert(NeuralM2TriggerUpdate(&trigger,true,false)==NeuralM2End);
    assert(NeuralM2TriggerUpdate(&trigger,true,true)==NeuralM2Begin);
    assert(NeuralM2TriggerUpdate(&trigger,false,false)==NeuralM2End);
    assert(!trigger.ready && !trigger.held);
    assert(NeuralM2TriggerUpdate(&trigger,true,true)==NeuralM2NoChange);
    return 0;
}
