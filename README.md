# Z Launcher for iOS

[![iOS development build](https://github.com/huubaotruong35-crypto/Amethyst-iOS/actions/workflows/development.yml/badge.svg?branch=z-launcher/phase-1-branding)](https://github.com/huubaotruong35-crypto/Amethyst-iOS/actions/workflows/development.yml)

Z Launcher is an independent Minecraft: Java Edition launcher for iPhone and iPad. The Z Launcher project direction, UIKit interface, renderer integration, profile tooling and iOS-specific improvements are maintained in this repository by its owner.

The iOS runtime foundation is derived from the Amethyst/PojavLauncher and Boardwalk projects. Their original authorship notices, GPL-3.0 obligations and third-party component licenses remain applicable. Z Launcher is not an official Amethyst or PojavLauncher release.

## Project status

This is an active development fork, not a promise that every Minecraft version, mod loader or renderer works on every iPhone. Source-level features are not considered release-ready until the iOS arm64 workflow builds and verifies the IPA/TIPA archives, and device testing confirms runtime behavior.

**Use only a successful development workflow run as a build candidate.** A queued, cancelled or failed Actions run does not produce a verified release. The workflow separates ordinary sideload IPA artifacts, TrollStore TIPA artifacts and debug/runtime artifacts.

## What is implemented in the source

- Landscape-first iPhone/iPad interface with installation/profile selection, account state, JIT readiness and launch actions.
- Profile-aware installation folders, world management, server bookmarks, file tools, diagnostics and installation snapshots.
- Microsoft sign-in using the inherited iOS authentication integration and Keychain token storage, plus local/offline profiles subject to the launcher's existing account rules.
- Java runtime selection and management for Java 8, 17, 21 and 25. Actual runtime availability and JIT behavior depend on the device, iOS version, signing method and helper.
- A Modrinth content library for supported mods, resource packs, shaders and modpacks, with version filters, publisher metadata/checksum validation and staged installation.
- A customizable touch-control editor with guarded legacy Amethyst/Pojav JSON import, export, undo and layout safety checks.
- Renderer selection and per-version overrides, with MobileGlues settings, a version-aware Auto policy and preflight checks.
- Progress and cancellation for active download batches. A persistent cross-subsystem queue with automatic recovery, pause/resume and per-file retry is still future work.

## Graphics and Minecraft version compatibility

The launcher reads the installed version's resolved JSON, including inherited metadata, and checks the requested LWJGL/window backend before launching. It does not combine Java classes and native libraries from unrelated LWJGL releases.

| Graphics path | Intended use in the current source | Important limits |
|---|---|---|
| GL4ES 1.1.7 | Legacy OpenGL compatibility | Built from a pinned upstream source revision for iOS arm64. |
| MetalANGLE | OpenGL translation through Metal | Separate iOS renderer; not the Android ANGLE loader inside MobileGlues. |
| MobileGlues 2.0.1 | Modern OpenGL and graphics-heavy mod stacks | The iOS build does not bundle SFPEW; the current Auto/preflight policy requires Minecraft 1.17 or newer. |
| SDL3 + LWJGL 3.4.3 + MoltenVK 1.4.2 | Minecraft 26.3+ SDL3/Vulkan path | Source includes a dedicated iOS build/package path. Treat it as unavailable until the matching IPA passes CI and device tests. |
| Zink / Android GPU drivers | Not offered as iOS renderer choices | Android .so drivers such as Turnip, Freedreno and Panfrost are not iOS libraries. |

Minecraft 26.2 declares a separate LWJGL 3.4.1 requirement. The matching iOS runtime is not bundled by this source configuration, so preflight refuses that combination rather than mixing incompatible Java/native components. The normal older GLFW/LWJGL path remains separate from the SDL3 path.

Auto renderer choice is a compatibility heuristic, not a guarantee for every modpack. Users can select a per-version override for testing, but a renderer being visible does not mean every Minecraft version or mod is supported.

## Mod loaders and modpacks

Fabric, Quilt, OptiFine and other loader paths depend on the selected Minecraft version and the matching installer implementation. Full Forge/NeoForge installation automation is not complete. The current modpack importer intentionally refuses combinations it cannot install reliably instead of creating a profile that cannot launch.

CurseForge API integration is not enabled. It requires a supported API credential flow; private API keys must not be committed to the repository or embedded in the app.

## Touch-control format compatibility

The current iOS editor retains the legacy Amethyst/Pojav control-layout format (versions 0–8). Newer Android launcher formats with layered layouts, text widgets, joystick styles or richer event graphs are not interchangeable JSON schemas. They need a real converter with explicit unsupported-feature reporting before they can be imported safely.

## iOS-specific limitations

- Renderer libraries are native code bundled and signed with the app. They cannot be treated as freely downloadable Android-style driver plugins.
- JIT is not granted by an ordinary iOS app itself. Availability depends on signing, entitlements, iOS version and a compatible external helper or supported installation method.
- A 60 Hz iPhone display cannot show more than 60 unique display frames per second, even if a game-side FPS setting offers a higher target.
- A green CI build proves compilation and package checks, not successful gameplay on every device. Renderer, account, mod-loader, world and control behavior still needs real-device testing.
- TrollStore is available only on compatible device/iOS combinations. Do not assume every iPhone or iOS version can install a TIPA.

## Getting started

### Building from source

1. Fork or clone this repository and initialize the dependency submodules listed in the development workflow.
2. Use the supported macOS Intel build environment and JDK 8 configured by the workflow.
3. Run the development workflow from a branch or pull request.
4. Download an IPA or TIPA artifact only after the build and archive-verification steps succeed.
5. Install with a compatible sideloading method. JIT may require an external helper depending on the signing and iOS setup.

The workflow has a 45-minute job limit. It builds the iOS arm64 app, validates expected package outputs and uploads separate sideload, TrollStore and debug/runtime artifacts.

### Device requirements

The base app targets iOS 14.0 or later. The SDL3/MoltenVK 1.4.2 path requires iOS 15.0 or later. Actual gameplay compatibility also depends on available memory, CPU/GPU capability, Java version, Minecraft version, renderer and JIT availability.

### Installation notes

- **SideStore/AltStore:** use the ordinary IPA artifact and follow the signing/JIT requirements of the chosen app.
- **TrollStore:** use only the TIPA artifact on a device/iOS combination that TrollStore officially supports.
- Do not install unofficial repackaged builds or assume a TIPA will work on an unsupported iOS version.

## Project ownership and upstream acknowledgements

Z Launcher is developed and maintained as an independent fork in this repository. Amethyst/PojavLauncher and Boardwalk are technical foundations, and their upstream authors retain credit for their original code. Their work is not represented as Z Launcher-authored code.

## Third party components and their licenses
- [Caciocavallo](https://github.com/PojavLauncherTeam/caciocavallo): [GNU GPLv2 License](https://github.com/PojavLauncherTeam/caciocavallo/blob/master/LICENSE).
- [jsr305](https://code.google.com/p/jsr-305): [3-Clause BSD License](http://opensource.org/licenses/BSD-3-Clause).
- [Boardwalk](https://github.com/zhuowei/Boardwalk): [Apache 2.0 License](https://github.com/zhuowei/Boardwalk/blob/master/LICENSE) 
- [GL4ES 1.1.7](https://github.com/ptitSeb/gl4es) by @lunixbochs and @ptitSeb, pinned to upstream commit `afa2a3466a91b6e84c284e95e7586107c4cbd869` and compiled for iOS arm64: [MIT License](https://github.com/ptitSeb/gl4es/blob/master/LICENSE).
- [Mesa 3D Graphics Library](https://gitlab.freedesktop.org/mesa/mesa): [MIT License](https://docs.mesa3d.org/license.html).
- [MetalANGLE](https://github.com/khanhduytran0/metalangle) by @kakashidinho and ANGLE team: [BSD 2.0 License](https://github.com/kakashidinho/metalangle/blob/master/LICENSE).
- [MoltenVK](https://github.com/KhronosGroup/MoltenVK): [Apache 2.0 License](https://github.com/KhronosGroup/MoltenVK/blob/master/LICENSE).
- [openal-soft](https://github.com/kcat/openal-soft): [LGPLv2 License](https://github.com/kcat/openal-soft/blob/master/COPYING).
- [Azul Zulu JDK](https://www.azul.com/downloads/?package=jdk): [GNU GPLv2 License](https://openjdk.java.net/legal/gplv2+ce.html).
- [LWJGL3](https://github.com/PojavLauncherTeam/lwjgl3): [BSD-3 License](https://github.com/LWJGL/lwjgl3/blob/master/LICENSE.md).
- [LWJGLX](https://github.com/PojavLauncherTeam/lwjglx) (LWJGL2 API compatibility layer for LWJGL3): unknown license.
- [DBNumberedSlider](https://github.com/khanhduytran0/DBNumberedSlider): [Apache 2.0 License](https://github.com/immago/DBNumberedSlider/blob/master/LICENSE)
- [fishhook](https://github.com/khanhduytran0/fishhook): [BSD-3 License](https://github.com/facebook/fishhook/blob/main/LICENSE).
- [shaderc](https://github.com/khanhduytran0/shaderc) (used by Vulkan rendering mods): [Apache 2.0 License](https://github.com/google/shaderc/blob/main/LICENSE).
- [NRFileManager](https://github.com/mozilla-mobile/firefox-ios/tree/b2f89ac40835c5988a1a3eb642982544e00f0f90/ThirdParty/NRFileManager): [MPL-2.0 License](https://www.mozilla.org/en-US/MPL/2.0)
- [AltKit](https://github.com/rileytestut/AltKit)
- [UnzipKit](https://github.com/abbeycode/UnzipKit): [BSD-2 License](https://github.com/abbeycode/UnzipKit/blob/master/LICENSE).
- [DyldDeNeuralyzer](https://github.com/xpn/DyldDeNeuralyzer): bypasses Library Validation for loading external runtime
- Thanks to [MCHeads](https://mc-heads.net) for providing Minecraft avatars.
