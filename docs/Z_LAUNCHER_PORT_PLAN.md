# Z Launcher for iOS: Port Plan

## Product direction

Z Launcher is an iOS/iPadOS Minecraft: Java Edition launcher based on the existing Amethyst-iOS fork in this repository. The Java/JVM launcher engine, native iOS runtime bridge, rendering integration, account flow, version manifest handling, and touch-control foundations remain the technical base.

The target experience is high visual and functional parity with Zalith Launcher 2, adapted to iPhone and iPad conventions. The iOS interface is implemented in the existing UIKit/Objective-C application. Android Jetpack Compose code and Android-only libraries are not drop-in components for this Xcode project.

## Reference projects and licensing

- iOS runtime and launcher base: [AngelAuraMC/Amethyst-iOS](https://github.com/AngelAuraMC/Amethyst-iOS)
- UX and feature reference: [ZalithLauncher/ZalithLauncher2](https://github.com/ZalithLauncher/ZalithLauncher2)
- The Zalith reference project is Android-focused and GPL-3.0. This project uses it as a feature and UX reference, not as a source of Android-only implementation or private brand assets.
- Preserve original Amethyst/PojavLauncher notices and all third-party licensing obligations.

## Current implementation status

### Home and navigation
- [x] Z Launcher UIKit home dashboard with the selected profile, Minecraft version, account state, and Play action.
- [x] Home shortcuts to installations, settings, touch controls, and the content library.
- [x] Home status for the active renderer and JIT.
- [x] Renderer selector for the renderer engines exposed by the current native build.
- [x] Java runtime manager shortcut and JIT enable/verify action.
- [ ] Replace the app icon and launch branding with original Z Launcher assets.
- [ ] Refine the remaining Zalith-inspired screens and verify compact iPhone, large iPhone, and iPad layouts.

### Java runtimes and JIT
- [x] Add downloadable iOS ARM64 Java 8, 17, 21, and 25 packages using the same package endpoints already used by the inherited Makefile.
- [x] Extract to a staging directory before switching runtimes; keep a backup for rollback.
- [x] Validate Java major version, Darwin platform, and ARM64 architecture before activating a downloaded runtime.
- [x] Harden TAR paths, symbolic-link destinations, file permissions, empty files, and PAX metadata handling.
- [x] Allow manual runtime archive import through the iOS document picker.
- [x] Use the launcher's existing Java selection mechanism so profiles can select a Java major version required by their game.
- [x] Add an explicit JIT readiness action and wait for the actual JIT state instead of treating a helper URL launch as success.
- [ ] Verify all four runtime packages on a real arm64 iPhone/iPad and test automatic Java-major selection for old and new Minecraft versions.

**Runtime integrity note:** the configured runtime package host currently does not publish a verified SHA-512/SHA-256/SHA-1 digest alongside these ZIPs. The downloader therefore uses HTTPS, HTTP response checks, ZIP/TAR validation, Java release metadata validation, and architecture checks. It does not invent or claim a cryptographic checksum.

**JIT platform note:** an ordinary iOS app cannot grant itself JIT. Z Launcher can request JIT from a supported external helper and verify that JIT is active. Availability depends on signing, entitlement, iOS version, and helper setup.

### Touch controls
- [x] Restrict dynamic button-position expressions to bounded arithmetic and the supported numeric constant; reject arbitrary expression functions, selectors, unknown identifiers and non-finite results.
- [x] Validate legacy layout root arrays, nested drawer button arrays and item limits before migration.
- [x] Catch malformed drawer/sub-button construction and migration exceptions instead of crashing the control editor.
- [x] Load and migrate a candidate layout before clearing the active controls; a failed import keeps the currently working layout.
- [x] Return load success to the controller so a failed preset does not replace the saved default or current preset name.
- [x] Recover invalid or missing saved control scale before applying size ratios.
- [ ] Add a true Zalith/FCL layout converter for supported layers, text widgets, joysticks and event subsets. Do not treat Android v12 layout JSON as compatible with the legacy iOS schema.
- [ ] Test imported legacy layouts, editor gestures, drawers, text, joystick and multi-touch behavior on device.

### Graphics renderers
- [x] Show only iOS-selectable renderer engines: Automatic, GL4ES 1.1.7, ANGLE, and MobileGlues; keep the legacy Zink entry hidden until its iOS Vulkan path is validated on device.
- [x] Add a version-aware Auto policy: legacy Minecraft selects GL4ES, supported graphics-stack mod metadata hints MobileGlues, and modern vanilla versions may select ANGLE. Unsupported renderer/version pairs are blocked before context creation.
- [x] Add regression coverage for Auto policy boundaries and MobileGlues/ANGLE minimum version checks.
- [x] Use one shared thread-local EGL current-context pointer across bridge translation units; the former per-file static TLS copies could make context checks observe the wrong pointer.
- [x] Build GL4ES without its pre-context constructor, initialize it after the EGL context is current, and close its state before EGL teardown so later sessions can initialize cleanly.
- [x] Patch the two GL4ES 1.1.7 GCC alias declarations into Apple-Clang-compatible forwarding wrappers during the pinned iOS source build; verify both exported compatibility symbols.
- [x] Change the saved renderer setting from the home screen.
- [ ] Complete a green arm64 build with the GL4ES Darwin wrappers and verify the IPA contains the correct dylib and framework dependencies.
- [ ] Exercise GL4ES, ANGLE and MobileGlues separately on a supported iPhone/iPad and document per-version/mod compatibility.
- [ ] Add a safe app-update path for newer native renderer builds.

**iOS limitation:** renderer engines are native code bundled and signed with the app. The launcher cannot safely download arbitrary renderer dylibs and load them as Android-style runtime plugins. New native renderer versions require a new signed Z Launcher build.

### Minecraft versions and Java compatibility
- [x] Keep the inherited Mojang version-manifest loader, which reads the official version list including release, snapshot, old-beta, and old-alpha entries present in the manifest.
- [x] Keep the existing per-version JSON, library, client, and asset download pipeline.
- [x] Add SHA-512/SHA-256/SHA-1 verification to the common download pipeline. Prefer the strongest publisher-supplied supported digest, while accepting legacy SHA-1 metadata.
- [x] Retain a compatibility path for older Mojang/library entries with no digest: enforce HTTPS and check the exact advertised file size when available.
- [x] Harden inherited-version JSON merging and malformed legacy library metadata handling to avoid missing-key crashes and unsafe artifact paths.
- [x] Validate Mojang asset SHA-1 values and constrain library/asset install paths to the selected game directory.
- [x] Avoid applying the known-incompatible compressed-class-pointer flag to Java 25 after reading the selected runtime's actual `release` metadata.
- [ ] Test representative old-alpha, old-beta, release, snapshot, Forge, Fabric, and modern versions on-device.
- [ ] Audit old loader installers and historical metadata edge cases; a version appearing in Mojang's manifest does not guarantee every mod loader or renderer supports it.

### Content library and add-on installation
- [x] Add an iOS-safe 1-Click FPS Pack for exact Minecraft + Fabric/Quilt releases; resolve Lithium, FerriteCore and ImmediatelyFast with their required dependencies before installation, verify HTTPS/checksums, and reuse the resumable dependency queue. Sodium remains excluded until iOS OpenGL translation compatibility is proven.
- [x] Modrinth search for mods, modpacks, resource packs, and shaders.
- [x] Modrinth project-type, exact Minecraft-version, and loader filters.
- [x] Paginated version choices rather than limiting users to the first eight versions.
- [x] Required Modrinth dependency resolution, selecting compatible dependency versions and installing dependencies before the main mod.
- [x] HTTPS-only file downloads, publisher checksum verification, filename/path checks, and safe replacement with rollback.
- [x] Preserve Modrinth modpack support and harden .mrpack manifest/override handling (see the dedicated Modpack installer notes below).
- [x] Add an installed-content manager for the selected profile's mods, resource packs, and shaders, with enable/disable by moving items outside the game's scanned folder, confirmed removal, and folder export through the iOS document picker.
- [x] Add project details, catalog sorting, favorites, favorites filtering, and paginated version selection.
- [ ] Add mirror fallback, optional-file selection, persistent retry controls, and full modpack transaction rollback.
- [ ] Add CurseForge support after its API key is configured securely and the API/download policy is validated.

**Checksum policy:** verify every supported digest the provider publishes. Preference order is SHA-512, then SHA-256, then SHA-1. Some older Mojang metadata only has SHA-1, and some legacy entries have no checksum; those cannot be upgraded to a stronger digest unless the source publishes one.

**CurseForge note:** the official API requires an API key. Do not commit a key to this repository or embed a developer's private key in the app. A user-configurable secure credential flow and authenticated API client remain future work.

### Accounts and offline use
- [x] Reuse the inherited Microsoft browser sign-in flow (ASWebAuthenticationSession -> Xbox Live/XSTS -> Minecraft Services) and its iOS Keychain token storage; this is not a newly implemented MSAL/PKCE flow.
- [x] Keep local/offline profiles available without a network refresh once created.
- [x] Require a previously saved Microsoft account with a Keychain token before creating a new offline profile, following Zalith Launcher 2's current account policy.
- [x] Validate offline profile names as 3-16 ASCII letters, digits, or underscores before using them as account-file names.
- [x] Restore launcher interaction after a failed Microsoft refresh instead of leaving the UI disabled; distinguish temporary network failure from missing/corrupt credentials.
- [ ] Validate token refresh, expired-token recovery, missing Keychain data, new offline-account creation, cold-start offline launch, and online multiplayer on a real device.
- [ ] Review the inherited Microsoft authorization flow against current Microsoft identity-platform requirements; do not claim PKCE/MSAL compliance until that migration is designed and tested.

**Offline limitation:** offline mode can only launch game files and versions that were already downloaded. Creating a new offline profile follows the previously-authenticated-account gate. Microsoft/Xbox online services, multiplayer authentication, and fresh downloads still require connectivity. An unavailable or invalid refresh token is not treated as a successful login.

### File manager
- [x] Add a UTF-8 text editor for common Minecraft config/metadata formats with a 2 MB limit, atomic Save, and unsaved-change confirmation.
- [x] Export saved server bookmarks as a Minecraft-compatible gzipped NBT `servers.dat` file through the iOS document picker.
- [x] Import the active installation's Minecraft Java server list (`servers.dat`) into Z Launcher favorites without modifying the original file.
- [x] Merge saved server favorites into the active installation's `servers.dat`, preserve existing entries, skip duplicate normalized addresses, and replace the file through a temporary copy with backup/restore on failure.
- [x] Add a saved Java Edition server list with address validation, ping status, MOTD, version, online/max players, latency, edit/remove, and copy address.
- [ ] Resolve SRV records, legacy status protocol fallback, server icons, and direct integration with server status in the game UI.
- [x] Add an installation-scoped file browser with folder navigation, hidden-file toggle, file sizes, and modification dates.
- [x] Add folder creation, multi-item import through Files, export/share, Quick Look preview, rename, and confirmed deletion.
- [x] Keep navigation and mutations inside the selected installation's data root; symbolic links are not followed.
- [x] Add ZIP compression for files/folders and guarded extraction into a staged destination with path traversal, duplicate-path, symbolic-link and size checks.
- [ ] Add multi-select copy/move, trash/undo, text editing, and on-device archive tests.

### Saved projects and profile-aware content paths
- [x] Add a dedicated Modrinth project detail screen with popularity, categories, supported versions/loaders, license, client/server support, description, favorites, and version selection.
- [x] Add Modrinth catalog sort modes: relevance, downloads, follows, newest, and recently updated.
- [x] Add persistent Modrinth project favorites with saved metadata and favorite/unfavorite controls in catalog results.
- [x] Add a dedicated favorites view with local text filtering and project-version selection through the existing Modrinth detail flow.
- [x] Resolve installed mods/resource packs/shaders through the same validated per-installation game-data path used by the game runtime and world manager.
- [x] Revalidate content destinations before and after download-folder creation, reject symlink redirects, and confine replacement/backup operations to the originally selected installation.
- [x] Refresh saved Modrinth project metadata from the API and mark projects returning HTTP 404 as unavailable without deleting the user's favorite.
- [ ] Add multi-platform favorites and on-device regression tests.

### Diagnostics
- [x] Add a Diagnostics menu screen for the selected installation.
- [x] List recent game logs and crash reports, limit file sizes, and reject paths or symlinks outside the selected game's data directory.
- [x] Share individual log/crash files through the iOS share sheet.
- [x] Generate an environment report with app/OS/device, Minecraft version, Java selection, and renderer while excluding account names, credentials, tokens, and full filesystem paths.
- [x] Add bounded, searchable text previews for plain-text game logs and crash reports, with matching-line highlighting and a concise crash-marker summary. Compressed `.gz` logs remain shareable as original files without in-memory decompression.
- [ ] Add JVM/renderer compatibility checks and on-device privacy regression tests.

### Downloads
- [x] Show a per-file progress list for active download batches.
- [x] Allow the user to cancel the active batch with confirmation; canceling clears the active task/session while leaving already-installed files intact.
- [x] Guard total-progress KVO registration/removal and detach visible per-file observers when the progress sheet closes.
- [ ] Add persistent queued jobs, per-file retry/pause/resume, and recovery after app termination.

### Installation management
- [x] Create a fresh vanilla installation with a dedicated game-data folder.
- [x] Edit and rename profiles with consistent name/path-character validation, choose the active installation, and duplicate an installation with player data copied into a new folder.
- [x] Export an installation's game-data folder through the iOS document picker.
- [x] Remove an installation while keeping its data, or explicitly delete isolated data after canonical-path and shared-folder checks.
- [x] Duplicate player data into a hidden staging installation in the background, reject symbolic links throughout copied trees, enforce entry/size limits, atomically move the completed folder into place, and register the new profile only after the copy is complete.
- [x] Show the selected Minecraft version, game-data isolation state, Java selection, and renderer in the installation list.
- [x] Validate the selected profile's canonical game-data path again at the Java launch boundary; reject malformed or escaping profile paths before starting the JVM.
- [x] Route the selected profile's game-data directory into version metadata, library, asset download, and launch paths; isolated profiles receive their own game files when versions are installed.
- [ ] Verify profile separation on a real iPhone/iPad and evaluate a safe shared artifact cache to reduce duplicated storage without allowing cross-profile writes.
- [x] Add full isolated-installation snapshots outside the game-data directory and staged restore with a preserved pre-restore copy; shared/root folders are blocked from restore.
- [ ] Add device-tested migration of older profile folders.

### World manager metadata
- [x] Read compressed Minecraft `level.dat` NBT with bounded gzip decompression to display the stored world name and last-played time.
- [x] Sort world saves by last played while falling back to the folder modification time for unsupported legacy metadata.
- [x] Validate imported world folders before copying, reject symbolic links and path escapes, enforce file-count/size bounds, and recheck copied world metadata.
- [x] Import and duplicate saves through hidden staging folders, verify copied metadata, then move into place without overwriting a destination that appeared during the copy.
- [x] Add byte-level progress and safe cancellation to world import, backup and restore; copy through verified staging and preserve/rollback the active save before committing.

## Competitor feature review (iOS-adapted)

Reviewed current official project material for Zalith Launcher 2, MojoLauncher, Fold Craft Launcher, PojavLauncher, Prism Launcher, MultiMC, and HMCL. These are feature references, not Android code to transplant into this UIKit/iOS app.

- Zalith Launcher 2: quick add-on download with compatibility hints, control-layout style cabinet, keyboard-aware game magnifier, renderer information in launch details, per-version renderer configuration, richer content manager, and better mod-loader installation feedback.
- Fold Craft Launcher: multi-loader breadth, Java 8/17/21/25 selection/import, touch layout conversion, configurable appearance, and renderer/driver extension concepts.
- MojoLauncher: per-game-version LWJGL compatibility, local CurseForge/Modrinth modpack import, keyboard panning, modern renderer work, and driver diagnostics.
- HMCL / Prism Launcher / MultiMC: instance separation, modpack import/export, loader-aware version management, clear instance actions, and shareable portable configurations.
- Pojav/Amethyst: retain the existing iOS-specific JVM bridge, input stack, game surface and sideload-aware packaging rather than replacing these with Android assumptions.

iOS constraints: Android APK renderer/driver plugins cannot be loaded as arbitrary iOS dylibs; renderer updates must be built, signed and shipped with the app. Android-specific Vulkan/Turnip driver extensions, Android storage APIs, and Compose screens are not direct iOS features. Control layouts and modpacks need format validation, not just a renamed file extension.

Three iOS-native parity improvements are now implemented at source level: safe import/export of compatible Pojav/Amethyst JSON control layouts through the Files document picker; a Style Cabinet with four appearance presets and grouped Undo; and a Modrinth Quick Download action that requires explicit Minecraft-version (and mod-loader for mods) filters, selects the newest matching publisher version, and reuses the existing dependency, checksum, staging and confirmation pipeline. More advanced conversion (Zalith/FCL formats), per-version LWJGL, keyboard-aware magnifier, complete loader installation, and persistent download queue remain separate work. These features still need a successful CI compile and on-device regression testing.

## Remaining parity work

1. **Installation depth:** complete loader installation per profile, migrate older profile folders, and device-test that version metadata, libraries, assets, saves, mods, configs, and resource packs stay inside the selected profile. Source paths already route these operations through the selected profile game-data directory; a safe deduplicated artifact cache remains a possible storage optimization. Full installation backup/restore is available for unique isolated folders.
2. **Modpack installer:** automatic Forge/NeoForge setup, mirror fallback for Modrinth files, optional-file selection, richer install summaries, and full transactional rollback if a pack fails halfway through. The current importer preflights manifest paths, client environment, published checksums/sizes, and archive overrides, but it deliberately refuses Forge/NeoForge packs rather than creating a broken profile.
3. **Download queue:** a persistent queue spanning versions, runtimes and modpacks, with per-item pause/resume/retry and recovery after app termination. The current progress controller can cancel the active download batch, but it is not yet a persistent cross-subsystem queue.
4. **File and world tools:** multi-select copy/move, trash/undo, robust backup/restore, and regression tests for large archives and save folders.
5. **Diagnostics:** add deeper environment checks and JVM/renderer compatibility preflight. The current screen lists recent log/crash files, previews bounded plain-text content with search highlighting and crash-marker summaries, shares compressed logs as-is, and exports a redacted environment report without credentials.
6. **Platform and UI polish:** original Z Launcher icon/launch branding, responsive iPhone/iPad screens, accessibility/localization, and renderer compatibility guidance.
7. **Validation:** real iPhone tests for Microsoft sign-in/refresh/offline use, Java 8/17/21/25, renderers, vanilla and snapshot versions, loader combinations, modpacks, worlds, servers, and controls.

## Build and validation requirements

The development workflow uses the standard GitHub-hosted Intel macOS runner `macos-15-intel` and JDK 8. It shallow-checks the repository and explicitly initializes only the iOS build's required submodules. MobileGlues is initialized with its required xxhash, glslang, SPIRV-Cross and ska dependencies; optional Perfetto is skipped because the pinned MobileGlues CMake configuration sets profiling off. The runner image supplies Xcode and CMake. GNU Make is installed through Homebrew; `ldid` is downloaded from the official Procursus release `v2.1.5-procursus8` for macOS x86_64 and verified against its published SHA-256 before use. The workflow no longer asks Homebrew to upgrade CMake or build/link OpenSSL as an `ldid` dependency.

The build produces separate artifact groups: ordinary `.ipa` files for re-signing with SideStore/AltStore/eSign; TrollStore-only `.tipa` files; and debug symbols/runtime bundle. The regular IPA is created before the TrollStore-specific ldid pass mutates the staging payload, so the two outputs are not mixed.

The latest iOS arm64 attempt (#342, commit 0a8dcf1) passed checkout, dependency initialization, toolchain verification, script validation, and native dependency staging, then failed Objective-C compilation in MinecraftResourceDownloadTask.m. The first compiler error was an unterminated `#import "AFNetworking.h` directive; the subsequent AFURLSessionManager errors were cascading. Commit 36ece1f fixes the import, routes library/asset path checks through symlink-aware canonical containment, guards an optional error callback, corrects the isolated-installation storage description, and adds source regression contracts. This commit has not yet completed a new iOS build. A queued or started workflow does not prove that the code compiled or that artifacts were produced.

- [x] Route development builds to the supported GitHub-hosted macOS Intel runner instead of the custom `J316sAP` label.
- [x] Pin and checksum-verify the macOS Intel ldid binary.
- [x] Separate sideload IPA, TrollStore TIPA, and debug/runtime artifacts.
- [ ] Complete a real arm64 iOS build and resolve any compiler/linker/package errors from its logs.
- [ ] Verify IPA/TIPA archive integrity and expected contents.
- [ ] Install the build on a supported iPhone/iPad and test launch, account, Java runtimes, renderers, controls, versions/loaders, modpacks, worlds, backups, and servers.
- [ ] Publish only after the actual build and device checks pass.

## Current project safety

Work is being developed on `z-launcher/phase-1-branding` in a Draft pull request. The `main` branch is not changed by this implementation work. Do not mark the pull request ready or merge it based on source edits alone; build and device validation are still required.
