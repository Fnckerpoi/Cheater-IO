#import "ExperimentalOTAFlash586.h"
#import "ExperimentalOTA586.h"
#import "ExperimentalOTAFeed586.h"
#import "HostCompatibility.h"
#import <mach-o/dyld.h>
#import <CommonCrypto/CommonDigest.h>
#import <fcntl.h>
#import <errno.h>
#import <sys/stat.h>
#import <unistd.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#if defined(CHEATER_OTA586) && TARGET_OS_IPHONE
#import "TurboAssistant-Swift.h"
#elif defined(CHEATER_OTA586_TEST_HOOKS) && defined(CHEATER_OTA586)
@interface TIODashboard586Query : NSObject
+ (uint32_t)recoverySequence:(NSData *)data;
+ (NSInteger)recoveryReply:(NSData *)data expected:(uint32_t)sequence;
@end
#endif

// Port of ios107-edition/ExperimentalOTAFlash.m to the 1.1.1(586) host with the
// pinned values of the T10813-CROWN-R3-layout1 candidate from
// ExperimentalOTA.swift (OTALocalArchive.layout1). Same unified principle: the
// official host drives all business-9 transfer frames; this gate only lets
// frames through that match the staged candidate byte for byte. Stock and R3
// share the same version. Manual release also requires fresh R3 functionality.

static const NSUInteger FrameMax = 65536;
static const NSUInteger SliceMax = 51200;
static const NSUInteger OtaSize = 11382975;     // T10813-CROWN-R3-layout1 ZIP bytes
static const NSUInteger ManifestRows = 23;
static NSString * const OtaVersion = @"Strix OS 1.0.8.13";
static NSString * const ManifestName = @"OtaFileInfo.json";
static NSString * const ErrorDomain = @"TIOOTA586";
static const NSTimeInterval ArmWindow = 900;    // stage 1 -> type 4 deadline
static const NSTimeInterval DeviceWindow = 120; // fresh version readback
static const NSTimeInterval PreflightWindow = 15;

#pragma mark - Frame codec

static id Error(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:ErrorDomain code:1
                          userInfo:@{NSLocalizedDescriptionKey: message}];
    return nil;
}

static BOOL Number(id n, NSUInteger *out) {
    if (![n isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)n) == CFBooleanGetTypeID() ||
        CFNumberIsFloatType((__bridge CFNumberRef)n) || [n longLongValue] < 0) return NO;
    uint64_t v = [n unsignedLongLongValue];
    if (v > UINT32_MAX) return NO;
    *out = (NSUInteger)v; return YES;
}

static BOOL Var(const uint8_t *b, NSUInteger n, NSUInteger *at, uint64_t *v) {
    *v = 0;
    for (unsigned i = 0; i < 5; ++i) {
        if (*at >= n) return NO;
        uint8_t x = b[(*at)++];
        if (i == 4 && (x & 0xf0)) return NO;
        *v |= (uint64_t)(x & 127) << (i * 7);
        if (!(x & 128)) return i == 0 || x != 0;
    }
    return NO;
}

// Same wire contract as ios107-edition TIOOTAFrame. Unknown tags are rejected,
// not skipped.
NSDictionary *TIOOTA586DecodeFrame(NSData *data) {
    if (![data isKindOfClass:NSData.class] || data.length < 4 || data.length > FrameMax) return nil;
    const uint8_t *b = data.bytes; NSUInteger at = 0; unsigned seen = 0;
    uint64_t version = 0, type = 0; NSData *json = [NSData data], *binary = [NSData data];
    while (at < data.length) {
        uint64_t key, v;
        if (!Var(b, data.length, &at, &key)) return nil;
        unsigned tag = (unsigned)(key >> 3), wire = key & 7;
        if (tag < 1 || tag == 5 || tag > 6 || (seen & (1u << tag))) return nil;
        seen |= 1u << tag;
        if (tag == 3 || tag == 4) {
            if (wire != 2 || !Var(b, data.length, &at, &v) || v > data.length - at) return nil;
            if (tag == 3) json = [data subdataWithRange:NSMakeRange(at, (NSUInteger)v)];
            else binary = [data subdataWithRange:NSMakeRange(at, (NSUInteger)v)];
            at += (NSUInteger)v;
        } else {
            if (wire != 0 || !Var(b, data.length, &at, &v)) return nil;
            if (tag == 1) version = v;
            if (tag == 2) type = v;
            if (tag == 6 && v != 0) return nil;
        }
    }
    if (version != 1 || !type) return nil;
    id obj = json.length ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil] : @{};
    if (![obj isKindOfClass:NSDictionary.class] && ![obj isKindOfClass:NSArray.class]) return nil;
    return @{@"type": @(type), @"json": obj, @"binary": binary};
}

NSData *TIOOTA586EncodeFrame(NSUInteger type, NSData *json, NSData *binary) {
    if (!type || type > UINT32_MAX) return nil;
    NSMutableData *d = [NSMutableData dataWithCapacity:16];
    const uint8_t head[] = {0x08, 0x01, 0x10}; // tag 1 varint version=1, tag 2 wire 0
    [d appendBytes:head length:3];
    uint64_t t = type;
    while (YES) {
        uint8_t byte = t & 0x7f;
        t >>= 7;
        [d appendBytes:&byte length:1];
        if (!t) break;
        uint8_t *m = (uint8_t *)d.mutableBytes;
        m[d.length - 1] |= 0x80;
    }
    void (^field)(uint8_t tag, NSData *value) = ^(uint8_t tag, NSData *value) {
        if (!value.length) return;
        uint64_t n = value.length;
        uint8_t varint[5]; unsigned count = 0;
        while (YES) {
            varint[count] = n & 0x7f; n >>= 7;
            if (!n) break;
            varint[count++] |= 0x80;
        }
        uint8_t key = tag << 3 | 2;
        [d appendBytes:&key length:1];
        [d appendBytes:varint length:count + 1];
        [d appendData:value];
    };
    field(3, json);
    field(4, binary);
    if (d.length < 4 || d.length > FrameMax) return nil;
    return d;
}

#pragma mark - Pinned payloads

// T10813-CROWN-R3-layout1 members, pinned from ExperimentalOTA.swift
// (OTALocalArchive.layout1). name -> @[bytes, sha256]. The manifest row set
// must equal the payload rows below; nothing else may be staged.
static NSDictionary<NSString *, NSArray *> *PayloadPins(void) {
    static NSDictionary *pins;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pins = @{
            @"OtaFileInfo.json": @[@4982, @"cce8f5614b692a00fd45a1efb4c1c6fecbdce31bc54d7dd95bb3dc8ca0da4b1f"],
            @"hifi.bin": @[@1461920, @"549a72c032595e3829da7d63b7e1fd13cceda1a55dfefa7a7cad02db5a9b42ab"],
            @"nand_09850848f765a178aeaed0dc7ecb6e12.dll": @[@287560, @"d1594cb8658b228e52c2606d02f1eab696d35a11ed42ddcb725e76a745f5550f"],
            @"nand_10cdf999907596622ddb53b0a3d4ac23.txt": @[@1, @"6b86b273ff34fce19d6b804eff5a3f5747ada4eaa22f1d49c01e52ddb7875b4b"],
            @"nand_2329a1ef7706aaadeaeeab20e9bea1af.bin": @[@114592, @"8799f12071bdac082218e3601c24ab0989275fc2f7db74e37b8314a225c2cf7d"],
            @"nand_38cca9f1138bbd5a523d1516888e673e.rnp": @[@311360, @"36904f5d9bc6e56a67651a29581d2d7fe26c2c080d4f64ff0822c1a405291d15"],
            @"nand_41a5d806395d34c97b8f6d76ba7a22a7.bin": @[@34872, @"484993b9c36d3efcdcc4ce673c62e9e4f6b403d62dbaba07ae6a5caec390b552"],
            @"nand_4e5ad17dec523bd13d48e0063c7f1781.dll": @[@513132, @"8c375d5681c9e69a27306de614372adfd82ba502c0cb7b535261caa40e52bad9"],
            @"nand_532af0e73048eb5692b1c7397c692b00.bin": @[@1, @"6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d"],
            @"nand_586104c4065c07b45d80331facc56a3a.rnp": @[@903232, @"6bde225e5a2079fb34f0202688ea4776bb2f327108919f16028e8ff675dbf3e7"],
            @"nand_58b5de32ba93fed1b6c38a2813cd905a.bin": @[@480151, @"2364b4bd4c844f07a498d5b5398c113c7529e9fc04670fceb0cd635b602c299b"],
            @"nand_59e1d8e365ac2c29a834876edf9ada62.bin": @[@81988, @"d0b0e100299f9e88cba571cdc5c8924b4f5530f04d48c8740cf71cd5f2deb578"],
            @"nand_997e0f8d64fbc5e465c72dc637f6eb53.rnp": @[@224832, @"12aa09696b18fdf5c150e7ef2d6a561ab850faf17c06115c1e8912d1d46d2a23"],
            @"nand_b27a354ee4ff7e29aff6fdb3bdd0e8ba.bin": @[@5616, @"6fd65d296a667e1a7d94ec129adfd26458a4008ef403b331f855192c36eb3e3f"],
            @"nand_bc9b0d0f8119e868d7ccb239827b31fb.rnp": @[@334400, @"8fb04667e263610e6bd6184f87fca63ad67de49c1e4a2a40942492f29f0387a0"],
            @"nand_cd8b9eebc2fbdafba2d8e12e8441d977": @[@775556, @"1765d21ff32beafda370606932193ec23efc68f501acf47bb35333ea39e5185f"],
            @"nand_d70beb59d2e7da99e89418be2d14f13e.bin": @[@700738, @"cad37fb96886cdfeffa6ea95e5e2837844e8274efd6870b2ce1995686d4ebf1b"],
            @"nand_d7d52b8942f46328550b0da95c9b9ce8.bin": @[@613996, @"180613fd6999479576e11fe30fba8e40b753c07fe14e641b7b643223cfadcf8b"],
            @"nuttx_ap.bin": @[@9470088, @"5a9cae510fcd2937c6ef532a02f62ad75dc1d42825b9ddc2f37f1f2adae89e4a"],
            @"nuttx_apc1.bin": @[@1457120, @"df00f6751dbb3b9f79fd45c874c0800f6e3cb4650885f55da1af6f67f0878a75"],
            @"nuttx_bth.bin": @[@1279712, @"c05513dc1b7045567ff583f261fcd01acc3d3d86c4534a2a3df55173c9dceed6"],
            @"nuttx_ota.bin": @[@544324, @"ec44994f4fba4a29650aef68bcf3e9b3ca47a75475aa52f6b2b4843406359857"],
            @"pil_algo_vad_demo.dll": @[@433452, @"62501c1ccee2f9987e8e98963835ae131d3604e9b3e8e1f9d443f69084dc1d63"],
            @"smf.json": @[@24021, @"ab7bb134ccda3b1ae9463956feb4f4af0157cee9fc56863787660e47d86301c4"],
        };
    });
    return pins;
}

#pragma mark - Hardened directory staging

static NSString *SHA256Hex(NSData *data) {
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (unsigned i = 0; i < CC_SHA256_DIGEST_LENGTH; ++i) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

// Read the whole regular file through one pinned descriptor. Non-regular
// entries, links, hard links and size drift fail closed before any byte is
// handed to the gate.
static NSData *ReadMember(int dirfd, NSString *name, NSUInteger expectedSize, NSString *expectedHex,
                          struct stat *snapshot, NSError **error) {
    int fd = openat(dirfd, name.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return Error(error, @"实验固件成员无法读取。");
    struct stat st;
    NSData *bytes;
    @try {
        if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_nlink != 1 ||
            (NSUInteger)st.st_size != expectedSize)
            return Error(error, @"实验固件成员类型或大小不符。");
        NSMutableData *data = [NSMutableData dataWithCapacity:expectedSize];
        uint8_t buffer[65536];
        NSUInteger total = 0;
        for (;;) {
            ssize_t got = read(fd, buffer, sizeof buffer);
            if (got < 0 && errno == EINTR) continue;
            if (got < 0) return Error(error, @"实验固件成员读取失败。");
            if ((NSUInteger)got > expectedSize - total) return Error(error, @"成员在读取时变大。");
            if (!got) break;
            total += (NSUInteger)got;
            [data appendBytes:buffer length:(NSUInteger)got];
        }
        if (total != expectedSize) return Error(error, @"实验固件成员读取不完整。");
        if (![SHA256Hex(data) isEqual:expectedHex]) return Error(error, @"实验固件成员摘要不符。");
        bytes = data;
        *snapshot = st;
    } @finally { close(fd); }
    return bytes;
}

// TOCTOU recheck: the second open must land on the same inode the digest was
// computed from, and the directory itself must not have been swapped.
static BOOL DirectoryStable(int dirfd, NSDictionary<NSString *, NSValue *> *snapshots,
                            struct stat *dirSnapshot) {
    struct stat dirNow;
    if (fstat(dirfd, &dirNow) || dirNow.st_dev != dirSnapshot->st_dev || dirNow.st_ino != dirSnapshot->st_ino)
        return NO;
    for (NSString *name in snapshots) {
        struct stat before, after;
        [snapshots[name] getValue:&before];
        int fd = openat(dirfd, name.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) return NO;
        BOOL same = !fstat(fd, &after) && after.st_dev == before.st_dev && after.st_ino == before.st_ino &&
                    after.st_size == before.st_size && after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec &&
                    after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec && after.st_nlink == 1;
        close(fd);
        if (!same) return NO;
    }
    return YES;
}

NSDictionary<NSString *, NSData *> *TIOOTA586CheckPayloadsDirectory(NSURL *directory, NSError **error) {
    if (!directory.isFileURL) return Error(error, @"解包目录无效。");
    int dirfd = open(directory.path.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (dirfd < 0) { Error(error, @"候选载荷目录无法打开。"); return nil; }
    @try {
        struct stat dirStat;
        if (fstat(dirfd, &dirStat)) { Error(error, @"候选载荷目录状态读取失败。"); return nil; }
        NSDictionary<NSString *, NSArray *> *pins = PayloadPins();
        NSMutableDictionary<NSString *, NSData *> *files = [NSMutableDictionary dictionary];
        NSArray *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory.path error:error];
        if (!entries || ![[NSSet setWithArray:entries] isEqualToSet:[NSSet setWithArray:pins.allKeys]])
            return Error(error, @"解包目录必须恰好包含已审核的 24 项。");
        NSMutableDictionary<NSString *, NSValue *> *snapshots = [NSMutableDictionary dictionary];
        for (NSString *name in pins) {
            NSArray *pin = pins[name];
            struct stat st;
            NSData *bytes = ReadMember(dirfd, name, [pin[0] unsignedIntegerValue], pin[1], &st, error);
            if (!bytes) return nil;
            files[name] = bytes;
            snapshots[name] = [NSValue valueWithBytes:&st objCType:@encode(struct stat)];
        }
        struct stat pathStat;
        if (lstat(directory.fileSystemRepresentation, &pathStat) || pathStat.st_ino != dirStat.st_ino ||
            pathStat.st_dev != dirStat.st_dev || pathStat.st_mtimespec.tv_sec != dirStat.st_mtimespec.tv_sec ||
            pathStat.st_mtimespec.tv_nsec != dirStat.st_mtimespec.tv_nsec || !DirectoryStable(dirfd, snapshots, &dirStat)) {
            Error(error, @"候选载荷目录在校验期间被改动。");
            return nil;
        }
        id manifest = [NSJSONSerialization JSONObjectWithData:files[ManifestName] options:0 error:nil];
        if (![manifest isKindOfClass:NSArray.class] || [manifest count] != ManifestRows) {
            Error(error, @"清单行数与已审核候选不符。");
            return nil;
        }
        NSMutableSet *expected = [NSMutableSet setWithArray:pins.allKeys];
        [expected removeObject:ManifestName];
        NSMutableSet *rows = [NSMutableSet set];
        for (id row in manifest) {
            if (![row isKindOfClass:NSDictionary.class]) { Error(error, @"清单行格式不符。"); return nil; }
            NSString *name = row[@"Name"];
            if (![name isKindOfClass:NSString.class] || ![expected containsObject:name]) {
                Error(error, @"清单引用了未审核的载荷。");
                return nil;
            }
            [rows addObject:name];
        }
        if (![rows isEqualToSet:expected]) { Error(error, @"清单与载荷集合不一致。"); return nil; }
        return files;
    } @finally { close(dirfd); }
}

#pragma mark - Gate

static NSTimeInterval Clock(void);

static TIOOTA586Gate *Current(void) {
    static TIOOTA586Gate *gate;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gate = [TIOOTA586Gate new]; });
    return gate;
}

// The private, empty marker is a stop signal, never proof of installation.
static NSURL *PendingURL(void) {
    return [TIOOTA586ActiveStoreDirectory() URLByAppendingPathComponent:@"transfer.pending"];
}
static BOOL UnresolvedTransfer(void) {
    if (!TIOOTA586Build()) return NO;
    NSURL *url = PendingURL();
    struct stat st;
    return !url || lstat(url.fileSystemRepresentation, &st) == 0 || errno != ENOENT;
}
static BOOL MarkTransfer(void) {
    NSURL *url = PendingURL();
    if (!url) return NO;
    int fd = open(url.fileSystemRepresentation, O_CREAT | O_WRONLY | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return NO;
    BOOL ok = fsync(fd) == 0;
    return close(fd) == 0 && ok;
}

static BOOL HostAccepted(id result) {
    id ok = [result isKindOfClass:NSDictionary.class] ? result[@"success"] : result;
    return ok == (__bridge id)kCFBooleanTrue;
}

@implementation TIOOTA586Gate {
    NSUUID *_pending, *_round;
    NSTimeInterval _idleRequestAt;
    BOOL _versionAccepted, _idleAccepted;
    uint32_t _configSeq;
    NSTimeInterval _configAt;
    BOOL _configAccepted, _configGood, _configReceiptConsumed;
    NSMutableSet<NSNumber *> *_usedSequences;
    NSDictionary<NSString *, NSData *> *_files;
    NSArray *_manifest;
    NSString *_device, *_failure;
    NSTimeInterval _startedAt, _downAt, _connectedAt, _readbackAt, _bootAt, _idleAt, _deadline;
    BOOL _downObserved, _reconnected, _bootGood, _idleGood, _versionSent, _manifestSent;
    NSUInteger _stage, _slices, _bytes;
    NSMutableDictionary<NSString *, NSMutableIndexSet *> *_coverage;
    NSUInteger _expectedBytes;
}

- (void)reset {
    [self clearReadback];
    _pending = nil; _files = nil; _manifest = nil; _device = nil; _failure = nil;
    _usedSequences = nil;
    _startedAt = _downAt = _connectedAt = _readbackAt = _bootAt = _idleAt = _deadline = 0;
    _downObserved = _reconnected = _bootGood = _idleGood = NO;
    _versionSent = _manifestSent = NO;
    _stage = _slices = _bytes = _expectedBytes = 0; _coverage = nil;
}

- (NSUInteger)currentStage { @synchronized (self) { return _stage; } }
- (NSString *)authorizedDevice { @synchronized (self) { return _device; } }
- (void)expireAt:(NSTimeInterval)now {
    @synchronized (self) {
        if (_stage == 1 && (!isfinite(now) || now >= _deadline || now < _deadline - ArmWindow)) [self reset];
    }
}
- (BOOL)isArmed { @synchronized (self) { return _stage == 1 || _stage == 2; } }
- (BOOL)isStarted { @synchronized (self) { return _stage >= 2; } }

- (BOOL)cancel {
    @synchronized (self) {
        if (_stage >= 2) return NO;
        [self reset];
        return YES;
    }
}

- (BOOL)prepareDirectory:(NSURL *)directory device:(NSString *)device uptime:(NSTimeInterval)now error:(NSError **)error {
    @synchronized (self) {
        if (_stage) { Error(error, @"传输进行中，不能更换候选。"); return NO; }
        if (!isfinite(now)) { Error(error, @"无效时钟。"); return NO; }
        if (![device isKindOfClass:NSString.class] || device.length < 1 || device.length > 200)
            { Error(error, @"设备标识无效。"); return NO; }
        NSDictionary<NSString *, NSData *> *files = TIOOTA586CheckPayloadsDirectory(directory, error);
        if (!files) return NO;
        id manifest = [NSJSONSerialization JSONObjectWithData:files[ManifestName] options:0 error:nil];
        _files = files;
        _coverage = [NSMutableDictionary dictionary];
        _expectedBytes = 0;
        for (NSString *name in files) {
            if ([name isEqual:ManifestName]) continue;
            _coverage[name] = [NSMutableIndexSet indexSet];
            _expectedBytes += files[name].length;
        }
        _manifest = manifest;
        _device = device;
        _deadline = now + ArmWindow;
        _stage = 1;
        _failure = nil;
        return YES;
    }
}

- (void)adoptCheckedGate:(TIOOTA586Gate *)checked uptime:(NSTimeInterval)now {
    @synchronized (self) {
        [self reset];
        _files = checked->_files; _manifest = checked->_manifest; _device = checked->_device;
        _coverage = checked->_coverage; _expectedBytes = checked->_expectedBytes;
        _deadline = now + ArmWindow; _stage = 1;
    }
}

- (void)uncertain {
    @synchronized (self) {
        if (_stage == 1) { [self reset]; return; }
        if (_stage < 2) return;
        _pending = nil; _stage = 3;
        _failure = @"传输结果未确认，已停止后续发送。请保持连接并核对设备状态。";
    }
}

// Standalone gate fixtures model synchronous host acceptance. The live bridge
// must always supply a result observer and never uses this shortcut.
#if !TARGET_OS_IPHONE
- (BOOL)allows:(NSData *)payload device:(NSString *)device uptime:(NSTimeInterval)now {
    void (^ack)(id) = nil;
    BOOL ok = [self check:payload device:device uptime:now receipt:&ack];
    if (ack) ack(@YES);
    return ok;
}
#endif

- (BOOL)check:(NSData *)payload device:(NSString *)device uptime:(NSTimeInterval)now receipt:(TIOOTA586Receipt *)receipt {
    @synchronized (self) {
        NSDictionary *f = TIOOTA586DecodeFrame(payload);
        if (!f) { [self uncertain]; return NO; }
        NSUInteger t = [f[@"type"] unsignedIntegerValue];
        id j = f[@"json"]; NSData *binary = f[@"binary"];
        BOOL dict = [j isKindOfClass:NSDictionary.class];
        if ((t == 1 || t == 2 || t == 11) && dict && ![j count] && !binary.length) return YES;
        [self expireAt:now];
        if (!_stage) {
            // The official host performs its NAND precondition before the
            // experiment is armed. Let only the exact candidate-size query
            // reach the host so it can return the real device verdict. This
            // does not authorize type 4/5/6/7 or any file transfer.
            NSUInteger capacitySize = 0;
            if (t == 3 && dict && [j count] == 1 && !binary.length &&
                Number(j[@"OtaSize"], &capacitySize) && capacitySize == OtaSize) return YES;
            if (t == 4) _failure = @"实验刷写尚未授权，宿主开始指令被拒绝。";
            return NO;
        }
        if (_stage == 3) return NO;
        if (!receipt || _pending || ![_device isEqual:device] || !isfinite(now)) { [self uncertain]; return NO; }
        NSUInteger n = 0, start = 0, size = 0;
        NSString *name = nil;
        BOOL ok = NO;
        if (t == 3 || t == 4) {
            ok = _stage == 1 && dict && [j count] == 1 && !binary.length &&
                 (t == 3 ? (Number(j[@"OtaSize"], &n) && n == OtaSize) : (Number(j[@"Mode"], &n) && n == 2));
        } else if (t == 5) {
            ok = _stage == 2 && [j isEqual:@{@"OtaVersion": OtaVersion}] && !binary.length;
        } else if (t == 6) {
            ok = _stage == 2 && _versionSent && [j isKindOfClass:NSArray.class] && [j isEqual:_manifest] && !binary.length;
        } else if (t == 7) {
            name = dict ? j[@"Name"] : nil;
            NSData *file = [name isKindOfClass:NSString.class] ? _files[name] : nil;
            ok = _stage == 2 && _manifestSent && dict && [j count] == 3 && file &&
                 ![name isEqual:ManifestName] && Number(j[@"Start"], &start) && Number(j[@"Size"], &size) &&
                 size > 0 && size <= SliceMax && start < file.length && size <= file.length - start && binary.length == size;
            if (ok) ok = memcmp(binary.bytes, (const uint8_t *)file.bytes + start, size) == 0;
        }
        if (!ok || _downObserved) { [self uncertain]; return NO; }
        if (t == 4) {
            if (self == Current() && !MarkTransfer()) { [self uncertain]; return NO; }
            _stage = 4; // in flight, no cancellation or further writes
        }
        NSUUID *token = _pending = NSUUID.UUID;
        *receipt = ^(id result) {
            @synchronized (self) {
                if (self->_pending != token) return;
                self->_pending = nil;
                if (!HostAccepted(result)) { [self uncertain]; return; }
                if (t == 4) { self->_stage = 2; self->_startedAt = now; }
                if (t == 5) self->_versionSent = YES;
                if (t == 6) self->_manifestSent = YES;
                if (t == 7) {
                    NSMutableIndexSet *ranges = self->_coverage[name];
                    NSUInteger before = ranges.count;
                    [ranges addIndexesInRange:NSMakeRange(start, size)];
                    self->_bytes += ranges.count - before;
                    self->_slices++;
                }
            }
        };
        return YES;
    }
}

// After a full transfer, a reconnect only enables new readback requests.
- (void)observeEvent:(NSDictionary *)event uptime:(NSTimeInterval)now {
    @synchronized (self) {
        if ((_stage != 2 && _stage != 4) || !isfinite(now) || now < _startedAt) return;
        id type = event[@"eventType"];
        if ([type isEqual:@"bleStateChange"]) {
            id dev = event[@"device"];
            id identifier = [dev isKindOfClass:NSDictionary.class] ? dev[@"id"] : nil;
            BOOL known = [identifier isKindOfClass:NSString.class] && [identifier length] > 0 && [identifier length] <= 200;
            if (known && ![identifier isEqual:_device]) return;
            id ns = event[@"newState"];
            BOOL down = [@[@"disconnected",@"connectFail",@"interrupted",@"connectTimeOut",@"authFailed",@"authInterrupt"] containsObject:ns];
            if (down) {
                if (!known || _pending || !_expectedBytes || _bytes != _expectedBytes) { [self uncertain]; return; }
                _downObserved = YES; _downAt = now; _reconnected = NO;
                _connectedAt = 0; [self clearReadback];
            } else if (known && [ns isEqual:@"clientReady"] && _downObserved && !_reconnected && now > _downAt) {
                _reconnected = YES; _connectedAt = now;
            }
            return;
        }
        if (![type isEqual:@"messageReceived"]) return;
        NSDictionary *m = [event[@"message"] isKindOfClass:NSDictionary.class] ? event[@"message"] : nil;
        if (![m isKindOfClass:NSDictionary.class] || ![m[@"businessId"] isKindOfClass:NSNumber.class] ||
            [(NSNumber *)m[@"businessId"] unsignedIntegerValue] != 9) return;
        if (![m[@"deviceId"] isKindOfClass:NSString.class] || ![(NSString *)m[@"deviceId"] isEqual:_device]) return;
        NSData *payload = [m[@"payload"] isKindOfClass:NSData.class] ? m[@"payload"] : nil;
        NSDictionary *f = TIOOTA586DecodeFrame(payload);
        if (!f) return;
        NSUInteger t = [f[@"type"] unsignedIntegerValue];
        if (t != 1 && t != 11) return;
        NSTimeInterval request = t == 1 ? _readbackAt : _idleRequestAt;
        if (!_round || !request || now <= request || now - _readbackAt > 60) return;
        NSDictionary *j = [f[@"json"] isKindOfClass:NSDictionary.class] ? f[@"json"] : nil;
        if (!j || [f[@"binary"] length]) { _round = nil; return; }
        if (t == 1) {
            _bootGood = [j[@"OsVersion"] isKindOfClass:NSString.class] && [(NSString *)j[@"OsVersion"] isEqual:OtaVersion] &&
                        j[@"OtaValidationConfirmed"] == (__bridge id)kCFBooleanTrue && [j[@"OtaValidationState"] isEqual:@"idle"];
            if (_bootGood) _bootAt = now;
            else _round = nil; // A contradictory response invalidates this connection’s only round.
        } else {
            _idleGood = j[@"Result"] == (__bridge id)kCFBooleanTrue;
            if (_idleGood) _idleAt = now;
            else _round = nil;
        }
    }
}

- (BOOL)recoveryAllowed:(NSString *)device uptime:(NSTimeInterval)now {
    @synchronized (self) {
        return _stage == 2 && _versionSent && _manifestSent &&
               [device isKindOfClass:NSString.class] && [_device isEqual:device] &&
               _downObserved && _reconnected && isfinite(now) &&
               now - _startedAt >= 60 && now - _connectedAt >= 2;
    }
}

- (void)clearReadback {
    _round = nil; _readbackAt = _idleRequestAt = _bootAt = _idleAt = 0;
    _bootGood = _idleGood = _versionAccepted = _idleAccepted = NO;
    _configSeq = 0; _configAt = 0; _configAccepted = _configGood = _configReceiptConsumed = NO;
}

- (NSUUID *)requestReadback:(NSUInteger)type device:(NSString *)device uptime:(NSTimeInterval)now {
    @synchronized (self) {
        if (![self recoveryAllowed:device uptime:now]) return nil;
        if (type == 1) {
            // No wire request ID: require a new disconnect / clientReady pair before retry.
            if (_readbackAt) return nil;
            [self clearReadback];
            _round = NSUUID.UUID; _readbackAt = now;
        } else if (type == 11 && _round && !_idleRequestAt && now >= _readbackAt && now - _readbackAt <= 60) {
            _idleRequestAt = now;
        } else return nil;
        return _round;
    }
}

- (void)readbackResult:(NSUUID *)token type:(NSUInteger)type accepted:(BOOL)ok {
    @synchronized (self) {
        if (!token || token != _round) return;
        if (!ok) { _round = nil; return; }
        if (type == 1) _versionAccepted = YES;
        if (type == 11) _idleAccepted = YES;
    }
}

- (BOOL)activeReadback:(NSUUID *)round {
    @synchronized (self) { return _stage == 2 && round && _round == round; }
}

- (BOOL)transferIdleConfirmedAt:(NSTimeInterval)now {
    @synchronized (self) {
        if (_stage != 2 || !_versionSent || !_manifestSent || !_downObserved || !_reconnected || !isfinite(now)) return NO;
        if (now - _startedAt < 60 || now - _connectedAt < 2) return NO;
        return _round && _versionAccepted && _idleAccepted && _bootGood && _idleGood &&
               now >= _bootAt && now >= _idleAt && now - _readbackAt <= 60;
    }
}

// Observe the host’s own configuration exchange. Never dispatch a dashboard call from OTA.
#if defined(CHEATER_OTA586) && (TARGET_OS_IPHONE || defined(CHEATER_OTA586_TEST_HOOKS))
- (void)observeConfigRequest:(NSData *)data device:(NSString *)device uptime:(NSTimeInterval)now
                     receipt:(TIOOTA586Receipt *)receipt {
    @synchronized (self) {
        if (![_device isEqual:device] || !data.length || data.length > 8192) return;
        uint32_t seq = [TIODashboard586Query recoverySequence:data];
        if (!seq) return;
        if (_configAccepted && _configGood) {
            if (!_usedSequences) _usedSequences = [NSMutableSet set];
            [_usedSequences addObject:@(seq)];
            return;
        }
        if ([_usedSequences containsObject:@(seq)] || _usedSequences.count >= 128) { _round = nil; return; }
        if (!_usedSequences) _usedSequences = [NSMutableSet set];
        [_usedSequences addObject:@(seq)];
        if (![self transferIdleConfirmedAt:now]) return;
        if (_configSeq || !receipt) { _round = nil; return; }
        _configSeq = seq; _configAt = now; _configReceiptConsumed = NO;
        NSUUID *round = _round;
        *receipt = ^(id result) {
            @synchronized (TIOOTA586TransactionLock()) {
                @synchronized (self) {
                    if (round != self->_round || self->_configReceiptConsumed) return;
                    self->_configReceiptConsumed = YES;
                    NSTimeInterval time = Clock();
                    if (!HostAccepted(result) || !isfinite(time) || time < now || time - now > 6) self->_round = nil;
                    else self->_configAccepted = YES;
                }
                TIOOTA586RefreshFeedReport();
            }
        };
    }
}

- (void)observeConfigReply:(NSData *)data device:(NSString *)device uptime:(NSTimeInterval)now {
    @synchronized (self) {
        if (!_configSeq || ![_device isEqual:device] || ![self transferIdleConfirmedAt:now] ||
            !data.length || data.length > 8192) return;
        NSInteger verdict = [TIODashboard586Query recoveryReply:data expected:_configSeq];
        if (!verdict) return;
        if (verdict != 1 || now <= _configAt || now - _configAt > 6) _round = nil;
        else _configGood = YES;
    }
}
#endif

- (BOOL)freshBoot:(NSTimeInterval)now {
    @synchronized (self) {
        return [self transferIdleConfirmedAt:now] && _configAccepted && _configGood;
    }
}

- (BOOL)releaseDevice:(NSString *)device uptime:(NSTimeInterval)now error:(NSError **)error {
    @synchronized (self) {
        if (![self recoveryAllowed:device uptime:now] || ![self freshBoot:now])
            { Error(error, @"尚未同时确认传输空闲和 R3 双卡能力，保留保护。"); return NO; }
        // Commit the persistent change before losing the in-memory device and readback.
        if (self == Current()) {
            NSURL *marker = PendingURL();
            struct stat st;
            if (!marker || lstat(marker.fileSystemRepresentation, &st) != 0 || !S_ISREG(st.st_mode) ||
                st.st_size != 0 || st.st_nlink != 1 || unlink(marker.fileSystemRepresentation) != 0) {
                Error(error, @"待核对标记异常或无法清除，仍保留当前会话。请勿重新安装或手动清除标记。");
                return NO;
            }
        }
        [self reset];
        return YES;
    }
}

- (NSDictionary *)status {
    @synchronized (self) {
        return @{@"stage": @(_stage),
                 @"authorized": @(_stage == 1 || _stage == 2),
                 @"started": @(_stage == 2), @"pendingHost": @(_pending != nil),
                 @"readbackRequested": @(_readbackAt > 0),
                 @"versionMatched": @(_versionSent),
                 @"manifestMatched": @(_manifestSent),
                 @"validatedSlices": @(_slices),
                 @"validatedSliceBytes": @(_bytes), @"payloadBytes": @(_expectedBytes),
                 @"staged": @(_files != nil),
                 @"failure": _failure ?: @"",
                 @"runtimeValidated": @NO};
    }
}

@end

#pragma mark - Static tracking

BOOL TIOOTA586HostMatches(NSDictionary *info) {
    return [info[@"CFBundleIdentifier"] isKindOfClass:NSString.class] &&
           [info[@"CFBundleIdentifier"] isEqual:@"com.duriea.CheaterIO"] &&
           [info[@"CFBundleShortVersionString"] isEqual:@"1.1.1"] &&
           [info[@"CFBundleVersion"] isEqual:@"586"] &&
           [info[@"TIOExperimentalOTAQueryRouting"] isEqual:@"ios111-586-loopback-flash-gated"];
}

// Global transactions acquire this lock before the process, gate or feed lock.
id TIOOTA586TransactionLock(void) {
    static NSObject *lock; static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    return lock;
}

static __weak id OTAPlugin;
static NSString *OTADevice;
static BOOL HookReady;
static NSUInteger BlockedCalls, VersionQueries, BlockedCapacityRequests;
static NSUInteger BlockedSequence, BlockedMode, BlockedContent, BlockedOther;
static NSMutableDictionary<NSString *, NSNumber *> *SequenceBlocks;

// Only rejected business-9 frames after host checks are counted.
// Categories describe wire shape, not authorization. Sequence takes priority over mode.
static void CountRejectedFrame(NSData *raw, NSString *reason) {
    BlockedCalls++;
    const uint8_t *b = raw.bytes;
    NSUInteger n = raw.length, at = 4;
    if (n < 4 || n > 128 || b[0] != 8 || b[1] != 1 || b[2] != 16 || b[3] != 1) {
        BlockedOther++; return;
    }
    BOOL sequence = NO, mode = NO, content = NO, zero = NO, ordered = YES;
    uint64_t previous = 0;
    NSString *modeClass = @"absent";
    unsigned seen = 0;
    while (at < n) {
        uint64_t key, value;
        if (!Var(b, n, &at, &key) || !Var(b, n, &at, &value) ||
            (key != 26 && key != 34 && key != 40 && key != 48) || (seen & (1u << (key >> 3)))) {
            BlockedOther++; return;
        }
        seen |= 1u << (key >> 3);
        if (key < previous) ordered = NO;
        previous = key;
        if (key == 40) { sequence = YES; zero = value == 0; }
        else if (key == 48) {
            mode = value != 0;
            modeClass = !value ? @"m0" : value == 1 ? @"m1" : value == 2 ? @"m2" : @"other";
        } else {
            if (value > n - at) { BlockedOther++; return; }
            BOOL emptyObject = key == 26 && value == 2 && b[at] == '{' && b[at + 1] == '}';
            content |= value != 0 && !emptyObject;
            at += value;
        }
    }
    if (content) BlockedContent++;
    else if (sequence) {
        BlockedSequence++;
        NSString *bucket = [NSString stringWithFormat:@"%@/%@/%@/%@", zero ? @"zero" : @"nonzero",
                            modeClass, ordered ? @"ordered" : @"unordered", reason];
        if (!SequenceBlocks) SequenceBlocks = [NSMutableDictionary dictionary];
        SequenceBlocks[bucket] = @(SequenceBlocks[bucket].unsignedIntegerValue + 1);
    } else if (mode) BlockedMode++;
    else BlockedOther++;
}
static NSString *PreflightDevice, *ObservedVersion;
static NSUInteger Generation, FeedGeneration;
static NSTimeInterval Requested[12], Received[12];
static BOOL Accepted[12];
// No wire request ID. Keep each used device across ClearProbes until its
// own disconnected -> clientReady pair. Zero means no disconnect observed.
static NSMutableDictionary<NSString *, NSNumber *> *PreflightDownAt;
static NSString *ReservedDevice;
static NSUInteger ReservedEpoch, TaggedHostReplies;
static NSTimeInterval ReplyDeadline;

static void ClearProbes(void) {
    Generation++; PreflightDevice = nil; ObservedVersion = nil; FeedGeneration = 0;
    ReplyDeadline = 0;
    memset(Requested, 0, sizeof Requested); memset(Received, 0, sizeof Received);
    memset(Accepted, 0, sizeof Accepted);
}

#if defined(CHEATER_OTA586_TEST_HOOKS) && !TARGET_OS_IPHONE
static NSDictionary *TestInfo, *TestPreferences;
static BOOL TestImage, TestRoutes;
static NSTimeInterval TestClock;
static dispatch_block_t BeforeCommit;
void TIOOTA586TestBeforeAuthorizeCommit(dispatch_block_t hook) { BeforeCommit = [hook copy]; }
static NSURL *TestStore, *TestPayloads, *TestAppLog;
void TIOOTA586TestResetAll(void) {
    @synchronized (TIOOTA586TransactionLock()) {
        [Current() reset]; ClearProbes(); OTADevice = nil; OTAPlugin = nil;
        HookReady = NO; BlockedCalls = VersionQueries = BlockedCapacityRequests = 0;
        BlockedSequence = BlockedMode = BlockedContent = BlockedOther = 0;
        SequenceBlocks = nil;
        TestInfo = TestPreferences = nil; TestImage = TestRoutes = NO;
        ReservedDevice = nil; ReservedEpoch = TaggedHostReplies = 0;
        PreflightDownAt = nil; TestClock = 0; BeforeCommit = nil; TestStore = TestPayloads = nil; TestAppLog = nil;
    }
}
void TIOOTA586TestConfigureHost(NSDictionary *info, BOOL image, BOOL routes) {
    TestInfo = [info copy]; TestImage = image; TestRoutes = routes;
}
void TIOOTA586TestSetUptime(NSTimeInterval now) { TestClock = now; }
void TIOOTA586TestSetPreferences(NSDictionary *prefs) { TestPreferences = [prefs copy]; }
void TIOOTA586TestSetDirectories(NSURL *store, NSURL *payloads) { TestStore = store; TestPayloads = payloads; }
void TIOOTA586TestSetAppLogRoot(NSURL *appLog) { TestAppLog = appLog; }
#endif

static NSTimeInterval Clock(void) {
#if defined(CHEATER_OTA586_TEST_HOOKS)
    return TestClock;
#else
    return NSProcessInfo.processInfo.systemUptime;
#endif
}

NSURL *TIOOTA586ActiveStoreDirectory(void) {
#if defined(CHEATER_OTA586_TEST_HOOKS)
    return TestStore;
#else
    return TIOOTA586StoreDirectory();
#endif
}

NSURL *TIOOTA586PayloadsDirectory(void) {
#if defined(CHEATER_OTA586_TEST_HOOKS)
    return TestPayloads;
#else
    // Only the pinned OS version determines the 586 cache directory. Still verify all 24 members.
    NSString *leaf = [OtaVersion stringByReplacingOccurrencesOfString:@" " withString:@"_"];
    NSURL *root = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/ota"] isDirectory:YES];
    return [root URLByAppendingPathComponent:leaf isDirectory:YES];
#endif
}

NSArray<NSString *> *TIOOTA586InspectOTARootEntries(NSURL *root) {
    if (!root.isFileURL) return @[];
    struct stat st;
    if (lstat(root.fileSystemRepresentation, &st) || !S_ISDIR(st.st_mode)) return @[];
    NSArray *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:root.path error:NULL];
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *name in names) {
        if (result.count >= 64) break;
        if (name.length <= 128 && ![name hasPrefix:@"."]) [result addObject:name];
    }
    return [result sortedArrayUsingSelector:@selector(compare:)];
}

NSDictionary *TIOOTA586PayloadsDirectoryReport(NSURL *dir, NSError **error) {
    NSDictionary *files = TIOOTA586CheckPayloadsDirectory(dir, error);
    if (!files) return nil;
    return @{@"integrityPassed":@YES, @"members":@(files.count), @"runtimeValidated":@NO};
}

static BOOL Ready(NSTimeInterval now);
static BOOL ActiveFeed(NSDictionary *feed);
static void Invalidate(void);

// Caller holds the transaction lock. Use the same instant for expiry and dispatch.
static NSUInteger StageAt(NSTimeInterval now) {
    if ([Current() currentStage] == 1) {
        [Current() expireAt:now];
        if ([Current() currentStage] != 1 || !OTAPlugin || !Ready(now) ||
            !TIOOTA586AutomaticUpdateOff() || !ActiveFeed(TIOOTA586FeedStatus()) || !TIOOTA586Protected()) {
            Invalidate();
            TIOOTA586RefreshFeedReport();
        }
    }
    return [Current() currentStage];
}

NSUInteger TIOOTA586CurrentStage(void) {
    @synchronized (TIOOTA586TransactionLock()) { return StageAt(Clock()); }
}

#if TARGET_OS_IPHONE && !CHEATER_OTA586 && !CHEATER_OTA586_FLASH && !CHEATER_OTA586_FEED && !defined(CHEATER_OTA586_TEST_HOOKS)
__attribute__((used, visibility("default")))
const char TIOOTA586StandardBuild[] = "standard";
#endif

BOOL TIOOTA586Build(void) {
#if (TARGET_OS_IPHONE && CHEATER_OTA586_FLASH) || defined(CHEATER_OTA586_TEST_HOOKS)
    return YES;
#else
    return NO;
#endif
}

BOOL TIOOTA586RuntimeHostVerified(void) {
    if (!TIOOTA586Build()) return NO;
#if defined(CHEATER_OTA586_TEST_HOOKS)
    return TIOOTA586HostMatches(TestInfo) && TestImage && TestRoutes;
#else
    static BOOL verified; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSBundle *bundle = NSBundle.mainBundle;
        verified = TIOOTA586HostMatches(bundle.infoDictionary) &&
            TIOOTA586HostImageMatches(_dyld_get_image_header(0), bundle.infoDictionary) &&
            TIOOTA586RouteFileMatches([bundle.bundlePath stringByAppendingPathComponent:@"Frameworks/App.framework/App"]);
    });
    return verified;
#endif
}

void TIOOTA586RecordTransportHookReady(void) {
    @synchronized (TIOOTA586TransactionLock()) { HookReady = YES; }
}

BOOL TIOOTA586Protected(void) {
    @synchronized (TIOOTA586TransactionLock()) { return HookReady && TIOOTA586RuntimeHostVerified(); }
}

NSDictionary *TIOOTA586GuardStatus(void) {
    @synchronized (TIOOTA586TransactionLock()) {
        return @{@"flashBuild":@(TIOOTA586Build()), @"hostVerified":@(TIOOTA586RuntimeHostVerified()),
                 @"transportHookReady":@(HookReady), @"blockedCalls":@(BlockedCalls), @"versionReadCalls":@(VersionQueries),
                 @"blockedCapacityRequests":@(BlockedCapacityRequests),
                 @"blockedVersionSequence":@(BlockedSequence), @"blockedVersionMode":@(BlockedMode),
                 @"taggedHostReplies":@(TaggedHostReplies),
                 @"blockedVersionSequenceBuckets":[SequenceBlocks copy] ?: @{},
                 @"blockedVersionContent":@(BlockedContent), @"blockedOther":@(BlockedOther)};
    }
}

BOOL TIOOTA586AutoUpdateDisabled(NSDictionary *preferences) {
#if defined(CHEATER_OTA586_TEST_HOOKS)
    if (!preferences) preferences = TestPreferences ?: @{};
#endif
    if (!preferences) preferences = NSUserDefaults.standardUserDefaults.dictionaryRepresentation;
    NSUInteger found = 0;
    for (NSString *key in preferences) {
        if (![key isKindOfClass:NSString.class] || ![key hasSuffix:@"_ota_firmware_auto_update"]) continue;
        found++;
        id v = preferences[key];
        if ([v isKindOfClass:NSString.class]) { if (![v isEqual:@"false"]) return NO; }
        else if (![v isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)v) != CFBooleanGetTypeID() || [v boolValue]) return NO;
    }
    return found > 0;
}

// The official firmware page logs the value it loaded from the glasses or the
// account before showing the auto-update switch. That line is the only
// device-derived evidence this build can read: 586 persists no preference.
static NSURL *AppLogRoot(void) {
#if defined(CHEATER_OTA586_TEST_HOOKS)
    if (TestAppLog) return TestAppLog;
#endif
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES);
    return paths.firstObject ? [NSURL fileURLWithPath:[paths.firstObject stringByAppendingPathComponent:@"appLog"] isDirectory:YES] : nil;
}

static NSDateFormatter *LogStampFormatter(void) {
    static NSDateFormatter *formatter; static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
        formatter.timeZone = NSTimeZone.localTimeZone;
    });
    return formatter;
}

static NSDictionary *ParseAutoUpdateLine(NSString *line) {
    NSString *marker = @"AutoFirmwarePage: load autoUpdate=";
    NSRange found = [line rangeOfString:marker];
    if (found.location == NSNotFound) return nil;
    NSString *rest = [line substringFromIndex:NSMaxRange(found)];
    NSRange stop = [rest rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *value = stop.location == NSNotFound ? rest : [rest substringToIndex:stop.location];
    if (![value isEqual:@"true"] && ![value isEqual:@"false"]) return nil;
    NSRange stamp = [line rangeOfString:@"[INFO][" options:NSBackwardsSearch range:NSMakeRange(0, found.location)];
    if (stamp.location == NSNotFound) return nil;
    NSUInteger start = NSMaxRange(stamp);
    NSRange close = [line rangeOfString:@"]" options:0 range:NSMakeRange(start, line.length - start)];
    if (close.location == NSNotFound) return nil;
    NSDate *at = [LogStampFormatter() dateFromString:[line substringWithRange:NSMakeRange(start, close.location - start)]];
    if (!at) return nil;
    return @{@"value":value, @"at":at,
             @"line":[line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]};
}

static NSDictionary *ReadNewestAutoUpdateEntry(void) {
    NSURL *root = AppLogRoot();
    if (!root) return nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDate *floor = [NSDate dateWithTimeIntervalSinceNow:-3 * 24 * 3600];
    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    for (NSURL *day in [fm contentsOfDirectoryAtURL:root includingPropertiesForKeys:@[NSURLIsDirectoryKey]
                                            options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL]) {
        NSNumber *isDirectory = nil;
        if (![day getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:NULL] || !isDirectory.boolValue) continue;
        for (NSURL *log in [fm contentsOfDirectoryAtURL:day includingPropertiesForKeys:@[NSURLContentModificationDateKey]
                                                options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL]) {
            if (![log.pathExtension isEqual:@"log"]) continue;
            NSDate *modified = nil;
            if (![log getResourceValue:&modified forKey:NSURLContentModificationDateKey error:NULL] || !modified) continue;
            if ([modified compare:floor] == NSOrderedAscending) continue;
            [files addObject:log];
        }
    }
    [files sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        NSDate *da = nil, *db = nil;
        [a getResourceValue:&da forKey:NSURLContentModificationDateKey error:NULL];
        [b getResourceValue:&db forKey:NSURLContentModificationDateKey error:NULL];
        return [(db ?: NSDate.distantPast) compare:(da ?: NSDate.distantPast)];
    }];
    NSDictionary *newest = nil;
    for (NSURL *log in [files subarrayWithRange:NSMakeRange(0, MIN(files.count, (NSUInteger)3))]) {
        NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:log.path];
        if (!handle) continue;
        NSData *tail = nil;
        @try {
            unsigned long long size = [handle seekToEndOfFile];
            unsigned long long keep = 512 * 1024;
            [handle seekToFileOffset:size > keep ? size - keep : 0];
            tail = [handle readDataToEndOfFile];
        } @finally { [handle closeFile]; }
        NSString *text = [[NSString alloc] initWithData:tail encoding:NSUTF8StringEncoding];
        if (!text) continue;
        NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
        for (NSString *line in [lines reverseObjectEnumerator]) {
            NSDictionary *entry = ParseAutoUpdateLine(line);
            if (!entry) continue;
            if (!newest || [entry[@"at"] compare:newest[@"at"]] == NSOrderedDescending) newest = entry;
            break;
        }
    }
    return newest;
}

NSDictionary *TIOOTA586AutomaticUpdateEvidence(void) {
    static NSDictionary *cached; static NSDate *cachedAt;
    static NSLock *lock; static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSLock new]; });
    [lock lock];
    @try {
#if defined(CHEATER_OTA586_TEST_HOOKS) && !TARGET_OS_IPHONE
        BOOL bypass = YES; // tests rewrite preferences and logs between assertions
#else
        BOOL bypass = NO;
#endif
        if (!bypass && cached && cachedAt && -[cachedAt timeIntervalSinceNow] < 2) return cached;
        BOOL preferences = TIOOTA586AutoUpdateDisabled(nil);
        NSDictionary *entry = ReadNewestAutoUpdateEntry();
        NSTimeInterval age = entry ? [NSDate.date timeIntervalSinceDate:entry[@"at"]] : 0;
        BOOL fresh = entry != nil && age >= -5 && age <= 900;
        BOOL logged = fresh && [entry[@"value"] isEqual:@"false"];
        BOOL off = preferences || logged;
        NSMutableDictionary *m = [@{@"preferences":@(preferences), @"logFound":@(entry != nil),
            @"logFresh":@(fresh), @"off":@(off),
            @"source":preferences ? @"preferences" : (logged ? @"officialLog" : @"none")} mutableCopy];
        if (entry) { m[@"logValue"] = entry[@"value"]; m[@"logAgeSeconds"] = @(floor(age)); }
        if (!bypass) { cached = m; cachedAt = NSDate.date; }
        return m;
    } @finally { [lock unlock]; }
}

BOOL TIOOTA586AutomaticUpdateOff(void) { return [TIOOTA586AutomaticUpdateEvidence()[@"off"] boolValue]; }

static BOOL ActiveFeed(NSDictionary *feed) {
    return [feed[@"armed"] boolValue] && [feed[@"healthPassed"] boolValue] &&
        [feed[@"running"] boolValue] && [feed[@"bootstrapEligible"] boolValue] &&
        FeedGeneration && FeedGeneration == [feed[@"preparation"] unsignedIntegerValue];
}

static BOOL Recent(NSTimeInterval now, NSTimeInterval at, NSTimeInterval limit) {
    return at > 0 && isfinite(now) && now >= at && now - at <= limit;
}

static BOOL Ready(NSTimeInterval now) {
    if (![PreflightDevice isEqual:OTADevice] || ![ObservedVersion isEqual:OtaVersion]) return NO;
    for (NSNumber *probe in @[@1,@2,@11]) {
        NSUInteger t = probe.unsignedIntegerValue;
        if (!Accepted[t] || !Recent(now, Received[t], DeviceWindow) ||
            !Recent(Received[t], Requested[t], PreflightWindow)) return NO;
    }
    return YES;
}

static void Invalidate(void) {
    BOOL changed = PreflightDevice != nil || [Current() currentStage] != 0;
    ClearProbes();
    if ([Current() currentStage] == 1) [Current() cancel];
    if (changed) TIOOTA586RefreshFeedReport();
}

static NSData *FrameBytes(id raw) {
    if (raw && ![raw isKindOfClass:NSData.class]) {
        @try { raw = [raw valueForKey:@"data"]; } @catch (NSException *ignored) { return nil; }
    }
    return [raw isKindOfClass:NSData.class] ? raw : nil;
}

BOOL TIOOTA586FileCallBlocked(NSString *method, NSUInteger stage) {
    (void)stage;
    if (![method isKindOfClass:NSString.class]) return YES;
    NSString *lower = method.lowercaseString;
    return [lower containsString:@"sendfile"] || [lower containsString:@"ota"] || [lower containsString:@"upgrade"];
}

// Outbound 586 host version read only. Do not extend the transfer or reply decoder.
static BOOL SequencedVersionRead(NSData *data) {
    NSUInteger n = data.length, at = 4;
    const uint8_t *b = data.bytes;
    if (n < 6 || n > 32 || b[0] != 8 || b[1] != 1 || b[2] != 16 || b[3] != 1) return NO;
    // The only optional body is an empty object and/or an empty binary field.
    if (at < n && b[at] == 26) {
        at++;
        uint64_t length;
        if (!Var(b, n, &at, &length) || length > n - at) return NO;
        if (length && (length != 2 || b[at] != '{' || b[at + 1] != '}')) return NO;
        at += length;
    }
    if (n - at >= 2 && b[at] == 34 && b[at + 1] == 0) at += 2;
    uint64_t sequence;
    if (at >= n || b[at++] != 40 || !Var(b, n, &at, &sequence)) return NO;
    // The 586 host explicitly sets both default fields on an empty version read.
    if (!sequence) return n - at == 2 && b[at] == 48 && b[at + 1] == 0;
    return at == n || (n - at == 2 && b[at] == 48 && (b[at + 1] == 0 || b[at + 1] == 1));
}

BOOL TIOOTA586ObserveCall(id plugin, NSString *method, NSDictionary *args, TIOOTA586Receipt *receipt) {
    if (receipt) *receipt = nil;
    if (!TIOOTA586Build()) return NO;
    if (![method isKindOfClass:NSString.class]) return YES;
    @synchronized (TIOOTA586TransactionLock()) {
        NSString *lower = method.lowercaseString;
        if ([lower containsString:@"disconnect"] || [lower containsString:@"unbind"] || [lower containsString:@"unpair"]) {
            Invalidate(); OTADevice = nil; OTAPlugin = nil;
        }
        NSUInteger stage = TIOOTA586CurrentStage();
        if (![method isEqual:@"rayneonet_sendMessage"]) return TIOOTA586FileCallBlocked(method, stage);
        NSUInteger business;
        if (![args isKindOfClass:NSDictionary.class] || !Number(args[@"businessId"], &business)) return YES;
#if defined(CHEATER_OTA586) && (TARGET_OS_IPHONE || defined(CHEATER_OTA586_TEST_HOOKS))
        if (business == 15 && stage == 2 && plugin && plugin == OTAPlugin && TIOOTA586Protected() &&
            [OTADevice isEqual:args[@"deviceId"]]) {
            [Current() observeConfigRequest:FrameBytes(args[@"payload"]) device:OTADevice uptime:Clock() receipt:receipt];
        }
#endif
        if (business != 9) return NO;
        NSString *dev = args[@"deviceId"];
        if (![dev isKindOfClass:NSString.class] || !dev.length || dev.length > 200) { Invalidate(); return YES; }
        NSData *raw = FrameBytes(args[@"payload"]);
        BOOL version = TIOOTA586IsEmptyVersionQuery(raw);
        if (version) VersionQueries++;
        if (!TIOOTA586Protected()) { Invalidate(); return !version; }
        if (![OTADevice isEqual:dev] || OTAPlugin != plugin) {
            if (stage >= 2 && ![[Current() authorizedDevice] isEqual:dev]) return YES;
            Invalidate(); OTADevice = [dev copy]; OTAPlugin = plugin;
        }
        NSTimeInterval now = Clock();
        stage = StageAt(now);
        BOOL hostRead = SequencedVersionRead(raw);
        BOOL reserved = hostRead && [ReservedDevice isEqual:dev] && ReservedEpoch == TIOOTA586PreparationEpoch() &&
                        [TIOOTA586FeedStatus()[@"armed"] boolValue];
        if (hostRead && !stage && plugin && !PreflightDevice && !reserved && !UnresolvedTransfer()) {
            // Uncorrelated legacy replies cannot be credited to probes on this connection.
            if (!PreflightDownAt) PreflightDownAt = [NSMutableDictionary dictionary];
            PreflightDownAt[dev] = @0;
            VersionQueries++;
            if (VersionQueries <= 12) TIOOTA586RefreshFeedReport();
            return NO;
        }
        // Block a known read without classifying it as a malformed transfer.
        BOOL allowed = !hostRead && [Current() check:raw device:dev uptime:now receipt:receipt];
        if (!allowed) {
            NSString *reason = !hostRead ? @"shape" : stage ? @"stage" : !plugin ? @"noPlugin" :
                               PreflightDevice ? @"preflight" : reserved ? @"reserved" : @"unresolved";
            CountRejectedFrame(raw, reason);
            // Diagnostic only, after rejection. The type header is not a decoded capacity result.
            const uint8_t *bytes = raw.bytes;
            BOOL capacity = stage == 0 && raw.length >= 5 && bytes[0] == 8 && bytes[1] == 1 &&
                            bytes[2] == 16 && bytes[3] == 3 && bytes[4] == 26;
            if (capacity) BlockedCapacityRequests++;
            if (stage == 0 && (BlockedCalls <= 12 || (capacity && BlockedCapacityRequests <= 12)))
                TIOOTA586RefreshFeedReport();
            if (stage == 1 && ![Current() currentStage]) ClearProbes();
        }
        if (stage != [Current() currentStage]) TIOOTA586RefreshFeedReport();
        if (allowed && receipt && *receipt) {
            NSUInteger issued = Generation;
            TIOOTA586Receipt confirm = *receipt;
            *receipt = ^(id result) {
                @synchronized (TIOOTA586TransactionLock()) {
                    confirm(result);
                    if (issued == Generation && stage == 1 && ![Current() currentStage]) ClearProbes();
                    TIOOTA586RefreshFeedReport();
                }
            };
        }
        return !allowed;
    }
}

BOOL TIOOTA586IsEmptyVersionQuery(NSData *payload) {
    if (payload.length > 32) return NO;
    NSDictionary *f = TIOOTA586DecodeFrame(payload);
    return [f[@"type"] isEqual:@1] && [f[@"json"] isEqual:@{}] && ![f[@"binary"] length];
}

static BOOL GoodReply(NSUInteger t, NSDictionary *j) {
    if (![j isKindOfClass:NSDictionary.class]) return NO;
    if (t == 1) return [j[@"OsVersion"] isEqual:OtaVersion] && j[@"OtaValidationConfirmed"] == (__bridge id)kCFBooleanTrue &&
        [j[@"OtaValidationState"] isEqual:@"idle"] && [j[@"PackageTypes"] isKindOfClass:NSArray.class] &&
        [j[@"PackageTypes"] containsObject:@"files"];
    NSUInteger battery;
    if (t == 2) return Number(j[@"BatteryLevel"], &battery) && battery >= 50 && battery <= 100;
    return t == 11 && j[@"Result"] == (__bridge id)kCFBooleanTrue;
}

// A tagged host version response is never proof for an untagged probe.
// Ignore only a complete, matching, healthy version response. Invalid frames still fail closed.
static BOOL IsTaggedHostVersion(NSData *data) {
    NSUInteger n = data.length;
    if (n < 10 || n > FrameMax) return NO;
    const uint8_t *b = data.bytes;
    if (b[0] != 8 || b[1] != 1 || b[2] != 16 || b[3] != 1 || b[4] != 26) return NO;
    NSUInteger at = 5; uint64_t length;
    if (!Var(b, n, &at, &length) || !length || length > n - at) return NO;
    at += length;
    if (n - at >= 2 && b[at] == 34 && b[at + 1] == 0) at += 2;
    if (n - at != 4 || b[at] != 40 || b[at+1] != 0 || b[at+2] != 48 || b[at+3] != 0) return NO;
    NSDictionary *body = TIOOTA586DecodeFrame([data subdataWithRange:NSMakeRange(0,at)]);
    return GoodReply(1,body[@"json"]);
}

void TIOOTA586ObserveEvent(NSDictionary *event) {
    if (!TIOOTA586Build() || ![event isKindOfClass:NSDictionary.class]) return;
    @synchronized (TIOOTA586TransactionLock()) {
        NSTimeInterval now = Clock();
        if ([event[@"eventType"] isEqual:@"bleStateChange"]) {
            [Current() observeEvent:event uptime:now];
            id device = event[@"device"];
            id dev = [device isKindOfClass:NSDictionary.class] ? device[@"id"] : nil;
            BOOL known = [dev isKindOfClass:NSString.class] && [dev length] && [dev length] <= 200;
            id state = event[@"newState"];
            // The disconnect can clear OTADevice before clientReady arrives.
            if (known && PreflightDownAt[dev] && isfinite(now)) {
                NSTimeInterval down = PreflightDownAt[dev].doubleValue;
                if ([state isEqual:@"disconnected"]) PreflightDownAt[dev] = @(now);
                else if ([state isEqual:@"clientReady"] && down > 0 && now > down) {
                    [PreflightDownAt removeObjectForKey:dev];
                    // Keep a prepared reconnect available for probes. Do not reuse a plugin from the old link.
                    if ([TIOOTA586FeedStatus()[@"armed"] boolValue] && !TIOOTA586CurrentStage()) {
                        ReservedDevice = [dev copy];
                        ReservedEpoch = TIOOTA586PreparationEpoch();
                    }
                }
            }
            if (known && ![OTADevice isEqual:dev]) return;
            if ([@[@"disconnected",@"connectFail",@"interrupted",@"connectTimeOut",@"authFailed",@"authInterrupt",@"clientReady"] containsObject:state]) {
                Invalidate();
                if (![Current() isStarted]) { OTADevice = nil; OTAPlugin = nil; }
            }
            return;
        }
        if (![event[@"eventType"] isEqual:@"messageReceived"]) return;
        NSDictionary *m = event[@"message"]; NSUInteger business;
        if (![m isKindOfClass:NSDictionary.class] || !Number(m[@"businessId"], &business) ||
            ![OTADevice isEqual:m[@"deviceId"]]) return;
#if defined(CHEATER_OTA586) && (TARGET_OS_IPHONE || defined(CHEATER_OTA586_TEST_HOOKS))
        if (business == 15 && [Current() currentStage] == 2 && TIOOTA586Protected()) {
            [Current() observeConfigReply:FrameBytes(m[@"payload"]) device:OTADevice uptime:now];
            TIOOTA586RefreshFeedReport();
            return;
        }
#endif
        if (business != 9) return;
        NSData *raw = FrameBytes(m[@"payload"]);
        NSDictionary *f = TIOOTA586DecodeFrame(raw);
        if (!f && IsTaggedHostVersion(raw)) {
            TaggedHostReplies++;
            if (TaggedHostReplies <= 12) TIOOTA586RefreshFeedReport();
            return;
        }
        if (!f) { [Current() uncertain]; Invalidate(); return; }
        if ([Current() isStarted]) {
            NSMutableDictionary *normalized = [m mutableCopy]; normalized[@"payload"] = raw;
            [Current() observeEvent:@{@"eventType":@"messageReceived",@"message":normalized} uptime:now];
            TIOOTA586RefreshFeedReport();
            return;
        }
        NSUInteger t = [f[@"type"] unsignedIntegerValue];
        if ((t != 1 && t != 2 && t != 11) || ![PreflightDevice isEqual:OTADevice]) return;
        if ([f[@"binary"] length] || !GoodReply(t, f[@"json"])) { Invalidate(); return; }
        if (Received[t] || !Recent(now, Requested[t], PreflightWindow)) return;
        Received[t] = now;
        if (t == 1) ObservedVersion = OtaVersion;
        TIOOTA586RefreshFeedReport();
    }
}

static void ProbeResult(NSUInteger generation, NSUInteger type, BOOL success) {
    @synchronized (TIOOTA586TransactionLock()) {
        if (Generation != generation) return;
        if (!success || !Recent(Clock(), Requested[type], PreflightWindow)) Invalidate();
        else { Accepted[type] = YES; TIOOTA586RefreshFeedReport(); }
    }
}

BOOL TIOOTA586SendProbe(NSUInteger type, NSString *device) {
    if (type != 1 && type != 2 && type != 11) return NO;
    id plugin; NSUInteger generation; BOOL readback;
    NSUUID *round = nil;
    @synchronized (TIOOTA586TransactionLock()) {
        plugin = OTAPlugin;
        if (!TIOOTA586Protected() || ![OTADevice isEqual:device] || !plugin) { Invalidate(); return NO; }
        NSTimeInterval now = Clock();
        readback = [Current() isStarted];
        if (readback) {
            round = [Current() requestReadback:type device:device uptime:now];
            if (!round) return NO;
        } else {
            if (TIOOTA586CurrentStage() != 0) return NO;
            if (type == 1) {
                ClearProbes();
                if (PreflightDownAt[device] || !isfinite(now) || now <= 0) return NO;
                PreflightDevice = [device copy];
                FeedGeneration = [TIOOTA586FeedStatus()[@"preparation"] unsignedIntegerValue];
            }
            if (![PreflightDevice isEqual:device] || Requested[type] || !ActiveFeed(TIOOTA586FeedStatus())) {
                ClearProbes(); return NO;
            }
            if (type == 1) {
                if (!PreflightDownAt) PreflightDownAt = [NSMutableDictionary dictionary];
                PreflightDownAt[PreflightDevice] = @0;
            }
            Requested[type] = now;
            ReplyDeadline = now + PreflightWindow;
        }
        generation = Generation;
    }
    // Do not hold a gate lock across a host callback. The host may reenter synchronously.
    @try {
        Class typed = NSClassFromString(@"FlutterStandardTypedData"), callClass = NSClassFromString(@"FlutterMethodCall");
        id wrapped = ((id (*)(id, SEL, id))objc_msgSend)(typed, NSSelectorFromString(@"typedDataWithBytes:"), TIOOTA586EncodeFrame(type, nil, nil));
        id call = wrapped ? ((id (*)(id, SEL, id, id))objc_msgSend)(callClass, NSSelectorFromString(@"methodCallWithMethodName:arguments:"),
            @"rayneonet_sendMessage", @{@"businessId":@9,@"deviceId":device,@"payload":wrapped}) : nil;
        if (call) {
            ((void (*)(id, SEL, id, void (^)(id)))objc_msgSend)(plugin, NSSelectorFromString(@"handleMethodCall:result:"), call, ^(id result) {
                if (round) {
                    [Current() readbackResult:round type:type accepted:HostAccepted(result)];
                    TIOOTA586RefreshFeedReport();
                }
                else ProbeResult(generation, type, HostAccepted(result));
            });
            @synchronized (TIOOTA586TransactionLock()) {
                return generation == Generation && (!round || [Current() activeReadback:round]);
            }
        }
    } @catch (NSException *ignored) {}
    if (round) [Current() readbackResult:round type:type accepted:NO];
    else ProbeResult(generation, type, NO);
    return NO;
}

static BOOL Requirements(NSError **error) {
    NSString *failure = nil;
    if (UnresolvedTransfer()) failure = @"上次传输结果待核对，禁止再次授权。";
    else if (!TIOOTA586Protected()) failure = @"宿主校验或传输保护未通过。";
    else if (!TIOOTA586AutomaticUpdateOff()) failure = @"请先在官方设置中关闭固件自动更新。";
    else if (!ActiveFeed(TIOOTA586FeedStatus())) failure = @"请重新准备只下载并执行预检。";
    else if (!OTAPlugin || !Ready(Clock())) failure = @"同一设备的版本、电量、空闲回执缺失或过期。";
    if (failure) Error(error, failure);
    return !failure;
}

static BOOL SameConfirmation(NSString *word, NSString *device, NSUInteger preparation, NSUInteger probes) {
    return [word isEqual:TIOOTA586CandidateName()] && [device isEqual:OTADevice] &&
        preparation == FeedGeneration && probes == Generation && TIOOTA586CurrentStage() == 0;
}

BOOL TIOOTA586Authorize(NSString *confirmation, NSString *device, NSUInteger preparation, NSUInteger probes, NSError **error) {
    @synchronized (TIOOTA586TransactionLock()) {
        if (!SameConfirmation(confirmation,device,preparation,probes)) {
            Error(error, @"候选、眼镜或预检已变化，请重新输入确认词。"); return NO;
        }
        if (!Requirements(error)) return NO;
    }
    // Read into an isolated gate. A cancellation during disk I/O wins.
    if (!TIOOTA586Read(TIOOTA586StoredArchiveURL(TIOOTA586ActiveStoreDirectory()), error)) return NO;
    TIOOTA586Gate *checked = [TIOOTA586Gate new];
    if (![checked prepareDirectory:TIOOTA586PayloadsDirectory() device:device uptime:Clock() error:error]) return NO;
#if defined(CHEATER_OTA586_TEST_HOOKS)
    dispatch_block_t hook = BeforeCommit; BeforeCommit = nil;
    if (hook) hook();
#endif
    @synchronized (TIOOTA586TransactionLock()) {
        if (!SameConfirmation(confirmation,device,preparation,probes)) {
            Error(error, @"校验期间已取消或更换设备，未授权。"); return NO;
        }
        if (!Requirements(error)) return NO;
        [Current() adoptCheckedGate:checked uptime:Clock()];
        TIOOTA586RefreshFeedReport();
        return YES;
    }
}

BOOL TIOOTA586DashboardBlocked(void) {
    @synchronized (TIOOTA586TransactionLock()) {
        return TIOOTA586FeedPreparing() || TIOOTA586CurrentStage() != 0 || UnresolvedTransfer() || [TIOOTA586FeedStatus()[@"armed"] boolValue];
    }
}
NSUInteger TIOOTA586DashboardEpoch(void) { return TIOOTA586PreparationEpoch(); }

BOOL TIOOTA586Cancel(void) {
    @synchronized (TIOOTA586TransactionLock()) {
        if (![Current() cancel]) return NO;
        ClearProbes(); TIOOTA586FeedDisarm(); return YES;
    }
}

BOOL TIOOTA586Release(NSString *device, NSTimeInterval now, NSError **error) {
    @synchronized (TIOOTA586TransactionLock()) {
        if (![Current() releaseDevice:device uptime:now error:error]) return NO;
        ClearProbes(); TIOOTA586FeedDisarm(); return YES;
    }
}

BOOL TIOOTA586FreshBoot(NSTimeInterval now) { return [Current() freshBoot:now]; }
BOOL TIOOTA586RecoveryAllowed(NSString *device, NSTimeInterval now) {
    return [Current() recoveryAllowed:device uptime:now];
}

NSDictionary *TIOOTA586Status(void) {
    @synchronized (TIOOTA586TransactionLock()) {
        NSUInteger stage = TIOOTA586CurrentStage();
        NSDictionary *feed = TIOOTA586FeedStatus();

        NSMutableDictionary *m = [[Current() status] mutableCopy];
        m[@"flashBuild"] = @(TIOOTA586Build());
        m[@"guard"] = TIOOTA586GuardStatus();
        m[@"automaticUpdateDisabled"] = @(TIOOTA586AutomaticUpdateOff());
        m[@"automaticUpdateEvidence"] = TIOOTA586AutomaticUpdateEvidence();
        m[@"probeGeneration"] = @(Generation);
        NSTimeInterval now = Clock();
        m[@"retrySeconds"] = @(MAX(0, floor(ReplyDeadline - now) + 1));
        m[@"capturedDevice"] = OTADevice ?: @"";
        m[@"observedVersion"] = ObservedVersion ?: @"";
        BOOL unresolved = stage == 0 && UnresolvedTransfer();
        m[@"unresolvedTransfer"] = @(unresolved);
        BOOL ready = stage == 0 && !unresolved && ActiveFeed(feed) && Ready(now);
        BOOL used = OTADevice ? PreflightDownAt[OTADevice] != nil : PreflightDownAt.count != 0;
        BOOL pending = PreflightDevice && OTAPlugin && ActiveFeed(feed) && now <= ReplyDeadline;
        m[@"autoPreflightReady"] = @(ready);
        m[@"preflightNeedsReconnect"] = @(stage == 0 && used && !ready && !pending);
        m[@"feed"] = feed;
        m[@"feedPreparing"] = @(TIOOTA586FeedPreparing());
        BOOL canRead = ![m[@"readbackRequested"] boolValue] && TIOOTA586RecoveryAllowed(OTADevice, now);
        m[@"canReadBack"] = @(canRead);
        BOOL idle = [Current() transferIdleConfirmedAt:now];
        BOOL supported = TIOOTA586FreshBoot(now);
        m[@"transferIdleConfirmed"] = @(idle);
        m[@"r3CapabilityConfirmed"] = @(supported);
        m[@"candidateVerificationPending"] = @((BOOL)(unresolved || (stage >= 2 && !supported)));
        m[@"freshBoot"] = @(supported);
        return m;
    }
}
