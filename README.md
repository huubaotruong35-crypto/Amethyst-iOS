# Z Launcher

**Minecraft: Java Edition, reimagined for iPhone and iPad.**

[![Z Launcher iOS development build](https://github.com/huubaotruong35-crypto/Z-Launcher-iOS/actions/workflows/development.yml/badge.svg?branch=main)](https://github.com/huubaotruong35-crypto/Z-Launcher-iOS/actions/workflows/development.yml)

Z Launcher is an independent, iOS-first Minecraft: Java Edition launcher. It combines a native iPhone/iPad interface with Java runtime management, graphics backends, mod discovery and practical tools for managing installations and worlds.

> **Project status:** active development. Features listed below describe the current source tree. They are not a promise that every Minecraft version, mod, renderer or device combination has been tested.

---

## ✦ What is in Z Launcher

| Area | Current capabilities |
|---|---|
| **Home & profiles** | Z-branded dashboard, installation/profile selection, launch preflight, and separate per-version user data (saves, mods, configs, resource packs, shaders and options) inside each installation. Shared `versions/`, `libraries/` and `assets/` metadata avoids duplicating large downloads. |
| **Java & JIT** | Java 8, 17, 21 and 25 runtime management; JIT readiness/status guidance. JIT still depends on the device, signing method and a compatible helper. |
| **Graphics** | GL4ES, MetalANGLE and MobileGlues configuration, per-version overrides and a compatibility-based Auto policy. |
| **SDL3 / Vulkan** | Dedicated iOS SDL3 + LWJGL 3.4.3 + MoltenVK build path for newer Minecraft versions. Treat this path as experimental until its IPA passes CI and is tested on a real device. |
| **Mod library** | Modrinth discovery for mods, modpacks, resource packs and shaders; a one-tap iOS-safe FPS pack for exact Fabric/Quilt releases (Lithium, FerriteCore, ImmediatelyFast); and CurseForge mods/modpacks with version/loader filters and staged installation. The installed-content manager updates only the affected row after enable/disable/delete instead of rescanning both content folders. CurseForge requires the user's own API key, stored in iOS Keychain. |
| **Modpack imports** | Modrinth `.mrpack`, CurseForge export ZIP (official API resolution for required files; user key required), and guarded raw ZIP imports for supported game folders. Failed imports clean up their isolated destination. |
| **Mod loaders** | Fabric/Quilt installer and Forge/NeoForge installer handoff. CurseForge packs prepare Fabric/Quilt metadata in the instance and record exact Forge/NeoForge requirements; Play is blocked until the matching loader metadata exists in that isolated installation. |
| **In-game HUD** | Top-center renderer-backed FPS number/chart, optional app resident-memory readout and opacity control. Unsupported presentation paths show `FPS --` rather than fabricated numbers. |
| **Worlds & files** | World browsing, backup, restore, duplicate, rename and export; automatic snapshots are retained separately for each Minecraft version; large world imports, backups and restores show byte progress and support safe cancellation. Also includes a file manager and text editor. |
| **Multiplayer** | Server bookmarks with search and online/offline filters, Minecraft `servers.dat` import/export, portable JSON backups (share/import), connection checks and MOTD display. |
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

The one-tap iOS FPS pack is limited to approved client-side Lithium, FerriteCore and ImmediatelyFast releases matching the selected Minecraft version and Fabric/Quilt loader. Sodium is intentionally excluded until its OpenGL translation-layer compatibility is validated on the iOS renderer stack. The launcher reads the selected Minecraft version's resolved metadata and checks the expected Java/LWJGL/backend combination before launch. It deliberately avoids mixing Java classes and native libraries from unrelated LWJGL releases.

Android GPU drivers and `.so` files are not iOS renderer plug-ins. Z Launcher does not offer Android-only drivers such as Turnip, Freedreno or Panfrost as iOS options.

## Known gaps

The following areas remain incomplete or need broader device testing:

- Full independent installation roots for every Minecraft version. Z isolates each version's player data, mods and settings under `version-data/<version-id>`, while sharing the installation's `versions/`, `libraries/` and `assets/` download cache; fully separate copies of those large metadata/download folders are not created.
- Full frame-time and GPU telemetry across all renderers. The current HUD reports successful renderer frame submissions for supported paths; SDL3/Vulkan has no safe generic capture hook and therefore displays `FPS --`.
- A published, repeatable compatibility matrix covering every Minecraft release, loader, modpack, renderer and iPhone/iPad model.
- Some Forge/NeoForge and mod combinations may still need manual troubleshooting even though their installer flows are present.

CurseForge supports Minecraft mods and modpacks through the user's approved API key, stored in iOS Keychain; Z does not bundle a shared key. Modrinth remains the provider for resource packs and shaders. CurseForge modpacks can install required files and overrides into an isolated profile. Fabric/Quilt metadata is prepared by the launcher; Forge/NeoForge still require the user to run the matching built-in installer for the exact version. Play remains blocked until the required loader metadata is present in that profile.

When an import or compatibility path is unsupported, the launcher should say so rather than silently produce a broken profile.

## Build and install

**Use only artifacts from a successful GitHub Actions run.** A queued, cancelled or failed build does not produce a verified IPA/TIPA.

1. Open the [Z Launcher iOS development workflow](https://github.com/huubaotruong35-crypto/Z-Launcher-iOS/actions/workflows/development.yml).
2. Select a successful run for the branch or commit you want.
3. Confirm that build, archive verification and artifact upload steps all succeeded.
4. Download the matching artifact:
   - **Sideload IPA (full):** one runtime-complete IPA for SideStore, AltStore or another compatible signer. It bundles Java 8, 17, 21 and 25; the smaller runtime-omitting Lite package is no longer published.
   - **TrollStore TIPA (full):** one runtime-complete TIPA, only for devices and iOS versions supported by TrollStore.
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
