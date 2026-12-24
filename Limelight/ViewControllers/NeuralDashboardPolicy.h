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
// Only the read-only performance experiment may bypass the software gate;
// critical state and a 15 FPS thermal/power cap always remain enforced.
static inline bool NeuralPerformanceUnpaced(bool performance, bool direct, unsigned effectiveFPS) {
    return performance && direct && effectiveFPS == 60;
}
static inline bool NeuralPerformanceSuppress(bool performance, bool running, bool direct, bool presentation, bool tracking) {
    return performance && running && direct && !presentation && !tracking;
}
typedef enum { NeuralDashboardDenied, NeuralDashboardPage, NeuralDashboardSnapshot } NeuralDashboardRoute;
// Deliberately only accept two exact GET paths. A token is a 32-digit
// session secret, not a PC pairing PIN; there are no state-changing routes.
static inline NeuralDashboardRoute NeuralDashboardRouteForRequest(const char *method, const char *path, const char *token) {
    if (!method || !path || !token || strlen(token) != 32 || strcmp(method, "GET") || path[0] != '/') return NeuralDashboardDenied;
    if (strncmp(path+1, token, 32) != 0 || path[33] != '/') return NeuralDashboardDenied;
    if (path[34] == '\0') return NeuralDashboardPage;
    if (strcmp(path+34, "snapshot") == 0) return NeuralDashboardSnapshot;
    return NeuralDashboardDenied;
}
#endif
