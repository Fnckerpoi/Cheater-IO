#ifndef TURBO_NAV_SERVICE_H
#define TURBO_NAV_SERVICE_H
#include "../image-upload-test/native_file_bridge.h"
typedef struct {
 void *row,*label,*icon,*dot,*app,*control;
 void *reserved_music,*reserved_reader,*diagnostics,*reserved_focus;
 uint32_t back_until;
 void *quad,*reserved_ride,*apps,*reserved_english,*reserved_dots,*media;
} TNNavSlot;
static inline bool tn_back_blocked(TNNavSlot *s,uint32_t now){return s&&s->back_until&&(int32_t)(s->back_until-now)>0;}
TNNavSlot *tn_slot_create(void *app);
void tn_slot_destroy(TNNavSlot *);
void m8_hook_vm_event(void *event);
#endif
