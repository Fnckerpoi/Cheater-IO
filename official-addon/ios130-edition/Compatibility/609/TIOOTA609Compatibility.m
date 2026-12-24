#import "TIOOTA609Compatibility.h"
#import <CommonCrypto/CommonDigest.h>
static NSString * const CandidateSHA = @"33f7d1a94fa42e62c779cdd28a72564090d1a62f7b4e694d7b64bc1941b43bd1";
static NSUInteger const CandidateBytes = 11539869;
static NSString * const BaseLabel = @"1.0.8.22";
static NSString * const VersionCode = @"01.00.08.0022";
static NSString *Hex(NSData *data){uint8_t d[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,d);NSMutableString *s=[NSMutableString stringWithCapacity:64];for(int i=0;i<CC_SHA256_DIGEST_LENGTH;i++)[s appendFormat:@"%02x",d[i]];return s;}
static NSDictionary *Fail(NSError **e,NSString *m){if(e)*e=[NSError errorWithDomain:@"TurboIO.OTA609Compatibility" code:1 userInfo:@{NSLocalizedDescriptionKey:m}];return nil;}
BOOL TIOOTA609HostMatches(NSDictionary *i){return [i[@"CFBundleIdentifier"] isEqual:@"com.duriea.CheaterIO"]&&[i[@"CFBundleShortVersionString"] isEqual:@"1.1.5"]&&[i[@"CFBundleVersion"] description].integerValue==609;}
NSDictionary *TIOOTA609AuthorizeCandidate(NSData *d,NSError **e){if(![d isKindOfClass:NSData.class]||d.length!=CandidateBytes)return Fail(e,@"T10822 字节数不匹配");NSString *h=Hex(d);if(![h isEqual:CandidateSHA])return Fail(e,@"T10822 SHA-256 不匹配");return @{@"candidate":@"T10822-CROWN-R3-lab",@"base":BaseLabel,@"versionCode":VersionCode,@"archiveBytes":@(CandidateBytes),@"archiveSHA256":h,@"compatibilityOnly":@YES,@"flashAuthorized":@NO,@"sent":@NO};}
NSString *TIOOTA609CandidateSHA256(void){return CandidateSHA;}
NSUInteger TIOOTA609CandidateBytes(void){return CandidateBytes;}
NSString *TIOOTA609BaseLabel(void){return BaseLabel;}
NSString *TIOOTA609VersionCode(void){return VersionCode;}
