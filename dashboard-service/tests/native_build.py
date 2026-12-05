import shutil
import subprocess
from pathlib import Path


TESTS = Path(__file__).resolve().parent
TAP1_RUNTIME = (TESTS.parents[1]
                / 'firmware-research/strix-1.0.4.12'
                / 'tap1/source/official-addon/research/app-runtime-v1')


def compile_native(output, driver, *sources, flags=()):
    cc = ['clang']
    if shutil.which('xcrun'):
        sdk = subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip()
        cc = ['xcrun', '--sdk', 'macosx', 'clang', '-isysroot', sdk]
    subprocess.run([
        *cc, '-std=c11', '-O1', '-g', '-fsanitize=address,undefined', *flags,
        '-I', TAP1_RUNTIME, *(TAP1_RUNTIME / name for name in sources),
        TESTS / 'native' / driver, '-o', output,
    ], check=True)
