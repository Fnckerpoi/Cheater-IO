#import <Foundation/Foundation.h>
#import <mach-o/loader.h>

// Inspected host builds only. The main-executable UUID is read from the
// official CheaterIO 1.1.1 (586) IPA Payload/Runner.app/Runner; interface
// signatures are independently checked before installing hooks.
static inline NSString *TIOHostExpectedUUID586(NSDictionary *info) {
    NSString *version=info[@"CFBundleShortVersionString"];
    NSString *build=[info[@"CFBundleVersion"] description];
    if([version isEqual:@"1.1.1"]&&[build isEqual:@"586"])return @"6EDAD593-1B33-3587-9504-0FAA4E793CC4";
    return nil;
}
static inline BOOL TIOOTA586HostImageMatches(const struct mach_header *h,NSDictionary *info) {
    NSString *expected=TIOHostExpectedUUID586(info);
    if(!expected||!h||h->magic!=MH_MAGIC_64||h->filetype!=MH_EXECUTE||h->ncmds>1024||h->sizeofcmds>1024*1024)return NO;
    const uint8_t *p=(const uint8_t *)h+sizeof(struct mach_header_64),*end=p+h->sizeofcmds;
    for(uint32_t i=0;i<h->ncmds;i++){
        if((size_t)(end-p)<sizeof(struct load_command))return NO;
        const struct load_command *c=(const void *)p;
        if(c->cmdsize<sizeof(*c)||c->cmdsize%8||c->cmdsize>(size_t)(end-p))return NO;
        if(c->cmd==LC_UUID){if(c->cmdsize!=sizeof(struct uuid_command))return NO;return [[[[NSUUID alloc]initWithUUIDBytes:((const struct uuid_command *)c)->uuid] UUIDString] isEqual:expected];}
        p+=c->cmdsize;
    }
    return NO;
}
