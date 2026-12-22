#ifndef CE_HEAD_SERIAL_NATIVE_H
#define CE_HEAD_SERIAL_NATIVE_H
#include "head_lifetime.h"
int ce_serial_foreign(unsigned op,uint32_t original_caller);
void *ce_serial_publish(void *manager,void *replacement);
void *ce_serial_retire(void *manager);
void ce_serial_before_destroy(void *monitor);
#endif
