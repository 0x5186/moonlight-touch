#include "../../Limelight/Input/TouchPatternMath.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    TouchPatternAxes zero={0,0,0,0};
    for (int i=0;i<600;i++) {
        double t=i/60.0;
        TouchPatternAxes a=TouchPatternApply(zero,0,true,.05,t);
        assert(a.lx==1638 || a.lx==-1638);
        assert(a.ly==0 && a.rx==0 && a.ry==0);
        TouchPatternAxes manual={100,-200,300,400};
        TouchPatternAxes b=TouchPatternApply(manual,0,true,.05,t);
        assert(b.lx==manual.lx && b.ly==manual.ly && b.rx==manual.rx && b.ry==manual.ry);
        TouchPatternAxes c=TouchPatternApply(zero,0,false,.05,t);
        assert(c.lx==0 && c.ly==0 && c.rx==0 && c.ry==0);
    }
    puts("600 time samples: neutral input, manual priority, disabled mode");
    return 0;
}
