import hashlib, json, os, sys, urllib.request, zipfile, shutil
sys.stdout.reconfigure(encoding='utf-8')
ROOT = 'C:/Users/Duriea/Documents/GitHub/Cheater-IO'
WORK = ROOT + '/work/vlyktojj'
STOCK = ROOT + '/firmware-research/strix-1.0.9.8/stock'
CARD = {
  'taskId': 387,
  'taskName': 'ROM OTA7 1.0.9.8',
  'appName': 'Strix OS',
  'packageName': 'Strix OS',
  'versionName': '0100090008',
  'versionCode': 100090008,
  'upgradeType': 1,
  'userScope': 1,
  'apkSize': 12008782,
  'apkMd5': '87225bdc1442aa70959d641cdae54ad2',
  'downloadUrl': 'https://file-tdp-ffalcon-asia-o.api.leiniao.com/res/58ed7515/thirdapk_87225bdc1442aa70959d641cdae54ad2.zip',
  'dependList': [
    {'appName': '雷鸟 AI 眼镜', 'packageName': 'com.rayneo.venus.pub', 'resourceType': 'APK', 'startVersion': 101100763},
    {'appName': 'IOS-雷鸟 AI 眼镜', 'packageName': 'com.rayneo.venus.pub', 'resourceType': 'IPA', 'startVersion': 101100763},
    {'appName': 'homs_雷鸟AI眼镜', 'packageName': 'com.rayneo.venus.hmos', 'resourceType': 'APP', 'startVersion': 101100763}
  ]
}
os.makedirs(WORK, exist_ok=True)
zp_work = WORK + '/Strix-OS-1.0.9.8-original.zip'
print('=== Downloading ===')
req = urllib.request.Request(CARD['downloadUrl'], headers={'User-Agent': 'okhttp/4.9.0'})
with urllib.request.urlopen(req, timeout=180) as r:
    data = r.read()
open(zp_work, 'wb').write(data)
b = open(zp_work, 'rb').read()
md5 = hashlib.md5(b).hexdigest()
sha = hashlib.sha256(b).hexdigest()
n = len(b)
print('bytes=' + str(n))
print('md5=' + md5)
print('sha256=' + sha)
size_ok = n == CARD['apkSize']
md5_ok = md5 == CARD['apkMd5']
print('size_ok=' + str(size_ok) + ' md5_ok=' + str(md5_ok))
assert size_ok and md5_ok, 'TRIPLE VERIFY FAILED'
print('=== Manifest ===')
zf = zipfile.ZipFile(zp_work)
names = [i.filename for i in zf.infolist()]
man = json.loads(zf.read('OtaFileInfo.json').decode('utf-8-sig'))
ok = 0
for e in man:
    pd = zf.read(e['Name'])
    assert len(pd) == e['Size'], 'payload size mismatch: ' + e['Name']
    assert hashlib.md5(pd).hexdigest() == e['Md5'], 'payload md5 mismatch: ' + e['Name']
    ok += 1
extra = sorted(set(names) - {e['Name'] for e in man} - {'OtaFileInfo.json'})
print('payloads=' + str(ok) + '/' + str(len(man)) + ' extra=' + str(extra))
assert not extra, 'extra entries found'
print('=== Archive ===')
os.makedirs(STOCK, exist_ok=True)
shutil.copy2(zp_work, STOCK + '/Strix-OS-1.0.9.8-original.zip')
open(STOCK + '/OtaFileInfo.json', 'wb').write(zf.read('OtaFileInfo.json'))
open(STOCK + '/official-card.json', 'w', encoding='utf-8').write(json.dumps(CARD, ensure_ascii=False, indent=2))
ver = {
  'codename': '1.0.9.8',
  'taskId': CARD['taskId'],
  'taskName': CARD['taskName'],
  'versionCode': CARD['versionCode'],
  'versionName': CARD['versionName'],
  'bytes': n,
  'md5': md5,
  'sha256': sha,
  'apkSizeMatch': size_ok,
  'apkMd5Match': md5_ok,
  'payloadsVerified': ok,
  'payloadsTotal': len(man),
  'extraEntries': extra,
  'allChecksPassed': size_ok and md5_ok and not extra and ok == len(man)
}
open(STOCK + '/verification.json', 'w', encoding='utf-8').write(json.dumps(ver, ensure_ascii=False, indent=2))
files = sorted(f for f in os.listdir(STOCK) if f != 'SHA256SUMS' and os.path.isfile(os.path.join(STOCK, f)))
sumlines = []
for f in files:
    h = hashlib.sha256(open(os.path.join(STOCK, f), 'rb').read()).hexdigest()
    sumlines.append(h + '  ' + f)
with open(STOCK + '/SHA256SUMS', 'w', encoding='utf-8') as sf:
    for sl in sumlines:
        sf.write(sl + chr(10))
print('=== SHA256SUMS ===')
for sl in sumlines:
    print(sl)
print('ALL CHECKS PASSED')