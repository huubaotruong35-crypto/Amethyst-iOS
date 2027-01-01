#ifndef ZLAUNCHER_RENDERER_POLICY_H
#define ZLAUNCHER_RENDERER_POLICY_H

#include <stdbool.h>

typedef enum {
    ZLRendererAutoGL4ES = 0,
    ZLRendererAutoANGLE = 1,
    ZLRendererAutoMobileGlues = 2
} ZLRendererAutoChoice;

typedef enum {
    ZLRendererKindOther = 0,
    ZLRendererKindGL4ES = 1,
    ZLRendererKindANGLE = 2,
    ZLRendererKindMobileGlues = 3
} ZLRendererKind;

ZLRendererAutoChoice ZLChooseAutoRenderer(int major, int minor, int patch,
                                          bool knownVersion, bool hasRendererMod);
bool ZLRendererSupportsMinecraftVersion(ZLRendererKind renderer, int major, int minor,
                                        int patch, bool knownVersion);

#endif
