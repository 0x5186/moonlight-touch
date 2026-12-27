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
    const uint8_t list[NeuralM2MaxTriggerKeys]={2,5,0xa0};
    const uint8_t full[NeuralM2MaxTriggerKeys]={1,2,4,5,6,0x70};
    const uint8_t empty[NeuralM2MaxTriggerKeys]={0};
    const uint8_t duplicate[NeuralM2MaxTriggerKeys]={2,2};
    const uint8_t unordered[NeuralM2MaxTriggerKeys]={5,2};
    const uint8_t gap[NeuralM2MaxTriggerKeys]={2,0,5};
    const uint8_t text[NeuralM2MaxTriggerKeys]={2,0x41};
    assert(NeuralM2ValidTriggerList(list));
    assert(NeuralM2ValidTriggerList(full));
    assert(!NeuralM2ValidTriggerList(empty));
    assert(!NeuralM2ValidTriggerList(duplicate));
    assert(!NeuralM2ValidTriggerList(unordered));
    assert(!NeuralM2ValidTriggerList(gap));
    assert(!NeuralM2ValidTriggerList(text));
    assert(!NeuralM2ValidTriggerList(NULL));
    uint8_t listAuth[NeuralM2ListAuthMessageSize];
    NeuralM2ListAuthMessage(server,client,list,listAuth);
    assert(!memcmp(listAuth,"M2L1",4) && listAuth[4]==1 && listAuth[20]==2);
    assert(!memcmp(listAuth+36,list,sizeof(list)));
    assert(NeuralM2ListClientPacketSize==16+6+32);
    // Aggregate state: either key starts the hold; releasing one while another
    // remains pressed cannot end it. Reconnection while held is not armed.
    NeuralM2Trigger multi={0};
    bool a=false,b=false;
    assert(NeuralM2TriggerUpdate(&multi,true,a||b)==NeuralM2NoChange);
    a=true;
    assert(NeuralM2TriggerUpdate(&multi,true,a||b)==NeuralM2Begin);
    b=true;
    assert(NeuralM2TriggerUpdate(&multi,true,a||b)==NeuralM2NoChange);
    a=false;
    assert(NeuralM2TriggerUpdate(&multi,true,a||b)==NeuralM2NoChange);
    b=false;
    assert(NeuralM2TriggerUpdate(&multi,true,a||b)==NeuralM2End);
    b=true;
    assert(NeuralM2TriggerUpdate(&multi,true,a||b)==NeuralM2Begin);
    assert(NeuralM2TriggerUpdate(&multi,false,false)==NeuralM2End);
    assert(NeuralM2TriggerUpdate(&multi,true,a||b)==NeuralM2NoChange);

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
    uint8_t buttons=0;
    for (unsigned value=0;value<=4;value++) {
        packet[8]=(uint8_t)value;
        assert(NeuralM2ParseButtons(packet,1,true,&sequence,&buttons)==(value<4));
        if (value<4) assert(buttons==value);
        assert(NeuralM2ParseButtons(packet,1,false,&sequence,&buttons)==(value<2));
    }
    packet[8]=3;
    assert(!NeuralM2ParseButtons(packet,2,true,&sequence,&buttons));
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
