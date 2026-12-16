#ifndef MOONLIGHT_TOUCH_PATTERN_MATH_H
#define MOONLIGHT_TOUCH_PATTERN_MATH_H
#include <math.h>
#include <stdbool.h>
#include <stdint.h>

// Explicit, opt-in controller input experiment. No target information,
// game memory access, network inspection, or automatic fire.
typedef struct {
    int16_t lx, ly, rx, ry;
} TouchPatternAxes;

static inline double TouchPatternUnit(double x) {
    return fmax(-1.0, fmin(1.0, x));
}

static inline TouchPatternAxes TouchPatternApply(
    TouchPatternAxes manual, int rightMode, int leftMode,
    double strength, double elapsed,
    double leftStrength, double leftInterval, double leftElapsed)
{
    if ((!rightMode && !leftMode) || !isfinite(elapsed)) return manual;
    double amplitude = isfinite(strength) ? fmax(0.0, fmin(0.20, strength)) : 0.0;
    double angle = 6.283185307179586 * 2.0 * fmax(0.0, elapsed);
    double x = cos(angle), y = sin(angle);
    // Keep manual direction and strength dominant. Fade the synthetic
    // component to zero as the user approaches full stick deflection.
    double mx = manual.rx / 32767.0, my = manual.ry / 32767.0;
    double r = fmin(1.0, hypot(mx, my));
    double a = amplitude * (1.0 - r);
    if (rightMode == 2) {
        double n = fabs(x) + fabs(y);
        x /= n; y /= n;
    } else if (rightMode == 3) {
        x = y; y = 0.0;
    }
    if (rightMode >= 1 && rightMode <= 3) {
        manual.rx = (int16_t)lround(32767.0 * TouchPatternUnit(mx + a * x));
        manual.ry = (int16_t)lround(32767.0 * TouchPatternUnit(my + a * y));
    }
    if ((leftMode==1 || leftMode==2) && isfinite(leftStrength) && isfinite(leftInterval) &&
        isfinite(leftElapsed) && leftStrength > 0.0) {
        // Sustained analog deflection, with an independent duration for
        // each direction. No neutral dwell or dependency on touch events.
        // Genuine nonzero movement always takes precedence.
        if (manual.lx == 0 && manual.ly == 0) {
            double hold = fmax(0.1, fmin(3.0, leftInterval));
            double phase = fmod(fmax(0.0, leftElapsed), 2.0 * hold);
            // 1: held alternating directions; 2: smooth real-time trajectory.
            double direction = leftMode==2 ? cos(3.141592653589793 * phase / hold) : (phase < hold ? 1.0 : -1.0);
            double magnitude = fmin(1.0, leftStrength);
            manual.lx = (int16_t)lround(32767.0 * magnitude * direction);
        }
    }
    return manual;
}

// Optional fire-only right-stick adjustment, independent of movement mode.
// Positive Y points up in the controller protocol; compensation points down.
// The adjustment is a bounded stick deflection, not a weapon recoil model.
static inline TouchPatternAxes TouchFireApply(TouchPatternAxes manual,
    double recoil, double jitter, double elapsed, bool firing)
{
    if (!firing || !isfinite(elapsed)) return manual;
    recoil=isfinite(recoil)?fmax(0.0,fmin(0.30,recoil)):0.0;
    jitter=isfinite(jitter)?fmax(0.0,fmin(0.20,jitter)):0.0;
    if (recoil==0.0 && jitter==0.0) return manual;
    double x=manual.rx/32767.0, y=manual.ry/32767.0;
    double room=1.0-fmin(1.0,hypot(x,y));
    if (room<=0.0) return manual;
    // Keep larger intentional stick deflections dominant.
    double nextX=x+room*jitter*sin(6.283185307179586*8.0*fmax(0.0,elapsed));
    double nextY=y-room*recoil;
    double length=hypot(nextX,nextY);
    if (length>1.0) { nextX/=length; nextY/=length; }
    manual.rx=(int16_t)lround(32767.0*TouchPatternUnit(nextX));
    manual.ry=(int16_t)lround(32767.0*TouchPatternUnit(nextY));
    return manual;
}
#endif
