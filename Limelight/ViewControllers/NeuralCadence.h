#ifndef MOONLIGHT_NEURAL_CADENCE_H
#define MOONLIGHT_NEURAL_CADENCE_H

#include <stdbool.h>

typedef struct {
    unsigned int ceiling;
    double nextDue;
} NeuralCadence;

// Carry the sampling phase forward instead of restarting the interval after
// every frame. This prevents a slightly early frame from halving the cadence.
static inline bool NeuralCadenceAccept(NeuralCadence *clock, double now, unsigned int ceiling) {
    if (!ceiling) {
        *clock = (NeuralCadence){0};
        return false;
    }
    double period = 1.0 / ceiling;
    if (clock->ceiling != ceiling || clock->nextDue <= 0.0) {
        clock->ceiling = ceiling;
        clock->nextDue = now + period;
        return true;
    }
    if (now + 0.0015 < clock->nextDue) return false;
    clock->nextDue += period;
    // Do not catch up with a burst following a long stall.
    if (clock->nextDue <= now) clock->nextDue = now + period;
    return true;
}

#endif
