import json,struct
p='firmware-research/strix-10715-tmg5/crown2-source-windows/build-inputs.json'
s=json.load(open(p,encoding='utf8'))
def dec(h,off):
 b=bytes.fromhex(h)
 h1,h2=struct.unpack('<HH',b[:4]); pc=0x10190000+off+4
 if (h1&0xf800)==0xf000 and (h2&0xd000)==0xd000:
  S=(h1>>10)&1; imm10=h1&0x3ff; J1=(h2>>13)&1;J2=(h2>>11)&1;imm11=h2&0x7ff
  I1=1^(J1^S);I2=1^(J2^S);v=(S<<24)|(I1<<23)|(I2<<22)|(imm10<<12)|(imm11<<1)
  if S:v-=1<<25
  return pc+v,'BL'
 if (h1&0xf800)==0xf000 and (h2&0x9000)==0x9000:
  S=h1>>10&1; imm10=h1&0x3ff; J1=h2>>13&1;J2=h2>>11&1;imm11=h2&0x7ff;I1=1^(J1^S);I2=1^(J2^S);v=S<<24|I1<<23|I2<<22|imm10<<12|imm11<<1
  if S:v-=1<<25
  return pc+v,'B.W'
 return None,('RAW',b[:4].hex())
for e in s['edits']:
 t,k=dec(e['after'],int(e['offset'],16));print(e['name'],e['offset'],e['after'],hex(t) if t else '',k)