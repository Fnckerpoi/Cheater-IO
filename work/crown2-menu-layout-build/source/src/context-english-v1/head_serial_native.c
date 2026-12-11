#include "../wake_diag.h"
#include "head_serial_native.h"
#include <stddef.h>

/* ONLY this backend writes the reserved flags. No extra RAM/BSS, no access to
 * an old monitor outside the short critical section. The named kernel semaphore
 * outlives monitor replacement; constructors/publication/destruction and ALL
 * low-level commands must use the same serialization domain before activation.
 *
 * BTH start -4 means already running, NOT success; stop -5 means already idle.
 * AP timeout (-1) remains uncertain. Never grant a lease after an uncertain ACK.
 */
enum {OWN_RUNNING=1,UNCERTAIN=2};
extern int ce_stock_head_start_body(void),ce_stock_head_stop_body(void);
static inline uint32_t critical(void){uint32_t old;__asm volatile("mrs %0, primask\n cpsid i":"=r"(old)::"memory");return old;}
static inline void restore(uint32_t old){__asm volatile("dmb\n msr primask, %0"::"r"(old):"memory");}
static void *volatile *slot(void){return (void *volatile *)(uintptr_t)0x19604570;}
static CEHeadLifetime *state(void *p){return p?(CEHeadLifetime *)((uint8_t *)p+CE_HEAD_STOCK_BYTES):NULL;}
static bool valid(const CEHeadLifetime *s){return s&&s->magic==CE_HEAD_TAIL_MAGIC;}
static bool thread_context(void){uint32_t irq,mask,priority;__asm volatile("mrs %0, ipsr\n mrs %1, primask\n mrs %2, basepri":"=r"(irq),"=r"(mask),"=r"(priority));return !irq&&!mask&&!priority;}
static void *lock(bool wait){
    if(!thread_context())return NULL;
    /* Pinned NuttX O_CREAT=4, SEM_FAILED=NULL. Kernel named semaphore remains
     * linked for this boot; never sem_unlink or replace an in-use lock. */
    void *p=((void *(*)(const char *,int,...))(uintptr_t)0x122ad5)("/turbo_ce_head",4,0600,1u);
    if(!p)return NULL;
    int result=((int (*)(void *))(uintptr_t)(wait?0x121a91:0x121aa5))(p);
    if(result<0){((int (*)(void *))(uintptr_t)0x122b4d)(p);return NULL;}
    return p;
}
static void unlock(void *p){if(p){((int (*)(void *))(uintptr_t)0x121cf9)(p);((int (*)(void *))(uintptr_t)0x122b4d)(p);}}
/* Caller holds the named semaphore. Only a positively acknowledged ENGLISH
 * start can set OWN_RUNNING. Original starts always clear it before forwarding.
 * Therefore this can never stop a positively acknowledged original session. */
static bool drain(int *rc){
    uint32_t key=critical();CEHeadLifetime *s=state(*slot());bool running=valid(s)&&(s->reserved&OWN_RUNNING);restore(key);
    if(!running)return true;
    int result=ce_stock_head_stop_body();*rc=result;
    key=critical();s=state(*slot());if(valid(s)){
        s->lease=0;s->reserved&=~OWN_RUNNING;
        if(result!=0&&result!=-5)s->reserved|=UNCERTAIN;
    }restore(key);return result==0||result==-5;
}
int ce_serial_foreign(unsigned op,uint32_t caller){int drain_rc=0x70000000;
    if(op!=1&&op!=2)return -1;
    ce_native_head_command(op,caller); // prompt revocation, no wait in critical section
    void *sem=lock(true);if(!sem){if(thread_context())tw_head(TW_HEAD_LOCK,op,-1,caller);return -1;}
    ce_native_head_command(op,caller); // recheck after waiting/publication changes
    if(op==1)(void)drain(&drain_rc);
    uint32_t key=critical();CEHeadLifetime *s=state(*slot());if(valid(s))s->reserved&=~OWN_RUNNING;restore(key);
    int result=op==1?ce_stock_head_start_body():ce_stock_head_stop_body();
    key=critical();s=state(*slot());if(valid(s)){
        if(op==2&&(result==0||result==-5))s->reserved&=~UNCERTAIN;
        else if(result!=0&&result!=-4&&result!=-5)s->reserved|=UNCERTAIN;
    }restore(key);unlock(sem);if(drain_rc!=0x70000000&&thread_context())tw_event(TW_HEAD_RESULT,2,drain_rc);tw_head(TW_HEAD_FOREIGN,op,result,caller);return result;
}
void *ce_serial_publish(void *manager,void *replacement){int drain_rc=0x70000000;
    if((uintptr_t)manager!=0x19604558)return NULL;
    void *sem=lock(true);if(sem)(void)drain(&drain_rc);
    uint32_t key=critical();void *old=*slot();CEHeadLifetime *before=state(old),*after=state(replacement);
    if(valid(after)&&valid(before)){
        *after=*before;after->lease=0;
        if(!sem||after->reserved&OWN_RUNNING)after->reserved|=UNCERTAIN;
        after->reserved&=~OWN_RUNNING;
    }
    *slot()=replacement;restore(key);unlock(sem);if(drain_rc!=0x70000000&&thread_context())tw_event(TW_HEAD_RESULT,2,drain_rc);return old;
}
void *ce_serial_retire(void *manager){return ce_serial_publish(manager,NULL);}
void ce_serial_before_destroy(void *monitor){int drain_rc=0x70000000;
    if(!monitor)return;
    void *sem=lock(true);
    uint32_t key=critical();bool current=*slot()==monitor;restore(key);
    if(current){
        if(sem)(void)drain(&drain_rc);
        key=critical();if(*slot()==monitor)*slot()=NULL;restore(key);
    }
    unlock(sem);if(drain_rc!=0x70000000&&thread_context())tw_event(TW_HEAD_RESULT,2,drain_rc);
}
