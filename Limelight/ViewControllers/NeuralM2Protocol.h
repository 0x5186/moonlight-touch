#ifndef NEURAL_M2_PROTOCOL_H
#define NEURAL_M2_PROTOCOL_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <string.h>

// The companion is opt-in, private IPv4 only. Fixed-size binary protocol:
// server nonce (16), client nonce (16) + auth tag (32), then signed states
// (8-byte network-order sequence + 1-byte M2 state + 32-byte HMAC-SHA256).
enum { NeuralM2Port=48090, NeuralM2NonceSize=16, NeuralM2TagSize=32,
       NeuralM2AuthMessageSize=36, NeuralM2StateMessageSize=45,
       NeuralM2ClientPacketSize=48, NeuralM2StatePacketSize=41 };

static inline bool NeuralM2PrivateIPv4(uint32_t address) {
    return (address>>24)==10 || (address>>20)==0xac1 || (address>>16)==0xc0a8;
}
static inline int NeuralM2HexDigit(char ch) {
    if (ch>='0' && ch<='9') return ch-'0';
    if (ch>='a' && ch<='f') return ch-'a'+10;
    if (ch>='A' && ch<='F') return ch-'A'+10;
    return -1;
}
static inline bool NeuralM2ParseKey(const char *text,uint8_t key[16]) {
    if (!text || !key || strlen(text)!=32) return false;
    for (size_t i=0;i<16;i++) {
        int a=NeuralM2HexDigit(text[2*i]), b=NeuralM2HexDigit(text[2*i+1]);
        if (a<0 || b<0) return false;
        key[i]=(uint8_t)((a<<4)|b);
    }
    return true;
}
static inline void NeuralM2AuthMessage(const uint8_t server[16],const uint8_t client[16],
                                       uint8_t out[NeuralM2AuthMessageSize]) {
    memcpy(out,"M2C1",4);
    memcpy(out+4,server,16);
    memcpy(out+20,client,16);
}
static inline void NeuralM2StateMessage(const uint8_t server[16],const uint8_t client[16],
                                        const uint8_t state[9],uint8_t out[NeuralM2StateMessageSize]) {
    memcpy(out,"M2S1",4);
    memcpy(out+4,server,16);
    memcpy(out+20,client,16);
    memcpy(out+36,state,9);
}
static inline bool NeuralM2ParseState(const uint8_t packet[9],uint64_t previous,
                                      uint64_t *sequence,bool *pressed) {
    if (!packet || !sequence || !pressed || packet[8]>1) return false;
    uint64_t seq=0;
    for (size_t i=0;i<8;i++) seq=(seq<<8)|packet[i];
    if (seq<=previous) return false;
    *sequence=seq;
    *pressed=packet[8]==1;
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
