#!/usr/bin/env python3
"""Regression contracts for portable Z Launcher server-list backups."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
server = (ROOT / "LauncherServerManagerViewController.m").read_text(encoding="utf-8")
readme = (ROOT.parent / "README.md").read_text(encoding="utf-8")

checks = {
    "server menu exposes portable import and share actions": all(token in server for token in (
        "Import Z Launcher JSON backup", "Share Z Launcher JSON backup",
        "[self importServerArchive]", "[self exportServerArchive]",
    )),
    "portable backups use a stable versioned format": all(token in server for token in (
        '@"org.zlauncher.server-list"', '@"formatVersion": @1',
        '@"format": ZLServerArchiveFormat', '@"servers": exportedServers',
    )),
    "export includes only normalized server identity fields": all(token in server for token in (
        '@"name":name', '@"address":address',
        "[ZLauncherServerStatusPinger normalizedAddress:rawAddress error:&addressError]",
    )),
    "export shares a real JSON file and cleans up temporary data afterward": all(token in server for token in (
        '@"ZLauncher-Servers.json"', "initWithActivityItems:@[fileURL]",
        "completionWithItemsHandler", "removeItemAtPath:directory",
    )),
    "share sheet has a safe iPad popover anchor": all(token in server for token in (
        "activity.popoverPresentationController", "popover.sourceView = self.view",
        "popover.sourceRect = CGRectMake(",
    )),
    "import uses the system JSON picker with copy semantics": all(token in server for token in (
        "initForOpeningContentTypes:@[jsonType]", "asCopy:YES",
        'UTType *jsonType = [UTType typeWithMIMEType:@"application/json"]',
        "picker.delegate = self", "<UIDocumentPickerDelegate>",
    )),
    "file intake rejects symlinks and non-regular files": all(token in server for token in (
        "lstat(url.fileSystemRepresentation, &fileInfo)", "!S_ISREG(fileInfo.st_mode)",
        "S_ISLNK(fileInfo.st_mode)",
    )),
    "file intake enforces a strict byte ceiling before and after reading": all(token in server for token in (
        "ZLServerArchiveMaximumBytes = 2 * 1024 * 1024",
        "(uint64_t)fileInfo.st_size > (uint64_t)ZLServerArchiveMaximumBytes",
        "archiveData.length > ZLServerArchiveMaximumBytes",
    )),
    "archives enforce a bounded schema and reject boolean versions": all(token in server for token in (
        "ZLServerArchiveMaximumEntries = 500", "records.count > ZLServerArchiveMaximumEntries",
        "CFGetTypeID((__bridge CFTypeRef)formatVersion) != CFBooleanGetTypeID()",
        "formatVersion.integerValue == 1", "formatVersion.doubleValue == 1.0",
    )),
    "archive format identifiers are type checked before comparison": all(token in server for token in (
        '[archive[@"format"] isKindOfClass:NSString.class]',
        '[archive[@"format"] isEqualToString:ZLServerArchiveFormat]',
    )),
    "every imported entry is validated before any list mutation": all(token in server for token in (
        "NSMutableArray<NSMutableDictionary *> *stagedServers",
        "name.length == 0 || name.length > 64",
        "NSCharacterSet.controlCharacterSet", "if (validationError)",
        "[self.servers addObjectsFromArray:stagedServers]",
    )) and server.index("if (validationError)") < server.index("[self.servers addObjectsFromArray:stagedServers]"),
    "imports merge existing servers and deduplicate normalized addresses": all(token in server for token in (
        "NSMutableSet<NSString *> *seenAddresses", "normalized.lowercaseString",
        "address.lowercaseString", "duplicateCount += 1",
    )),
    "security-scoped access is balanced on every early return": all(token in server for token in (
        "startAccessingSecurityScopedResource", "@finally",
        "stopAccessingSecurityScopedResource",
    )) and server.index("@finally") < server.index("stopAccessingSecurityScopedResource"),
    "the import summary reports additions and skipped duplicates": (
        "Added %lu server(s). Skipped %lu duplicate address(es)." in server
    ),
    "export rejects names that the importer would refuse": all(token in server for token in (
        "NSCharacterSet.controlCharacterSet",
        "One or more saved servers have an invalid name or address",
        "address.length == 0)",
    )),
    "JSON picker uses a MIME-resolved type supported by the project SDK": (
        '[UTType typeWithMIMEType:@"application/json"]' in server
        and "UTType.json" not in server
    ),
    "README documents portable server backups": "portable JSON backups" in readme,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} portable server-archive contracts passed.")
