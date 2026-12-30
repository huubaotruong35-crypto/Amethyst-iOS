# Z Launcher for iOS: Port Plan

## Product direction

Z Launcher is an iOS/iPadOS Minecraft: Java Edition launcher based on the existing Amethyst-iOS fork in this repository. The Java/JVM launch engine, native iOS runtime bridge, rendering integration, account flow, and touch-control foundations remain the technical base. This is not a rewrite of Minecraft and not an Android app transplanted into iOS.

The target experience is high visual and functional parity with Zalith Launcher 2, adapted to iPhone and iPad conventions. The iOS interface will be implemented in the existing UIKit/Objective-C application first. Android Jetpack Compose code and Android-only libraries are not drop-in components for this Xcode project.

## Reference projects

- iOS runtime and launcher base: [AngelAuraMC/Amethyst-iOS](https://github.com/AngelAuraMC/Amethyst-iOS)
- UX and feature reference: [ZalithLauncher/ZalithLauncher2](https://github.com/ZalithLauncher/ZalithLauncher2)
- The Zalith reference project is Android-focused and GPL-3.0. This project will use it as a feature and UX reference, not copy its name, logos, proprietary policy documents, or Android-only implementation into the iOS target.
- Preserve the original Amethyst/PojavLauncher copyright notices and GPL-3.0 licensing obligations. Do not remove upstream notices.

## Target screens and features

1. **Home / game dashboard**
   - Clear selected Minecraft installation, version, loader, Java runtime, and launch action.
   - Recent installations and game status without hiding important controls on smaller iPhone screens.

2. **Installations and game versions**
   - Create, rename, duplicate, select, and remove separate game installations.
   - Download compatible vanilla versions and install supported loaders.
   - Keep each installation's mods, configs, resource packs, shader packs, and saves isolated.

3. **Content library**
   - Search and browse mods and modpacks.
   - Filter by game version, loader, category, and release channel; sort and favorite projects.
   - Show project details, supported files, dependencies, compatibility, and download progress before installation.
   - Add resource packs, shader packs, and worlds/saves as separate catalog categories.
   - Start with Modrinth and investigate CurseForge support, API requirements, rate limits, and redistribution rules before implementing it.

4. **Installed content manager**
   - List installed mods and packs for the selected game installation.
   - Enable/disable or remove items safely, with conflict and compatibility warnings where data is available.
   - Import local files and modpacks from the iOS Files picker.

5. **File manager**
   - Browse the selected game directory, inspect files, import/export, and manage folders.
   - Avoid Android storage-permission assumptions; use iOS document picker and app-container APIs.

6. **Settings and runtime**
   - Java runtime management, memory settings, renderer selection, game resolution, controls, theme, language, and logs.
   - Preserve existing iOS JIT, signing, entitlement, input, and rendering constraints.

## Implementation milestones

### Phase 1: safe rebrand and project map
- Change only the visible app identity first.
- Keep the executable name, bundle identifier, URL scheme, and game-data path stable until their dependencies and migration behavior are mapped.
- Record the native build and licensing constraints.
- No claim of a successful IPA build until a real iOS build completes.

### Phase 2: iOS UI foundation
- [x] Build the first Z Launcher navigation shell and dashboard with UIKit.
- [x] Add a native home card for the selected installation and connect its Play button to the existing Amethyst launch flow.
- [x] Add a native content-library screen with project-type tabs and search.
- [ ] Refine reusable cards, spacing, typography, colors, icons, loading states, empty states, and dark/light themes.
- [ ] Match the remaining reference screen hierarchy and interaction flow while validating iPhone and iPad layouts.

### Phase 3: content catalog and installation pipeline
- [x] Reuse the existing Modrinth v2 search client and add project-type filtering for mods, resource packs, and shaders.
- [x] Add version choices and direct file installation into the selected profile content folders, with HTTPS-only downloads and SHA-1 verification when provided.
- [ ] Add loader/game-version compatibility filtering, required dependency resolution, download progress/retry handling, and installed-content management.
- [ ] Implement CurseForge after confirming its API-key and distribution requirements.
- [ ] Expand modpack/resource/shader/save workflows to the same depth as the reference launcher.

### Phase 4: parity and device validation
- Test the complete flow on iOS: launch vanilla, create an instance, install a loader, browse/install a mod, manage resource packs, shaders, and saves, then launch the game.
- Check layout on iPhone and iPad, touch/keyboard/controller input, renderer selection, and log capture.
- Publish an IPA artifact only after the macOS build workflow and packaging are verified.

## Build-system blocker to resolve

The inherited development workflow currently uses the runner label `J316sAP`, and the release workflow uses `MacStadium`. These are not GitHub-hosted runner labels. The fork currently has no visible Actions run history. Before relying on CI, verify runner availability and then add a reproducible macOS workflow using a runner the fork can actually access. Do not assume a green check until a run has completed and produced the expected IPA artifact.

## Current status

- [x] Set the iOS app's visible display name to **Z Launcher**.
- [ ] Replace the app icon and launch branding with original Z Launcher assets.
- [ ] Audit bundle identifier, URL schemes, executable/package names, and data migration.
- [ ] Build and validate an IPA.
- [ ] Implement the redesigned iOS dashboard and navigation.
- [ ] Implement the add-on catalog and installation pipeline.
- [ ] Complete the remaining feature-parity and device test matrix.
