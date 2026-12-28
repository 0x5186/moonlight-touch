#include "../Limelight/ViewControllers/NeuralOverlayMath.h"
#include <assert.h>

static int near(double a, double b) { return fabs(a - b) < 0.000001; }

static void testDrive(void) {
    NeuralOverlayRect middle={.45,.45,.10,.10};
    NeuralOverlayRect a=middle;
    a.x-=.01;
    NeuralDrive s={0};
    NeuralRelativeDelta d;
    NeuralOverlayRect start=a;
    start.x-=.01;
    NeuralDriveSample(&s,start,start,.98,.99,150,16,2,.5,1000,.035,true);
    NeuralDriveSample(&s,a,a,1,1.01,150,16,2,.5,1000,.035,true);
    assert(!s.vx && !s.vy);
    assert(NeuralDriveTick(&s,1.015,&d));
    NeuralDriveSample(&s,middle,middle,1.02,1.03,150,16,2,.5,1000,.035,true);
    // A real velocity must not pull the reticle out of the box.
    assert(near(s.vx,.5) && !s.rateX && !s.rateY);
    assert(NeuralDriveTick(&s,1.04,&d) && !d.x && !d.y);
    NeuralDriveSample(&s,a,a,1.04,1.05,150,16,2,.5,1000,.035,true);
    assert(!s.vx && !s.carryX);
    NeuralDriveSample(&s,start,start,1.055,1.055,150,16,2,.5,1000,.035,true);
    assert(s.vx<0 && !s.rateX);
    start.x-=.01;
    NeuralDriveSample(&s,start,start,1.07,1.07,150,16,2,.5,1000,.035,true);
    assert(s.rateX<0);
    assert(NeuralDriveTick(&s,1.08,&d) && d.x<0);
    NeuralOverlayRect up=middle;
    up.y+=.02;
    NeuralDriveSample(&s,up,up,1.08,1.09,150,16,2,.5,1000,.035,true);
    assert(!s.vy);
    up.y+=.02;
    NeuralDriveSample(&s,up,up,1.10,1.11,150,16,2,.5,1000,.035,true);
    assert(s.vy<0 && s.rateY<0);
    assert(!NeuralDriveTick(&s,1.2,&d) && !d.x && !d.y);
    s=(NeuralDrive){0};
    NeuralDriveSample(&s,middle,middle,2,2.01,150,16,2,.5,1000,.035,true);
    NeuralRecordMove(&s,2.012,(NeuralRelativeDelta){5,0});
    NeuralRecordMove(&s,2.039,(NeuralRelativeDelta){5,0});
    NeuralDriveSample(&s,middle,middle,2.03,2.04,150,16,2,.5,1000,.035,true);
    assert(!s.rateX);
    NeuralDriveSample(&s,middle,middle,2.05,2.06,150,16,2,.5,1000,.035,true);
    assert(!s.rateX);
    NeuralDriveSample(&s,middle,middle,2.075,2.085,150,16,2,.5,1000,.035,true);
    assert(near(s.vx,.16) && !s.rateX);
    NeuralDriveSample(&s,middle,middle,2.10,2.11,150,16,2,.5,1000,.035,true);
    assert(!s.rateX);
    for (int fps=30;fps<=60;fps+=30) {
        s=(NeuralDrive){0};
        for (int i=0;i<60;i++) {
            double frame=3+i/(double)fps;
            NeuralOverlayRect jitter=middle;
            jitter.x+=(i%2 ? 1 : -1)*.006;
            jitter.y-=(i%2 ? 1 : -1)*.004;
            NeuralDriveSample(&s,jitter,jitter,frame,frame,150,16,2,.5,0,0,true);
            assert(!s.rateX && !s.rateY);
        }
        s=(NeuralDrive){0};
        int total=0;
        for (int n=0;n<120;n++) {
            double t=5+n/120.;
            if (n%(120/fps)==0) {
                NeuralOverlayRect right=middle;
                right.x+=.125;
                NeuralDriveSample(&s,right,right,t,t,150,16,2,.5,0,0,true);
            }
            assert(NeuralDriveTick(&s,t+1./120,&d));
            total+=d.x;
        }
        assert(total>=479 && total<=481);
    }
}

// Delayed video feedback from a stationary target above/below the reticle.
static void testVerticalLock(int fps, int delayTicks, double ms, double cap) {
    NeuralDrive drive={0};
    NeuralOneEuro filter={0};
    double error=.16;
    int moves[360]={0};
    for (int i=0;i<360;i++) {
        double t=1+i/120.;
        if (i>=delayTicks) error-=moves[i-delayTicks]/1000.;
        if (i%(120/fps)==0) {
            NeuralOverlayRect box={.4,.45-error,.2,.1};
            NeuralOverlayRect filtered=NeuralFilterTarget(&filter,box,t,false);
            NeuralDriveSample(&drive,box,filtered,t,t,ms,cap,4,.9,1000,.035,true);
        }
        NeuralRelativeDelta move;
        assert(NeuralDriveTick(&drive,t+1./120,&move));
        NeuralRecordMove(&drive,t+1./120,move);
        moves[i]=move.y;
        assert(!move.x && move.y>=0);
        if (i>=120) assert(!move.y && fabs(error)<=.024);
    }
}

// Exercise the actual zero-anticipation path with delayed vertical feedback.
static void testFrameFeedback(int counts, int delay, int direction) {
    NeuralRelativeMotion motion={0};
    NeuralOneEuro filter={0};
    double error=.16*direction;
    int moves[180]={0};
    int last=0, reversals=0;
    for (int i=0;i<180;i++) {
        if (i>=delay) error-=moves[i-delay]/(double)counts;
        NeuralOverlayRect box={.4,.45-error,.2,.1};
        NeuralOverlayRect filtered=NeuralFilterTarget(&filter,box,1+i/60.,false);
        NeuralOverlayRect target=NeuralBrakeVerticalTarget(box,filtered);
        double y=1-2*target.y-target.height;
        moves[i]=NeuralRelativeMotionStepWithGain(&motion,0,y,70,90,4).y;
        if (moves[i]*last<0) reversals++;
        if (moves[i]) last=moves[i];
        if (i>=150) assert(!moves[i] && fabs(error)<=.013);
    }
    assert(reversals<=1);
}

int main(void) {
    for (int counts=250;counts<=1000;counts*=2)
        for (int delay=2;delay<=6;delay+=2) {
            testFrameFeedback(counts,delay,1);
            testFrameFeedback(counts,delay,-1);
        }
    for (int fps=30;fps<=60;fps+=30)
        for (int delay=4;delay<=10;delay+=3)
            for (int ms=50;ms<=150;ms+=50) {
                testVerticalLock(fps,delay,ms,70);
                testVerticalLock(fps,delay,ms,160);
            }
    testDrive();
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
    assert(d.x==40 && d.y==-16);
    d=NeuralRelativeMotionStepWithGain(&motion,1,-1,1000,0,4);
    assert(d.x==160 && d.y==-16);
    motion=(NeuralRelativeMotion){0};
    d=NeuralRelativeMotionStepWithGain(&motion,1,-1,80,0,4);
    assert(d.x==80 && d.y==-16);
    d=NeuralRelativeMotionStepWithGain(&motion,0,0,160,50,4);
    assert(d.x==0 && d.y==0);
    d=NeuralRelativeMotionStepWithGain(&motion,-1,1,160,50,4);
    assert(d.x==-80 && d.y==16);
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
    assert(d.x==8 && d.y==-1);
    motion=(NeuralRelativeMotion){0};
    d=NeuralRelativeMotionStepWithGain(&motion,.1,-.1,40,0,4);
    assert(d.x==16 && d.y==-1);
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
