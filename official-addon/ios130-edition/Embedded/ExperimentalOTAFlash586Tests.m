#import "ExperimentalOTAFlash586.h"
#import "ExperimentalOTA586.h"
#import <CommonCrypto/CommonDigest.h>
#include <assert.h>
static void V(NSMutableData *d,NSUInteger n){do{uint8_t b=n&127;n>>=7;if(n)b|=128;[d appendBytes:&b length:1];}while(n);}
static NSData *F(NSUInteger type,id json,NSData *binary){NSMutableData *d=[NSMutableData new];V(d,8);V(d,1);V(d,16);V(d,type);if(json){NSData *j=[NSJSONSerialization dataWithJSONObject:json options:0 error:nil];V(d,26);V(d,j.length);[d appendData:j];}if(binary){V(d,34);V(d,binary.length);[d appendData:binary];}return d;}
static TIOOTA586Gate *Ready(NSURL *dir){TIOOTA586Gate *g=[TIOOTA586Gate new];NSError *e=nil;assert([g prepareDirectory:dir device:@"TEST_DEVICE" uptime:10 error:&e]);return g;}

static void CheckReceiptCoverage(TIOOTA586Gate *gate, NSDictionary<NSString *, NSData *> *files) {
    // New receipts count as accepted slices. Bytes count only once per file.
    const struct { NSString * __unsafe_unretained file; NSUInteger start, length, covered; } cases[] = {
        {@"nuttx_ap.bin", 8, 8, 8},
        {@"nuttx_ap.bin", 0, 4, 12},   // out of order, with a gap
        {@"nuttx_ap.bin", 2, 8, 16},   // fill gap, overlap both sides
        {@"nuttx_ap.bin", 6, 2, 16},   // contained
        {@"nuttx_ap.bin", 8, 8, 16},   // identical range, new receipt
        {@"nuttx_ap.bin", 12, 8, 20},  // partial overlap
        {@"nuttx_bth.bin", 0, 4, 24},  // same offset, different file
    };
    TIOOTA586Receipt previous = nil;
    for (NSUInteger i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        NSString *name = cases[i].file;
        NSRange range = NSMakeRange(cases[i].start, cases[i].length);
        NSData *part = [files[name] subdataWithRange:range];
        NSData *frame = F(7, @{@"Name":name, @"Start":@(range.location), @"Size":@(range.length)}, part);
        TIOOTA586Receipt current = nil;
        assert([gate check:frame device:@"TEST_DEVICE" uptime:14 receipt:&current] && current);
        if (previous) { previous(@YES); previous(@NO); }
        NSDictionary *pending = gate.status;
        assert([pending[@"pendingHost"] boolValue] && gate.currentStage == 2);
        assert([pending[@"validatedSlices"] unsignedIntegerValue] == i);
        assert([pending[@"validatedSliceBytes"] unsignedIntegerValue] == (i ? cases[i - 1].covered : 0));
        current(@YES);
        current(@YES);
        current(@NO);
        NSDictionary *accepted = gate.status;
        assert(![accepted[@"pendingHost"] boolValue] && gate.currentStage == 2);
        assert([accepted[@"validatedSlices"] unsignedIntegerValue] == i + 1);
        assert([accepted[@"validatedSliceBytes"] unsignedIntegerValue] == cases[i].covered);
        previous = current;
    }
}

int main(int argc,const char **argv){@autoreleasepool{
    assert(argc==3);NSURL *dir=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
    NSURL *previous=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
    // The 586 host names the extraction directory after the OS version, not the ZIP.
    assert([TIOOTA586PayloadsDirectory().lastPathComponent isEqual:@"Strix_OS_1.0.8.13"]);
    assert([TIOOTA586PayloadsDirectory().URLByDeletingLastPathComponent.path hasSuffix:@"/Library/Application Support/ota"]);
    assert(!TIOOTA586CheckPayloadsDirectory(previous,nil));
    assert(TIOOTA586AutoUpdateDisabled(@{@"test_ota_firmware_auto_update":@"false"}));assert(TIOOTA586AutoUpdateDisabled(@{@"test_ota_firmware_auto_update":@NO}));
    for(id v in @[@"true",@YES,@0,@1,@"unknown",NSNull.null])assert(!TIOOTA586AutoUpdateDisabled(@{@"test_ota_firmware_auto_update":v}));assert(!TIOOTA586AutoUpdateDisabled(@{}));assert(!TIOOTA586AutoUpdateDisabled(@{@"one_ota_firmware_auto_update":@"false",@"two_ota_firmware_auto_update":@"true"}));
    NSDictionary *files=TIOOTA586CheckPayloadsDirectory(dir,nil);assert(files.count==24);NSArray *manifest=[NSJSONSerialization JSONObjectWithData:files[@"OtaFileInfo.json"] options:0 error:nil];
    assert(manifest.count==23);
    for(NSDictionary *row in manifest){assert([files[row[@"Name"]] isKindOfClass:NSData.class]);assert([row[@"Size"] unsignedIntegerValue]==[files[row[@"Name"]] length]);
        unsigned char md[CC_MD5_DIGEST_LENGTH];CC_MD5([files[row[@"Name"]] bytes],(CC_LONG)[files[row[@"Name"]] length],md);
        NSMutableString *hex=[NSMutableString new];for(int i=0;i<CC_MD5_DIGEST_LENGTH;i++)[hex appendFormat:@"%02x",md[i]];
        assert([hex isEqualToString:row[@"Md5"]]);
        if([row[@"Name"] isEqual:@"nuttx_ap.bin"])assert([row[@"Size"] unsignedIntegerValue]==9470088);
    }
    NSData *start=F(4,@{@"Mode":@2},nil),*version=F(5,@{@"OtaVersion":@"Strix OS 1.0.8.13"},nil),*info=F(6,manifest,nil);
    TIOOTA586Gate *g=[TIOOTA586Gate new];assert(![g allows:start device:@"TEST_DEVICE" uptime:10]);assert(![g allows:info device:@"TEST_DEVICE" uptime:10]);
     assert([g allows:F(1,nil,nil) device:@"TEST_DEVICE" uptime:10]);assert([g allows:F(2,nil,nil) device:@"TEST_DEVICE" uptime:10]);assert([g allows:F(3,@{@"OtaSize":@11382975},nil) device:@"TEST_DEVICE" uptime:10]);
    assert([g.status[@"failure"] length]>0);
    assert([g allows:F(11,nil,nil) device:@"TEST_DEVICE" uptime:10]);
    assert(![g allows:F(11,@{@"Mode":@2},nil) device:@"TEST_DEVICE" uptime:10]);
    assert(![g allows:F(11,nil,[NSData dataWithBytes:"x" length:1]) device:@"TEST_DEVICE" uptime:10]);
    for(NSUInteger t=4;t<256;t++)if(t!=11)assert(![g allows:F(t,nil,nil) device:@"TEST_DEVICE" uptime:10]);
    g=Ready(dir);assert(![g allows:start device:@"OTHER_DEVICE" uptime:11]);assert(![g allows:F(4,@{@"Mode":@1},nil) device:@"TEST_DEVICE" uptime:11]);assert([g cancel]);assert(![g allows:start device:@"TEST_DEVICE" uptime:11]);
    g=Ready(dir);assert(![g allows:start device:@"TEST_DEVICE" uptime:910]);assert(![g.status[@"authorized"] boolValue]);
    g=Ready(dir);assert([g allows:start device:@"TEST_DEVICE" uptime:11]);assert(![g cancel]);assert(![g allows:info device:@"TEST_DEVICE" uptime:12]);assert([g.status[@"stage"] intValue]==3);
    g=Ready(dir);assert([g allows:start device:@"TEST_DEVICE" uptime:11]);assert([g allows:version device:@"TEST_DEVICE" uptime:12]);assert([g allows:info device:@"TEST_DEVICE" uptime:13]);
    TIOOTA586Gate *recovery=Ready(dir);assert([recovery allows:start device:@"TEST_DEVICE" uptime:11]);
    assert([recovery allows:version device:@"TEST_DEVICE" uptime:12]);assert([recovery allows:info device:@"TEST_DEVICE" uptime:13]);
    NSDictionary *boot=@{@"OsVersion":TIOOTA586DecodeFrame(version)[@"json"][@"OtaVersion"],@"OtaValidationConfirmed":@YES,@"OtaValidationState":@"idle"};
    NSDictionary *(^ble)(NSString *,NSString *)=^NSDictionary *(NSString *device,NSString *state){return @{@"eventType":@"bleStateChange",@"device":@{@"id":device},@"newState":state};};
    NSDictionary *(^reply)(NSString *,NSUInteger,id)=^NSDictionary *(NSString *device,NSUInteger type,id body){return @{@"eventType":@"messageReceived",@"message":@{@"deviceId":device,@"businessId":@9,@"payload":F(type,body,nil)}};};
    [recovery observeEvent:ble(@"TEST_DEVICE",@"disconnected") uptime:14];
    [recovery observeEvent:ble(@"TEST_DEVICE",@"clientReady") uptime:15];
    assert(![recovery recoveryAllowed:@"TEST_DEVICE" uptime:100]);
    assert(recovery.currentStage == 3);
    assert(![recovery allows:info device:@"TEST_DEVICE" uptime:16]);
    TIOOTA586Receipt ack = nil;
    TIOOTA586Gate *waiting = Ready(dir);
    assert([waiting check:start device:@"TEST_DEVICE" uptime:11 receipt:&ack]);
    assert(ack && waiting.currentStage == 4 && ![waiting cancel]);
    [waiting observeEvent:ble(@"OTHER",@"disconnected") uptime:12];
    [waiting observeEvent:ble(@"OTHER",@"clientReady") uptime:13];
    assert(waiting.currentStage == 4);
    ack(@YES); assert(waiting.currentStage == 2);
    [waiting observeEvent:@{@"eventType":@"bleStateChange",@"newState":@"disconnected"} uptime:14];
    assert(waiting.currentStage == 3);
    waiting = Ready(dir);
    assert([waiting check:start device:@"TEST_DEVICE" uptime:11 receipt:&ack]);
    ack(@{@"success":@NO}); ack(@YES); assert(waiting.currentStage == 3);
    NSDictionary *anonymousDown = @{@"eventType":@"bleStateChange",@"newState":@"disconnected"};
    waiting = Ready(dir);
    assert([waiting check:start device:@"TEST_DEVICE" uptime:11 receipt:&ack]);
    [waiting observeEvent:anonymousDown uptime:12];
    ack(@YES);
    assert(waiting.currentStage == 3 && ![waiting.status[@"pendingHost"] boolValue]);
    waiting = Ready(dir);
    assert([waiting allows:start device:@"TEST_DEVICE" uptime:11]);
    assert(![waiting allows:[NSData data] device:@"TEST_DEVICE" uptime:12]);
    assert(waiting.currentStage == 3);
    recovery = Ready(dir);
    assert([recovery allows:start device:@"TEST_DEVICE" uptime:11]);
    assert([recovery allows:version device:@"TEST_DEVICE" uptime:12]);
    assert([recovery allows:info device:@"TEST_DEVICE" uptime:13]);
    CheckReceiptCoverage(recovery, files);
    waiting = Ready(dir);
    assert([waiting allows:start device:@"TEST_DEVICE" uptime:11]);
    assert([waiting allows:version device:@"TEST_DEVICE" uptime:12]);
    assert([waiting allows:info device:@"TEST_DEVICE" uptime:13]);
    NSData *part = [files[@"nuttx_ap.bin"] subdataWithRange:NSMakeRange(0,1)];
    NSData *slice = F(7,@{@"Name":@"nuttx_ap.bin",@"Start":@0,@"Size":@1},part);
    assert([waiting check:slice device:@"TEST_DEVICE" uptime:14 receipt:&ack]);
    assert([waiting.status[@"validatedSliceBytes"] integerValue] == 0);
    ack(@1); ack(@YES);
    assert(waiting.currentStage == 3 && [waiting.status[@"validatedSliceBytes"] integerValue] == 0);
    for(NSDictionary *row in manifest){NSString *name=row[@"Name"];NSData *file=files[name];for(NSUInteger at=0;at<file.length;at+=51200){NSUInteger size=MIN((NSUInteger)51200,file.length-at);NSData *part=[file subdataWithRange:NSMakeRange(at,size)];assert([recovery allows:F(7,@{@"Name":name,@"Start":@(at),@"Size":@(size)},part) device:@"TEST_DEVICE" uptime:20]);assert([recovery allows:F(7,@{@"Name":name,@"Start":@(at),@"Size":@(size)},part) device:@"TEST_DEVICE" uptime:20]);}}
    assert([recovery.status[@"validatedSliceBytes"] isEqual:recovery.status[@"payloadBytes"]]);
    [recovery observeEvent:reply(@"TEST_DEVICE",1,boot) uptime:20];
    [recovery observeEvent:ble(@"OTHER_DEVICE",@"disconnected") uptime:30];
    [recovery observeEvent:ble(@"TEST_DEVICE",@"clientReady") uptime:40];
    assert(![recovery recoveryAllowed:@"TEST_DEVICE" uptime:100]);
    assert(![recovery releaseDevice:@"TEST_DEVICE" uptime:100 error:nil]);
    [recovery observeEvent:ble(@"TEST_DEVICE",@"disconnected") uptime:101];
    [recovery observeEvent:ble(@"OTHER_DEVICE",@"clientReady") uptime:102];
    assert(![recovery recoveryAllowed:@"TEST_DEVICE" uptime:104]);
    [recovery observeEvent:ble(@"TEST_DEVICE",@"clientReady") uptime:103];
    assert(![recovery recoveryAllowed:@"TEST_DEVICE" uptime:104]);
    assert(![recovery requestReadback:1 device:@"OTHER_DEVICE" uptime:105]);
    NSUUID *first = [recovery requestReadback:1 device:@"TEST_DEVICE" uptime:105];
    assert(first && [recovery requestReadback:11 device:@"TEST_DEVICE" uptime:105] == first);
    [recovery readbackResult:first type:1 accepted:YES];
    [recovery readbackResult:first type:11 accepted:NO];
    [recovery readbackResult:first type:11 accepted:YES];
    [recovery observeEvent:reply(@"TEST_DEVICE",1,boot) uptime:106];
    [recovery observeEvent:reply(@"TEST_DEVICE",11,@{@"Result":@YES}) uptime:107];
    assert(![recovery transferIdleConfirmedAt:108]);
    assert(![recovery requestReadback:1 device:@"TEST_DEVICE" uptime:165]);
    assert(![recovery requestReadback:1 device:@"TEST_DEVICE" uptime:166]);
    [recovery observeEvent:ble(@"TEST_DEVICE",@"disconnected") uptime:167];
    [recovery observeEvent:ble(@"TEST_DEVICE",@"clientReady") uptime:168];
    NSUUID *second = [recovery requestReadback:1 device:@"TEST_DEVICE" uptime:170];
    assert(second && second != first);
    [recovery observeEvent:reply(@"TEST_DEVICE",11,@{@"Result":@YES}) uptime:171];
    assert([recovery requestReadback:11 device:@"TEST_DEVICE" uptime:172] == second);
    [recovery observeEvent:reply(@"OTHER_DEVICE",1,boot) uptime:173];
    [recovery readbackResult:second type:1 accepted:YES];
    [recovery observeEvent:reply(@"TEST_DEVICE",1,boot) uptime:174];
    [recovery observeEvent:reply(@"TEST_DEVICE",11,@{@"Result":@YES}) uptime:175];
    assert(![recovery transferIdleConfirmedAt:176]);
    [recovery readbackResult:second type:11 accepted:YES];
    [recovery readbackResult:first type:1 accepted:NO];
    assert([recovery transferIdleConfirmedAt:230]);
    assert(![recovery transferIdleConfirmedAt:231]);
    assert(![recovery releaseDevice:@"TEST_DEVICE" uptime:231 error:nil]);
    [recovery observeEvent:ble(@"TEST_DEVICE",@"disconnected") uptime:232];
    [recovery observeEvent:ble(@"TEST_DEVICE",@"clientReady") uptime:233];
    NSUUID *third = [recovery requestReadback:1 device:@"TEST_DEVICE" uptime:236];
    assert(third && [recovery requestReadback:11 device:@"TEST_DEVICE" uptime:236] == third);
    [recovery readbackResult:third type:1 accepted:YES];
    [recovery readbackResult:third type:11 accepted:YES];
    [recovery observeEvent:reply(@"TEST_DEVICE",1,boot) uptime:237];
    [recovery observeEvent:reply(@"TEST_DEVICE",11,@{@"Result":@YES}) uptime:238];
    assert([recovery transferIdleConfirmedAt:238]);
    [recovery observeEvent:reply(@"TEST_DEVICE",11,@{@"Result":@NO}) uptime:239];
    assert(![recovery transferIdleConfirmedAt:239]);
    [recovery observeEvent:reply(@"TEST_DEVICE",11,@{@"Result":@YES}) uptime:240];
    assert(![recovery releaseDevice:@"OTHER_DEVICE" uptime:240 error:nil]);
    assert(![recovery releaseDevice:@"TEST_DEVICE" uptime:240 error:nil]);
    assert(![recovery requestReadback:1 device:@"TEST_DEVICE" uptime:241]);
    for (NSUInteger attempt = 0; attempt < 2; attempt++) {
        NSTimeInterval t = 250 + 10 * attempt;
        [recovery observeEvent:ble(@"TEST_DEVICE",@"disconnected") uptime:t];
        [recovery observeEvent:ble(@"TEST_DEVICE",@"clientReady") uptime:t+1];
        NSUUID *round = [recovery requestReadback:1 device:@"TEST_DEVICE" uptime:t+4];
        assert(round && [recovery requestReadback:11 device:@"TEST_DEVICE" uptime:t+4] == round);
        [recovery readbackResult:third type:1 accepted:NO];
        [recovery readbackResult:round type:1 accepted:YES];
        [recovery readbackResult:round type:11 accepted:YES];
        if (!attempt) [recovery observeEvent:reply(@"TEST_DEVICE",1,@{}) uptime:t+5];
        [recovery observeEvent:reply(@"TEST_DEVICE",1,boot) uptime:t+6];
        [recovery observeEvent:reply(@"TEST_DEVICE",11,@{@"Result":@YES}) uptime:t+7];
        [recovery observeEvent:reply(@"TEST_DEVICE",11,@{@"Result":@YES}) uptime:t+8];
        assert([recovery transferIdleConfirmedAt:t+9] == (attempt == 1));
        assert(![recovery freshBoot:t+9]);
        assert(![recovery releaseDevice:@"TEST_DEVICE" uptime:t+9 error:nil]);
    }
    assert(recovery.currentStage == 2 && ![recovery cancel]);
    assert(TIOOTA586FileCallBlocked(@"rayneonet_sendFile",0));
    assert(TIOOTA586FileCallBlocked(@"rayneonet_sendFile",1));
    assert(TIOOTA586FileCallBlocked(@"startDownloadOTAPackageAndPushToGlasses",2));
    assert(TIOOTA586FileCallBlocked(nil,0));
    TIOOTA586Gate *failed=Ready(dir);assert([failed allows:start device:@"TEST_DEVICE" uptime:11]);
    assert(![failed allows:info device:@"TEST_DEVICE" uptime:12]);
    [failed observeEvent:ble(@"TEST_DEVICE",@"disconnected") uptime:20];[failed observeEvent:ble(@"TEST_DEVICE",@"clientReady") uptime:21];
    assert(![failed releaseDevice:@"TEST_DEVICE" uptime:100 error:nil]);
    NSUInteger slices=0,total=0;
    for(NSDictionary *row in manifest){NSString *name=row[@"Name"];NSData *file=files[name];for(NSUInteger at=0;at<file.length;at+=51200){NSUInteger size=MIN((NSUInteger)51200,file.length-at);NSData *part=[file subdataWithRange:NSMakeRange(at,size)];assert([g allows:F(7,@{@"Name":name,@"Start":@(at),@"Size":@(size)},part) device:@"TEST_DEVICE" uptime:20]);slices++;total+=size;}}
    assert([g.status[@"validatedSlices"] unsignedIntegerValue]==slices);assert([g.status[@"validatedSliceBytes"] unsignedIntegerValue]==total);
    for(NSString *name in files){if([name isEqual:@"OtaFileInfo.json"])continue;
        TIOOTA586Gate *probe=Ready(dir);assert([probe allows:start device:@"TEST_DEVICE" uptime:11]);assert([probe allows:version device:@"TEST_DEVICE" uptime:12]);assert([probe allows:info device:@"TEST_DEVICE" uptime:13]);
        uint8_t byte=((const uint8_t *)[files[name] bytes])[0]^1;
        assert(![probe allows:F(7,@{@"Name":name,@"Start":@0,@"Size":@1},[NSData dataWithBytes:&byte length:1]) device:@"TEST_DEVICE" uptime:14]);
    }
    NSArray *previousManifest=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[previous URLByAppendingPathComponent:@"OtaFileInfo.json"]] options:0 error:nil];assert(previousManifest.count==23);
    TIOOTA586Gate *oldGate=Ready(dir);assert([oldGate allows:start device:@"TEST_DEVICE" uptime:11]);assert([oldGate allows:version device:@"TEST_DEVICE" uptime:12]);assert(![oldGate allows:F(6,previousManifest,nil) device:@"TEST_DEVICE" uptime:13]);
    assert([g.status[@"payloadBytes"] unsignedIntegerValue] == total && g.currentStage == 2);
    [g observeEvent:anonymousDown uptime:21];
    [g observeEvent:ble(@"TEST_DEVICE",@"clientReady") uptime:25];
    assert(g.currentStage == 3 && ![g recoveryAllowed:@"TEST_DEVICE" uptime:100]);
    g=Ready(dir);assert([g allows:start device:@"TEST_DEVICE" uptime:11]);
    assert([g allows:version device:@"TEST_DEVICE" uptime:12]);assert([g allows:info device:@"TEST_DEVICE" uptime:13]);
    NSData *ap=files[@"nuttx_ap.bin"];NSMutableData *bad=[[ap subdataWithRange:NSMakeRange(0,51200)] mutableCopy];((uint8_t *)bad.mutableBytes)[50]^=1;
    assert(![g allows:F(7,@{@"Name":@"nuttx_ap.bin",@"Start":@0,@"Size":@51200},bad) device:@"TEST_DEVICE" uptime:21]);assert([g.status[@"stage"] intValue]==3);
    assert([g allows:F(11,nil,nil) device:@"TEST_DEVICE" uptime:22]);assert([g.status[@"stage"] intValue]==3);
    g=Ready(dir);assert([g allows:start device:@"TEST_DEVICE" uptime:11]);assert([g allows:version device:@"TEST_DEVICE" uptime:12]);NSMutableArray *old=[manifest mutableCopy];for(NSUInteger i=0;i<old.count;i++){if([old[i][@"Name"] isEqual:@"nuttx_ap.bin"]){NSMutableDictionary *row=[old[i] mutableCopy];row[@"Md5"]=@"9156b9419c3557e9bd72dc61692d0b4b";old[i]=row;}}assert(![g allows:F(6,old,nil) device:@"TEST_DEVICE" uptime:13]);
    for(NSDictionary *badRange in @[@{@"Name":@"../nuttx_ap.bin",@"Start":@0,@"Size":@1},@{@"Name":@"nuttx_ap.bin",@"Start":@(-1),@"Size":@1},@{@"Name":@"nuttx_ap.bin",@"Start":@0,@"Size":@YES},@{@"Name":@"nuttx_ap.bin",@"Start":@9470087,@"Size":@2}]){
        g=Ready(dir); assert([g allows:start device:@"TEST_DEVICE" uptime:11]);
        assert([g allows:version device:@"TEST_DEVICE" uptime:12]); assert([g allows:info device:@"TEST_DEVICE" uptime:13]);
        NSUInteger count = [badRange[@"Size"] unsignedIntegerValue];
        NSData *actual = [ap subdataWithRange:NSMakeRange(0,count)];
        assert([g allows:F(7,@{@"Name":@"nuttx_ap.bin",@"Start":@0,@"Size":@(count)},actual) device:@"TEST_DEVICE" uptime:14]);
        assert(![g allows:F(7,badRange,actual) device:@"TEST_DEVICE" uptime:15]);
    }
    NSMutableData *dup=[start mutableCopy];V(dup,16);V(dup,4);assert(!TIOOTA586DecodeFrame(dup));assert(!TIOOTA586DecodeFrame([NSData dataWithBytes:"\x08\x81\x00\x10\x04" length:5]));
    assert(TIOOTA586IsEmptyVersionQuery(TIOOTA586EncodeFrame(1,nil,nil)));
    assert(!TIOOTA586Build());assert(!TIOOTA586Protected());assert(!TIOOTA586Authorize(nil,nil,0,0,NULL));
    NSLog(@"PASS: closed by default, 900s grant, device binding, Mode 2 only, version/manifest ordering, all %lu slices (%lu bytes) match frozen T10813 R3 layout1, old manifest and changed chunks rejected; no device IO",(unsigned long)slices,(unsigned long)total);
}return 0;}
