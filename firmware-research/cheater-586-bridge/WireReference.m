#import "A2UIProbe.h"

// Independent wire-format check. No device, UI, or connection APIs.
int main(void) {
    @autoreleasepool {
        NSData *request = [[NSFileHandle fileHandleWithStandardInput] readDataToEndOfFile];
        NSDictionary *decoded = TIOA2UIDecode(request);
        NSDictionary *query = @{@"cmd": @"dashboard_config", @"payload": @{@"version": @1, @"value": @0}};
        if (![decoded[@"json"] isEqual:query] || ![decoded[@"type"] isEqual:@18] ||
            ![decoded[@"mode"] isEqual:@1] || ![decoded[@"sequence"] isEqual:@7392]) return 1;
        NSDictionary *item = @{@"id": @"turbo_ui_card_c586_scada", @"type": @"a2ui", @"name": @"FPS-SCADA", @"cheater_layout": @"scada-1"};
        NSDictionary *config = @{@"cheater_cards_v2": @"1", @"widgets_v2": @[item]};
        NSData *data = [NSJSONSerialization dataWithJSONObject:config options:0 error:NULL];
        NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSDictionary *reply = @{@"cmd": @"dashboard_config",
                                @"payload": @{@"version": @1, @"value": @0, @"data": json}};
        NSMutableData *frame = [TIOA2UIPacket(19, 7392, reply) mutableCopy];
        if (!frame) return 2;
        const uint8_t mode[] = {48, 2};
        [frame appendBytes:mode length:sizeof(mode)];
        [[NSFileHandle fileHandleWithStandardOutput] writeData:frame];
    }
    return 0;
}
