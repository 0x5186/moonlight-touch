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

// Project a Vision box onto the actual video content, which can be
// letterboxed inside the full-screen display.
static inline bool NeuralOverlayProjectInRect(NeuralOverlayRect normalized, NeuralOverlayRect content,
                                              NeuralOverlayRect *projected) {
    if (!isfinite(content.x) || !isfinite(content.y) ||
        !NeuralOverlayProject(normalized,content.width,content.height,projected)) return false;
    projected->x+=content.x;
    projected->y+=content.y;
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
// a distant object or a different class during a retained lock.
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

// Predict from two measurements of the same object.
// Short horizon, no extrapolation across cuts, gaps, or outside the image.
static inline bool NeuralVisualBoxValid(NeuralOverlayRect r) {
    return isfinite(r.x) && isfinite(r.y) && isfinite(r.width) && isfinite(r.height) &&
        r.x>=0 && r.y>=0 && r.width>0 && r.height>0 &&
        r.x+r.width<=1.000001 && r.y+r.height<=1.000001;
}
static inline bool NeuralVisualProjectBox(NeuralOverlayRect previous, NeuralOverlayRect current,
        double dt, double horizonMS, NeuralOverlayRect *future) {
    if (!future || !NeuralVisualBoxValid(previous) || !NeuralVisualBoxValid(current) ||
        !isfinite(dt) || dt<.008 || dt>.15 || !isfinite(horizonMS) || horizonMS<=0 ||
        !NeuralRectCanContinue(previous,current)) return false;
    double ratio=(current.width*current.height)/(previous.width*previous.height);
    if (ratio<.65 || ratio>1.55) return false;
    double horizon=NeuralClamp(horizonMS,0,150)/1000.0;
    double dx=((current.x+current.width/2)-(previous.x+previous.width/2))*horizon/dt;
    double dy=((current.y+current.height/2)-(previous.y+previous.height/2))*horizon/dt;
    // Keep an uncertain outline bounded; omit it rather than clipping
    // it at a screen edge (which would misrepresent its motion).
    if (hypot(dx,dy)>.12 || hypot(dx,dy)<.001) return false;
    NeuralOverlayRect estimate={current.x+dx,current.y+dy,current.width,current.height};
    if (!NeuralVisualBoxValid(estimate)) return false;
    *future=estimate;
    return true;
}

static inline NeuralOverlayRect NeuralTrackingTarget(NeuralOverlayRect measured,
        NeuralOverlayRect forecast, bool relative) {
    return relative && NeuralVisualBoxValid(forecast) ? forecast : measured;
}

// A missed observation pauses input without ending the user's hold.
// Retain the identity/last box for a limited grace period, then allow an
// explicit continued hold to wait for a new detection. Clock is monotonic.
// The slider is the far-field horizon. Interpolate through the centers
// of the medium and near width bands without resetting forecast history.
static inline double NeuralRelativeHorizon(double width,double ms) {
    if (!isfinite(width) || !isfinite(ms) || ms<=0) return 0;
    double scale=1;
    if (width>=.40) scale=.10;
    else if (width>.325) scale=.30-.20*(width-.325)/.075;
    else if (width>.175) scale=.70-.40*(width-.175)/.15;
    else if (width>.10) scale=1-.30*(width-.10)/.075;
    return ms*scale;
}

typedef struct {
    double frame, rawX, rawY, x, y, vx, vy;
} NeuralOneEuro;

static inline double NeuralEuroAlpha(double dt,double hz) {
    double r=6.283185307179586*dt*hz;
    return r/(1+r);
}

// Filter the camera target only. Positions are fractions of the image,
// velocity is in image lengths per second. No future samples are needed.
static inline NeuralOverlayRect NeuralFilterTarget(NeuralOneEuro *state,
        NeuralOverlayRect target,double frame,bool reset) {
    double x=target.x+target.width*.5, y=target.y+target.height*.5;
    double dt=frame-state->frame;
    if (reset || !state->frame || !(dt>0 && dt<=.15)) {
        *state=(NeuralOneEuro){.frame=frame,.rawX=x,.rawY=y,.x=x,.y=y};
        return target;
    }
    double a=NeuralEuroAlpha(dt,4);
    state->vx+=a*((x-state->rawX)/dt-state->vx);
    state->vy+=a*((y-state->rawY)/dt-state->vy);
    state->frame=frame;
    state->rawX=x;
    state->rawY=y;
    double cutoff=5+35*hypot(state->vx,state->vy);
    double weight=NeuralEuroAlpha(dt,cutoff);
    state->x+=weight*(x-state->x);
    state->y+=weight*(y-state->y);
    target.x=state->x-target.width*.5;
    target.y=state->y-target.height*.5;
    return target;
}

// Relative camera only. Never replay a previous relative command.
typedef struct {
    double dx, dy, pendingFrame;
    NeuralOverlayRect pending;
} NeuralAntiShake;

typedef enum { NeuralPredict, NeuralMeasureOnly, NeuralSkipMotion } NeuralMotionDecision;

static inline NeuralMotionDecision NeuralCheckMotion(NeuralAntiShake *state,
        NeuralOverlayRect stable, NeuralOverlayRect current, double frame) {
    double dx=current.x-stable.x+(current.width-stable.width)*.5;
    double dy=current.y-stable.y+(current.height-stable.height)*.5;
    double distance=hypot(dx,dy);
    bool large=fmax(fmax(stable.width,stable.height),fmax(current.width,current.height))>=.30;
    double limit=large ? .055 : .10;
    bool pending=state->pendingFrame>0 && frame>state->pendingFrame &&
                 frame-state->pendingFrame<=.10;
    if (distance>limit) {
        // Confirm a new center or a fast move continuing in the same direction.
        double px=state->pending.x-stable.x+(state->pending.width-stable.width)*.5;
        double py=state->pending.y-stable.y+(state->pending.height-stable.height)*.5;
        double step=hypot(px,py);
        bool continuing=pending && dx*px+dy*py>.95*distance*step &&
                        distance>=step && distance<=2.25*step;
        if (!pending || (!continuing && NeuralRectCenterDistanceSquared(state->pending,current)>.035*.035)) {
            state->pending=current;
            state->pendingFrame=frame;
            return NeuralSkipMotion;
        }
    }
    bool reversal=large && dx*state->dx+dy*state->dy<0;
    *state=(NeuralAntiShake){.dx=dx,.dy=dy};
    return pending || reversal ? NeuralMeasureOnly : NeuralPredict;
}

typedef struct {
    bool hasLock, confirmed;
    double lastSeen;
} NeuralTrackContinuity;

static inline bool NeuralTrackingFrameFresh(double now,double frame) {
    return isfinite(now) && isfinite(frame) && frame>0 && now>=frame && now-frame<=.35;
}
static inline void NeuralTrackingConfirm(NeuralTrackContinuity *state,double frame) {
    if (!state || !isfinite(frame) || frame<=0) return;
    state->hasLock=true;
    state->confirmed=true;
    state->lastSeen=frame;
}
static inline void NeuralTrackingMiss(NeuralTrackContinuity *state,double now,double grace) {
    if (!state) return;
    state->confirmed=false;
    if (!state->hasLock || !isfinite(now) || !isfinite(grace) || now<state->lastSeen ||
        now-state->lastSeen>grace) *state=(NeuralTrackContinuity){0};
}
// Display smoothing only: never send pointer motion from an estimated box.
static inline NeuralOverlayRect NeuralRectBlend(NeuralOverlayRect previous,NeuralOverlayRect current,double weight) {
    if (previous.width<=0 || previous.height<=0) return current;
    weight=NeuralClamp(isfinite(weight)?weight:.65,0,1);
    return (NeuralOverlayRect){
        previous.x+(current.x-previous.x)*weight,
        previous.y+(current.y-previous.y)*weight,
        previous.width+(current.width-previous.width)*weight,
        previous.height+(current.height-previous.height)*weight};
}

// The direct decoder is only considered stalled during continuous input.
// A paused display link, a menu, or an idle host is not a decoder failure.
static inline bool NeuralVideoSubmissionGap(double now,double lastSubmit) {
    return lastSubmit<=0 || now<lastSubmit || now-lastSubmit>.5;
}
static inline bool NeuralVideoOutputTimedOut(double now,double lastSubmit,double lastOutputOrStart) {
    return isfinite(now) && isfinite(lastSubmit) && isfinite(lastOutputOrStart) &&
        lastSubmit>0 && lastOutputOrStart>0 && now>=lastSubmit &&
        now-lastSubmit<=.5 && now-lastOutputOrStart>1.5;
}

// Keep the explicitly selected source for a follow session. Return zero
// instead of silently starting a different source after the direct path fails.
static inline unsigned int NeuralFollowTargetFPS(bool directRequested,bool directAvailable,bool runningReplayKit) {
    if (directRequested && (!directAvailable || runningReplayKit)) return 0;
    return directAvailable && !runningReplayKit ? 60 : 30;
}

// Accumulate fractional mouse counts, without catching up after a stall.
static inline int NeuralRecoilStep(double *residual,double rate,double dt) {
    if (!isfinite(rate) || !isfinite(dt) || dt<=0 || dt>.1 || !rate) {
        *residual=0;
        return 0;
    }
    double amount=*residual+NeuralClamp(rate,-600,600)*fmin(dt,1.0/30);
    int counts=(int)trunc(amount);
    *residual=amount-counts;
    return counts;
}

static inline NeuralOverlayRect NeuralCircleBounds(double width,double height,double percent) {
    if (!isfinite(width) || !isfinite(height) || width<=0 || height<=0)
        return (NeuralOverlayRect){0};
    double diameter=fmin(width,height)*NeuralClamp(isfinite(percent)?percent:60,10,100)/100;
    double w=diameter/width, h=diameter/height;
    return (NeuralOverlayRect){(1-w)*.5,(1-h)*.5,w,h};
}

static inline bool NeuralCircleContainsCenter(NeuralOverlayRect circle,NeuralOverlayRect box) {
    if (!(circle.width>0 && circle.height>0)) return false;
    double dx=(2*(box.x-circle.x)+box.width-circle.width)/circle.width;
    double dy=(2*(box.y-circle.y)+box.height-circle.height)/circle.height;
    return dx*dx+dy*dy<=1.0000001;
}

enum { NeuralRelativeMaxStepLimit = 160 };

// Pointer-lock demo applications consume small relative motion counts, not
// desktop absolute positions. Input error is normalized to half the video
// dimensions, and each axis is bounded independently. State belongs to a hold.
typedef struct {
    double filteredX, filteredY, residualX, residualY;
} NeuralRelativeMotion;
typedef struct { int x,y; } NeuralRelativeDelta;

static inline int NeuralRelativeAxis(double error, int maxStep, double gain, double retention,
                                     double travelLimit, double *filtered, double *residual) {
    // Drop stored motion immediately near center or when direction reverses.
    if (!isfinite(error) || fabs(error)<=.02) {
        *filtered=0; *residual=0;
        return 0;
    }
    double requested=NeuralClamp(error*gain,-1,1)*maxStep;
    if (*filtered*requested<0 || *residual*requested<0) {
        *filtered=0; *residual=0;
    }
    *filtered=retention*(*filtered)+(1-retention)*requested;
    // Brake before quantization so smoothing cannot carry a large step
    // through the center. Keep fractional counts for small corrections.
    *filtered=NeuralClamp(*filtered,-travelLimit,travelLimit);
    double accumulated=*filtered+*residual;
    int delta=(int)trunc(NeuralClamp(accumulated,-maxStep,maxStep));
    *residual=NeuralClamp(accumulated-delta,-.999,.999);
    // Never carry motion beyond the current hold or beyond this axis limit.
    return delta;
}

static inline NeuralRelativeDelta NeuralRelativeMotionStepWithGain(NeuralRelativeMotion *state,
        double errorX,double errorY,double maxStep,double smoothingPercent,double gain) {
    NeuralRelativeDelta delta={0,0};
    if (!state) return delta;
    if (!isfinite(errorX) || !isfinite(errorY)) {
        *state=(NeuralRelativeMotion){0};
        return delta;
    }
    int cap=(int)NeuralClamp(isfinite(maxStep)?maxStep:16,1,NeuralRelativeMaxStepLimit);
    double retention=NeuralClamp(isfinite(smoothingPercent)?smoothingPercent:50,0,90)/100;
    gain=NeuralClamp(isfinite(gain)?gain:2.0,1.0,4.0);
    delta.x=NeuralRelativeAxis(errorX,cap,gain,retention,cap,&state->filteredX,&state->residualX);
    // Error is measured in half-screen units. Limit Y independently of X.
    double verticalLimit=fmin(cap,16*fabs(errorY));
    delta.y=NeuralRelativeAxis(errorY,cap,gain,retention,verticalLimit,
                               &state->filteredY,&state->residualY);
    return delta;
}

static inline NeuralRelativeDelta NeuralRelativeMotionStep(NeuralRelativeMotion *state,
        double errorX,double errorY,double maxStep,double smoothingPercent) {
    return NeuralRelativeMotionStepWithGain(state,errorX,errorY,maxStep,smoothingPercent,1.5);
}

// A lagging filter must never keep pulling past the measured vertical center.
static inline NeuralOverlayRect NeuralBrakeVerticalTarget(NeuralOverlayRect raw,
        NeuralOverlayRect filtered) {
    double measured=raw.y+raw.height*.5-.5;
    double offset=filtered.y+filtered.height*.5-.5;
    double band=NeuralClamp(.12*raw.height,.01,.035);
    if (fabs(measured)<=band || offset*measured<=0) offset=0;
    else if (fabs(offset)>fabs(measured)) offset=measured;
    filtered.y=.5+offset-filtered.height*.5;
    return filtered;
}

// Screen coordinates in fractions of the video, positive right/down.
// Keep a short record of the follow commands actually sent to the host.
typedef struct { double time; int x,y; } NeuralSentMove;
typedef struct {
    double frame, tick, updated, x, y, vx, vy, rateX, rateY, carryX, carryY;
    double previousVX, previousVY;
    double budgetX, budgetY;
    bool heldX, heldY;
    bool reliable;
    NeuralSentMove sent[48];
    unsigned next;
} NeuralDrive;

static inline void NeuralRecordMove(NeuralDrive *s,double now,NeuralRelativeDelta d) {
    if (d.x || d.y) s->sent[s->next++ % 48]=(NeuralSentMove){now,d.x,d.y};
}

// Require two consistent intervals per axis. The slower interval limits
// the effect of one noisy box. Drop the lead immediately on reversal.
static inline double NeuralDriveVelocity(double change, double *previous, double old,
        double dt, double smoothing, double extent) {
    double speed=change/dt;
    double prior=*previous;
    *previous=speed;
    if (speed*prior<=0) return 0;

    double magnitude=fmin(fabs(speed),fabs(prior));
    // Larger boxes have more center jitter. Fade in above the noise floor.
    double floorSpeed=.035+.12*NeuralClamp(extent,0,1);
    double confidence=NeuralClamp((magnitude-floorSpeed)/floorSpeed,0,1);
    if (!confidence) return 0;
    double estimate=copysign(fmin(magnitude,3)*confidence,speed);
    double retain=old*estimate<=0 ? 0 : pow(NeuralClamp(smoothing,0,.9),dt*60);
    return old*retain+estimate*(1-retain);
}

// Stop each axis inside the box. A wider release threshold prevents
// re-engagement on the next small change in box position or size.
static inline double NeuralBoxRate(double raw, double filtered, double extent,
        double lead, double pending, double counts, double horizon,
        double limit, double gain, bool *held, double *budget) {
    double inner=fmin(.12*extent,.035);
    double outer=fmin(.24*extent,.065);
    *held=fabs(raw)<=(*held ? outer : inner);
    *budget=0;
    if (*held || raw*filtered<=0) return 0;

    // Never spend the same distance twice while waiting for video feedback.
    double sign=raw>0 ? 1 : -1;
    double remaining=fabs(raw)*counts-fmax(0,sign*pending);
    if (remaining<=0) return 0;
    *budget=ceil(remaining);
    double error=fmin(fabs(filtered),remaining/counts);
    double advance=NeuralClamp(sign*lead,-.5*error,fmin(.25*extent,error));
    double requested=limit*NeuralClamp((error+advance)*2*gain,0,1);
    return sign*fmin(requested,remaining/horizon);
}

static inline void NeuralDriveSample(NeuralDrive *s,NeuralOverlayRect raw,NeuralOverlayRect filtered,
        double frame,double now,double ms,double cap,double gain,double smoothing,double calibration,
        double delay,bool reliable) {
    cap=NeuralClamp(isfinite(cap)?cap:16,1,160);
    gain=NeuralClamp(isfinite(gain)?gain:2,1,4);
    ms=NeuralClamp(isfinite(ms)?ms:0,0,150);
    double x=raw.x+raw.width*.5, y=1-raw.y-raw.height*.5;
    double dt=frame-s->frame;
    if (!s->frame || dt<.008 || dt>.15) *s=(NeuralDrive){0};
    double counts=calibration>0 ? calibration : 1000;
    double pendingX=0,pendingY=0,cx=0,cy=0;
    for (unsigned i=0;i<48;i++) {
        NeuralSentMove m=s->sent[i];
        if (!m.time) continue;
        double visible=m.time+delay;
        if (visible>frame && calibration>0) {
            pendingX+=m.x;
            pendingY+=m.y;
        } else if (visible>s->frame && calibration>0) {
            cx+=m.x/counts;
            cy+=m.y/counts;
        }
    }
    if (!s->reliable || !reliable || !ms) {
        s->vx=s->vy=s->previousVX=s->previousVY=0;
    } else {
        // Under-compensate to avoid self-sustaining motion at high gain.
        double scale=cap*60*2*gain*ms*.001;
        double weight=NeuralClamp(.60*calibration/fmax(1,scale),0,.8);
        s->vx=NeuralDriveVelocity(x-s->x+cx*weight,&s->previousVX,s->vx,dt,smoothing,raw.width);
        s->vy=NeuralDriveVelocity(y-s->y+cy*weight,&s->previousVY,s->vy,dt,smoothing,raw.height);
    }
    s->reliable=reliable;
    s->frame=frame; s->x=x; s->y=y; s->updated=now;
    if (!s->tick) s->tick=now;
    double limit=NeuralClamp(cap,1,160)*60;
    double seconds=NeuralClamp(ms,0,150)*.001;
    double ex=filtered.x+filtered.width*.5-.5, ey=.5-filtered.y-filtered.height*.5;
    // Bound the loop gain even when the configured speed is very high.
    double horizon=fmax(.06,delay+fmax(0,now-frame)+.04+.025*NeuralClamp(smoothing,0,.9));
    s->rateX=NeuralBoxRate(x-.5,ex,raw.width,s->vx*seconds,pendingX,counts,
                           horizon,limit,gain,&s->heldX,&s->budgetX);
    s->rateY=NeuralBoxRate(y-.5,ey,raw.height,s->vy*seconds,pendingY,counts,
                           horizon,limit,gain,&s->heldY,&s->budgetY);
    if (s->carryX*s->rateX<=0) s->carryX=0;
    if (s->carryY*s->rateY<=0) s->carryY=0;
}

static inline bool NeuralDriveTick(NeuralDrive *s,double now,NeuralRelativeDelta *out) {
    *out=(NeuralRelativeDelta){0};
    double elapsed=now-s->tick, age=now-s->updated;
    if (!s->frame || !isfinite(now) || elapsed<0 || elapsed>.05 || age>.085 || now-s->frame>.15)
        return false;
    s->tick=now;
    double dt=fmin(elapsed,1.0/60)*NeuralClamp((.085-age)/.035,0,1);
    s->carryX+=s->rateX*dt;
    s->carryY+=s->rateY*dt;
    s->carryX=NeuralClamp(s->carryX,-s->budgetX,s->budgetX);
    s->carryY=NeuralClamp(s->carryY,-s->budgetY,s->budgetY);
    out->x=(int)trunc(s->carryX); out->y=(int)trunc(s->carryY);
    s->budgetX-=fabs((double)out->x);
    s->budgetY-=fabs((double)out->y);
    s->carryX-=out->x; s->carryY-=out->y;
    return true;
}

#endif
