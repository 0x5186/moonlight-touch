#ifndef NEURAL_OVERLAY_MATH_H
#define NEURAL_OVERLAY_MATH_H

#include <math.h>
#include <stdbool.h>

// Vision rectangles use a normalized lower-left origin. Only project a whole
// screen capture onto a full-screen overlay with the same aspect ratio.
typedef struct {
    double x, y, width, height;
} NeuralOverlayRect;

static inline bool NeuralOverlayAspectMatches(double imageWidth, double imageHeight,
                                               double viewWidth, double viewHeight) {
    if (!isfinite(imageWidth) || !isfinite(imageHeight) || !isfinite(viewWidth) || !isfinite(viewHeight) ||
        imageWidth <= 0 || imageHeight <= 0 || viewWidth <= 0 || viewHeight <= 0) return false;
    return fabs((imageWidth / imageHeight) / (viewWidth / viewHeight) - 1.0) <= 0.02;
}

static inline bool NeuralOverlayProject(NeuralOverlayRect normalized, double viewWidth, double viewHeight,
                                        NeuralOverlayRect *projected) {
    if (!projected || !isfinite(viewWidth) || !isfinite(viewHeight) || viewWidth <= 0 || viewHeight <= 0 ||
        !isfinite(normalized.x) || !isfinite(normalized.y) || !isfinite(normalized.width) ||
        !isfinite(normalized.height) || normalized.width <= 0 || normalized.height <= 0) return false;
    double left = fmax(0.0, normalized.x);
    double right = fmin(1.0, normalized.x + normalized.width);
    double bottom = fmax(0.0, normalized.y);
    double top = fmin(1.0, normalized.y + normalized.height);
    if (right <= left || top <= bottom) return false;
    *projected = (NeuralOverlayRect){left * viewWidth, (1.0 - top) * viewHeight,
                                    (right - left) * viewWidth, (top - bottom) * viewHeight};
    return true;
}

// Menu settings are percentages in UIKit's top-left coordinate system.
// Return a normalized Vision/Core Image rectangle entirely inside the frame.
static inline double NeuralClamp(double value, double lower, double upper) {
    return fmax(lower,fmin(upper,value));
}
static inline NeuralOverlayRect NeuralROIFromPercent(double width, double height, double centerX, double centerY) {
    width = NeuralClamp(isfinite(width)?width:60,10,100)/100.0;
    height = NeuralClamp(isfinite(height)?height:60,10,100)/100.0;
    centerX = NeuralClamp(isfinite(centerX)?centerX:50,0,100)/100.0;
    centerY = 1.0-NeuralClamp(isfinite(centerY)?centerY:50,0,100)/100.0;
    return (NeuralOverlayRect){NeuralClamp(centerX-width/2,0,1-width),
                              NeuralClamp(centerY-height/2,0,1-height),width,height};
}

// Convert a detection from the explicitly cropped image back to the full
// oriented screen. Clip detector boxes that extend beyond the crop.
static inline bool NeuralROIMapRect(NeuralOverlayRect roi, NeuralOverlayRect local, NeuralOverlayRect *mapped) {
    if (!mapped || !isfinite(roi.x) || !isfinite(roi.y) || !isfinite(roi.width) || !isfinite(roi.height) ||
        roi.width<=0 || roi.height<=0 || roi.x<0 || roi.y<0 || roi.x+roi.width>1.000001 ||
        roi.y+roi.height>1.000001 || !isfinite(local.x) || !isfinite(local.y) ||
        !isfinite(local.width) || !isfinite(local.height) || local.width<=0 || local.height<=0) return false;
    double left=fmax(0,local.x), right=fmin(1,local.x+local.width);
    double bottom=fmax(0,local.y), top=fmin(1,local.y+local.height);
    if (left>=right || bottom>=top) return false;
    *mapped=(NeuralOverlayRect){roi.x+left*roi.width,roi.y+bottom*roi.height,
                               (right-left)*roi.width,(top-bottom)*roi.height};
    return true;
}

// A conservative frame-to-frame match. The lock never silently selects
// a distant object or a different class. Caller stops on a missed frame.
static inline double NeuralRectCenterDistanceSquared(NeuralOverlayRect a, NeuralOverlayRect b) {
    double dx=(a.x+a.width/2)-(b.x+b.width/2), dy=(a.y+a.height/2)-(b.y+b.height/2);
    return dx*dx+dy*dy;
}
static inline double NeuralRectIoU(NeuralOverlayRect a, NeuralOverlayRect b) {
    double w=fmax(0,fmin(a.x+a.width,b.x+b.width)-fmax(a.x,b.x));
    double h=fmax(0,fmin(a.y+a.height,b.y+b.height)-fmax(a.y,b.y));
    double intersection=w*h, total=a.width*a.height+b.width*b.height-intersection;
    return total>0?intersection/total:0;
}
static inline bool NeuralRectCanContinue(NeuralOverlayRect previous, NeuralOverlayRect next) {
    if (previous.width<=0 || previous.height<=0 || next.width<=0 || next.height<=0) return false;
    double overlap=NeuralRectIoU(previous,next);
    double maxShift=NeuralClamp(0.65*hypot(previous.width,previous.height),0.015,0.12);
    double areaRatio=(next.width*next.height)/(previous.width*previous.height);
    return areaRatio>=.35 && areaRatio<=2.8 &&
        (overlap>=.10 || NeuralRectCenterDistanceSquared(previous,next)<=maxShift*maxShift);
}

#endif
