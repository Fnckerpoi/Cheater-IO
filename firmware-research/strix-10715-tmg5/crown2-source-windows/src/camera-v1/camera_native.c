/* Launcher UI shared by TVP1 video, TBV3 throughput and TIM1 motion. */
#include "../wake_diag.h"
#include "../video-player-v1/player.c"
#include "camera_native.h"
#include "camera.h"
#include "../transport-bench-v1/bench_session.h"
extern uint32_t tap_random(void);
#include "../navigation-runtime-v1/nav_service.h"
#include "../navigation-runtime-v1/nav_lvgl.h"
#include "../navigation-runtime-v1/menu9.h"
#include "../weread-v1/reader_input.h"
#include "../focus-v1/focus_menu.h"
#include "../app-runtime-v1/app_service.h"
#include "../imu-trace-v1/acquire.h"
#include <string.h>
typedef struct {TIAcquire acquire;TITrace trace;unsigned stride,bank,drops;uint8_t pixels[2][(TI_WIDTH+4)*TI_HEIGHT] __attribute__((aligned(64)));} TIMotion;
typedef struct {
 unsigned mode;
 MediaSlot *slot;void *app,*timer,*root,*canvas,*title,*state,*hint;
 WRInput input;uint32_t sid,seq,event,seen,hold,back;
 bool closing,transitioning,backed;
 TIMotion *motion;VPPlayer *video;
 TBSession *bench;uint32_t bench_draw;
} MediaControl;
static const char hold_owner[]="turbo_media_v1";
extern void *stream_memalign(size_t,size_t),stream_free(void *);
extern void *stream_timer_create(void (*)(void *),uint32_t,void *),stream_timer_delete(void *);
extern void *stream_event_user(void *),*stream_add_event(void *,void (*)(void *),uint32_t,void *);
extern uint32_t stream_tick(void);
extern unsigned stream_stride(unsigned,unsigned);
extern void *nav_monitors(void),*nav_link(void *),*nav_input(void *),*nav_ensure_menu(void *);
extern const char *nav_top_app(void);
extern bool nav_bonded(void *),nav_folded(void *),ce_extension_idle(void),focus_screen_on(void);
extern int nav_connection(unsigned),tdp_rnlink_send(unsigned,const uint8_t *,unsigned,void *);
extern void nav_set_state(void *,unsigned),nav_screen_on(bool),nav_stop_event(void *),native_report_activity(void);
extern unsigned native_event_code(void *),native_event_key(void *);
extern uint32_t nav_always_on(const char *);
extern void nav_release_always_on(const char *,uint32_t),native_label_text(void *,const char *),dc_text_mode(void *,int);
static void *ptr(void *p,unsigned off){return p?*(void **)((uint8_t *)p+off):NULL;}
static void *manager(void){return tio107_launcher_manager();}
static TNNavSlot *navslot(void *app){return app?((M8NativeTail *)((uint8_t *)app+TIO_STOCK_MENU_BYTES))->navigation:NULL;}
static MediaSlot *slot(void *app){TNNavSlot *n=navslot(app);return n?n->media:NULL;}
static bool paired(void){void *m=nav_monitors(),*l=m?nav_link(m):NULL;return l&&nav_bonded(l)&&nav_connection(0x80)!=0;}
static bool home(void){void *m=nav_monitors(),*i=m?nav_input(m):NULL;const char *s=nav_top_app();return s&&!strcmp(s,"com.rayneo.liteos.launcher")&&i&&!nav_folded(i)&&ce_extension_idle();}
static bool other(void *app){return !navslot(app)||tap_service_visible(app);}
static bool owns(MediaControl *c){return c&&c->app&&ptr(manager(),TIO107_MANAGER_MENU)==c->app&&home()&&!other(c->app);}
static void ti_emit(const TIControlPacket *q){
 uint8_t wire[TI_CTL_WIRE_BYTES];size_t n=ti_control_reply(wire,sizeof wire,q);
 if(n)(void)tdp_rnlink_send(15,wire,(unsigned)n,NULL);
}
static void vp_emit(const VPPacket *q){uint8_t raw[VP_HEADER];size_t n=vp_encode(raw,sizeof raw,q,true);if(n)(void)tdp_rnlink_send(15,raw,(unsigned)n,NULL);}
static void vp_event(MediaControl *c,unsigned op,unsigned value){if(!c||!c->sid||c->event==UINT32_MAX)return;VPPacket q={.op=op,.sid=c->sid,.seq=++c->event,.a=value,.b=stream_tick()};vp_emit(&q);}
static void send_exit(MediaControl *c){
 if(!c||!c->sid||c->event==UINT32_MAX)return;
 if(c->video){vp_event(c,VP_EXIT,0);return;}
 /* Motion and the throughput monitor share the original local-exit notification. */
 TIControlPacket q={.op=TI_CTL_EXIT,.sid=c->sid,.seq=++c->event,.b=stream_tick()};ti_emit(&q);
}
static void release_hold(MediaControl *c){if(c->hold){nav_release_always_on(hold_owner,c->hold);c->hold=0;}}
static void close_page(MediaControl *c){
 if(!c)return;
 if(c->mode){tw_event(TW_CLOSE,c->mode,c->hold!=0);c->mode=0;}
 if(c->video)vp_close(c->video);
 if(c->bench)tb_session_stop(c->bench);
 c->closing=true;c->sid=0;release_hold(c);
 if(c->motion)ti_acquire_stop(&c->motion->acquire);
 if(c->root)tn_lvgl_widgets().visible(NULL,c->root,false);
}
static void deleted(void *e){
 MediaControl *c=stream_event_user(e);if(!c)return;
 if(c->mode){tw_event(TW_CLOSE,c->mode,c->hold!=0);c->mode=0;}
 c->root=c->canvas=c->title=c->state=c->hint=NULL;c->closing=true;c->sid=0;
 if(c->motion)ti_acquire_stop(&c->motion->acquire);
 release_hold(c);
}
static bool dispose(MediaControl *c){TNWidgets w=tn_lvgl_widgets();if(!w.idle(NULL))return false;
 if(c->motion&&!ti_acquire_join(&c->motion->acquire))return false;
 if(c->root){void *r=c->root;c->root=NULL;w.destroy(NULL,r);}c->canvas=c->title=c->state=c->hint=NULL;
 if(c->video){stream_free(c->video);c->video=NULL;}
 if(c->bench){stream_free(c->bench);c->bench=NULL;}
 if(c->motion){stream_free(c->motion);c->motion=NULL;}
 c->closing=false;return true;
}
static char *num(char *p,unsigned n){char v[10];unsigned k=0;do{v[k++]=(char)('0'+n%10);n/=10;}while(n);while(k)*p++=v[--k];return p;}
static void render_status(MediaControl *c){if(!c->root)return;char text[80],*p=text;if(c->video)return;
 if(c->bench){
  native_label_text(c->title,"TBV3 · MFi 大包测速");
  const char *t="CRC verified ";while(*t)*p++=*t++;p=num(p,c->bench->receiver.bytes);*p++=' ';*p++='B';*p=0;
  native_label_text(c->state,text);native_label_text(c->hint,"仅校验 · 不录音/拍照 · 长按退出 · 最多30秒");return;
 }
 if(c->motion){TIMotion *m=c->motion;unsigned phase=m->acquire.phase;
  native_label_text(c->title,m->trace.tracing?"头动描字 · 粪":"自由轨迹 · TIM1");
  const char *s=phase==TI_STARTING?"连接传感器":phase==TI_STOPPING?"停止采集":phase==TI_BUSY?"采集忙碌":phase==TI_ERROR?"采集异常，请重启眼镜":phase==TI_DONE?"60秒测试已结束":!m->trace.calibrated?"保持静止 2秒":(uint32_t)(stream_tick()-m->trace.last_ms)>500?"数据中断":m->trace.tracing?ti_letter_note(&m->trace.letter):"实时采集";
  while(*s)*p++=*s++;*p++=' ';p=num(p,m->trace.hz);*p++='H';*p++='z';*p=0;native_label_text(c->state,text);
  if(m->trace.tracing){p=text;p=num(p,m->trace.letter.stroke);s="/12 已完成 · 短按归中 · 长按退出";while(*s)*p++=*s++;*p=0;native_label_text(c->hint,text);}
  else native_label_text(c->hint,"短按归中 · 滚轮灵敏度 · 长按退出");return;
 }
}
static void tick(void *t){MediaControl *c=ptr(t,12);if(!c)return;uint32_t now=stream_tick();
 if(c->root&&!c->closing&&(!owns(c)||(c->sid&&(!paired()||(uint32_t)(now-c->seen)>15000))))close_page(c);
 if(c->bench){
  (void)tb_session_tick(c->bench,now,c->root?owns(c)&&paired():home()&&paired());
  if(c->root&&!c->bench->receiver.active)close_page(c);
  if(!c->root&&!c->bench->receiver.active&&!c->bench->ticket){stream_free(c->bench);c->bench=NULL;}
  if(c->root&&!c->closing&&(uint32_t)(now-c->bench_draw)>=250&&tn_lvgl_widgets().idle(NULL)){c->bench_draw=now;render_status(c);}
 }
 if(c->video&&c->root&&!c->closing&&!vp_tick(c->video,now))close_page(c);
 if(c->motion&&!c->closing){TIMotion *m=c->motion;TISample batch[8];unsigned n;
  if(m->drops!=m->acquire.dropped){m->drops=m->acquire.dropped;ti_gap(&m->trace);}
  for(unsigned j=0;j<4&&(n=ti_acquire_read(&m->acquire,batch,8));j++)for(unsigned k=0;k<n;k++)ti_sample(&m->trace,&batch[k],now);
  TNWidgets w=tn_lvgl_widgets();if(w.idle(NULL)){m->bank^=1;ti_draw(&m->trace,m->pixels[m->bank],m->stride,now);w.buffer(NULL,c->canvas,m->pixels[m->bank],TI_WIDTH,TI_HEIGHT);render_status(c);}
  if(m->acquire.done)release_hold(c);
 }
 if(c->closing){if(!dispose(c))return;if(c->app)fm_sync(c->app);}
 if(!c->slot&&!c->root&&!c->motion&&!c->bench&&!c->video){stream_timer_delete(t);stream_free(c);}
}
MediaSlot *media_slot_create(void *app){MediaSlot *s=stream_memalign(8,sizeof *s);if(s){s->app=app;s->control=NULL;}return s;}
void media_slot_hidden(MediaSlot *s){MediaControl *c=s?s->control:NULL;if(c&&!c->transitioning){send_exit(c);close_page(c);}}
void media_slot_destroy(MediaSlot *s){
 if(!s)return;
 MediaControl *c=s->control;
 if(c){send_exit(c);close_page(c);c->slot=NULL;c->app=NULL;(void)dispose(c);}
 stream_free(s);
}
unsigned media_visible_mode(void *app){MediaSlot *s=slot(app);MediaControl *c=s?s->control:NULL;return c&&c->root&&!c->closing?c->mode:0;}
static MediaControl *ensure_control(MediaSlot *s){
 if(!s)return NULL;if(s->control)return s->control;
 MediaControl *c=stream_memalign(8,sizeof *c);if(!c)return NULL;memset(c,0,sizeof *c);
 c->slot=s;c->app=s->app;c->timer=stream_timer_create(tick,33,c);
 if(!c->timer){stream_free(c);return NULL;}s->control=c;return c;
}
static bool open_mode(MediaSlot *s,unsigned mode,unsigned profile){
 bool motion=mode==TW_TRACE,video=mode==TW_VIDEO,bench=mode==TW_BENCH;
 if(!motion&&!video&&!bench)return false;
 if(!s||!s->app||!home()||other(s->app)||ptr(manager(),TIO107_MANAGER_MENU)!=s->app||!tn_lvgl_widgets().idle(NULL))return false;
 unsigned stride=0;
 if(!bench){
  unsigned width=motion?TI_WIDTH:VP_W;
  stride=stream_stride(width,6);
  if(stride<width||stride>(motion?TI_WIDTH+4:VP_STRIDE_MAX))return false;
 }
 MediaControl *c=s->control;if(c&&c->root&&!c->closing)return mode==c->mode;
 if(c&&c->closing&&!dispose(c))return false;
 if(!c){c=ensure_control(s);if(!c)return false;}
 if(!bench&&c->bench){tb_session_stop(c->bench);stream_free(c->bench);c->bench=NULL;}
 c->transitioning=true;nav_set_state(manager(),1);c->transitioning=false;if(!owns(c))return false;
 if(motion){c->motion=stream_memalign(64,sizeof *c->motion);if(!c->motion)return false;memset(c->motion,0,sizeof *c->motion);c->motion->stride=stride;c->motion->acquire.done=1;ti_init(&c->motion->trace,profile);}
 else if(video){c->video=stream_memalign(64,sizeof *c->video);if(!c->video)return false;memset(c->video,0,sizeof *c->video);c->video->stride=stride;}
 TNWidgets w=tn_lvgl_widgets();c->root=w.root(NULL,ptr(c->app,TIO107_MENU_ROOT));if(!c->root){close_page(c);(void)dispose(c);return false;}
 if(!stream_add_event(c->root,deleted,0x24,c)){close_page(c);(void)dispose(c);return false;}
 c->canvas=w.canvas(NULL,c->root);c->title=w.label(NULL,c->root,20);c->state=w.label(NULL,c->root,16);c->hint=w.label(NULL,c->root,16);
 if(!c->canvas||!c->title||!c->state||!c->hint){close_page(c);(void)dispose(c);return false;}
 w.place(NULL,c->root,0,0,540,220);
 if(motion){w.place(NULL,c->canvas,30,32,TI_WIDTH,TI_HEIGHT);w.buffer(NULL,c->canvas,c->motion->pixels[0],TI_WIDTH,TI_HEIGHT);w.place(NULL,c->title,8,2,250,28);w.place(NULL,c->state,260,4,278,24);w.place(NULL,c->hint,30,194,480,24);}
 else if(video){w.place(NULL,c->canvas,0,0,VP_W,VP_H);/* buffer bound only after vp_open initializes it */w.visible(NULL,c->title,false);w.visible(NULL,c->state,false);w.visible(NULL,c->hint,false);}
 else{w.place(NULL,c->title,20,24,500,32);w.place(NULL,c->state,20,78,500,40);w.place(NULL,c->hint,20,160,500,30);w.visible(NULL,c->canvas,false);}
 dc_text_mode(c->state,4);dc_text_mode(c->hint,4);memset(&c->input,0,sizeof c->input);c->backed=false;
 if(motion&&!ti_acquire_start(&c->motion->acquire)){close_page(c);(void)dispose(c);return false;}
 c->mode=mode;tw_event(TW_OPEN,mode,0);render_status(c);w.visible(NULL,c->root,true);
 native_report_activity();nav_screen_on(true);fm_sync(c->app);return true;
}
void media_wheel(void *app,int delta){
 MediaSlot *s=slot(app);MediaControl *c=s?s->control:NULL;
 if(media_visible_mode(app)!=TW_TRACE||!owns(c)||!c->sid)return;
 int step=wr_input_wheel(&c->input,delta,stream_tick());if(!step)return;
 native_report_activity();if(!focus_screen_on()){nav_screen_on(true);return;}
 unsigned gain=c->motion->trace.gain;if(step>0&&gain<2)gain++;if(step<0&&gain)gain--;
 c->motion->trace.gain=gain;ti_gap(&c->motion->trace);
}
bool media_event(void *e){void *app=ptr(manager(),TIO107_MANAGER_MENU);MediaSlot *s=slot(app);MediaControl *c=s?s->control:NULL;
 if(!media_visible_mode(app)||!owns(c)||native_event_code(e)!=14)return false;
 unsigned key=native_event_key(e);uint32_t now=stream_tick();if(key!=0x3a&&key!=0x3b)return false;
 nav_stop_event(e);native_report_activity();if(!focus_screen_on()){nav_screen_on(true);return true;}
 if(key==0x3b){if(c->backed&&(uint32_t)(now-c->back)<700)return true;c->backed=true;c->back=now;TNNavSlot *n=navslot(app);if(n)n->back_until=now+700;
  send_exit(c);close_page(c);fm_sync(app);return true;}
 if(c->backed&&(uint32_t)(now-c->back)<700)return true;
 if(c->video){if(wr_input_press(&c->input,now)){c->video->paused=!c->video->paused;c->video->seen=now;vp_event(c,VP_PAUSE,c->video->paused);}return true;}
 if(c->motion&&wr_input_press(&c->input,now)){ti_recenter(&c->motion->trace);render_status(c);}
 return true;
}
static void tb_emit(const TBPacket *q){
 uint8_t raw[TB_HEADER];size_t n=tb_encode(raw,sizeof raw,q,true);
 if(n)(void)tdp_rnlink_send(15,raw,(unsigned)n,NULL);
}
static bool tb_native_message(const TIONativeMessage *m){
 /* Stock LinkMonitor::onRecvCallback (1.0.5.5 0x10569ba4) queues mode=1.
  * Both modes are borrowed here; stock_message retains sole disposal duty.
  * Reject unsupported modes, not the stock-owned mode used on real devices. */
 if(!m||m->id!=1||!m->data||m->bytes>TB_WIRE_MAX||m->mode>1||m->context||m->reserved||m->padding[0]||m->padding[1]||m->padding[2]||!paired())return false;
 TBPacket q;if(!tb_decode(m->data,m->bytes,&q,false))return false;
 TBPacket a={.op=q.op,.session=q.session,.sequence=q.sequence,.result=TB_BUSY};
 void *vm=manager(),*app=ptr(vm,TIO107_MANAGER_MENU);if(!app&&q.op==TB_HELLO&&home())app=nav_ensure_menu(vm);
 MediaSlot *s=slot(app);MediaControl *c=s?s->control:NULL;uint32_t now=stream_tick();
 if(q.op==TB_HELLO){
  if(!s||!home()||other(app)||(c&&c->root)){tb_emit(&a);return true;}
  if(c&&c->closing&&!dispose(c)){tb_emit(&a);return true;}
  c=ensure_control(s);if(!c){tb_emit(&a);return true;}
  if(!c->bench){c->bench=stream_memalign(8,sizeof *c->bench);if(!c->bench){tb_emit(&a);return true;}memset(c->bench,0,sizeof *c->bench);}
 }
 if(!c||!c->bench){a.result=TB_REJECTED;tb_emit(&a);return true;}
 if(q.op==TB_START){
  (void)tb_session_tick(c->bench,now,home()&&!other(app));
  if(c->bench->receiver.active||!c->bench->ticket||q.frame!=c->bench->ticket||!open_mode(s,TW_BENCH,0)){
   a.result=TB_REJECTED;tb_emit(&a);return true;
  }
 }
 bool allowed=q.op==TB_HELLO?home()&&!other(app):c->root&&!c->closing&&owns(c);
 bool reply=tb_session_command(c->bench,&q,now,allowed,q.op==TB_HELLO?tap_random():0,&a);
 if(q.op==TB_START&&a.result==TB_OK){c->sid=q.session;c->seen=now;if(!c->hold)c->hold=nav_always_on(hold_owner);render_status(c);}
 if(q.op==TB_DATA&&a.result==TB_OK)c->seen=now;
 if(reply)tb_emit(&a);
 if(c->root&&!c->bench->receiver.active){close_page(c);fm_sync(app);}
 return true;
}

#include "../video-player-v1/native.inc"
void media_message(const TIONativeMessage *m){
 if(vp_native_message(m)||tb_native_message(m))return;
 TIControlPacket q;
 if(!m||m->id!=1||m->bytes!=TI_CTL_WIRE_BYTES||!m->data||!paired()||!ti_control_decode(m->data,m->bytes,&q))return;
 TIControlPacket a={.op=q.op,.sid=q.sid,.seq=q.seq,.a=q.a};
 uint32_t now=stream_tick();
 if(q.op==TI_CTL_HELLO){a.a=TI_MODE;a.b=2;a.c=now;ti_emit(&a);return;}
 void *vm=manager(),*app=ptr(vm,TIO107_MANAGER_MENU);
 MediaSlot *s=slot(app);MediaControl *c=s?s->control:NULL;
 if(q.op==TI_CTL_OPEN){
  if(!q.sid){a.result=TI_CTL_SESSION;ti_emit(&a);return;}
  /* OPEN must still match the HELLO clock when the UI executor handles it. */
  int32_t age=(int32_t)(now-q.a);
  if(age< -250||age>1500){a.result=TI_CTL_STALE;ti_emit(&a);return;}
  if((q.c&~(TI_TRACE_FLAG|3u))||(q.c&3u)>2){a.result=TI_CTL_INVALID;ti_emit(&a);return;}
  if(!app&&home()){app=nav_ensure_menu(vm);s=slot(app);c=s?s->control:NULL;}
  if((c&&c->sid&&c->sid!=q.sid)||!open_mode(s,TW_TRACE,q.c)){a.result=TI_CTL_BUSY;ti_emit(&a);return;}
  c=s->control;
  if(!c->sid){
   c->sid=q.sid;c->seq=0;c->event=0;
   if(!c->hold)c->hold=nav_always_on(hold_owner);
  }
 }
 /* PING and CLOSE carry no mode tag. Only the active TIM1 session owns them. */
 if(!c||!c->motion||!c->root||c->closing||c->sid!=q.sid||!owns(c))return;
 if(q.seq<=c->seq){a.result=TI_CTL_STALE;ti_emit(&a);return;}
 c->seq=q.seq;c->seen=now;
 if(q.op==TI_CTL_CLOSE)close_page(c);
 ti_emit(&a);
}
