import sys,zipfile,hashlib
with zipfile.ZipFile(sys.argv[1]) as a,zipfile.ZipFile(sys.argv[2]) as b:
 print('same_names',a.namelist()==b.namelist())
 print('content_diff',[n for n in a.namelist() if a.read(n)!=b.read(n)])
 print('ap_sha256',hashlib.sha256(b.read('nuttx_ap.bin')).hexdigest())
 print('release_sha256',hashlib.sha256(open(sys.argv[1],'rb').read()).hexdigest())
 print('rebuild_sha256',hashlib.sha256(open(sys.argv[2],'rb').read()).hexdigest())