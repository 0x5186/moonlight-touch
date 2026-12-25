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
    assert(NeuralOverlayProjectInRect((NeuralOverlayRect){.25,.6,.5,.2},(NeuralOverlayRect){100,20,800,450},&r));
    assert(near(r.x,300) && near(r.y,110) && near(r.width,400) && near(r.height,90));
    assert(!NeuralOverlayProjectInRect((NeuralOverlayRect){0,0,1,1},(NeuralOverlayRect){NAN,0,800,450},&r));
    NeuralOverlayRect roi=NeuralROIFromPercent(60,40,50,25), mapped;
    assert(near(roi.x,.2) && near(roi.y,.55) && near(roi.width,.6) && near(roi.height,.4));
    assert(NeuralROIMapRect(roi,(NeuralOverlayRect){.25,.25,.5,.5},&mapped));
    assert(near(mapped.x,.35) && near(mapped.y,.65) && near(mapped.width,.3) && near(mapped.height,.2));
    assert(NeuralROIMapRect(roi,(NeuralOverlayRect){-.1,.9,.4,.4},&mapped));
    assert(near(mapped.x,.2) && near(mapped.y,.91) && near(mapped.width,.18) && near(mapped.height,.04));
    assert(!NeuralROIMapRect(roi,(NeuralOverlayRect){1.2,0,.2,.2},&mapped));
    roi=NeuralROIFromPercent(60,60,100,0);
    assert(near(roi.x,.4) && near(roi.y,.4));
    roi=NeuralROIFromPercent(100,100,0,100);
    assert(near(roi.x,0) && near(roi.y,0) && near(roi.width,1) && near(roi.height,1));
    NeuralOverlayRect a={.2,.3,.2,.2}, b={.23,.31,.2,.2}, far={.8,.8,.2,.2};
    assert(NeuralRectIoU(a,b)>.5);
    assert(NeuralRectCanContinue(a,b));
    assert(!NeuralRectCanContinue(a,far));
    assert(!NeuralRectCanContinue(a,(NeuralOverlayRect){.2,.3,.02,.02}));
    assert(NeuralRectCenterDistanceSquared(a,a)==0);
    assert(NeuralUseMouseOutput(true,false,false));
    assert(!NeuralUseMouseOutput(false,false,true));
    assert(!NeuralUseMouseOutput(true,true,false));
    assert(NeuralUseMouseOutput(false,true,true));
    NeuralRelativeMotion motion={0};
    NeuralRelativeDelta d=NeuralRelativeMotionStep(&motion,1,-1,4,50);
    assert(d.x==2 && d.y==-2);
    for (int i=0;i<60;i++) {
        d=NeuralRelativeMotionStep(&motion,100,-100,4,50);
        assert(d.x>=0 && d.x<=4 && d.y<=0 && d.y>=-4);
    }
    d=NeuralRelativeMotionStep(&motion,0,0,4,50);
    assert(d.x==0 && d.y==0 && near(motion.filteredX,0) && near(motion.residualY,0));
    d=NeuralRelativeMotionStep(&motion,1,0,12,0);
    assert(d.x==12 && d.y==0);
    d=NeuralRelativeMotionStep(&motion,-1,0,12,50);
    assert(d.x==-6 && d.y==0);
    d=NeuralRelativeMotionStep(&motion,NAN,0,12,0);
    assert(d.x==0 && d.y==0 && near(motion.filteredX,0));
    int smallTotal=0;
    for (int i=0;i<100;i++) {
        d=NeuralRelativeMotionStep(&motion,.05,0,4,50);
        assert(d.x>=0 && d.x<=4 && d.y==0);
        smallTotal+=d.x;
    }
    assert(smallTotal>0 && smallTotal<40);
    d=NeuralRelativeMotionStep(&motion,.01,-.01,4,50);
    assert(d.x==0 && d.y==0);
    motion=(NeuralRelativeMotion){0};
    d=NeuralRelativeMotionStepWithGain(&motion,1,-1,40,0,2);
    assert(d.x==40 && d.y==-40);
    d=NeuralRelativeMotionStepWithGain(&motion,1,-1,1000,0,4);
    assert(d.x==160 && d.y==-160);
    motion=(NeuralRelativeMotion){0};
    d=NeuralRelativeMotionStepWithGain(&motion,1,-1,80,0,4);
    assert(d.x==80 && d.y==-80); // Existing saved cap keeps its meaning.
    d=NeuralRelativeMotionStepWithGain(&motion,0,0,160,50,4);
    assert(d.x==0 && d.y==0);
    d=NeuralRelativeMotionStepWithGain(&motion,-1,1,160,50,4);
    assert(d.x==-80 && d.y==80);
    assert(NeuralFollowTargetFPS(true,true,false)==60);
    assert(NeuralFollowTargetFPS(true,false,false)==0);
    assert(NeuralFollowTargetFPS(true,true,true)==0);
    assert(NeuralFollowTargetFPS(false,false,false)==30);
    assert(NeuralFollowTargetFPS(false,true,true)==30);
    assert(NeuralVideoSubmissionGap(4,2));
    assert(!NeuralVideoSubmissionGap(4,3.8));
    assert(NeuralVideoOutputTimedOut(4,3.9,2));
    assert(!NeuralVideoOutputTimedOut(4,2.4,2)); // Deliberate idle gap.
    assert(!NeuralVideoOutputTimedOut(4,3.9,3.8));
    assert(!NeuralVideoOutputTimedOut(4,0,0));
    motion=(NeuralRelativeMotion){0};
    d=NeuralRelativeMotionStepWithGain(&motion,.1,-.1,40,0,2);
    assert(d.x==8 && d.y==-8);
    motion=(NeuralRelativeMotion){0};
    d=NeuralRelativeMotionStepWithGain(&motion,.1,-.1,40,0,4);
    assert(d.x==16 && d.y==-16);
    NeuralTrackContinuity hold={0};
    assert(!hold.hasLock && !hold.confirmed);
    assert(NeuralTrackingFrameFresh(1.3,1.0));
    assert(!NeuralTrackingFrameFresh(1.4,1.0));
    assert(!NeuralTrackingFrameFresh(1.0,0));
    assert(!NeuralTrackingFrameFresh(1.0,1.1));
    NeuralTrackingConfirm(&hold,1.0);
    assert(hold.hasLock && hold.confirmed);
    NeuralTrackingMiss(&hold,1.2,.7);
    assert(hold.hasLock && !hold.confirmed && near(hold.lastSeen,1.0));
    NeuralTrackingConfirm(&hold,1.3);
    assert(hold.confirmed && near(hold.lastSeen,1.3));
    NeuralTrackingMiss(&hold,1.9,.7);
    assert(hold.hasLock && !hold.confirmed);
    NeuralTrackingMiss(&hold,2.1,.7);
    assert(!hold.hasLock && !hold.confirmed);
    NeuralTrackingConfirm(&hold,2.2);
    assert(hold.hasLock && hold.confirmed);
    NeuralOverlayRect blend=NeuralRectBlend((NeuralOverlayRect){.2,.3,.2,.1},
                                            (NeuralOverlayRect){.3,.5,.4,.3},.5);
    assert(near(blend.x,.25) && near(blend.y,.4) && near(blend.width,.3) && near(blend.height,.2));
    NeuralOverlayRect future={0};
    NeuralOverlayRect before={.30,.40,.15,.15}, after={.32,.41,.15,.15};
    assert(NeuralVisualProjectBox(before,after,.04,40,&future));
    assert(near(future.x,.34) && near(future.y,.42));
    NeuralOverlayRect target=NeuralTrackingTarget(after,future,true);
    assert(near(target.x,.34) && near(target.y,.42));
    assert(near(NeuralTrackingTarget(after,future,false).x,after.x));
    assert(near(NeuralTrackingTarget(after,(NeuralOverlayRect){0},true).x,after.x));
    assert(NeuralVisualProjectBox(after,before,.04,40,&future));
    assert(near(future.x,.28) && near(future.y,.39));
    assert(!NeuralVisualProjectBox(before,after,.04,0,&future));
    assert(!NeuralVisualProjectBox(before,after,.20,40,&future));
    assert(!NeuralVisualProjectBox(before,after,0,40,&future));
    assert(!NeuralVisualProjectBox(before,before,.04,40,&future));
    assert(!NeuralVisualProjectBox(before,(NeuralOverlayRect){.80,.40,.15,.15},.04,40,&future));
    assert(!NeuralVisualProjectBox((NeuralOverlayRect){.81,.40,.15,.15},
                                   (NeuralOverlayRect){.84,.40,.15,.15},.04,100,&future));
    assert(!NeuralVisualProjectBox(before,after,.04,NAN,&future));
    NeuralAntiShake guard={0};
    NeuralOverlayRect center={.3,.3,.4,.4}, right=center, left=center, move=center;
    right.x+=.12;
    left.x-=.12;
    move.x+=.02;
    assert(NeuralCheckMotion(&guard,center,move,1)==NeuralPredict);
    assert(NeuralCheckMotion(&guard,move,center,1.02)==NeuralMeasureOnly);
    assert(NeuralCheckMotion(&guard,center,right,1.04)==NeuralSkipMotion);
    assert(NeuralCheckMotion(&guard,center,left,1.06)==NeuralSkipMotion);
    assert(NeuralCheckMotion(&guard,center,center,1.08)==NeuralMeasureOnly);
    assert(NeuralCheckMotion(&guard,center,right,1.10)==NeuralSkipMotion);
    assert(NeuralCheckMotion(&guard,center,right,1.12)==NeuralMeasureOnly);
    assert(NeuralCheckMotion(&guard,right,center,1.14)==NeuralSkipMotion);
    assert(NeuralCheckMotion(&guard,right,center,1.26)==NeuralSkipMotion);
    assert(NeuralCheckMotion(&guard,right,left,1.28)==NeuralMeasureOnly);
    guard=(NeuralAntiShake){0};
    assert(NeuralCheckMotion(&guard,before,after,2)==NeuralPredict);
    assert(NeuralCheckMotion(&guard,after,before,2.02)==NeuralPredict);
    assert(near(NeuralRelativeHorizon(.08,50),50));
    assert(near(NeuralRelativeHorizon(.175,50),35));
    assert(near(NeuralRelativeHorizon(.325,50),15));
    assert(near(NeuralRelativeHorizon(.45,50),5));
    assert(near(NeuralRelativeHorizon(.45,40),4));
    assert(near(NeuralRelativeHorizon(.08,0),0));
    for (int fps=30;fps<=60;fps+=30) {
        NeuralOneEuro filter={0};
        double dt=1.0/fps;
        NeuralOverlayRect jitter=center;
        jitter.x+=.002;
        NeuralFilterTarget(&filter,center,1,true);
        double slow=(NeuralFilterTarget(&filter,jitter,1+dt,false).x-center.x)/.002;
        assert(slow>0 && slow<.6);
        NeuralFilterTarget(&filter,center,2,true);
        double fast=(NeuralFilterTarget(&filter,right,2+dt,false).x-center.x)/.12;
        assert(fast>slow && fast>.8);
        assert(near(NeuralFilterTarget(&filter,left,2+2*dt,true).x,left.x));
        assert(near(NeuralFilterTarget(&filter,right,3,false).x,right.x));
    }
    bool armed=false;
    assert(!NeuralPadPress(&armed,true,true)); // already held on connection
    assert(!NeuralPadPress(&armed,false,true));
    assert(!NeuralPadPress(&armed,false,false));
    assert(NeuralPadPress(&armed,false,true));
    assert(!NeuralPadPress(&armed,false,true)); // no repeat
    assert(!NeuralPadPress(&armed,false,false));
    assert(!NeuralPadPress(&armed,true,true)); // controller or binding changed
    NeuralStick neutral={0};
    NeuralStick stick=NeuralFollowStick(neutral,1,0,100,50,2);
    assert(stick.x==32767 && !stick.y);
    stick=NeuralFollowStick(stick,-1,0,75,90,2);
    assert(near(stick.x,-32767*.75) && !stick.y);
    stick=NeuralFollowStick(neutral,0,-1,100,0,2);
    assert(stick.y==32767 && !stick.x);
    stick=NeuralFollowStick(neutral,1,1,75,0,2);
    assert(stick.y<0 && stick.x>0 && near(hypot(stick.x,stick.y),32767*.75));
    stick=NeuralFollowStick(stick,.01,-.01,75,90,2);
    assert(!stick.x && !stick.y);
    stick=NeuralFollowStick(stick,NAN,1,75,90,2);
    assert(!stick.x && !stick.y);
    return 0;
}
