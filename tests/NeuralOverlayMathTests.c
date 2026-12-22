#include "../Limelight/ViewControllers/NeuralOverlayMath.h"
#include <assert.h>

static int near(double a, double b) { return fabs(a - b) < 0.000001; }

int main(void) {
    NeuralOverlayRect r;
    assert(NeuralOverlayAspectMatches(1920, 1080, 800, 450));
    assert(!NeuralOverlayAspectMatches(1080, 1920, 800, 450));
    assert(!NeuralOverlayAspectMatches(1920, 1080, 0, 450));
    assert(!NeuralOverlayAspectMatches(NAN, 1080, 800, 450));
    assert(NeuralOverlayProject((NeuralOverlayRect){.25, .6, .5, .2}, 800, 450, &r));
    assert(near(r.x, 200) && near(r.y, 90) && near(r.width, 400) && near(r.height, 90));
    assert(NeuralOverlayProject((NeuralOverlayRect){-.1, .9, .4, .4}, 800, 450, &r));
    assert(near(r.x, 0) && near(r.y, 0) && near(r.width, 240) && near(r.height, 45));
    assert(!NeuralOverlayProject((NeuralOverlayRect){1.1, 0, .1, .1}, 800, 450, &r));
    assert(!NeuralOverlayProject((NeuralOverlayRect){NAN, 0, .1, .1}, 800, 450, &r));
    assert(!NeuralOverlayProject((NeuralOverlayRect){0, 0, 0, .1}, 800, 450, &r));
    assert(!NeuralOverlayProject((NeuralOverlayRect){0, 0, .1, .1}, 800, 450, 0));
    return 0;
}
