import json,glob,hashlib,zipfile,struct,sys,os,tempfile,subprocess,shutil
from pathlib import Path
sys.path.insert(0,str(Path(os.environ['TEMP'])/'cheaterio-port-tools/pylibs'))
from capstone import Cs,CS_ARCH_ARM,CS_MODE_THUMB
md=Cs(CS_ARCH_ARM,CS_MODE_THUMB); md.detail=True
def sha(b): return hashlib.sha256(b).hexdigest()
def md5(b): return hashlib.md5(b).hexdigest()
root=Path([x for x in glob.glob('firmware-research/strix-*-crown2-r2') if 'public-ip-' not in x and '0x10a82780' in (Path(x)/'link.ld').read_text(encoding='utf-8')][0])
stockzip=Path(glob.glob('firmware-research/strix-*/stock/*-original-10813.zip')[0])
bi=json.loads((root/'build-inputs.json').read_text(encoding='utf-8'))
vj=json.loads((root/'verification.json').read_text(encoding='utf-8'))
lab=root/bi['archiveName']
FLASH=0x10190000; AP='nuttx_ap.bin'; MAN='OtaFileInfo.json'
ok=[]; bad=[]
def chk(name,cond,extra=''):
    (ok if cond else bad).append(name+(' '+str(extra) if extra else ''))
zb=lab.read_bytes()
chk('lab sha==build-inputs',sha(zb)==bi['archiveSHA256'],sha(zb))
chk('lab sha==verification',sha(zb)==vj['archiveSHA256'])
chk('lab bytes==verification',len(zb)==vj.get('zipBytes',len(zb)))
sz=zipfile.ZipFile(lab); ss=zipfile.ZipFile(stockzip)
zn=sorted(sz.namelist()); sn=sorted(ss.namelist())
chk('24 entries',len(zn)==24,len(zn))
chk('entry names == stock',zn==sn)
rows=json.loads(sz.read(MAN)); srows=json.loads(ss.read(MAN))
plist=rows if isinstance(rows,list) else rows.get('payloadList',rows.get('list',[]))
chk('23 manifest rows',len(plist)==23,len(plist))
stock_ap=ss.read(AP)
chk('stock AP sha',sha(stock_ap)==bi['stockAPSHA256'],sha(stock_ap))
chk('stock zip sha',sha(stockzip.read_bytes())==bi['stockSHA256'])
new_ap=sz.read(AP)
chk('AP bytes',len(new_ap)==bi['apBytes']==vj['apBytes'],len(new_ap))
chk('AP sha',sha(new_ap)==bi['apSHA256']==vj['apSHA256'],sha(new_ap))
chk('AP under limit',len(new_ap)<=9600000)
same=0; diff=[]
for n in zn:
    if n in (AP,MAN): continue
    if sz.read(n)==ss.read(n): same+=1
    else: diff.append(n)
chk('22 payloads byte-identical',same==22 and not diff,(same,diff))
by={r['Name']:r for r in plist}
mism=[]
for n in zn:
    if n==MAN: continue
    d=sz.read(n); r=by.get(n)
    if r is None or int(r['Size'])!=len(d) or r['Md5'].lower()!=md5(d): mism.append(n)
chk('manifest Size+Md5 for all 23 payloads',not mism,mism)
aprow=by[AP]
chk('AP row updated',int(aprow['Size'])==len(new_ap) and aprow['Md5'].lower()==md5(new_ap))
mv=int(bi['moduleVA'],16); mb=bi['moduleBytes']
chk('moduleVA alignment',mv-FLASH==((len(stock_ap)-8+63)//64)*64,hex(mv-FLASH))
mod=new_ap[mv-FLASH:mv-FLASH+mb]
chk('module sha',sha(mod)==bi['moduleSHA256'],sha(mod))
chk('module layout sha',sha(mod)==bi['moduleLayout']['sha256'] and len(mod)==bi['moduleLayout']['bytes'])
chk('trailer preserved',new_ap[-8:]==stock_ap[-8:],new_ap[-8:].hex())
chk('padding zero',all(b==0 for b in new_ap[len(stock_ap)-8:mv-FLASH]))
rec=new_ap[:]
for e in bi['edits']:
    o=int(e['offset'],16) if isinstance(e['offset'],str) else e['offset']; bef=bytes.fromhex(e['before']); aft=bytes.fromhex(e['after'])
    chk('before==stock '+e['name'],stock_ap[o:o+len(bef)]==bef,(e['name'],stock_ap[o:o+len(bef)].hex(),e['before']))
    chk('after==candidate '+e['name'],new_ap[o:o+len(aft)]==aft,e['name'])
    chk('len match '+e['name'],len(bef)==len(aft))
    rec=rec[:o]+bef+rec[o+len(bef):]
rec=rec[:len(stock_ap)-8]+stock_ap[-8:]
chk('reverse edits reconstructs stock AP',sha(rec)==bi['stockAPSHA256'],sha(rec))
ld={}
for l in (root/'link.ld').read_text(encoding='utf-8').splitlines():
    l=l.strip()
    if '=' in l and l.endswith(';') and l.split('=')[0].strip().isidentifier() and l.split('=')[1].strip().startswith('0x'):
        k,v=l[:-1].split('='); ld[k.strip()]=int(v.strip(),16)
vs=json.loads(Path('work/port-10813/verified_170_symbols.json').read_text(encoding='utf-8'))
vmap={k:(int(v,16) if isinstance(v,str) else int(v)) for k,v in vs.items()}
diffs=[(k,hex(ld.get(k,-1)),hex(v)) for k,v in vmap.items() if ld.get(k)!=v]
chk('link.ld == verified 170 symbols',not diffs and len(vmap)==170,(len(vmap),diffs[:6]))
reloc=0
for e in bi['edits']:
    r=e.get('relocation')
    if not r: continue
    o=int(e['offset'],16) if isinstance(e['offset'],str) else e['offset']; aft=bytes.fromhex(e['after']); va=FLASH+o
    ins=list(md.disasm(aft,va))
    ep=bi['moduleLayout']['entrypoints']; tn=r['targetSymbol']
    tgt=ld[tn] if tn in ld else int(ep[tn],16)
    good=len(ins)>=1 and ins[0].mnemonic in ('bl','b','b.w') and ins[0].operands[0].imm==tgt
    kindok=(ins[0].mnemonic=='bl') if r['kind']=='BL' else (ins[0].mnemonic in ('b','b.w'))
    chk('reloc '+e['name'],good and kindok,(r['targetSymbol'],hex(tgt),ins[0].mnemonic if ins else None,hex(ins[0].operands[0].imm) if ins and ins[0].operands else None))
    reloc+=1
chk('24 relocations + 1 size patch',reloc==24 and len(bi['edits'])==25,reloc)
ce=[e for e in bi['edits'] if e['name']=='ce_monitor_allocation'][0]
chk('ce size patch 68->8c',ce['before']=='6820' and ce['after']=='8c20' and 'relocation' not in ce)
SR=(0x408,0x414,0x574,0x580,0x58c,0x5a0,0x674)
pres=all(new_ap[o:o+12]==stock_ap[o:o+12] for o in SR)
chk('7 startup records preserved',pres)
print('PASS',len(ok)); print('FAIL',len(bad))
for b in bad: print('FAIL:',b)
rep={'passed':not bad,'checks':len(ok)+len(bad),'failed':bad,'labZip':str(lab),'labBytes':len(zb),'labSHA256':sha(zb),'apBytes':len(new_ap),'apSHA256':sha(new_ap),'moduleBytes':mb,'moduleSHA256':sha(mod),'stockAPSHA256':sha(stock_ap),'relocations':reloc,'startupRecordsPreserved':len(SR),'deviceIO':False,'flashed':False}
Path('work/port-10813/independent-verification.json').write_text(json.dumps(rep,indent=2,ensure_ascii=False),encoding='utf-8')
print(json.dumps(rep,indent=2,ensure_ascii=False))
