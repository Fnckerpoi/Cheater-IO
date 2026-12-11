/* Shared slot and event routing for the remaining TurboIO apps. */
#include <string.h>
#include "nav_service.h"
#include "../camera-v1/camera_native.h"
#include "../app-runtime-v1/app_service.h"

extern void *stream_memalign(size_t, size_t);
extern void stream_free(void *);
extern void stock_vm_event(void *), *stream_event_user(void *);
extern unsigned native_event_code(void *);
extern bool native_wake_overlay(void), focus_screen_on(void);

TNNavSlot *tn_slot_create(void *app) {
    TNNavSlot *slot = stream_memalign(8, sizeof *slot);
    if (slot) {
        memset(slot, 0, sizeof *slot);
        slot->app = app;
    }
    return slot;
}

void tn_slot_destroy(TNNavSlot *slot) {
    if (slot) stream_free(slot);
}

void m8_hook_vm_event(void *event){
 void *manager=tio107_launcher_manager();
 if(manager&&event&&stream_event_user(event)==manager&&
    native_event_code(event)==0xe&&!native_wake_overlay()&&focus_screen_on()&&
    (media_event(event)||tap_service_event(event)))return;
 stock_vm_event(event);
}
