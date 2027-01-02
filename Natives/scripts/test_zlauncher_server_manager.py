#!/usr/bin/env python3
"""Regression contracts for the native Z Launcher server manager."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
server = (ROOT / "LauncherServerManagerViewController.m").read_text(encoding="utf-8")
pinger = (ROOT / "ZLauncherServerStatusPinger.m").read_text(encoding="utf-8")
readme = (ROOT.parent / "README.md").read_text(encoding="utf-8")

checks = {
    "server manager exposes native search with scoped status filters": all(token in server for token in (
        "<UIDocumentPickerDelegate, UISearchResultsUpdating>",
        "UISearchController",
        "Search servers by name or address",
        'searchBar.scopeButtonTitles = @[@"All", @"Online", @"Offline"]',
        "updateSearchResultsForSearchController:",
    )),
    "server search matches both name and address without case or accent sensitivity": all(token in server for token in (
        'stringWithFormat:@"%@ %@", name, address',
        "NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch",
        "rangeOfString:query",
    )),
    "online/offline filtering does not classify the checking state as offline": all(token in server for token in (
        "BOOL isOnline", "BOOL isOffline", 'isEqualToString:@"Checking…"',
        "if (scope == 1 && !isOnline) continue;",
        "if (scope == 2 && !isOffline) continue;",
    )),
    "table rows, selection and context menus share the filtered identity model": all(token in server for token in (
        "return self.displayedServers.count;",
        "NSDictionary *server = self.displayedServers[indexPath.row];",
        "if (indexPath.row >= self.displayedServers.count) return nil;",
    )) and server.count("NSDictionary *server = self.displayedServers[indexPath.row];") >= 2,
    "empty list and no-results states are distinct": all(token in server for token in (
        "No saved servers yet. Tap + to add a Java Edition server.",
        "No servers match this search or status filter.",
        "self.displayedServers.count > 0",
    )),
    "server editor rejects control characters in names": all(token in server for token in (
        "[name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound",
        "without control characters",
    )),
    "server add/edit compares normalized addresses from older saved data": all(token in server for token in (
        "normalizedAddress:savedAddress error:&savedAddressError",
        "[savedAddress caseInsensitiveCompare:address]",
    )),
    "refresh-all assigns per-server request tokens": all(token in server for token in (
        "[self.pingRequestTokens removeAllObjects]",
        "NSNumber *requestToken = @(self.pingRequestSequence)",
        "self.pingRequestTokens[serverID] = requestToken",
    )),
    "single-server refresh invalidates older same-server results": all(token in server for token in (
        "- (void)pingServer:(NSDictionary *)server",
        "self.pingRequestTokens[serverID] = requestToken",
        "![self.pingRequestTokens[serverID] isEqualToNumber:requestToken]",
    )),
    "removed servers invalidate outstanding ping replies": all(token in server for token in (
        'removeObjectForKey:server[@"id"]',
        "[self.pingRequestTokens removeAllObjects]",
    )),
    "servers imported from the current installation update filtered rows": all(token in server for token in (
        "- (void)importMinecraftServers",
        "[self saveServers];",
        "[self updateDisplayedServers];",
        "[self refreshAll];",
    )),
    "portable archive import refreshes filtered rows and status": all(token in server for token in (
        "[self.servers addObjectsFromArray:stagedServers];",
        "[self updateDisplayedServers];",
        "[self refreshAll];",
    )),
    "README documents server search and online/offline filters": "online/offline filters" in readme,
    "TCP status ping sockets suppress SIGPIPE before connecting or sending": (
        "SO_NOSIGPIPE" in pinger and
        "setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE" in pinger and
        pinger.index("SO_NOSIGPIPE") < pinger.index("connect(fd, entry->ai_addr")
    ),
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(("PASS" if passed else "FAIL") + ": " + name)
if failed:
    sys.exit(1)
print(f"All {len(checks)} server-manager contracts passed.")
