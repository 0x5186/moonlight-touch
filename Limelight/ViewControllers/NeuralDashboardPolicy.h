#ifndef NEURAL_DASHBOARD_POLICY_H
#define NEURAL_DASHBOARD_POLICY_H
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

// IPv4 values are in host byte order. Restrict the optional read-only
// diagnostic listener to a private IPv4 Wi-Fi interface and its subnet.
static inline bool NeuralDashboardPrivateIPv4(uint32_t ip) {
    return (ip & 0xff000000u) == 0x0a000000u ||
           (ip & 0xfff00000u) == 0xac100000u ||
           (ip & 0xffff0000u) == 0xc0a80000u;
}
static inline bool NeuralDashboardSamePrivateSubnet(uint32_t local, uint32_t peer, uint32_t mask) {
    return mask != 0 && NeuralDashboardPrivateIPv4(local) &&
           NeuralDashboardPrivateIPv4(peer) && (local & mask) == (peer & mask);
}
// A four-character alias is not an authentication secret. Only the exact
// private IPv4 address selected for the current Moonlight host may connect.
static inline bool NeuralDashboardAllowedPeer(uint32_t local, uint32_t peer, uint32_t mask, uint32_t host) {
    return peer == host && local != peer && NeuralDashboardSamePrivateSubnet(local,peer,mask);
}
#define NEURAL_DASHBOARD_CODE_LENGTH 4
static inline bool NeuralDashboardValidCode(const char *code) {
    if (!code || strlen(code) != NEURAL_DASHBOARD_CODE_LENGTH) return false;
    for (size_t i=0;i<NEURAL_DASHBOARD_CODE_LENGTH;i++) {
        if (!strchr("23456789abcdefghjklmnpqrstuvwxyz",code[i])) return false;
    }
    return true;
}
// Only the read-only performance experiment may bypass the software gate;
// critical state and a 15 FPS thermal/power cap always remain enforced.
static inline bool NeuralPerformanceUnpaced(bool performance, bool direct, unsigned effectiveFPS) {
    return performance && direct && effectiveFPS == 60;
}
static inline bool NeuralPerformanceSuppress(bool performance, bool running, bool direct, bool presentation, bool tracking) {
    return performance && running && direct && !presentation && !tracking;
}
typedef enum { NeuralDashboardDenied, NeuralDashboardPage, NeuralDashboardSnapshot } NeuralDashboardRoute;
// Exact, read-only GET paths. A four-character alias also accepts a missing
// final slash, so typing the short URL manually is convenient.
static inline NeuralDashboardRoute NeuralDashboardRouteForRequest(const char *method, const char *path, const char *code) {
    if (!method || !path || !NeuralDashboardValidCode(code) || strcmp(method, "GET") || path[0] != '/') return NeuralDashboardDenied;
    if (strncmp(path+1, code, NEURAL_DASHBOARD_CODE_LENGTH) != 0) return NeuralDashboardDenied;
    const char *suffix=path+1+NEURAL_DASHBOARD_CODE_LENGTH;
    if (suffix[0] == '\0' || strcmp(suffix,"/")==0) return NeuralDashboardPage;
    if (strcmp(suffix,"/snapshot")==0) return NeuralDashboardSnapshot;
    return NeuralDashboardDenied;
}
#endif
