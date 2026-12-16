#include "../../Limelight/Input/TouchPatternMath.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    TouchPatternAxes zero={0,0,0,0};
    TouchPatternAxes manual={100,-200,300,400};
    for (int i=0;i<600;i++) {
        double t=i/60.0;
        TouchPatternAxes a=TouchPatternApply(zero,0,true,.05,t,.60,.5,t);
        assert(a.lx==19660 || a.lx==-19660);
        assert(a.ly==0 && a.rx==0 && a.ry==0);
        TouchPatternAxes b=TouchPatternApply(manual,0,true,.05,t,.60,.5,t);
        assert(b.lx==manual.lx && b.ly==manual.ly && b.rx==manual.rx && b.ry==manual.ry);
        TouchPatternAxes c=TouchPatternApply(zero,0,false,.05,t,.60,.5,t);
        assert(c.lx==0 && c.ly==0 && c.rx==0 && c.ry==0);
        TouchPatternAxes d=TouchPatternApply(zero,1,false,.05,t,.60,.5,t);
        assert(d.lx==0 && d.ly==0 && hypot(d.rx,d.ry)<1640);
    }
    const double intervals[]={.1,.5,1.0,3.0};
    for (int i=0;i<4;i++) {
        double dt=intervals[i];
        assert(TouchPatternApply(zero,0,true,.05,0,.60,dt,0).lx==19660);
        assert(TouchPatternApply(zero,0,true,.05,0,.60,dt,dt*.99).lx==19660);
        assert(TouchPatternApply(zero,0,true,.05,0,.60,dt,dt*1.01).lx==-19660);
        assert(TouchPatternApply(zero,0,true,.05,0,.60,dt,dt*1.99).lx==-19660);
        assert(TouchPatternApply(zero,0,true,.05,0,.60,dt,dt*2.01).lx==19660);
    }
    assert(TouchPatternApply(zero,0,true,.05,0,1.0,.5,0).lx==32767);
    assert(TouchPatternApply(zero,0,true,0,0,.60,.5,0).lx==19660);
    assert(TouchPatternApply(zero,0,2,.05,0,.60,.5,0).lx==19660);
    assert(abs(TouchPatternApply(zero,0,2,.05,0,.60,.5,.25).lx)<=1);
    assert(TouchPatternApply(zero,0,2,.05,0,.60,.5,.5).lx==-19660);
    assert(TouchPatternApply(manual,0,2,.05,0,.60,.5,0).lx==manual.lx);
    TouchPatternAxes full={0,0,32767,0};
    TouchPatternAxes recoil=TouchFireApply(zero,.05,0,0,true);
    assert(recoil.rx==0 && recoil.ry==-1638);
    assert(TouchFireApply(zero,.05,.03,0,false).ry==0);
    assert(TouchFireApply(full,.3,.2,.03125,true).rx==32767);
    assert(TouchFireApply(zero,0,.03,.03125,true).rx==983);
    assert(TouchFireApply(zero,0,.03,.09375,true).rx==-983);
    assert(TouchFireApply(zero,0,.03,.03125,true).ry==0);
    for (int i=0;i<600;i++) {
        TouchPatternAxes v=TouchFireApply(manual,.3,.2,i/60.0,true);
        assert(v.lx==manual.lx && v.ly==manual.ly);
        assert(hypot(v.rx,v.ry)<=32768);
        TouchPatternAxes off=TouchFireApply(manual,.3,.2,i/60.0,false);
        assert(off.rx==manual.rx && off.ry==manual.ry);
    }
    puts("Movement and firing adjustment regression checks");
    return 0;
}
