#import "TIOOTA609Compatibility.h"
#import <Foundation/Foundation.h>
#include <assert.h>
int main(void){@autoreleasepool{NSDictionary *h=@{@"CFBundleIdentifier":@"com.duriea.CheaterIO",@"CFBundleShortVersionString":@"1.1.5",@"CFBundleVersion":@"609"};assert(TIOOTA609HostMatches(h));assert(!TIOOTA609HostMatches(@{@"CFBundleIdentifier":@"com.rayneo.venus.pub",@"CFBundleShortVersionString":@"1.0.30",@"CFBundleVersion":@"523"}));NSError *e;assert(!TIOOTA609AuthorizeCandidate([NSMutableData dataWithLength:TIOOTA609CandidateBytes()],&e));puts("PASS");}return 0;}
