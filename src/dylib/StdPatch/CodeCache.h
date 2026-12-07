#import "StdPatch/StdPatch.h"
#import <mach-o/dyld.h>
#import <mach-o/getsect.h>
#import <mach-o/loader.h>

static inline const struct mach_header_64 *DPMainExecutableHeader(void) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const struct mach_header *image = _dyld_get_image_header(i);
        if (image && image->filetype == MH_EXECUTE) return (const struct mach_header_64 *)image;
    }
    return NULL;
}

static inline NSString *DPMainExecutableUUID(const struct mach_header_64 *header) {
    if (!header || header->magic != MH_MAGIC_64) return nil;
    const uint8_t *cursor = (const uint8_t *)(header + 1);
    const uint8_t *end = cursor + header->sizeofcmds;
    for (uint32_t i = 0; i < header->ncmds && cursor + sizeof(struct load_command) <= end; i++) {
        const struct load_command *cmd = (const struct load_command *)cursor;
        if (cmd->cmdsize < sizeof(struct load_command) || cursor + cmd->cmdsize > end) break;
        if (cmd->cmd == LC_UUID && cmd->cmdsize >= sizeof(struct uuid_command)) {
            const uint8_t *u = ((const struct uuid_command *)cmd)->uuid;
            return [NSString stringWithFormat:@"%02X%02X%02X%02X%02X%02X%02X%02X%02X%02X%02X%02X%02X%02X%02X%02X",
                u[0], u[1], u[2], u[3], u[4], u[5], u[6], u[7], u[8], u[9], u[10], u[11], u[12], u[13], u[14], u[15]];
        }
        cursor += cmd->cmdsize;
    }
    return nil;
}

static inline NSArray<NSNumber *> *DPCachedCodeOffsets(NSString *key, NSString *uuid) {
    if (!key.length || !uuid.length) return nil;
    NSDictionary *cache = [DPSettingsDefaults() dictionaryForKey:@"codeOffsets"];
    if (![cache isKindOfClass:NSDictionary.class] || ![cache[@"uuid"] isEqual:uuid]) return nil;
    id raw = cache[key];
    return [raw isKindOfClass:NSArray.class] ? raw : nil;
}

static inline void DPSaveCodeOffsets(NSString *key, NSString *uuid, NSArray<NSNumber *> *offsets) {
    if (!key.length || !uuid.length || !offsets.count) return;
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"company.thebrowser.dia"]) return;
    NSUserDefaults *defaults = DPSettingsDefaults();
    NSDictionary *existing = [defaults dictionaryForKey:@"codeOffsets"];
    NSMutableDictionary *cache = [existing isKindOfClass:NSDictionary.class] && [existing[@"uuid"] isEqual:uuid]
        ? [existing mutableCopy] : [NSMutableDictionary dictionaryWithObject:uuid forKey:@"uuid"];
    if ([cache[key] isEqual:offsets]) return;
    cache[key] = offsets;
    [defaults setObject:cache forKey:@"codeOffsets"];
}
