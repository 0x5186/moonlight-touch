#include "../Limelight/ViewControllers/NeuralOverlayMath.h"
#include <assert.h>

static int near(double a, double b) { return fabs(a - b) < 0.000001; }

int main(void) {
    NeuralRelativeDelta d=NeuralCenterDelta(.1,-.05,20,20,70);
    assert(d.x==20 && d.y==-10);
    d=NeuralCenterDelta(-.1,.05,20,20,70);
    assert(d.x==-20 && d.y==10);
    d=NeuralCenterDelta(0,0,20,20,70);
    assert(!d.x && !d.y);
    d=NeuralCenterDelta(.5,-.5,100,100,70);
    assert(d.x==70 && d.y==-70);
    d=NeuralCenterDelta(.005,0,20,20,70);
    assert(d.x==1 && !d.y);
    d=NeuralCenterDelta(NAN,1,20,20,70);
    assert(!d.x && !d.y);
    // A fast horizontal pan must not amplify a small vertical shift.
    d=NeuralCenterDelta(.1,.01,100,10,160);
    assert(d.x==100 && d.y==1);
    d=NeuralCenterDelta(.1,-.01,100,10,160);
    assert(d.x==100 && d.y==-1);
    d=NeuralCenterDelta(-.2,.004,100,10,160);
    assert(d.x==-160 && d.y==0);
    d=NeuralCenterDelta(0,0,100,10,160);
    assert(!d.x && !d.y);
    d=NeuralCenterDelta(.1,.1,NAN,NAN,160);
    assert(d.x==20 && d.y==10);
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
    NeuralOverlayRect center={.3,.3,.4,.4};
    assert(NeuralVisualBoxValid(center));
    assert(!NeuralVisualBoxValid((NeuralOverlayRect){.9,.4,.2,.1}));
    double residual=0;
    for (int hz=30;hz<=120;hz*=2) {
        int counts=0;
        for (int n=0;n<hz;n++) counts+=NeuralRecoilStep(&residual,120,1.0/hz);
        assert(counts==120);
    }
    assert(NeuralRecoilStep(&residual,-120,1.0/60)==-2);
    assert(NeuralRecoilStep(&residual,120,.2)==0);
    assert(NeuralRecoilStep(&residual,0,.02)==0);
    assert(NeuralRecoilStep(&residual,1200,1.0/60)==10);
    NeuralOverlayRect circle=NeuralCircleBounds(1920,1080,60);
    assert(near(circle.width*1920,648) && near(circle.height*1080,648));
    assert(NeuralCircleContainsCenter(circle,center));
    assert(!NeuralCircleContainsCenter(circle,(NeuralOverlayRect){.335,.205,.01,.01}));
    assert(NeuralCircleContainsCenter(circle,(NeuralOverlayRect){.495,.795,.01,.01}));
    circle=NeuralCircleBounds(1080,1920,100);
    assert(near(circle.width,1) && near(circle.height*1920,1080));
    assert(!NeuralCircleContainsCenter(circle,(NeuralOverlayRect){.1,.25,.01,.01}));
    assert(NeuralCircleContainsCenter(circle,center));
    assert(!NeuralCircleContainsCenter(NeuralCircleBounds(0,0,20),center));
    return 0;
}
