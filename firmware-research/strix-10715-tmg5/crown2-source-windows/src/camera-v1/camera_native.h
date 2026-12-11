#ifndef TURBO_MEDIA_NATIVE_H
#define TURBO_MEDIA_NATIVE_H
#include "../image-upload-test/native_file_bridge.h"
/* Shared launcher modal for TVP1 video, TBV3 throughput and TIM1 motion. */
typedef struct {void *app,*control;} MediaSlot;
MediaSlot *media_slot_create(void *);
void media_slot_destroy(MediaSlot *);
void media_slot_hidden(MediaSlot *);
unsigned media_visible_mode(void *);
bool media_event(void *);
void media_wheel(void *,int);
void media_message(const TIONativeMessage *);
#endif
