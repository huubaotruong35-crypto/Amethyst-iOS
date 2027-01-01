#include <assert.h>
#include <stdio.h>
#include "ZLauncherRendererPolicy.h"

int main(void) {
    assert(ZLChooseAutoRenderer(1, 16, 5, true, true) == ZLRendererAutoGL4ES);
    assert(ZLChooseAutoRenderer(1, 17, 0, true, true) == ZLRendererAutoMobileGlues);
    assert(ZLChooseAutoRenderer(1, 20, 1, true, false) == ZLRendererAutoMobileGlues);
    assert(ZLChooseAutoRenderer(1, 20, 2, true, false) == ZLRendererAutoANGLE);
    assert(ZLChooseAutoRenderer(1, 20, 2, true, true) == ZLRendererAutoMobileGlues);

    assert(ZLRendererSupportsMinecraftVersion(ZLRendererKindGL4ES, 1, 16, 5, true));
    assert(!ZLRendererSupportsMinecraftVersion(ZLRendererKindANGLE, 1, 16, 5, true));
    assert(ZLRendererSupportsMinecraftVersion(ZLRendererKindANGLE, 1, 17, 0, true));
    assert(!ZLRendererSupportsMinecraftVersion(ZLRendererKindMobileGlues, 1, 16, 5, true));
    assert(ZLRendererSupportsMinecraftVersion(ZLRendererKindMobileGlues, 1, 17, 0, true));
    assert(ZLRendererSupportsMinecraftVersion(ZLRendererKindGL4ES, 26, 3, 0, true));
    assert(ZLRendererSupportsMinecraftVersion(ZLRendererKindOther, 26, 3, 0, true));
    assert(ZLRendererSupportsMinecraftVersion(ZLRendererKindMobileGlues, 0, 0, 0, false));

    puts("renderer policy tests passed");
    return 0;
}
