 z-launcher/phase-1-branding
branding# Z Launcher

**Minecraft: Java Edition, reimagined for iPhone and iPad.**

[![Z Launcher iOS development build](https://github.com/huubaotruong35-crypto/Amethyst-iOS/actions/workflows/development.yml/badge.svg?branch=z-launcher/phase-1-branding)](https://github.com/huubaotruong35-crypto/Z-Launcher-iOS/actions/workflows/development.yml)

Z Launcher is an independent, iOS-first Minecraft: Java Edition launcher. It combines a native iPhone/iPad interface with Java runtime management, graphics backends, mod discovery and practical tools for managing installations and worlds.

> **Project status:** active development. Features listed below describe the current source tree. They are not a promise that every Minecraft version, mod, renderer or device combination has been tested.

---

## ✦ What is in Z Launcher

| Area | Current capabilities |
|---|---|
| **Home & profiles** | Z-branded dashboard, installation/profile selection, launch preflight and isolated installation folders. |
| **Java & JIT** | Java 8, 17, 21 and 25 runtime management; JIT readiness/status guidance. JIT still depends on the device, signing method and a compatible helper. |
| **Graphics** | GL4ES, MetalANGLE and MobileGlues configuration, per-version overrides and a compatibility-based Auto policy. |
| **SDL3 / Vulkan** | Dedicated iOS SDL3 + LWJGL 3.4.3 + MoltenVK build path for newer Minecraft versions. Treat this path as experimental until its IPA passes CI and is tested on a real device. |
| **Mod library** | Modrinth discovery for supported mods, resource packs, shaders and modpacks, with version filters and staged installation. |
| **Modpack imports** | Modrinth `.mrpack` imports and guarded raw ZIP imports for supported game folders. Unsupported formats are rejected rather than reported as installed. |
| **Worlds & files** | World browsing, backup, restore, duplicate, rename and export, plus a file manager and text editor. |
| **Multiplayer** | Server bookmarks, import/export, connection checks and MOTD display. |
| **Touch controls** | Native layout editor, import/export, undo and safety checks for the inherited control-layout format. |
| **Diagnostics** | Log and crash-report viewer, redacted report tools and Crash Detective hints based on recent log output. |

Z Launcher also includes profile/installation snapshots and resumable download handling. Some larger workflows remain under development; see **Known gaps** below.

## Graphics and compatibility

Renderer choice is version- and mod-dependent. The Auto option is a compatibility heuristic, not a guarantee. A renderer appearing in Settings does not mean every game version or modpack will work with it.

| Backend | Intended role | Notes |
|---|---|---|
| **GL4ES 1.1.7** | Legacy OpenGL compatibility | Pinned upstream source built for iOS arm64. |
| **MetalANGLE** | OpenGL translation through Metal | Separate iOS graphics path. |
| **MobileGlues 2.0.1** | Modern OpenGL and graphics-heavy mod stacks | iOS-specific build; compatibility checks apply. |
| **SDL3 + LWJGL 3.4.3 + MoltenVK 1.4.2** | Newer SDL3/Vulkan launch path | Experimental until the matching package and on-device launch are verified. |

The launcher reads the selected Minecraft version's resolved metadata and checks the expected Java/LWJGL/backend combination before launch. It deliberately avoids mixing Java classes and native libraries from unrelated LWJGL releases.

Android GPU drivers and `.so` files are not iOS renderer plug-ins. Z Launcher does not offer Android-only drivers such as Turnip, Freedreno or Panfrost as iOS options.

## Known gaps

These areas are not represented as finished features:

- Full Forge and NeoForge installation automation.
- CurseForge API integration. It needs a supported credential flow; API keys must never be committed or embedded in the app.
- Separate `.minecraft` game directories for every Minecraft version inside one installation. Current isolation is profile/installation-level.
- A complete in-game FPS/frame-time monitoring dashboard.
- Verified gameplay coverage across every renderer, loader, modpack and iPhone model.

When an import or compatibility path is unsupported, the launcher should say so rather than silently produce a broken profile.

## Build and install

**Use only artifacts from a successful GitHub Actions run.** A queued, cancelled or failed build does not produce a verified IPA/TIPA.

1. Open the [Z Launcher iOS development workflow](https://github.com/huubaotruong35-crypto/Z-Launcher-iOS/actions/workflows/development.yml).
2. Select a successful run for the branch or commit you want.
3. Confirm that build, archive verification and artifact upload steps all succeeded.
4. Download the matching artifact:
   - **Sideload IPA:** SideStore, AltStore or another compatible signer.
   - **TrollStore TIPA:** only for devices and iOS versions supported by TrollStore.
   - **Debug/runtime bundle:** diagnostic symbols and bundled runtime files.
5. Install using a trusted tool and follow its signing/JIT requirements.

### Build environment

The development workflow currently uses:

- macOS 15 Intel runner.
- JDK 8 for the legacy build toolchain.
- iOS arm64 SDK and the repository's pinned native dependencies.
- Script/contract checks before the native app and package build.

The base app targets iOS 14.0 or later. The SDL3/MoltenVK path requires iOS 15.0 or later. Actual gameplay also depends on memory, CPU/GPU capability, Java runtime, Minecraft version, renderer, mods and JIT availability.

## Project identity and upstream work

Z Launcher is maintained as an independent project and fork. Its iOS interface, project direction and launcher-specific improvements are maintained here. The runtime foundation includes code and components from **Amethyst/PojavLauncher** and **Boardwalk**; their original authors retain credit for their work.

Z Launcher is **not** an official Amethyst, PojavLauncher, Mojang or Microsoft release. Minecraft is a trademark of Microsoft/Mojang; this project is not affiliated with or endorsed by them.

The repository retains the upstream GPL-3.0 license and the individual licenses/notices required by bundled third-party components. See [LICENSE](LICENSE) and the component list below.

---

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

=======
Z Launcher (iOS)

<div align="center">

A new way to experience Minecraft: Java Edition on iPhone and iPad.

Native iOS · Multiple Graphics Backends · Modrinth · Custom Touch Controls

</div>

Introduction

Z Launcher is an independently developed Minecraft: Java Edition launcher for iOS and iPadOS, built with a focus on performance, compatibility, customization, and a modern mobile experience.

Designed specifically for Apple’s mobile platforms, Z Launcher aims to make managing and playing Minecraft Java Edition more convenient on iPhone and iPad.

Key Features

* Java Runtime Management: Support for Java 8, 17, 21 and 25 runtime management.
* Multiple Graphics Backends: GL4ES, MetalANGLE, MobileGlues and an SDL3/Vulkan-based graphics path.
* Smart Renderer Selection: Renderer selection policies based on Minecraft versions and compatibility metadata.
* Modrinth Integration: Browse and manage supported mods, modpacks, resource packs and shaders.
* Touch Controls: Customizable on-screen layouts and touch interaction.
* World Management: Import, export, duplicate, back up and restore Minecraft worlds.
* Installation Management: Manage game installations, profiles and configuration.
* Server Management: Import, export and inspect multiplayer server information.
* Diagnostics: Log inspection, crash analysis suggestions and diagnostic reports.

Some features and graphics paths are still under development and may not work with every Minecraft version, mod loader or device.

Getting Started

Requirements

* An iPhone or iPad running iOS 14.0 or later for the base application.
* iOS 15.0 or later is required for the SDL3/MoltenVK graphics path.
* Sufficient available storage for Java runtimes, game files, mods and worlds.
* A compatible installation and signing method.

Newer devices are recommended for a smoother gameplay experience.

Installing Z Launcher

Z Launcher is currently under active development. Development builds may contain unfinished features or compatibility issues.

Development Builds

1. Open the GitHub Actions page.
2. Select a successful development workflow run.
3. Download the appropriate IPA or TIPA artifact.
4. Install it using a compatible installation method.

Only use artifacts from successful builds whose packaging and verification steps have completed.

Sideloading

Supported installation methods may include:

* SideStore
* AltStore
* TrollStore, on compatible devices and iOS versions.

JIT availability depends on the installation method, signing configuration, iOS version and device environment. Z Launcher cannot grant itself JIT permission.

Java and Graphics Compatibility

Z Launcher provides multiple Java runtime and graphics options. Compatibility depends on the Minecraft version, loader, installed mods and native libraries.

The SDL3/Vulkan path is intended for newer Minecraft versions and requires its matching native runtime. Do not mix incompatible LWJGL versions or native libraries.

Automatic renderer selection is a compatibility policy, not a guarantee that every modpack will work.

Mod and Modpack Support

Z Launcher integrates with Modrinth for supported content discovery and installation.

Supported content includes:

* Mods
* Modpacks
* Resource packs
* Shaders

Modpack imports validate archive contents and supported paths before installation.

CurseForge API integration and complete Forge/NeoForge automation are not yet available for every workflow.

Project Status

Z Launcher is actively developed.

The project is still working toward:

* Broader Minecraft version compatibility.
* More reliable renderer selection.
* Improved mod loader and modpack support.
* Better download recovery.
* Full per-version game-directory isolation.
* More extensive real-device testing.

Successful compilation does not guarantee that every feature works on every iPhone or iPad.

Upstream Acknowledgements

Z Launcher builds upon existing open-source projects and technologies, including PojavLauncher, Amethyst and Boardwalk.

We acknowledge the original developers and contributors whose work makes this project possible. Z Launcher is an independent project and is not an official Mojang or Microsoft product.

Third-Party Components and Licenses

The following projects and components are part of the project’s upstream foundations or dependencies:

* Caciocavallo - GNU GPLv2.
* jsr305 - 3-Clause BSD.
* Boardwalk - Apache 2.0.
* GL4ES - MIT.
* Mesa 3D Graphics Library - MIT.
* MetalANGLE - BSD 2.0.
* MoltenVK - Apache 2.0.
* openal-soft - LGPLv2.
* Azul Zulu JDK - GNU GPLv2 with Classpath Exception.
* LWJGL3 - BSD-3.
* LWJGLX - LWJGL2 API compatibility layer.
* DBNumberedSlider - Apache 2.0.
* fishhook - BSD-3.
* shaderc - Apache 2.0.
* NRFileManager - MPL-2.0.
* AltKit.
* UnzipKit - BSD-2.
* DyldDeNeuralyzer.

See the repository’s LICENSE and individual upstream license notices for applicable terms.

Thanks to MCHeads for Minecraft avatar assets.

⸻

<div align="center">

Z Launcher

Your next world starts here.

</div>
 main
