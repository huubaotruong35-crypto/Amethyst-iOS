#ifndef ZLAUNCHER_RENDERER_POLICY_H
#define ZLAUNCHER_RENDERER_POLICY_H

#include <stdbool.h>

typedef enum {
    ZLRendererAutoGL4ES = 0,
    ZLRendererAutoANGLE = 1,
    ZLRendererAutoMobileGlues = 2
} ZLRendererAutoChoice;

ZLRendererAutoChoice ZLChooseAutoRenderer(int major, int minor, int patch,
                                          bool knownVersion, bool hasRendererMod);
bool ZLRendererSupportsMinecraftVersion(bool isMobileGlues, int major, int minor,
                                        int patch, bool knownVersion);

#endif
