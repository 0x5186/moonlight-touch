#include "../Limelight/ViewControllers/NeuralCadence.h"
#include "../Limelight/ViewControllers/NeuralHybridPolicy.h"
#include "../Limelight/ViewControllers/NeuralLatestFramePolicy.h"
#include <assert.h>
#include <stdio.h>

static int simulate(unsigned int source, unsigned int target, int jitter) {
    NeuralCadence clock = {0};
    int accepted = 0;
    for (unsigned int i = 0; i < source * 10; ++i) {
        double now = 1.0 + (double)i/source + (jitter ? (i%2 ? 0.001 : -0.001) : 0);
        accepted += NeuralCadenceAccept(&clock, now, target);
    }
    return accepted;
}

int main(void) {
    assert(simulate(60, 60, 0) == 600);
    assert(simulate(60, 60, 1) >= 590);
    assert(simulate(60, 30, 0) == 300);
    assert(simulate(60, 30, 1) >= 295 && simulate(60, 30, 1) <= 305);
    assert(simulate(60, 15, 0) == 150);
    assert(simulate(55, 60, 1) >= 540);
    NeuralCadence clock = {0};
    assert(NeuralCadenceAccept(&clock, 1.0, 60));
    assert(!NeuralCadenceAccept(&clock, 1.002, 60));
    assert(NeuralCadenceAccept(&clock, 3.0, 60));
    assert(!NeuralCadenceAccept(&clock, 3.002, 60));
    assert(!NeuralCadenceAccept(&clock, 3.003, 0));
    assert(NeuralCadenceAccept(&clock, 3.004, 15));
    assert(!NeuralCadenceAccept(&clock, 3.01, 15));
    assert(NeuralHybridMayTrack(1.0,1.0,1.016));
    assert(NeuralHybridMayTrack(1.0,1.050,1.083));
    assert(!NeuralHybridMayTrack(1.0,1.083,1.101));
    assert(!NeuralHybridMayTrack(1.0,1.050,1.050));
    assert(!NeuralHybridMayTrack(1.0,.95,1.02));
    assert(!NeuralHybridMayTrack(0,0,.01));
    assert(!NeuralHybridMayTrack(1.0,1.05,NAN));
    assert(NeuralHybridAdaptiveLimit(.95,true,0)==.10);
    assert(NeuralHybridAdaptiveLimit(.95,true,1)==.15);
    assert(NeuralHybridAdaptiveLimit(.95,true,2)==.20);
    assert(NeuralHybridAdaptiveLimit(.72,true,5)==.10);
    assert(NeuralHybridAdaptiveLimit(.92,false,5)==.075);
    assert(NeuralHybridAdaptiveLimit(.55,true,5)==0);
    assert(NeuralHybridAdaptiveLimit(NAN,true,5)==0);
    assert(NeuralHybridMayTrackWithLimit(1.0,1.12,1.16,.20));
    assert(!NeuralHybridMayTrackWithLimit(1.0,1.12,1.16,.10));
    assert(!NeuralHybridMayTrackWithLimit(1.0,1.18,1.201,.20));
    assert(!NeuralHybridMayTrackWithLimit(1.0,1.01,1.13,.20));
    assert(!NeuralHybridMayTrackWithLimit(1.0,1.05,1.07,0));
    assert(!NeuralHybridMayTrackWithLimit(1.0,1.05,1.07,.21));
    assert(NeuralLatestFrameFresh(1.020,1.005,1.0));
    assert(!NeuralLatestFrameFresh(1.060,1.005,1.0));
    assert(!NeuralLatestFrameFresh(1.020,1.0,1.0));
    assert(!NeuralLatestFrameFresh(1.020,1.030,1.0));
    assert(!NeuralLatestFrameFresh(1.020,NAN,1.0));
    assert(NeuralLatestFrameShouldReplace(1.022,1.021,1.0,1.010));
    assert(!NeuralLatestFrameShouldReplace(1.022,1.010,1.0,1.021));
    assert(NeuralLatestFrameShouldReplace(1.022,1.021,1.0,0));
    puts("Neural cadence and hybrid policy tests passed");
    return 0;
}
