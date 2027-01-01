#include "ZLauncherRendererPolicy.h"

ZLRendererAutoChoice ZLChooseAutoRenderer(int major, int minor, int patch,
                                          bool knownVersion, bool hasRendererMod) {
    // This iOS build has neither SFPEW nor an ANGLE path for pre-1.17 games.
    if (knownVersion && major == 1 && minor < 17) {
        return ZLRendererAutoGL4ES;
    }

    if (hasRendererMod) {
        return ZLRendererAutoMobileGlues;
    }

    if (knownVersion &&
        (major > 1 || (major == 1 && (minor > 20 || (minor == 20 && patch >= 2))))) {
        return ZLRendererAutoANGLE;
    }

    return ZLRendererAutoMobileGlues;
}

bool ZLRendererSupportsMinecraftVersion(ZLRendererKind renderer, int major, int minor,
                                        int patch, bool knownVersion) {
    (void)patch;
    if (!knownVersion || renderer == ZLRendererKindOther || renderer == ZLRendererKindGL4ES) {
        return true;
    }

    // Both the bundled iOS ANGLE path and MobileGlues without SFPEW need 1.17+.
    return !(major == 1 && minor < 17);
}
