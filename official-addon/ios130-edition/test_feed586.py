"""Portable macOS offline test for the 586 loopback OTA feed.
No phone, network, signing or flashing. Mirrors test_ota586.py."""
from pathlib import Path
import hashlib, json, subprocess
P=Path(__file__).resolve().parent
import argparse
parser=argparse.ArgumentParser()
parser.add_argument('--firmware',type=Path,default=P.parents[1]/'artifacts/CheaterIO-586-R3.7-candidate/offline-review/T10813-CROWN-R3-layout1-lab.zip')
args=parser.parse_args()
assert hashlib.sha256(args.firmware.read_bytes()).hexdigest()=='3d6343ac75b41834ee969cdfeb550988789cc5e19b256d1caac71f0937d25dec','candidate zip digest mismatch'
out=P/'build/tests-ota586';out.mkdir(parents=True,exist_ok=True)
flags=['xcrun','clang','-O1','-g','-fobjc-arc','-fblocks','-Wno-incompatible-pointer-types','-fsanitize=address,undefined','-framework','Foundation','-I',P/'Embedded','-I',P.parent/'ios107-edition','-DCHEATER_OTA586_FEED=1']
sources=[P/'Embedded/ExperimentalOTA586.m',P/'Embedded/ExperimentalOTAFlash586.m',P/'Embedded/ExperimentalOTAFeed586.m',P/'Embedded/ExperimentalOTAFeed586Tests.m']
bin=out/'feed586'
r=subprocess.run(list(map(str,flags))+list(map(str,sources))+['-o',str(bin)],capture_output=True,text=True,timeout=300)
(out/'feed586-build.log').write_text(r.stdout+r.stderr)
if r.returncode:raise RuntimeError('feed586 build failed: '+r.stderr[-2000:])
r=subprocess.run([str(bin),str(args.firmware)],capture_output=True,text=True,timeout=120)
(out/'feed586.log').write_text(r.stdout+r.stderr)
if r.returncode:raise RuntimeError('feed586 failed: '+r.stdout[-2000:]+r.stderr[-2000:])
(P/'report_feed586.json').write_text(json.dumps({'passed':True,'groups':['feed586'],'deviceIO':False,'hardwareValidated':False},indent=2))
print('feed586: PASS (runner)')