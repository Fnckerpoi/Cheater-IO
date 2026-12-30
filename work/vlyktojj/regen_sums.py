import hashlib, os, sys
sys.stdout.reconfigure(encoding='utf-8')
STOCK = 'C:/Users/Duriea/Documents/GitHub/Cheater-IO/firmware-research/strix-1.0.9.8/stock'
files = sorted(f for f in os.listdir(STOCK) if f != 'SHA256SUMS' and os.path.isfile(os.path.join(STOCK, f)))
lines = []
for f in files:
    h = hashlib.sha256(open(os.path.join(STOCK, f), 'rb').read()).hexdigest()
    lines.append(h + '  ' + f)
with open(os.path.join(STOCK, 'SHA256SUMS'), 'w', encoding='utf-8', newline=chr(10)) as sf:
    sf.write(chr(10).join(lines) + chr(10))
print('=== regenerated SHA256SUMS ===')
for l in lines: print(l)
# independent re-verify
ok = True
for l in lines:
    exp, name = l.split('  ', 1)
    act = hashlib.sha256(open(os.path.join(STOCK, name), 'rb').read()).hexdigest()
    if act != exp: ok = False; print('FAIL ' + name)
print('reverify_all_match=' + str(ok))