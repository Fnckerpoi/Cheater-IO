import zipfile
p='firmware-research/strix-10715-tmg5/crown2-menu-build-v7-20261204/T10715-CROWN2-1.0.7.15-lab.zip'
with zipfile.ZipFile(p) as z:
 d=z.read('nuttx_ap.bin').lower()
for s in ['cheater io','turbo io','显示测试','网易云音乐','微信读书','番茄时钟','滴滴出行','我的应用','情境英语','dots','遥控拍照']:
 b=s.encode('utf-8').lower()
 print(s, d.count(b))