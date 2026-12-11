#ifndef TIO_MENU8_NATIVE_CAROUSEL_H
#define TIO_MENU8_NATIVE_CAROUSEL_H
#include <stdint.h>
#include <stdbool.h>
/* The original launcher allocation has a 32-byte extension. Keep the
 * navigation pointer at its established offset through the reserved fields. */
typedef struct {
  void *row, *label, *icon, *dot;
  void *reserved_page;
  uint32_t last_session, errors;
  void *navigation;
} M8NativeTail;
#if UINTPTR_MAX == 0xffffffff
_Static_assert(sizeof(M8NativeTail)==32,"native launcher extension size");
#endif
int m8_hook_frame_start(int index);
int m8_hook_frame_index(int frame);
void m8_hook_names(void *app);
void m8_hook_dots(void *app);
void m8_hook_delete_dots(void *app);
void m8_hook_lottie(void *app);
void m8_hook_label_frame(void *app,int frame);
void m8_hook_label_index(void *app,int index);
void m8_hook_indicator(void *app,int frame,int previous);
bool m8_hook_frame(void *app,int frame);
const char *m8_hook_app_id(int index);
void m8_hook_refresh_label(void *app,int index);
#endif
