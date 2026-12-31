#include "ZLauncherRendererPolicy.h"

ZLRendererAutoChoice ZLChooseAutoRenderer(int major, int minor, int patch,
                                          bool knownVersion, bool hasRendererMod) {
    // This iOS build does not include the SFPEW compatibility layer. MobileGlues
    // therefore cannot be selected for known Minecraft versions older than 1.17.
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

bool ZLRendererSupportsMinecraftVersion(bool isMobileGlues, int major, int minor,
                                        int patch, bool knownVersion) {
    (void)patch;
    if (!isMobileGlues || !knownVersion) return true;
    return !(major == 1 && minor < 17);
}
