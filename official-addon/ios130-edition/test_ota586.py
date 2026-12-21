"""Portable macOS offline tests for the 586 experimental OTA gate.
No phone, external network, signing or flashing. Uses a local loopback listener."""
from pathlib import Path
import argparse, hashlib, json, subprocess, tempfile, zipfile
P=Path(__file__).resolve().parent
parser=argparse.ArgumentParser()
parser.add_argument('--firmware',type=Path,default=P.parents[1]/'artifacts/CheaterIO-586-R3.7-candidate/offline-review/T10813-CROWN-R3-layout1-lab.zip')
args=parser.parse_args()
ROOT=P.parents[1]
CANDIDATE_SHA='3d6343ac75b41834ee969cdfeb550988789cc5e19b256d1caac71f0937d25dec'
STOCK_REF='c38e10454e277bde2cefd86d5c7ff65e2638f1b5'
STOCK_SHA='a5ec3bfdae446fdb7bdcdae1c1def7e13c3b76e903258297c02e8510741dccce'
out=P/'build/tests-ota586';out.mkdir(parents=True,exist_ok=True)
def run(name,cmd):
    r=subprocess.run(list(map(str,cmd)),capture_output=True,text=True,timeout=300)
    (out/(name+'.log')).write_text(r.stdout+r.stderr)
    if r.returncode:raise RuntimeError(name+' failed: '+r.stdout[-2000:]+r.stderr[-2000:])
assert hashlib.sha256(args.firmware.read_bytes()).hexdigest()==CANDIDATE_SHA, 'candidate zip digest mismatch'
flags=['xcrun','clang','-O1','-g','-fobjc-arc','-fblocks','-Wno-incompatible-pointer-types','-fsanitize=address,undefined','-framework','Foundation','-I',P/'Embedded','-I',P.parent/'ios107-edition']
groups=[]
def test(name,files,argv=(),extra=()):
    run(name+'-build',flags+list(extra)+[P/f for f in files]+['-o',out/name]);run(name,[out/name,*argv]);groups.append(name);print(name+': PASS')
with tempfile.TemporaryDirectory(prefix='cheater-ota586-test-') as tmp:
    root=Path(tmp)
    stock=root/'stock.zip'
    with open(stock,'wb') as f:
        subprocess.run(['git','cat-file','-p',STOCK_REF],stdout=f,check=True,cwd=ROOT)
    assert hashlib.sha256(stock.read_bytes()).hexdigest()==STOCK_SHA, 'stock zip digest mismatch'
    for name,archive in [('previous',stock),('candidate',args.firmware)]:
        target=root/name;target.mkdir()
        with zipfile.ZipFile(archive) as z:
            for member in z.namelist():
                assert Path(member).name==member
                (target/member).write_bytes(z.read(member))
    gate=['Embedded/ExperimentalOTA586.m','Embedded/ExperimentalOTAFlash586.m','Embedded/ExperimentalOTAFeed586.m']
    test('flash586',['Embedded/ExperimentalOTAFlash586Tests.m',*gate],[root/'candidate',root/'previous'])
    test('preflight586',['Embedded/ExperimentalOTAPreflight586Tests.m','Embedded/DashboardTransport586.m',*gate],
         [args.firmware,root/'store',root/'candidate'],
         ['-DCHEATER_OTA586_TEST_HOOKS=1','-DCHEATER_OTA586_FEED=1','-DCHEATER_OTA586=1'])
    scenarios={119:"start-after-119s",120:"start-after-120s",121:"start-after-121s",
               -1:"last-slice-rejected",-2:"readback-rounds",-3:"pending-start-restart"}
    for scenario in ("invalid-tag-pending", "invalid-tag-sending"):
        scenarios[scenario]=scenario
    for argument,name in scenarios.items():
        run(name,[out/"preflight586",args.firmware,root/name,root/"candidate",argument])
        groups.append(name);print(name+": PASS")
    run("model586-build",["xcrun","swiftc","-warnings-as-errors","-parse-as-library","-D","OTA_MODEL_FIXTURE",
          P/"Sources/TurboAssistant/OTAFlashBridge.swift",P/"Integration/OTAFlashModelFixture.swift","-o",out/"model586"])
    run("model586",[out/"model586"])
    groups.append("model586");print("model586: PASS")
(out/'report.json').write_text(json.dumps({'passed':True,'groups':groups,'deviceIO':False,'hardwareValidated':False},indent=2)+'\n')
