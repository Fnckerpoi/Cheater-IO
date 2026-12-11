import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

adb = str(Path('artifacts/tools/tmg4-platform-tools/platform-tools/adb.exe').resolve())
def phone(*args):
    return subprocess.run([adb, '-d', *args], capture_output=True, check=True, timeout=18).stdout.decode('utf-8', 'replace')

def screen():
    text = phone('exec-out', 'uiautomator', 'dump', '/dev/tty')
    start, end = text.find('<?xml'), text.rfind('</hierarchy>')
    if start < 0 or end < start:
        raise RuntimeError('No accessible screen hierarchy: ' + text[-240:])
    root = ET.fromstring(text[start:end + len('</hierarchy>')]); return [n.attrib for n in root.iter('node')]

def bounds(node):
    return list(map(int, re.findall(r'[0-9]+', node['bounds'])))

nodes = screen()
if len(sys.argv) == 1:
    labels = []
    for n in nodes:
        for field in ('text', 'content-desc'):
            text = n.get(field, '').strip()
            if text and text not in labels: labels.append(text)
    print('Packages:', ', '.join(sorted({n.get('package', '') for n in nodes})))
    print('\n'.join(labels)[:3400])
elif sys.argv[1] == 'acknowledge-huawei-install':
    labels = {n.get('text', '') for n in nodes}
    boxes = [n for n in nodes if n.get('class') == 'android.widget.CheckBox' and n.get('enabled') == 'true' and n.get('checked') == 'false' and n.get('package') == 'com.huawei.appmarket']
    if '雷鸟 AI 眼镜' not in labels or not any('已了解此应用未经检测' in label for label in labels) or len(boxes) != 1:
        raise SystemExit('Expected the Huawei installation acknowledgement for the RayNeo host')
    left, top, right, bottom = bounds(boxes[0]); phone('shell', 'input', 'tap', str((left+right)//2), str((top+bottom)//2))
    print('Selected Huawei installer acknowledgement')
elif sys.argv[1] == 'controls':
    for n in nodes:
        if n.get('checkable') == 'true' or n.get('text') in {'继续安装','安装','打开','允许','完成'}:
            print(n.get('class'), n.get('text'), n.get('content-desc'), 'enabled', n.get('enabled'), 'checked', n.get('checked'), n.get('bounds'))
elif sys.argv[1] == 'scroll':
    direction = sys.argv[2]
    scrollers = [n for n in nodes if n.get('scrollable') == 'true' and n.get('package') == 'com.rayneo.venus.pub']
    if not scrollers: raise SystemExit('No scrollable app surface')
    left, top, right, bottom = bounds(scrollers[0]); x = (left + right) // 2
    y1, y2 = top + (bottom - top) * 4 // 5, top + (bottom - top) // 5
    if direction == 'up': y1, y2 = y2, y1
    elif direction != 'down': raise SystemExit('Unknown direction')
    phone('shell', 'input', 'swipe', str(x), str(y1), str(x), str(y2), '450')
else:
    expected = sys.argv[1]
    match = [n for n in nodes if expected in {line.strip() for field in ('text', 'content-desc') for line in n.get(field, '').splitlines()}]
    if len(match) != 1: raise SystemExit('Expected one displayed ' + repr(expected) + ', got ' + str(len(match)))
    node = match[0]; package = node.get('package', '')
    if package not in {'com.rayneo.venus.pub', 'com.android.documentsui', 'com.google.android.documentsui', 'com.huawei.hidisk', 'com.android.packageinstaller', 'com.huawei.appmarket'}: raise SystemExit('Unexpected foreground package: ' + package)
    if node.get('enabled') != 'true': raise SystemExit('Target action is disabled')
    left, top, right, bottom = bounds(node)
    phone('shell', 'input', 'tap', str((left + right) // 2), str((top + bottom) // 2))
    print('Selected ' + expected)
