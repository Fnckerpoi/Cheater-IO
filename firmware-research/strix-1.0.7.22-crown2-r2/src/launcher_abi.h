#ifndef TURBO_10715_LAUNCHER_ABI_H
#define TURBO_10715_LAUNCHER_ABI_H

#include <stdbool.h>

/* Verified from 1.0.7.22 AppListViewVenus1 (0x2bc bytes) & ViewManager. */
enum {
    TIO107_MENU_ROOT = 0x34,
    TIO107_MENU_WHEEL_STATE = 0x230,
    TIO107_MENU_SELECTED = 0x2a0,
    TIO107_MENU_MODAL = 0x2a9,
    TIO107_MENU_MANAGER = 0x2b0,
    TIO107_MANAGER_MENU = 0x20,
    TIO107_MENU_OWNER_BYTES = 0x2bc,
    TIO107_MANAGER_GLOBAL = 0x199791b8,
};

void *tio107_launcher_manager(void);
bool fm107_wheel(void *,int);
bool fm107_confirm(void *,bool (*)(void *),bool (*)(void *,unsigned));

#endif
