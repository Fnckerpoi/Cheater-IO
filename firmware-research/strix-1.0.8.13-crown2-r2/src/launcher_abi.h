#ifndef TURBO_10715_LAUNCHER_ABI_H
#define TURBO_10715_LAUNCHER_ABI_H

#include <stdbool.h>

/* Verified from 1.0.8.13 AppListViewVenus1 (0x3a4 bytes) & ViewManager. */
enum {
    TIO107_MENU_ROOT = 0x104,
    TIO107_MENU_WHEEL_STATE = 0x310,
    TIO107_MENU_SELECTED = 0x388,
    TIO107_MENU_MODAL = 0x391,
    TIO107_MENU_MANAGER = 0x398,
    TIO107_MANAGER_MENU = 0x20,
    TIO107_MENU_OWNER_BYTES = 0x3a4,
    TIO107_MANAGER_GLOBAL = 0x199222b8,
};

void *tio107_launcher_manager(void);
bool fm107_wheel(void *,int);
bool fm107_confirm(void *,bool (*)(void *),bool (*)(void *,unsigned));

#endif
