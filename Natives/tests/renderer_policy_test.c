#include <assert.h>
#include <stdio.h>
#include "ZLauncherRendererPolicy.h"

int main(void) {
    assert(ZLChooseAutoRenderer(1, 16, 5, true, true) == ZLRendererAutoGL4ES);
    assert(ZLChooseAutoRenderer(1, 17, 0, true, true) == ZLRendererAutoMobileGlues);
    assert(ZLChooseAutoRenderer(1, 20, 1, true, false) == ZLRendererAutoMobileGlues);
    assert(ZLChooseAutoRenderer(1, 20, 2, true, false) == ZLRendererAutoANGLE);
    assert(ZLChooseAutoRenderer(1, 20, 2, true, true) == ZLRendererAutoMobileGlues);
    assert(ZLChooseAutoRenderer(1, 16, 5, true, false) == ZLRendererAutoGL4ES);
    assert(ZLChooseAutoRenderer(0, 0, 0, false, true) == ZLRendererAutoMobileGlues);
    assert(!ZLRendererSupportsMinecraftVersion(true, 1, 16, 5, true));
    assert(ZLRendererSupportsMinecraftVersion(true, 1, 17, 0, true));
    assert(ZLRendererSupportsMinecraftVersion(true, 0, 0, 0, false));
    assert(ZLRendererSupportsMinecraftVersion(false, 1, 16, 5, true));
    puts("renderer policy tests passed");
    return 0;
}
