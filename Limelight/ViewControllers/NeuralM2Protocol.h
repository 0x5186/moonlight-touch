#ifndef NEURAL_M2_PROTOCOL_H
#define NEURAL_M2_PROTOCOL_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <string.h>

// The companion is opt-in, private IPv4 only. Fixed-size binary protocol:
// P: committed ephemeral P-256 pairing; S: legacy M2 state; K: selected shortcut.
// K uses nonce + one virtual-key byte + tag; key is included in M2K1 authentication.
// L: multiple selected shortcuts, authenticated fixed-size key list; host sends only OR state.
// R: six follow slots plus one independent modifier. State bits 0/1 = follow/modifier.
// No text keys or keyboard event streams are supported.
// State connection: server nonce (16), client nonce (16) + auth tag (32), then signed states
// (8-byte network-order sequence + 1-byte M2 state + 32-byte HMAC-SHA256).
enum { NeuralM2Port=48090, NeuralM2NonceSize=16, NeuralM2TagSize=32,
       NeuralM2AuthMessageSize=36, NeuralM2StateMessageSize=45,
       NeuralM2ClientPacketSize=48, NeuralM2StatePacketSize=41,
       NeuralM2PairRevealSize=81, NeuralM2PairKeySize=32,
       NeuralM2KeyAuthMessageSize=37, NeuralM2KeyClientPacketSize=49,
       NeuralM2MaxTriggerKeys=6, NeuralM2ListAuthMessageSize=42, NeuralM2ListClientPacketSize=54 };

static inline bool NeuralM2PrivateIPv4(uint32_t address) {
    return (address>>24)==10 || (address>>20)==0xac1 || (address>>16)==0xc0a8;
}
// The displayed SAS is not a key: both endpoints independently derive it
// from the ephemeral key agreement and the committed transcript.
static inline unsigned NeuralM2PIN(const uint8_t tag[32]) {
    uint32_t value=((uint32_t)tag[0]<<24)|((uint32_t)tag[1]<<16)|((uint32_t)tag[2]<<8)|tag[3];
    return value%10000;
}
static inline bool NeuralM2ValidPIN(const char *text) {
    if (!text || strlen(text)!=4) return false;
    for (size_t i=0;i<4;i++) if (text[i]<'0' || text[i]>'9') return false;
    return true;
}
static inline void NeuralM2AuthMessage(const uint8_t server[16],const uint8_t client[16],
                                       uint8_t out[NeuralM2AuthMessageSize]) {
    memcpy(out,"M2C1",4);
    memcpy(out+4,server,16);
    memcpy(out+20,client,16);
}
// Allow only mouse buttons, function keys, and left/right modifiers.
/// 0x03 is VK_CANCEL, not the middle mouse button.
static inline bool NeuralM2ValidTriggerKey(unsigned key) {
    return key==1 || key==2 || key==4 || key==5 || key==6 ||
           (key>=0x70 && key<=0x7b) || (key>=0xa0 && key<=0xa5);
}
static inline void NeuralM2KeyAuthMessage(const uint8_t server[16],const uint8_t client[16],
                                          uint8_t key,uint8_t out[NeuralM2KeyAuthMessageSize]) {
    memcpy(out,"M2K1",4);
    memcpy(out+4,server,16);
    memcpy(out+20,client,16);
    out[36]=key;
}
// Canonical list: strictly ascending allowed keys, at least one, zero padding.
static inline bool NeuralM2ValidTriggerList(const uint8_t keys[NeuralM2MaxTriggerKeys]) {
    if (!keys || !keys[0]) return false;
    bool ended=false;
    unsigned previous=0;
    for (size_t i=0;i<NeuralM2MaxTriggerKeys;i++) {
        unsigned key=keys[i];
        if (!key) { ended=true; continue; }
        if (ended || key<=previous || !NeuralM2ValidTriggerKey(key)) return false;
        previous=key;
    }
    return true;
}
static inline void NeuralM2ListAuthMessage(const uint8_t server[16],const uint8_t client[16],
                                           const uint8_t keys[NeuralM2MaxTriggerKeys],
                                           uint8_t out[NeuralM2ListAuthMessageSize]) {
    memcpy(out,"M2L1",4);
    memcpy(out+4,server,16);
    memcpy(out+20,client,16);
    memcpy(out+36,keys,NeuralM2MaxTriggerKeys);
}
static inline void NeuralM2StateMessage(const uint8_t server[16],const uint8_t client[16],
                                        const uint8_t state[9],uint8_t out[NeuralM2StateMessageSize]) {
    memcpy(out,"M2S1",4);
    memcpy(out+4,server,16);
    memcpy(out+20,client,16);
    memcpy(out+36,state,9);
}
static inline bool NeuralM2ParseButtons(const uint8_t packet[9],uint64_t previous,
        bool dual,uint64_t *sequence,uint8_t *buttons) {
    if (!packet || !sequence || !buttons || packet[8]>(dual?3:1)) return false;
    uint64_t seq=0;
    for (size_t i=0;i<8;i++) seq=(seq<<8)|packet[i];
    if (seq<=previous) return false;
    *sequence=seq;
    *buttons=packet[8];
    return true;
}
static inline bool NeuralM2ParseState(const uint8_t packet[9],uint64_t previous,
                                      uint64_t *sequence,bool *pressed) {
    uint8_t flags;
    if (!pressed || !NeuralM2ParseButtons(packet,previous,false,sequence,&flags)) return false;
    *pressed=flags==1;
    return true;
}
static inline bool NeuralM2TagEqual(const uint8_t *a,const uint8_t *b,size_t length) {
    uint8_t difference=0;
    for (size_t i=0;i<length;i++) difference|=a[i]^b[i];
    return difference==0;
}
// A new authenticated connection must first report UP. A pressed snapshot
// at connection time must never start tracking. Disconnect always ends it.
typedef struct { bool ready, held; } NeuralM2Trigger;
typedef enum { NeuralM2NoChange, NeuralM2Begin, NeuralM2End } NeuralM2Action;
static inline NeuralM2Action NeuralM2TriggerUpdate(NeuralM2Trigger *trigger,bool connected,bool pressed) {
    if (!trigger) return NeuralM2NoChange;
    if (!connected) {
        bool wasHeld=trigger->held;
        *trigger=(NeuralM2Trigger){0};
        return wasHeld?NeuralM2End:NeuralM2NoChange;
    }
    if (!pressed) {
        bool wasHeld=trigger->held;
        trigger->ready=true;
        trigger->held=false;
        return wasHeld?NeuralM2End:NeuralM2NoChange;
    }
    if (trigger->ready) {
        trigger->ready=false;
        trigger->held=true;
        return NeuralM2Begin;
    }
    return NeuralM2NoChange;
}
#endif
