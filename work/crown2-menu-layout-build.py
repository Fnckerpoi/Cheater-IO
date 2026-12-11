import hashlib, json, os, shutil, subprocess, sys, importlib.util
from pathlib import Path
root=Path.cwd()
source=root/'firmware-research/strix-10715-tmg5/crown2-source-windows'
dest=root/'work/crown2-menu-layout-build'
if dest.exists(): raise SystemExit('Output directory already exists')
dest.mkdir(parents=True)
copy=dest/'source'
shutil.copytree(source,copy)
spec=json.loads((copy/'build-inputs.json').read_text(encoding='utf-8'))
stock_dir=Path.home()/'Downloads'/'原厂固件'
stocks=[p for p in stock_dir.glob('*.zip') if hashlib.sha256(p.read_bytes()).hexdigest()==spec['stockSHA256']]
if len(stocks)!=1: raise SystemExit('Expected one matching stock ZIP')
for row in spec['sources']:
 actual=hashlib.sha256((copy/row['path']).read_bytes()).hexdigest()
 if row['path']=='src/focus-v1/focus_menu.c': row['sha256']=actual
 elif actual!=row['sha256']: raise SystemExit('Unexpected changed input: '+row['path'])
(copy/'build-inputs.json').write_text(json.dumps(spec,indent=2),encoding='utf-8')
def load(name,path):
 s=importlib.util.spec_from_file_location(name,path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
b=load('crown_build',copy/'build.py')
r=load('rebase',root/'firmware-research/strix-10715-tmg5/rebase-trampolines.py')
llvm=Path('C:/Program Files/LLVM/bin')
obj=dest/'objects';obj.mkdir()
module=b.compile_module(llvm,obj,spec['sources'])
nm=subprocess.check_output([llvm/'llvm-nm','-n',obj/'module.elf'],text=True)
symbols={}
for line in nm.splitlines():
 fields=line.split()
 if len(fields)==3:
  try: symbols.setdefault(fields[2],[]).append(int(fields[0],16)&~1)
  except ValueError: pass
count=0
for edit in spec['edits']:
 if 'relocation' not in edit: continue
 ref=edit['relocation']; matches=symbols.get(ref['targetSymbol'],[])
 if len(matches)!=1: raise ValueError('Ambiguous symbol '+ref['targetSymbol'])
 old=bytes.fromhex(edit['after']);offset=int(edit['offset'],16)
 edit['after']=(r.encode(ref['kind'],offset,matches[0])+old[4:]).hex()
 if r.decode(bytes.fromhex(edit['after']),offset)!=(matches[0],ref['kind']): raise ValueError('Branch mismatch')
 count+=1
if count!=24: raise ValueError('Unexpected branch count')
spec['moduleBytes']=len(module);spec['moduleSHA256']=hashlib.sha256(module).hexdigest();spec['apBytes']=(int(spec['moduleVA'],16)-b.FLASH+len(module)+3)//4*4+8
spec['apSHA256']=None;spec['archiveSHA256']=None
spec['archiveName']='T10715-CROWN2-R2-menu-layout-lab.zip'
(copy/'build-inputs.json').write_text(json.dumps(spec,indent=2),encoding='utf-8')
result=b.build(stocks[0],llvm,dest/'output',spec)
(dest/'receipt.json').write_text(json.dumps(result,indent=2),encoding='utf-8')
print(json.dumps(result,indent=2))
