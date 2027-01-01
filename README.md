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
