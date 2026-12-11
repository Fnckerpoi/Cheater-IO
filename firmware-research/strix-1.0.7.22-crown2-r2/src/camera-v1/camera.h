#ifndef TURBO_IMU_CONTROL_WIRE_H
#define TURBO_IMU_CONTROL_WIRE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* TIM1 uses the original fixed-size TCM1/TCA1 control envelope on RNLink. */
enum {TI_CTL_HELLO=0, TI_CTL_OPEN=1, TI_CTL_CLOSE=2, TI_CTL_PING=8, TI_CTL_EXIT=35};
enum {TI_CTL_OK=0, TI_CTL_INVALID=1, TI_CTL_SESSION=2, TI_CTL_BUSY=3, TI_CTL_STALE=4};
enum {TI_CTL_WIRE_BYTES=74};
typedef struct {uint8_t op,result;uint32_t sid,seq,a,b,c;} TIControlPacket;
bool ti_control_decode(const uint8_t *wire,size_t size,TIControlPacket *request);
size_t ti_control_reply(uint8_t *wire,size_t capacity,const TIControlPacket *reply);
#endif
