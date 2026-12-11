#include "../src/focus-v1/focus_menu.c"
static int fail, n;
static int objects[32];
void *memset(void *d,int c,size_t n){unsigned char *p=d;while(n--)*p++=(unsigned char)c;return d;}
void *memcpy(void *d,const void *s,size_t n){unsigned char *a=d;const unsigned char *b=s;while(n--)*a++=*b++;return d;}
bool tio107_menu_same_layout(const TIO107Menu *a,const TIO107Menu *b){(void)a;(void)b;return false;}
static bool idle(void *c){(void)c;return true;}
static void *object(void *c,void *p){(void)c;(void)p;return &objects[n++];}
static void *label(void *c,void *p,unsigned size){if(n>=5 && size>16)fail=1;return object(c,p);}
static void place(void *c,void *o,int x,int y,int w,int h){(void)c;(void)o;if(x<0||y<0||x+w>540||y+h>180)fail=1;}
static void buffer(void *c,void *o,const uint8_t *d,unsigned w,unsigned h){(void)c;(void)o;(void)d;(void)w;(void)h;}
static void text(void *c,void *o,const char *s){(void)c;(void)o;(void)s;}
static void visible(void *c,void *o,bool b){(void)c;(void)o;(void)b;}
static void destroy(void *c,void *o){(void)c;(void)o;}
static bool attach(void *a,void *b){(void)a;(void)b;return true;}
int geometry_test(void){FMView v;TIO107Menu m={0};TNWidgets a={0,idle,object,object,label,place,buffer,text,visible,destroy};n=0;fail=0;m.count=9;for(int i=0;i<9;i++)m.entries[i].item=i%8;if(!fm_view_open(&v,&a,0,attach,0)||!fm_view_catalog(&v,&m)||!fm_view_update(&v,0,0,0,0))return 2;if(!fm_view_rows(&v,2)||!fm_view_update(&v,0,0,0,0))return 3;return fail;}

int main(void){return geometry_test();}
