/* Launcher hooks for the stock catalog and the App Gallery. */
#include "../navigation-runtime-v1/menu9.h"
#include "../diagnostics-v1/diagnostics_service.h"
#include "../focus-v1/focus_menu.h"
#include "../app-runtime-v1/app_service.h"
#include "../camera-v1/camera_native.h"

extern void *stock_ctor(void *),*tio107_stock_ensure_menu(void *);
extern void stock_show(void *),stock_hide(void *),stock_destroy(void *),stock_wheel_raw(int,void *);
extern bool stock_open_selected(void *);
extern void stock_message(void *,const TIONativeMessage *),tgr_native_message(const TIONativeMessage *);
extern uint32_t stream_tick(void);
extern int stream_queue_send(unsigned,const TIONativeMessage *);
extern void native_log(unsigned,unsigned,unsigned,unsigned,const char *,...);

static M8NativeTail *tail(void *app){return (M8NativeTail *)((uint8_t *)app+TIO_STOCK_MENU_BYTES);}
static TNNavSlot *slot(void *app){return tail(app)->navigation;}

void *m8_hook_ctor(void *app){
  stock_ctor(app);
  M8NativeTail *t=tail(app);
  for(unsigned i=0;i<sizeof *t;i++)((volatile uint8_t *)t)[i]=0;
  TNNavSlot *s=t->navigation=tn_slot_create(app);
  if(s){s->apps=tap_menu_create(app);s->media=media_slot_create(app);}
  return app;
}
void m8_hook_show(void *app){stock_show(app);fm_show(app);}
void m8_hook_hide(void *app){
  TNNavSlot *s=slot(app);
  if(s)media_slot_hidden(s->media);
  tap_service_hidden(app);
  fm_hide(app);
  stock_hide(app);
}
void m8_hook_destroy(void *app){
  TNNavSlot *s=slot(app);
  if(s){media_slot_destroy(s->media);s->media=NULL;}
  fm_destroy(app);
  if(s){tap_menu_destroy(s->apps);s->apps=NULL;td_slot_destroy(s);tn_slot_destroy(s);tail(app)->navigation=NULL;}
  stock_destroy(app);
}
void m8_hook_wheel_raw(int delta,void *wc){
  void *vm=tio107_launcher_manager();
  void *app=vm?*(void **)((uint8_t *)vm+TIO107_MANAGER_MENU):NULL;
  if(app&&wc==(void *)((uint8_t *)app+TIO107_MENU_WHEEL_STATE)){
    if(media_visible_mode(app)){media_wheel(app,delta);return;}
    if(tap_service_visible(app)){tap_service_wheel(app,delta);return;}
    if(fm107_wheel(app,delta))return;
  }
  stock_wheel_raw(delta,wc);
}
static bool open_custom(void *app,unsigned index){
  if(index!=TIO_SLOT_APPS)return false;
  bool opened=tap_service_open(app);
  native_log(1,0,0,0,"[TurboMenu8] event=%u result=%u",90u,(unsigned)opened);
  return true;
}
bool m8_hook_confirm(void *app){
  if(media_visible_mode(app)||tn_back_blocked(slot(app),stream_tick())||tap_service_visible(app))return true;
  return fm107_confirm(app,stock_open_selected,open_custom)||stock_open_selected(app);
}
void *tio107_launcher_manager(void){return *(void *volatile const *)(uintptr_t)TIO107_MANAGER_GLOBAL;}
void *nav_ensure_menu(void *manager){
  if(!manager||manager!=tio107_launcher_manager())return NULL;
  return tio107_stock_ensure_menu(manager);
}
void tio_hook_file(const TIONativeFile *file){
  if(tap_service_file(file,stream_queue_send)!=TIO_FOREIGN)return;
  (void)td_file_receive(file,stream_queue_send);
}
void m8_hook_message(void *handler,const TIONativeMessage *message){
  media_message(message);
  tgr_native_message(message); /* Borrowed bytes are released by the stock handler. */
  if(tap_service_ours(message)){tap_service_message(message);return;}
  if(td_message_is_ours(message)){td_message_dispatch(message);return;}
  stock_message(handler,message);
}
