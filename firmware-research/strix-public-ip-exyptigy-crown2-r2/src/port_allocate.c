#include <stddef.h>
#include "navigation-runtime-v1/menu9.h"
extern void *port_stock_new(size_t);
/* Replaces exactly movs r0,#stock_size + BL operator new. The caller resumes
 * before mov r6,r0, preserving its allocation-failure and constructor paths. */
void *port_allocate_menu(void){
    return port_stock_new(TIO_STOCK_MENU_BYTES+sizeof(M8NativeTail));
}
