#import "ZLauncherServerStatusPinger.h"
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

static NSError *ZLServerError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"ZLauncherServerPing"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey:message ?: @"Unable to contact this server."}];
}

static void ZLAppendVarInt(NSMutableData *data, int32_t value) {
    uint32_t remaining = (uint32_t)value;
    while ((remaining & ~0x7FU) != 0) {
        uint8_t next = (uint8_t)((remaining & 0x7FU) | 0x80U);
        [data appendBytes:&next length:1];
        remaining >>= 7;
    }
    uint8_t final = (uint8_t)remaining;
    [data appendBytes:&final length:1];
}

static BOOL ZLSendAll(int socketFD, const void *bytes, size_t length) {
    const uint8_t *cursor = bytes;
    size_t sent = 0;
    while (sent < length) {
        ssize_t count = send(socketFD, cursor + sent, length - sent, 0);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return NO;
        sent += (size_t)count;
    }
    return YES;
}

static BOOL ZLReadExact(int socketFD, void *bytes, size_t length) {
    uint8_t *cursor = bytes;
    size_t received = 0;
    while (received < length) {
        ssize_t count = recv(socketFD, cursor + received, length - received, 0);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return NO;
        received += (size_t)count;
    }
    return YES;
}

static BOOL ZLReadVarInt(int socketFD, int32_t *result) {
    uint32_t value = 0;
    for (int index = 0; index < 5; index++) {
        uint8_t current = 0;
        if (!ZLReadExact(socketFD, &current, 1)) return NO;
        value |= ((uint32_t)(current & 0x7F)) << (7 * index);
        if ((current & 0x80) == 0) {
            *result = (int32_t)value;
            return YES;
        }
    }
    return NO;
}

static NSString *ZLFlattenDescription(id value) {
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    if ([value isKindOfClass:NSArray.class]) {
        NSMutableString *result = [NSMutableString string];
        for (id child in (NSArray *)value) {
            NSString *part = ZLFlattenDescription(child);
            if (part.length > 0) [result appendString:part];
        }
        return result;
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        NSDictionary *dictionary = value;
        NSMutableString *result = [NSMutableString string];
        NSString *text = [dictionary[@"text"] isKindOfClass:NSString.class] ? dictionary[@"text"] : nil;
        NSString *translate = [dictionary[@"translate"] isKindOfClass:NSString.class] ? dictionary[@"translate"] : nil;
        if (text) [result appendString:text];
        else if (translate) [result appendString:translate];
        NSString *extra = ZLFlattenDescription(dictionary[@"extra"]);
        if (extra.length > 0) [result appendString:extra];
        return result;
    }
    return @"";
}

static int ZLConnectWithTimeout(NSString *host, uint16_t port, NSString **failure) {
    struct addrinfo hints;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_protocol = IPPROTO_TCP;

    char service[8];
    snprintf(service, sizeof(service), "%u", port);
    struct addrinfo *addresses = NULL;
    int lookup = getaddrinfo(host.UTF8String, service, &hints, &addresses);
    if (lookup != 0) {
        if (failure) *failure = [NSString stringWithFormat:@"DNS lookup failed: %s", gai_strerror(lookup)];
        return -1;
    }

    int connectedSocket = -1;
    for (struct addrinfo *entry = addresses; entry != NULL; entry = entry->ai_next) {
        int fd = socket(entry->ai_family, entry->ai_socktype, entry->ai_protocol);
        if (fd < 0) continue;

#ifdef SO_NOSIGPIPE
        // A server may close its socket while we are sending the next ping frame.
        // Convert that condition to EPIPE instead of terminating the launcher process.
        int noSigPipe = 1;
        if (setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, sizeof(noSigPipe)) != 0) {
            close(fd);
            continue;
        }
#endif

        int flags = fcntl(fd, F_GETFL, 0);
        if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
        int connectResult = connect(fd, entry->ai_addr, entry->ai_addrlen);
        if (connectResult < 0 && errno != EINPROGRESS) {
            close(fd);
            continue;
        }

        if (connectResult < 0) {
            fd_set writable;
            FD_ZERO(&writable);
            FD_SET(fd, &writable);
            struct timeval timeout;
            timeout.tv_sec = 4;
            timeout.tv_usec = 0;
            int ready = select(fd + 1, NULL, &writable, NULL, &timeout);
            int socketError = 0;
            socklen_t errorLength = sizeof(socketError);
            if (ready <= 0 || getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &errorLength) < 0 || socketError != 0) {
                close(fd);
                continue;
            }
        }

        if (flags >= 0) fcntl(fd, F_SETFL, flags);
        struct timeval ioTimeout;
        ioTimeout.tv_sec = 4;
        ioTimeout.tv_usec = 0;
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &ioTimeout, sizeof(ioTimeout));
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &ioTimeout, sizeof(ioTimeout));
        connectedSocket = fd;
        break;
    }

    freeaddrinfo(addresses);
    if (connectedSocket < 0 && failure) *failure = @"Connection timed out or the server refused the connection.";
    return connectedSocket;
}

@implementation ZLauncherServerStatusPinger

+ (NSString *)normalizedAddress:(NSString *)address error:(NSError **)error {
    NSString *value = [address stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (value.length == 0 || value.length > 300 || [value rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound ||
        [value containsString:@"/"] || [value containsString:@"?"] || [value containsString:@"#"]) {
        if (error) *error = ZLServerError(1, @"Enter a hostname or IP address, optionally followed by :port.");
        return nil;
    }

    NSString *host = nil;
    NSString *portText = nil;
    if ([value hasPrefix:@"["]) {
        NSRange close = [value rangeOfString:@"]"];
        if (close.location == NSNotFound) {
            if (error) *error = ZLServerError(2, @"IPv6 addresses must use brackets, for example [2001:db8::1]:25565.");
            return nil;
        }
        host = [value substringWithRange:NSMakeRange(1, close.location - 1)];
        NSString *suffix = [value substringFromIndex:NSMaxRange(close)];
        if (suffix.length > 0) {
            if (![suffix hasPrefix:@":"]) {
                if (error) *error = ZLServerError(3, @"Invalid IPv6 server address.");
                return nil;
            }
            portText = [suffix substringFromIndex:1];
        }
    } else {
        NSUInteger colonCount = [[value componentsSeparatedByString:@":"] count] - 1;
        if (colonCount == 1) {
            NSRange colon = [value rangeOfString:@":" options:NSBackwardsSearch];
            host = [value substringToIndex:colon.location];
            portText = [value substringFromIndex:NSMaxRange(colon)];
        } else {
            host = value;
        }
    }

    host = [host stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (host.length == 0 || host.length > 253) {
        if (error) *error = ZLServerError(4, @"The server hostname is empty or too long.");
        return nil;
    }

    NSInteger port = 25565;
    if (portText.length > 0) {
        NSScanner *scanner = [NSScanner scannerWithString:portText];
        NSInteger parsed = 0;
        if (![scanner scanInteger:&parsed] || !scanner.isAtEnd || parsed < 1 || parsed > 65535) {
            if (error) *error = ZLServerError(5, @"The server port must be a number from 1 to 65535.");
            return nil;
        }
        port = parsed;
    } else if ([value hasSuffix:@":"]) {
        if (error) *error = ZLServerError(6, @"A port number is required after the colon.");
        return nil;
    }

    BOOL ipv6 = [host containsString:@":"];
    return ipv6 ? [NSString stringWithFormat:@"[%@]:%ld", host, (long)port]
                : [NSString stringWithFormat:@"%@:%ld", host, (long)port];
}

+ (NSDictionary *)pingAddress:(NSString *)address error:(NSError **)error {
    NSError *addressError = nil;
    NSString *normalized = [self normalizedAddress:address error:&addressError];
    if (normalized == nil) {
        if (error) *error = addressError;
        return nil;
    }

    NSString *host = nil;
    NSString *portString = nil;
    if ([normalized hasPrefix:@"["]) {
        NSRange close = [normalized rangeOfString:@"]"];
        host = [normalized substringWithRange:NSMakeRange(1, close.location - 1)];
        portString = [normalized substringFromIndex:NSMaxRange(close) + 1];
    } else {
        NSRange colon = [normalized rangeOfString:@":" options:NSBackwardsSearch];
        host = [normalized substringToIndex:colon.location];
        portString = [normalized substringFromIndex:NSMaxRange(colon)];
    }
    uint16_t port = (uint16_t)portString.integerValue;

    NSString *connectFailure = nil;
    int fd = ZLConnectWithTimeout(host, port, &connectFailure);
    if (fd < 0) {
        if (error) *error = ZLServerError(7, connectFailure);
        return nil;
    }

    NSTimeInterval start = NSDate.date.timeIntervalSince1970;
    NSMutableData *handshake = [NSMutableData data];
    ZLAppendVarInt(handshake, 0);
    ZLAppendVarInt(handshake, 779);
    NSData *hostData = [host dataUsingEncoding:NSUTF8StringEncoding];
    ZLAppendVarInt(handshake, (int32_t)hostData.length);
    [handshake appendData:hostData];
    uint16_t networkPort = htons(port);
    [handshake appendBytes:&networkPort length:sizeof(networkPort)];
    ZLAppendVarInt(handshake, 1);

    NSMutableData *frame = [NSMutableData data];
    ZLAppendVarInt(frame, (int32_t)handshake.length);
    [frame appendData:handshake];

    uint8_t requestBytes[] = {1, 0};
    BOOL sent = ZLSendAll(fd, frame.bytes, frame.length) &&
                ZLSendAll(fd, requestBytes, sizeof(requestBytes));
    int32_t responseLength = 0;
    BOOL receivedHeader = sent && ZLReadVarInt(fd, &responseLength);
    if (!receivedHeader || responseLength <= 0 || responseLength > 1024 * 1024) {
        close(fd);
        if (error) *error = ZLServerError(8, @"The server returned an invalid or incomplete status packet.");
        return nil;
    }

    NSMutableData *response = [NSMutableData dataWithLength:(NSUInteger)responseLength];
    if (!ZLReadExact(fd, response.mutableBytes, response.length)) {
        close(fd);
        if (error) *error = ZLServerError(9, @"The server stopped responding before its status was received.");
        return nil;
    }

    const uint8_t *bytes = response.bytes;
    NSUInteger offset = 0;
    uint32_t packetID = 0;
    int shift = 0;
    while (offset < response.length && shift < 35) {
        uint8_t byte = bytes[offset++];
        packetID |= ((uint32_t)(byte & 0x7F)) << shift;
        if ((byte & 0x80) == 0) break;
        shift += 7;
    }
    if (packetID != 0 || offset >= response.length) {
        close(fd);
        if (error) *error = ZLServerError(10, @"The server sent an unsupported status response.");
        return nil;
    }

    uint32_t jsonLength = 0;
    shift = 0;
    BOOL lengthComplete = NO;
    while (offset < response.length && shift < 35) {
        uint8_t byte = bytes[offset++];
        jsonLength |= ((uint32_t)(byte & 0x7F)) << shift;
        if ((byte & 0x80) == 0) {
            lengthComplete = YES;
            break;
        }
        shift += 7;
    }
    if (!lengthComplete || jsonLength == 0 || jsonLength > response.length - offset) {
        close(fd);
        if (error) *error = ZLServerError(11, @"The server status JSON was malformed.");
        return nil;
    }

    NSData *jsonData = [response subdataWithRange:NSMakeRange(offset, jsonLength)];
    NSError *jsonError = nil;
    id json = [NSJSONSerialization JSONObjectWithData:jsonData options:NSJSONReadingFragmentsAllowed error:&jsonError];
    if (![json isKindOfClass:NSDictionary.class]) {
        close(fd);
        if (error) *error = ZLServerError(12, jsonError.localizedDescription ?: @"The server returned invalid status JSON.");
        return nil;
    }

    NSDictionary *status = json;
    NSDictionary *players = [status[@"players"] isKindOfClass:NSDictionary.class] ? status[@"players"] : @{};
    NSDictionary *version = [status[@"version"] isKindOfClass:NSDictionary.class] ? status[@"version"] : @{};
    NSString *description = ZLFlattenDescription(status[@"description"]);
    NSTimeInterval statusLatency = (NSDate.date.timeIntervalSince1970 - start) * 1000.0;

    // Modern Java status ping: send packet 0x01 with an eight-byte payload,
    // then measure the matching pong. If the optional pong is unavailable,
    // preserve the usable status response and fall back to status-request RTT.
    uint64_t pingPayloadValue = (uint64_t)(NSProcessInfo.processInfo.systemUptime * 1000000.0);
    NSMutableData *pingBody = [NSMutableData data];
    ZLAppendVarInt(pingBody, 1);
    uint8_t payloadBytes[8];
    for (NSUInteger index = 0; index < 8; index++) {
        payloadBytes[index] = (uint8_t)(pingPayloadValue >> (56 - (index * 8)));
    }
    [pingBody appendBytes:payloadBytes length:sizeof(payloadBytes)];

    NSMutableData *pingFrame = [NSMutableData data];
    ZLAppendVarInt(pingFrame, (int32_t)pingBody.length);
    [pingFrame appendData:pingBody];

    double pingStarted = NSProcessInfo.processInfo.systemUptime;
    BOOL pingSent = ZLSendAll(fd, pingFrame.bytes, pingFrame.length);
    NSInteger measuredLatency = (NSInteger)MAX(0, statusLatency);
    NSString *latencyMethod = @"status-response";

    if (pingSent) {
        struct timeval pongTimeout;
        pongTimeout.tv_sec = 1;
        pongTimeout.tv_usec = 0;
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &pongTimeout, sizeof(pongTimeout));

        int32_t pongLength = 0;
        if (ZLReadVarInt(fd, &pongLength) && pongLength >= 9 && pongLength <= 64) {
            NSMutableData *pongBody = [NSMutableData dataWithLength:(NSUInteger)pongLength];
            if (ZLReadExact(fd, pongBody.mutableBytes, pongBody.length)) {
                const uint8_t *pongBytes = pongBody.bytes;
                NSUInteger pongOffset = 0;
                uint32_t pongPacketID = 0;
                int pongShift = 0;
                BOOL pongIDComplete = NO;
                while (pongOffset < pongBody.length && pongShift < 35) {
                    uint8_t byte = pongBytes[pongOffset++];
                    pongPacketID |= ((uint32_t)(byte & 0x7F)) << pongShift;
                    if ((byte & 0x80) == 0) {
                        pongIDComplete = YES;
                        break;
                    }
                    pongShift += 7;
                }

                if (pongIDComplete && pongPacketID == 1 && pongBody.length - pongOffset == 8) {
                    uint64_t echoedPayload = 0;
                    for (NSUInteger index = 0; index < 8; index++) {
                        echoedPayload = (echoedPayload << 8) | pongBytes[pongOffset + index];
                    }
                    if (echoedPayload == pingPayloadValue) {
                        measuredLatency = (NSInteger)MAX(0, (NSProcessInfo.processInfo.systemUptime - pingStarted) * 1000.0);
                        latencyMethod = @"ping-pong";
                    }
                }
            }
        }
    }
    close(fd);

    return @{
        @"address": normalized,
        @"description": description ?: @"",
        @"version": [version[@"name"] description] ?: @"Unknown",
        @"online": players[@"online"] ?: @0,
        @"max": players[@"max"] ?: @0,
        @"latency": @(measuredLatency),
        @"latencyMethod": latencyMethod
    };
}

@end
