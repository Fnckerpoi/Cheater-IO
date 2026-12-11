import json
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from datetime import datetime
from pathlib import Path

adb = str(Path('artifacts/tools/tmg4-platform-tools/platform-tools/adb.exe').resolve())
work = Path(__file__).resolve().parent

def phone(*args):
    return subprocess.run([adb, '-d', *args], check=True, capture_output=True, timeout=18).stdout

def status():
    result = phone('exec-out','cat','/sdcard/Android/data/com.rayneo.venus.pub/files/official-ota-guard-status.txt').decode('utf-8-sig').splitlines()
    def value(prefix):
        return next((line[len(prefix):].strip() for line in result if line.startswith(prefix)), None)
    if not (value('候选：') or '').startswith('CROWN2 ·'):
        raise ValueError('Expected published CROWN2 as current candidate')
    chunks = re.fullmatch(r'([0-9]+) 片 · AP 覆盖 ([0-9]+) / ([0-9]+)',value('通过内容校验 ') or '')
    if not chunks:
        raise ValueError('Missing transfer counters')
    return {'capturedAt':datetime.now().astimezone().isoformat(timespec='seconds'),'deviceModel':phone('shell','getprop','ro.product.model').decode().strip(),'candidate':value('候选：'),'archive':value('本机 ZIP：'),'directory':value('原厂安装目录：'),'authorization':value('授权：'),'phase':value('阶段：'),'preflight':next((s.partition(' · ')[0] for s in result if s.startswith('版本=')),None),'readback':value('版本回读证据：'),'transferredChunks':int(chunks.group(1)),'transferredApBytes':int(chunks.group(2)),'totalApBytes':int(chunks.group(3)),'outboundRejected':value('拦截：'),'downloadRequests':value('下载请求：'),'type3':value('type3 '),'type4':value('type4 '),'type9':value('type9 ')}

step = sys.argv[1]
if step == 'monitor':
    import time
    records=[]; last=None; deadline=time.monotonic()+1020
    print('10% Waiting for the official updater with the one authorized CROWN2 grant',flush=True)
    while time.monotonic() < deadline:
        current=status()
        key=(current['phase'],current['authorization'],current['type3'],current['type4'],current['type9'],current['transferredChunks'],current['transferredApBytes'])
        if key!=last:
            records.append(current); last=key
            print('observed',current['capturedAt'],current['phase'],'chunks',current['transferredChunks'],'AP',current['transferredApBytes'],flush=True)
            (work/'official-transitions.json').write_text(json.dumps(records,ensure_ascii=False,indent=2)+chr(10),encoding='utf-8')
        if current['phase'] in ('LOCKED','UNKNOWN','INSTALLING'):
            print('100% Captured terminal or handoff state',current['phase'],flush=True);break
        time.sleep(3)
    else:
        print('May need further monitoring. The current phase is',last[0],flush=True)
    sys.exit(0)
if step not in ('while-armed','at-end'):
    raise ValueError('Unknown capture step')
payload = status()
if step == 'while-armed':
    xml = phone('exec-out','uiautomator','dump','/dev/tty')
    lo, hi = xml.find(b'<?xml'), xml.rfind(b'</hierarchy>')
    if lo < 0 or hi < 0:
        raise ValueError('Unavailable original updater accessibility tree')
    tree=ET.fromstring(xml[lo:hi+len(b'</hierarchy>')]); controls=[]
    for node in tree.iter('node'):
        if node.get('package') != 'com.rayneo.venus.pub': continue
        for field in ('text','content-desc'):
            for raw in node.get(field,'').splitlines():
                label=raw.strip()
                if label and any(key in label for key in ('眼镜软件版本','最新版本','开始安装','开始更新','重新安装','重新下载','更新就绪','准备就绪','软件更新','了解更多','Strix OS')):
                    controls.append({'label':label,'clickable':node.get('clickable')=='true','enabled':node.get('enabled')=='true'})
    if not any(r['label']=='眼镜软件版本' for r in controls):
        raise ValueError('Current view is not the original glasses software page')
    payload['originalUpdaterControls']=controls
file=work/(step+'.json'); file.write_text(json.dumps(payload,ensure_ascii=False,indent=2)+chr(10),encoding='utf-8');print(json.dumps(payload,ensure_ascii=False))
