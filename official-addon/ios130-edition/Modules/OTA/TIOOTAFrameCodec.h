#import <Foundation/Foundation.h>

static inline BOOL TIOOTAReadVar(const uint8_t *bytes, NSUInteger length, NSUInteger *offset, uint64_t *value) {
    *value = 0;
    for (unsigned index = 0; index < 5; index++) {
        if (*offset >= length) return NO;
        uint8_t byte = bytes[(*offset)++];
        if (index == 4 && (byte & 0xf0)) return NO;
        *value |= (uint64_t)(byte & 127) << (index * 7);
        if (!(byte & 128)) return index == 0 || byte != 0;
    }
    return NO;
}

// The legacy path leaves tag 5 uninterpreted. The 609 observer accepts the observed zero value.
static inline NSDictionary *TIOOTADecodeFrame(NSData *data, BOOL requireZeroTag5) {
    if (![data isKindOfClass:NSData.class] || data.length < 4 || data.length > 65536) return nil;
    const uint8_t *bytes = data.bytes;
    NSUInteger offset = 0;
    unsigned seen = 0;
    uint64_t version = 0, type = 0;
    NSData *json = [NSData data], *binary = [NSData data];
    while (offset < data.length) {
        uint64_t key, value;
        if (!TIOOTAReadVar(bytes, data.length, &offset, &key)) return nil;
        unsigned tag = (unsigned)(key >> 3), wire = key & 7;
        if (tag < 1 || tag > 6 || (seen & (1u << tag))) return nil;
        seen |= 1u << tag;
        if (tag == 3 || tag == 4) {
            if (wire != 2 || !TIOOTAReadVar(bytes, data.length, &offset, &value) ||
                value > data.length - offset) return nil;
            NSData *field = [data subdataWithRange:NSMakeRange(offset, (NSUInteger)value)];
            if (tag == 3) json = field;
            else binary = field;
            offset += (NSUInteger)value;
        } else {
            if (wire != 0 || !TIOOTAReadVar(bytes, data.length, &offset, &value)) return nil;
            if (tag == 1) version = value;
            if (tag == 2) type = value;
            if ((tag == 6 || (requireZeroTag5 && tag == 5)) && value != 0) return nil;
        }
    }
    if (version != 1 || !type) return nil;
    id body = json.length ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil] : @{};
    if (![body isKindOfClass:NSDictionary.class] && ![body isKindOfClass:NSArray.class]) return nil;
    return @{@"type": @(type), @"json": body, @"binary": binary};
}
