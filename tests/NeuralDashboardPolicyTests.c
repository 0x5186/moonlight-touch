#include "../Limelight/ViewControllers/NeuralDashboardPolicy.h"
#include <assert.h>
#include <stdio.h>
#define IP(a,b,c,d) ((uint32_t)(a)<<24 | (uint32_t)(b)<<16 | (uint32_t)(c)<<8 | (uint32_t)(d))
int main(void) {
    const char *token="000102030405060708090a0b0c0d0e0f";
    assert(NeuralDashboardPrivateIPv4(IP(10,0,0,1)));
    assert(NeuralDashboardPrivateIPv4(IP(172,16,0,1)));
    assert(NeuralDashboardPrivateIPv4(IP(172,31,255,255)));
    assert(!NeuralDashboardPrivateIPv4(IP(172,32,1,1)));
    assert(!NeuralDashboardPrivateIPv4(IP(127,0,0,1)));
    assert(!NeuralDashboardPrivateIPv4(IP(8,8,8,8)));
    assert(NeuralDashboardSamePrivateSubnet(IP(192,168,1,20),IP(192,168,1,21),IP(255,255,255,0)));
    assert(!NeuralDashboardSamePrivateSubnet(IP(192,168,1,20),IP(192,168,2,21),IP(255,255,255,0)));
    assert(!NeuralDashboardSamePrivateSubnet(IP(192,168,1,20),IP(8,8,8,8),0));
    assert(NeuralDashboardRouteForRequest("GET","/000102030405060708090a0b0c0d0e0f/",token)==NeuralDashboardPage);
    assert(NeuralDashboardRouteForRequest("GET","/000102030405060708090a0b0c0d0e0f/snapshot",token)==NeuralDashboardSnapshot);
    assert(NeuralDashboardRouteForRequest("POST","/000102030405060708090a0b0c0d0e0f/snapshot",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/000102030405060708090a0b0c0d0e0f/start",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/000102030405060708090a0b0c0d0e0f/snapshot?x=1",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/000102030405060708090a0b0c0d0e0e/snapshot",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/000102030405060708090a0b0c0d0e0f",token)==NeuralDashboardDenied);
    assert(NeuralDashboardRouteForRequest("GET","/000102030405060708090a0b0c0d0e0f/","short")==NeuralDashboardDenied);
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
