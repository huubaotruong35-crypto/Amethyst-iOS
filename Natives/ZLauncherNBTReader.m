#import "ZLauncherNBTReader.h"
#import <zlib.h>
#include <stdint.h>
#include <string.h>
#include <limits.h>

typedef struct {
    const uint8_t *bytes;
    NSUInteger length;
    NSUInteger offset;
} ZLNBTCursor;

static NSError *ZLNBTReturnError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"ZLauncherNBTReader"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey:message ?: @"The Minecraft world metadata is invalid."}];
}

static BOOL ZLNBTSkip(ZLNBTCursor *cursor, uint64_t count) {
    if (count > cursor->length || cursor->offset > cursor->length - (NSUInteger)count) return NO;
    cursor->offset += (NSUInteger)count;
    return YES;
}

static BOOL ZLNBTReadU8(ZLNBTCursor *cursor, uint8_t *value) {
    if (!ZLNBTSkip(cursor, 1)) return NO;
    *value = cursor->bytes[cursor->offset - 1];
    return YES;
}

static BOOL ZLNBTReadU16(ZLNBTCursor *cursor, uint16_t *value) {
    if (cursor->length - cursor->offset < 2) return NO;
    *value = ((uint16_t)cursor->bytes[cursor->offset] << 8) |
             (uint16_t)cursor->bytes[cursor->offset + 1];
    cursor->offset += 2;
    return YES;
}

static BOOL ZLNBTReadU32(ZLNBTCursor *cursor, uint32_t *value) {
    if (cursor->length - cursor->offset < 4) return NO;
    *value = ((uint32_t)cursor->bytes[cursor->offset] << 24) |
             ((uint32_t)cursor->bytes[cursor->offset + 1] << 16) |
             ((uint32_t)cursor->bytes[cursor->offset + 2] << 8) |
             (uint32_t)cursor->bytes[cursor->offset + 3];
    cursor->offset += 4;
    return YES;
}

static BOOL ZLNBTReadU64(ZLNBTCursor *cursor, uint64_t *value) {
    if (cursor->length - cursor->offset < 8) return NO;
    uint64_t result = 0;
    for (NSUInteger index = 0; index < 8; index++) {
        result = (result << 8) | cursor->bytes[cursor->offset + index];
    }
    cursor->offset += 8;
    *value = result;
    return YES;
}

static BOOL ZLNBTReadString(ZLNBTCursor *cursor, NSString **value) {
    uint16_t length = 0;
    if (!ZLNBTReadU16(cursor, &length) || cursor->length - cursor->offset < length) return NO;
    NSData *data = [NSData dataWithBytes:cursor->bytes + cursor->offset length:length];
    cursor->offset += length;
    NSString *string = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (string == nil) return NO;
    if (value) *value = string;
    return YES;
}

static BOOL ZLParseNBTCompound(ZLNBTCursor *cursor, NSUInteger depth, NSMutableDictionary *metadata);

static BOOL ZLParseNBTPayload(ZLNBTCursor *cursor, uint8_t type, NSUInteger depth, NSMutableDictionary *metadata) {
    if (depth > 64) return NO;
    uint32_t count = 0;
    uint8_t elementType = 0;
    uint64_t longValue = 0;

    switch (type) {
        case 1: return ZLNBTSkip(cursor, 1);
        case 2: return ZLNBTSkip(cursor, 2);
        case 3: return ZLNBTSkip(cursor, 4);
        case 4: return ZLNBTReadU64(cursor, &longValue);
        case 5: return ZLNBTSkip(cursor, 4);
        case 6: return ZLNBTSkip(cursor, 8);
        case 7:
            if (!ZLNBTReadU32(cursor, &count) || (int32_t)count < 0 || count > 16U * 1024U * 1024U) return NO;
            return ZLNBTSkip(cursor, count);
        case 8:
            return ZLNBTReadString(cursor, NULL);
        case 9:
            if (!ZLNBTReadU8(cursor, &elementType) || !ZLNBTReadU32(cursor, &count) ||
                (int32_t)count < 0 || count > 1000000U || elementType > 12 || (count > 0 && elementType == 0)) return NO;
            for (uint32_t index = 0; index < count; index++) {
                if (elementType == 10) {
                    if (!ZLParseNBTCompound(cursor, depth + 1, metadata)) return NO;
                } else if (!ZLParseNBTPayload(cursor, elementType, depth + 1, metadata)) {
                    return NO;
                }
            }
            return YES;
        case 10:
            return ZLParseNBTCompound(cursor, depth + 1, metadata);
        case 11:
            if (!ZLNBTReadU32(cursor, &count) || (int32_t)count < 0 || count > 4000000U) return NO;
            return ZLNBTSkip(cursor, (uint64_t)count * 4U);
        case 12:
            if (!ZLNBTReadU32(cursor, &count) || (int32_t)count < 0 || count > 2000000U) return NO;
            return ZLNBTSkip(cursor, (uint64_t)count * 8U);
        default:
            return NO;
    }
}

static BOOL ZLParseNBTNamedPayload(ZLNBTCursor *cursor,
                                   uint8_t type,
                                   NSString *name,
                                   NSUInteger depth,
                                   NSMutableDictionary *metadata) {
    if (depth > 64) return NO;
    if (type == 8) {
        NSString *value = nil;
        if (!ZLNBTReadString(cursor, &value)) return NO;
        if ([name isEqualToString:@"LevelName"] && value.length > 0) metadata[@"levelName"] = value;
        return YES;
    }
    if (type == 4) {
        uint64_t raw = 0;
        if (!ZLNBTReadU64(cursor, &raw)) return NO;
        if ([name isEqualToString:@"LastPlayed"]) {
            int64_t milliseconds = (int64_t)raw;
            if (milliseconds > 0) metadata[@"lastPlayed"] = @((NSTimeInterval)milliseconds / 1000.0);
        }
        return YES;
    }
    return ZLParseNBTPayload(cursor, type, depth + 1, metadata);
}

static BOOL ZLParseNBTCompound(ZLNBTCursor *cursor, NSUInteger depth, NSMutableDictionary *metadata) {
    if (depth > 64) return NO;
    for (NSUInteger item = 0; item < 1000000; item++) {
        uint8_t type = 0;
        if (!ZLNBTReadU8(cursor, &type)) return NO;
        if (type == 0) return YES;

        NSString *name = nil;
        if (type > 12 || !ZLNBTReadString(cursor, &name)) return NO;
        if (!ZLParseNBTNamedPayload(cursor, type, name, depth + 1, metadata)) return NO;
    }
    return NO;
}

static NSData *ZLDecompressGzip(NSData *compressed, NSError **error) {
    if (compressed.length == 0 || compressed.length > 16U * 1024U * 1024U || compressed.length > UINT_MAX) {
        if (error) *error = ZLNBTReturnError(1, @"The compressed level.dat file is empty or too large.");
        return nil;
    }

    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    stream.next_in = (Bytef *)compressed.bytes;
    stream.avail_in = (uInt)compressed.length;
    if (inflateInit2(&stream, 16 + MAX_WBITS) != Z_OK) {
        if (error) *error = ZLNBTReturnError(2, @"Unable to initialize gzip decompression.");
        return nil;
    }

    NSMutableData *output = [NSMutableData data];
    uint8_t buffer[32 * 1024];
    int result = Z_OK;
    while (result == Z_OK) {
        stream.next_out = buffer;
        stream.avail_out = (uInt)sizeof(buffer);
        result = inflate(&stream, Z_NO_FLUSH);
        NSUInteger produced = sizeof(buffer) - stream.avail_out;
        if (produced > 0) [output appendBytes:buffer length:produced];
        if (output.length > 16U * 1024U * 1024U) {
            result = Z_MEM_ERROR;
            break;
        }
    }
    inflateEnd(&stream);

    if (result != Z_STREAM_END || output.length == 0) {
        if (error) *error = ZLNBTReturnError(3, @"The level.dat gzip stream is invalid or exceeds the decompression limit.");
        return nil;
    }
    return output;
}

static BOOL ZLParseServerCompound(ZLNBTCursor *cursor, NSUInteger depth, NSMutableDictionary *server) {
    if (depth > 64) return NO;
    for (NSUInteger item = 0; item < 100000; item++) {
        uint8_t type = 0;
        if (!ZLNBTReadU8(cursor, &type)) return NO;
        if (type == 0) return YES;

        NSString *name = nil;
        if (type > 12 || !ZLNBTReadString(cursor, &name)) return NO;
        if ((type == 8) && ([name isEqualToString:@"name"] || [name isEqualToString:@"ip"])) {
            NSString *value = nil;
            if (!ZLNBTReadString(cursor, &value)) return NO;
            server[name] = value;
        } else if (!ZLParseNBTPayload(cursor, type, depth + 1, [NSMutableDictionary dictionary])) {
            return NO;
        }
    }
    return NO;
}

static NSArray<NSDictionary *> *ZLParseServerList(NSData *data, NSError **error) {
    ZLNBTCursor cursor = {data.bytes, data.length, 0};
    uint8_t rootType = 0;
    NSString *rootName = nil;
    if (!ZLNBTReadU8(&cursor, &rootType) || rootType != 10 || !ZLNBTReadString(&cursor, &rootName)) {
        if (error) *error = ZLNBTReturnError(6, @"The servers.dat NBT root is invalid.");
        return nil;
    }
    (void)rootName;

    NSMutableArray<NSDictionary *> *servers = [NSMutableArray array];
    BOOL foundServerList = NO;
    BOOL rootEnded = NO;
    for (NSUInteger item = 0; item < 100000; item++) {
        uint8_t type = 0;
        if (!ZLNBTReadU8(&cursor, &type)) break;
        if (type == 0) {
            rootEnded = YES;
            break;
        }

        NSString *name = nil;
        if (type > 12 || !ZLNBTReadString(&cursor, &name)) break;
        if (type == 9 && [name isEqualToString:@"servers"]) {
            uint8_t elementType = 0;
            uint32_t count = 0;
            if (!ZLNBTReadU8(&cursor, &elementType) || !ZLNBTReadU32(&cursor, &count) ||
                elementType != 10 || (int32_t)count < 0 || count > 10000U) {
                if (error) *error = ZLNBTReturnError(7, @"The servers list in servers.dat is malformed.");
                return nil;
            }
            foundServerList = YES;
            for (uint32_t index = 0; index < count; index++) {
                NSMutableDictionary *entry = [NSMutableDictionary dictionary];
                if (!ZLParseServerCompound(&cursor, 0, entry)) {
                    if (error) *error = ZLNBTReturnError(8, @"A server entry in servers.dat could not be parsed.");
                    return nil;
                }
                NSString *serverName = entry[@"name"];
                NSString *address = entry[@"ip"];
                if ([serverName isKindOfClass:NSString.class] && serverName.length > 0 &&
                    [address isKindOfClass:NSString.class] && address.length > 0) {
                    [servers addObject:@{@"name":serverName, @"address":address}];
                }
            }
        } else {
            NSMutableDictionary *unused = [NSMutableDictionary dictionary];
            if (!ZLParseNBTNamedPayload(&cursor, type, name, 0, unused)) {
                if (error) *error = ZLNBTReturnError(9, @"The servers.dat file contains an unsupported NBT field.");
                return nil;
            }
        }
    }

    if (!rootEnded || !foundServerList) {
        if (error) *error = ZLNBTReturnError(10, @"No valid servers list was found in servers.dat.");
        return nil;
    }
    return servers;
}

static void ZLAppendNBTU16(NSMutableData *data, uint16_t value) {
    uint8_t bytes[2] = {(uint8_t)(value >> 8), (uint8_t)value};
    [data appendBytes:bytes length:sizeof(bytes)];
}

static void ZLAppendNBTU32(NSMutableData *data, uint32_t value) {
    uint8_t bytes[4] = {(uint8_t)(value >> 24), (uint8_t)(value >> 16), (uint8_t)(value >> 8), (uint8_t)value};
    [data appendBytes:bytes length:sizeof(bytes)];
}

static BOOL ZLAppendNBTString(NSMutableData *data, NSString *string) {
    NSData *encoded = [(string ?: @"") dataUsingEncoding:NSUTF8StringEncoding];
    if (encoded == nil || encoded.length > UINT16_MAX) return NO;
    ZLAppendNBTU16(data, (uint16_t)encoded.length);
    [data appendData:encoded];
    return YES;
}

static BOOL ZLAppendNamedNBTString(NSMutableData *data, NSString *name, NSString *value) {
    uint8_t stringTag = 8;
    [data appendBytes:&stringTag length:1];
    return ZLAppendNBTString(data, name) && ZLAppendNBTString(data, value);
}

static NSData *ZLCompressGzip(NSData *input, NSError **error) {
    if (input.length == 0 || input.length > 4U * 1024U * 1024U || input.length > UINT_MAX) {
        if (error) *error = ZLNBTReturnError(11, @"The server list is empty or larger than the supported export limit.");
        return nil;
    }

    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    stream.next_in = (Bytef *)input.bytes;
    stream.avail_in = (uInt)input.length;
    if (deflateInit2(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
        if (error) *error = ZLNBTReturnError(12, @"Unable to initialize gzip compression.");
        return nil;
    }

    NSMutableData *output = [NSMutableData data];
    uint8_t buffer[32 * 1024];
    int result = Z_OK;
    while (result != Z_STREAM_END) {
        stream.next_out = buffer;
        stream.avail_out = (uInt)sizeof(buffer);
        result = deflate(&stream, Z_FINISH);
        if (result != Z_OK && result != Z_STREAM_END) break;
        NSUInteger produced = sizeof(buffer) - stream.avail_out;
        if (produced > 0) [output appendBytes:buffer length:produced];
        if (output.length > 8U * 1024U * 1024U) {
            result = Z_MEM_ERROR;
            break;
        }
    }
    deflateEnd(&stream);
    if (result != Z_STREAM_END || output.length == 0) {
        if (error) *error = ZLNBTReturnError(13, @"The server list could not be compressed.");
        return nil;
    }
    return output;
}

@implementation ZLauncherNBTReader

+ (BOOL)writeServerList:(NSArray<NSDictionary *> *)servers toPath:(NSString *)outputPath error:(NSError **)error {
    if (![servers isKindOfClass:NSArray.class] || servers.count > 10000 || outputPath.length == 0) {
        if (error) *error = ZLNBTReturnError(14, @"The server list or output path is invalid.");
        return NO;
    }

    NSMutableData *nbtData = [NSMutableData data];
    uint8_t compoundTag = 10;
    uint8_t listTag = 9;
    uint8_t byteTag = 1;
    uint8_t endTag = 0;

    [nbtData appendBytes:&compoundTag length:1];
    ZLAppendNBTU16(nbtData, 0); // Root compound name
    [nbtData appendBytes:&listTag length:1];
    if (!ZLAppendNBTString(nbtData, @"servers")) {
        if (error) *error = ZLNBTReturnError(15, @"The server list tag name could not be encoded.");
        return NO;
    }
    [nbtData appendBytes:&compoundTag length:1];
    ZLAppendNBTU32(nbtData, (uint32_t)servers.count);

    for (NSDictionary *server in servers) {
        NSString *name = [server[@"name"] isKindOfClass:NSString.class] ? server[@"name"] : @"Minecraft server";
        NSString *address = [server[@"address"] isKindOfClass:NSString.class] ? server[@"address"] : @"";
        if (name.length == 0 || address.length == 0 ||
            !ZLAppendNamedNBTString(nbtData, @"name", name) ||
            !ZLAppendNamedNBTString(nbtData, @"ip", address)) {
            if (error) *error = ZLNBTReturnError(16, @"A server name or address could not be encoded as valid NBT.");
            return NO;
        }
        [nbtData appendBytes:&byteTag length:1];
        if (!ZLAppendNBTString(nbtData, @"acceptTextures")) {
            if (error) *error = ZLNBTReturnError(17, @"The server settings tag could not be encoded.");
            return NO;
        }
        uint8_t askBeforeAccepting = 0;
        [nbtData appendBytes:&askBeforeAccepting length:1];
        [nbtData appendBytes:&endTag length:1];
    }
    [nbtData appendBytes:&endTag length:1];

    NSError *compressionError = nil;
    NSData *compressed = ZLCompressGzip(nbtData, &compressionError);
    if (compressed == nil) {
        if (error) *error = compressionError;
        return NO;
    }
    return [compressed writeToFile:outputPath options:NSDataWritingAtomic error:error];
}

+ (NSArray<NSDictionary *> *)readServerListAtPath:(NSString *)serversDatPath error:(NSError **)error {
    NSData *compressed = [NSData dataWithContentsOfFile:serversDatPath options:NSDataReadingMappedIfSafe error:error];
    if (compressed == nil) return nil;

    NSData *data = ZLDecompressGzip(compressed, error);
    if (data == nil) return nil;
    return ZLParseServerList(data, error);
}

+ (NSDictionary *)readWorldMetadataAtPath:(NSString *)levelDatPath error:(NSError **)error {
    NSData *compressed = [NSData dataWithContentsOfFile:levelDatPath options:NSDataReadingMappedIfSafe error:error];
    if (compressed == nil) return nil;

    NSData *data = ZLDecompressGzip(compressed, error);
    if (data == nil) return nil;

    ZLNBTCursor cursor = {data.bytes, data.length, 0};
    uint8_t rootType = 0;
    NSString *rootName = nil;
    NSMutableDictionary *metadata = [NSMutableDictionary dictionary];
    if (!ZLNBTReadU8(&cursor, &rootType) || rootType != 10 ||
        !ZLNBTReadString(&cursor, &rootName) ||
        !ZLParseNBTCompound(&cursor, 0, metadata)) {
        if (error) *error = ZLNBTReturnError(4, @"The level.dat NBT structure is malformed or unsupported.");
        return nil;
    }
    (void)rootName;

    if (![metadata[@"levelName"] isKindOfClass:NSString.class] || [metadata[@"levelName"] length] == 0) {
        if (error) *error = ZLNBTReturnError(5, @"The world name was not found in level.dat.");
        return nil;
    }
    return metadata;
}

@end
