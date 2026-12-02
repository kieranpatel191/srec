"""Package pinned offline analysis tools and the optional team template renderer."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
cache = root / '.build/edit-tools'
cache.mkdir(exist_ok=True, parents=True)
app = Path(sys.argv[1])
signer = sys.argv[2]
# build-app.sh exports SREC_CODESIGN_RELEASE=1 for Developer ID builds: notarization
# needs the hardened runtime and a secure timestamp on every Mach-O, including the
# compositor files packed into renderer.tgz.
release_flags = ['--options','runtime','--timestamp'] if os.environ.get('SREC_CODESIGN_RELEASE') == '1' else []
helper = app/'Contents/Helpers/auto-editor'
helper.parent.mkdir(exist_ok=True)
release = 'https://github.com/WyattBlue/auto-editor/releases/download/31.9.0/auto-editor-macos-arm64'
expected = '84823f8132a40d1ad072cfaabe432d2a35d1ad022421d7436c51a24bac9e86a5'
def digest(file):
    with file.open('rb') as stream:
        return hashlib.sha256(stream.read()).hexdigest()
binary = cache/'auto-editor'
if not binary.exists() or digest(binary) != expected:
    with tempfile.TemporaryDirectory(dir=cache) as temp:
        part = Path(temp)/'auto-editor'
        subprocess.run(['curl','-fsSL','--retry','2',release,'-o',part],check=True)
        if digest(part) != expected:
            raise RuntimeError('Auto-Editor release digest mismatch')
        part.replace(binary)
shutil.copyfile(binary, helper)
helper.chmod(0o755)
subprocess.run(['codesign','--force','--options','runtime',*(['--timestamp'] if release_flags else []),'--sign',signer,helper],check=True)

stage = app/'Contents/Resources/EditingPlugins'
shutil.copytree(root/'Resources/EditingPlugins',stage)
manifests = root/'scripts/remotion-adapter'
adapter = cache/'remotion'
adapter.mkdir(exist_ok=True)
marker = adapter/'installed.sha256'
pin = digest(manifests/'package-lock.json')
if not marker.is_file() or marker.read_text() != pin or not (adapter/'node_modules/@remotion/renderer/package.json').exists():
    for file in ['package.json','package-lock.json']:
        shutil.copyfile(manifests/file,adapter/file)
    subprocess.run(['npm','ci','--no-audit','--no-fund','--ignore-scripts'],cwd=adapter,check=True)
    marker.write_text(pin)
# The native compositor and its libraries are signed as a set. Keep their package
# layout and licenses intact. Extract the archive only upon a team-template render.
with tempfile.TemporaryDirectory(dir=cache) as temp:
    work = Path(temp)
    shutil.copytree(adapter/'node_modules',work/'node_modules',ignore=shutil.ignore_patterns('.bin','*.map'))
    compositor = work/'node_modules/@remotion/compositor-darwin-arm64'
    for f in sorted(compositor.iterdir()):
        if f.suffix=='.dylib' or f.name in ('ffmpeg','ffprobe','remotion'):
            subprocess.run(['codesign','--force',*release_flags,'--sign',signer,f],check=True,stdout=subprocess.DEVNULL)
    subprocess.run(['/usr/bin/tar','--no-xattrs','--no-mac-metadata','-czf',stage/'renderer.tgz','-C',work,'node_modules'],check=True)
(stage/'renderer.sha256').write_text(digest(stage/'renderer.tgz')+'\n')
