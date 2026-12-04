import json,struct
from pathlib import Path
root=Path('firmware-research/strix-10715-tmg5')
s=json.loads((root/'crown2-source-windows/build-inputs.json').read_text())
sym={}
for line in (root/'baseline-build-windows-20261204/symbols.txt').read_text().splitlines():
 p=line.split()
 if len(p)==3:
  try:sym[int(p[0],16)&~1]=p[2]
  except ValueError:pass
def dec(data,off):
 b=bytes.fromhex(data)
 if len(b)<4:return None,'SHORT:'+b.hex()
 h1,h2=struct.unpack('<HH',b[:4]);pc=0x10190000+off+4
 if (h1&0xf800)==0xf000 and (h2&0xd000)==0xd000:
  S=h1>>10&1;imm10=h1&0x3ff;J1=h2>>13&1;J2=h2>>11&1;imm11=h2&0x7ff;I1=1^(J1^S);I2=1^(J2^S);v=S<<24|I1<<23|I2<<22|imm10<<12|imm11<<1
  if S:v-=1<<25
  return pc+v,'BL'
 if (h1&0xf800)==0xf000 and (h2&0x9000)==0x9000:
  S=h1>>10&1;imm10=h1&0x3ff;J1=h2>>13&1;J2=h2>>11&1;imm11=h2&0x7ff;I1=1^(J1^S);I2=1^(J2^S);v=S<<24|I1<<23|I2<<22|imm10<<12|imm11<<1
  if S:v-=1<<25
  return pc+v,'B.W'
 return None,'RAW:'+b.hex()
for e in s['edits']:
 t,k=dec(e['after'],int(e['offset'],16));name=sym.get(t&~1) if t is not None else None
 print(e['name'],e['offset'],'len',len(bytes.fromhex(e['after'])),'target',hex(t) if t is not None else '-',k,'symbol',name or '-')