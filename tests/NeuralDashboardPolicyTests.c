#include "../Limelight/ViewControllers/NeuralDashboardPolicy.h"
#include <assert.h>
#include <stdio.h>
#define IP(a,b,c,d) ((uint32_t)(a)<<24 | (uint32_t)(b)<<16 | (uint32_t)(c)<<8 | (uint32_t)(d))
int main(void) {
    const char *token="r7k2";
    assert(NeuralDashboardPrivateIPv4(IP(10,0,0,1)));
    assert(NeuralDashboardPrivateIPv4(IP(172,16,0,1)));
    assert(NeuralDashboardPrivateIPv4(IP(172,31,255,255)));
    assert(!NeuralDashboardPrivateIPv4(IP(172,32,1,1)));
    assert(!NeuralDashboardPrivateIPv4(IP(127,0,0,1)));
    assert(!NeuralDashboardPrivateIPv4(IP(8,8,8,8)));
    assert(NeuralDashboardSamePrivateSubnet(IP(192,168,1,20),IP(192,168,1,21),IP(255,255,255,0)));
    assert(!NeuralDashboardSamePrivateSubnet(IP(192,168,1,20),IP(192,168,2,21),IP(255,255,255,0)));
    assert(!NeuralDashboardSamePrivateSubnet(IP(192,168,1,20),IP(8,8,8,8),0));
    uint32_t phone=IP(192,168,1,73), pc=IP(192,168,1,161), mask=IP(255,255,255,0);
    assert(NeuralDashboardAllowedPeer(phone,pc,mask,pc));
    assert(!NeuralDashboardAllowedPeer(phone,IP(192,168,1,162),mask,pc));
    assert(!NeuralDashboardAllowedPeer(phone,IP(192,168,2,161),mask,IP(192,168,2,161)));
    assert(!NeuralDashboardAllowedPeer(phone,phone,mask,phone));
    assert(!NeuralDashboardAllowedPeer(phone,pc,0,pc));
    assert(NeuralDashboardValidCode(token));
    assert(!NeuralDashboardValidCode("r7k"));
    assert(!NeuralDashboardValidCode("r7k22"));
    assert(!NeuralDashboardValidCode("r7k0"));
    assert(NeuralDashboardRouteForRequest("GET","/r7k2/",token)==NeuralDashboardPage);
    assert(NeuralDashboardRouteForRequest("GET","/r7k2",token)==NeuralDashboardPage);
    assert(NeuralDashboardRouteForRequest("GET","/r7k2/snapshot",token)==NeuralDashboardSnapshot);
    assert(NeuralDashboardRouteForRequest("POST","/r7k2/snapshot",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/r7k2/start",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/r7k2/snapshot?x=1",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/r7k3/snapshot",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/r7k22/",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/r7k/",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/r7k2/","short")==NeuralDashboardDenied);
    assert(NeuralPerformanceUnpaced(true,true,60));
    assert(!NeuralPerformanceUnpaced(true,true,15));
    assert(!NeuralPerformanceUnpaced(true,true,0));
    assert(!NeuralPerformanceUnpaced(false,true,60));
    assert(!NeuralPerformanceUnpaced(true,false,60));
    assert(NeuralPerformanceSuppress(true,true,true,false,false));
    assert(!NeuralPerformanceSuppress(true,true,true,false,true));
    assert(!NeuralPerformanceSuppress(true,false,true,false,false));
    assert(!NeuralPerformanceSuppress(true,true,false,false,false));
    assert(!NeuralPerformanceSuppress(true,true,true,true,false));
    assert(!NeuralPerformanceSuppress(false,true,true,false,false));
    puts("Neural dashboard route, LAN and performance policy tests passed");
    return 0;
}
