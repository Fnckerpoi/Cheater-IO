#import <Foundation/Foundation.h>
// Pinned T10813-CROWN-R3-layout1 candidate archive checks. Port of
// ios107-edition/ExperimentalOTA.h ZIP verification with the 586 candidate
// values. Read-only / local-staging only: nothing here sends anything.

NSString * TIOOTA586CandidateName(void);
NSUInteger TIOOTA586ArchiveBytes(void);
NSString *TIOOTA586ArchiveSHA(void);
// <directory>/<sha256>.zip
NSURL *TIOOTA586StoredArchiveURL(NSURL *directory);
// <AppSupport>/TurboIOPrivateAddon/ExperimentalOTA
NSURL *TIOOTA586StoreDirectory(void);
// <Home>/Documents/T10813-CROWN-R3-layout1-lab.zip
NSURL *TIOOTA586DeliveredArchiveURL(void);
// Size + SHA-256 verdict for candidate bytes. Fails closed on anything else.
BOOL TIOOTA586Check(NSData *data, NSError **error);
// Chunked regular-file read with a hard size cap (rejects symlinks and oversized archives).
NSData *TIOOTA586Read(NSURL *url, NSError **error);
// JSON-safe summary dictionary for a verified archive on disk, or nil on error.
NSDictionary *TIOOTA586ArchiveReport(NSURL *url, NSError **error);
// Save the verified ZIP into directory as <sha>.zip, exclusively, 0600,
// excluded from backup and protected until first user authentication. Never overwrites.
BOOL TIOOTA586Import(NSURL *source, NSURL *directory, NSError **error);
