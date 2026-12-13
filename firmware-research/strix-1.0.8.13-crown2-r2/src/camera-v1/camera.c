#include "camera.h"
#include "../imu-trace-v1/trace.h"
#include <string.h>

static uint32_t read32(const uint8_t *p){return (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;}
static void put32(uint8_t *p,uint32_t v){for(unsigned i=0;i<4;i++)p[i]=(uint8_t)(v>>(i*8));}
static uint32_t control_crc(const uint8_t *raw){
 uint32_t crc=~0u;
 for(unsigned i=0;i<28;i++){
  crc^=raw[i];
  for(unsigned bit=0;bit<8;bit++)crc=(crc>>1)^(0xedb88320u&-(crc&1u));
 }
 return ~crc;
}
static int nibble(uint8_t c){
 if(c>='0'&&c<='9')return c-'0';
 if(c>='a'&&c<='f')return c-'a'+10;
 return -1;
}
bool ti_control_decode(const uint8_t *wire,size_t size,TIControlPacket *request){
 static const uint8_t prefix[]={8,1,16,127,26,68,'T','C','M',':'};
 if(!wire||!request||size!=TI_CTL_WIRE_BYTES||memcmp(wire,prefix,sizeof prefix))return false;
 uint8_t raw[32];
 for(unsigned i=0;i<sizeof raw;i++){
  int hi=nibble(wire[sizeof prefix+i*2]),lo=nibble(wire[sizeof prefix+i*2+1]);
  if(hi<0||lo<0)return false;
  raw[i]=(uint8_t)((hi<<4)|lo);
 }
 unsigned op=raw[5];
 if(memcmp(raw,"TCM1",4)||raw[4]!=1||raw[6]||raw[7]||!read32(raw+12)||read32(raw+28)!=control_crc(raw))return false;
 if(op==TI_CTL_OPEN||op==TI_CTL_HELLO){if(read32(raw+20)!=TI_MODE)return false;}
 else if(op!=TI_CTL_CLOSE&&op!=TI_CTL_PING)return false;
 *request=(TIControlPacket){op,0,read32(raw+8),read32(raw+12),read32(raw+16),read32(raw+20),read32(raw+24)};
 return true;
}
size_t ti_control_reply(uint8_t *wire,size_t capacity,const TIControlPacket *reply){
 static const uint8_t prefix[]={8,1,16,127,26,68,'T','C','A',':'};
 static const char hex[]="0123456789abcdef";
 if(!wire||!reply||capacity<TI_CTL_WIRE_BYTES||!reply->seq)return 0;
 uint8_t raw[32];
 memcpy(raw,"TCA1",4);
 raw[4]=1;raw[5]=reply->op;raw[6]=reply->result;raw[7]=0;
 put32(raw+8,reply->sid);put32(raw+12,reply->seq);put32(raw+16,reply->a);
 put32(raw+20,reply->b);put32(raw+24,reply->c);put32(raw+28,control_crc(raw));
 memcpy(wire,prefix,sizeof prefix);
 for(unsigned i=0;i<sizeof raw;i++){
  wire[sizeof prefix+i*2]=(uint8_t)hex[raw[i]>>4];
  wire[sizeof prefix+i*2+1]=(uint8_t)hex[raw[i]&15];
 }
 return TI_CTL_WIRE_BYTES;
}
