#import "ExperimentalOTA586.h"
#import <CommonCrypto/CommonDigest.h>
#import <TargetConditionals.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

static NSString * const ErrorDomain = @"TIOOTA586";
NSString *TIOOTA586CandidateName(void) { return @"T10813-CROWN-R3-layout1"; }

static id Fail(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:ErrorDomain code:1
                          userInfo:@{NSLocalizedDescriptionKey: message}];
    return nil;
}

static NSString *SHA256Hex(NSData *data) {
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (unsigned i = 0; i < CC_SHA256_DIGEST_LENGTH; ++i) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

NSUInteger TIOOTA586ArchiveBytes(void) { return 11382975; }

NSString *TIOOTA586ArchiveSHA(void) {
    return @"3d6343ac75b41834ee969cdfeb550988789cc5e19b256d1caac71f0937d25dec";
}

NSURL *TIOOTA586StoredArchiveURL(NSURL *directory) {
    if (![directory isKindOfClass:NSURL.class] || !directory.isFileURL || directory.path.length < 1) return nil;
    return [directory URLByAppendingPathComponent:[TIOOTA586ArchiveSHA() stringByAppendingString:@".zip"] isDirectory:NO];
}

NSURL *TIOOTA586StoreDirectory(void) {
    return [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:
            @"Library/Application Support/TurboIOPrivateAddon/ExperimentalOTA"] isDirectory:YES];
}

NSURL *TIOOTA586DeliveredArchiveURL(void) {
    return [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:
            [@"Documents" stringByAppendingPathComponent:[TIOOTA586CandidateName() stringByAppendingString:@"-lab.zip"]]] isDirectory:NO];
}

BOOL TIOOTA586Check(NSData *data, NSError **error) {
    if (![data isKindOfClass:NSData.class] || data.length != TIOOTA586ArchiveBytes()) {
        Fail(error, @"文件大小不符。只接受本次 T10813-CROWN-R3 实验 ZIP，未保存、未发送。");
        return NO;
    }
    if (![SHA256Hex(data) isEqual:TIOOTA586ArchiveSHA()]) {
        Fail(error, @"SHA-256 不匹配。拒绝未知、旧版或已修改的包，未发送。");
        return NO;
    }
    return YES;
}

NSData *TIOOTA586Read(NSURL *url, NSError **error) {
    if (![url isKindOfClass:NSURL.class] || !url.isFileURL || url.path.length < 1)
        return Fail(error, @"只接受本地候选 ZIP 文件路径。");
    int fd = open(url.path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return Fail(error, @"候选 ZIP 不存在、不可读或为符号链接，未保存、未发送。");
    @try {
        struct stat st;
        NSUInteger expected = TIOOTA586ArchiveBytes();
        if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size != (off_t)expected)
            return Fail(error, @"候选 ZIP 类型或大小不符，未保存、未发送。");
        NSMutableData *data = [NSMutableData dataWithCapacity:expected];
        uint8_t buffer[65536];
        while (data.length < expected) {
            ssize_t got = read(fd, buffer, MIN(sizeof(buffer), expected - data.length));
            if (got < 0 && errno == EINTR) continue;
            if (got <= 0) return Fail(error, @"候选 ZIP 读取不完整，未保存、未发送。");
            [data appendBytes:buffer length:(NSUInteger)got];
        }
        uint8_t extra = 0;
        ssize_t tail = 0;
        do { tail = read(fd, &extra, 1); } while (tail < 0 && errno == EINTR);
        if (tail != 0) return Fail(error, @"候选 ZIP 在读取期间发生变化，未保存、未发送。");
        return TIOOTA586Check(data, error) ? data : nil;
    } @finally {
        close(fd);
    }
}

NSDictionary *TIOOTA586ArchiveReport(NSURL *url, NSError **error) {
    NSData *data = TIOOTA586Read(url, error);
    if (!data) return nil;
    return @{@"schema": @1,
             @"candidate": TIOOTA586CandidateName(),
             @"baseFirmware": @"1.0.8.13",
             @"archiveSHA256": TIOOTA586ArchiveSHA(),
             @"archiveBytes": @(data.length),
             @"changedPayloads": @[@"nuttx_ap.bin", @"OtaFileInfo.json"],
             @"unchangedPayloadCount": @22,
             @"integrityPassed": @YES,
             @"sent": @NO,
             @"runtimeValidated": @NO};
}

static BOOL ApplyProtectedAttributes(NSString *filePath, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableDictionary *attrs = [NSMutableDictionary dictionaryWithObject:@0600 forKey:NSFilePosixPermissions];
#if TARGET_OS_IPHONE
    attrs[NSFileProtectionKey] = NSFileProtectionCompleteUntilFirstUserAuthentication;
#endif
    if (![fm setAttributes:attrs ofItemAtPath:filePath error:nil]) {
        Fail(error, @"候选 ZIP 权限或保护级别设置失败。");
        return NO;
    }
    return YES;
}

BOOL TIOOTA586Import(NSURL *source, NSURL *directory, NSError **error) {
    if (![directory isKindOfClass:NSURL.class] || !directory.isFileURL || directory.path.length < 1) {
        Fail(error, @"存储目录无效。");
        return NO;
    }
    NSData *data = TIOOTA586Read(source, error);
    if (!data) return NO;
    NSString *dirPath = directory.path;
    struct stat dirStat;
    if (lstat(dirPath.fileSystemRepresentation, &dirStat) == 0 && !S_ISDIR(dirStat.st_mode)) {
        Fail(error, @"存储目录路径不是普通目录。");
        return NO;
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm createDirectoryAtURL:directory withIntermediateDirectories:YES
                       attributes:@{NSFilePosixPermissions: @0700} error:nil]) {
        Fail(error, @"存储目录无法创建。");
        return NO;
    }
    if (![fm setAttributes:@{NSFilePosixPermissions: @0700} ofItemAtPath:dirPath error:nil]) {
        Fail(error, @"存储目录权限设置失败。");
        return NO;
    }
    if (![directory setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil]) {
        Fail(error, @"存储目录备份排除属性设置失败。");
        return NO;
    }
    NSURL *targetURL = TIOOTA586StoredArchiveURL(directory);
    NSString *target = targetURL.path;
    struct stat existingStat;
    if (lstat(target.fileSystemRepresentation, &existingStat) == 0) {
        if (!S_ISREG(existingStat.st_mode)) {
            Fail(error, @"存储目录已有同名非常规项；拒绝覆盖。");
            return NO;
        }
        NSData *stored = TIOOTA586Read(targetURL, error);
        if (!stored || ![stored isEqualToData:data]) {
            Fail(error, @"存储目录已有同名文件且内容不符；拒绝覆盖。");
            return NO;
        }
        return ApplyProtectedAttributes(target, error);
    } else if (errno != ENOENT) {
        Fail(error, @"存储目录目标状态无法核实。");
        return NO;
    }
    NSString *staging = [dirPath stringByAppendingPathComponent:
                         [NSString stringWithFormat:@".import-%@.tmp", NSUUID.UUID.UUIDString]];
    int fd = open(staging.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) {
        Fail(error, @"候选 ZIP 暂存文件无法创建。");
        return NO;
    }
    BOOL wrote = YES;
    const uint8_t *bytes = data.bytes;
    NSUInteger remaining = data.length;
    while (remaining > 0) {
        ssize_t n = write(fd, bytes, MIN(remaining, (NSUInteger)65536));
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { wrote = NO; break; }
        bytes += n;
        remaining -= (NSUInteger)n;
    }
    if (wrote && fsync(fd) != 0) wrote = NO;
    close(fd);
    if (!wrote || !ApplyProtectedAttributes(staging, error)) {
        unlink(staging.fileSystemRepresentation);
        if (!wrote) Fail(error, @"候选 ZIP 写入失败。");
        return NO;
    }
    int linked = link(staging.fileSystemRepresentation, target.fileSystemRepresentation);
    int linkErrno = errno;
    unlink(staging.fileSystemRepresentation);
    if (linked != 0) {
        if (linkErrno == EEXIST) {
            NSData *stored = TIOOTA586Read(targetURL, error);
            if (stored && [stored isEqualToData:data]) return ApplyProtectedAttributes(target, error);
            Fail(error, @"存储目录已有同名文件且内容不符；拒绝覆盖。");
            return NO;
        }
        Fail(error, @"候选 ZIP 原子落盘失败。");
        return NO;
    }
    return TIOOTA586Read(targetURL, error) != nil;
}
