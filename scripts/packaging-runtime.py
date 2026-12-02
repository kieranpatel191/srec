#!/usr/bin/env python3
"""Build the offline Apple Silicon motion toolchain. Network is build-time only."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / '.build/pack-deps'
COMMIT = '34df9b1aeae201c127ce2f7a1db3f42deed486aa'
NODE = '22.22.0'
CHROME = '152.0.7977.30'
ASSETS = {
    'node.tgz': (f'https://nodejs.org/dist/v{NODE}/node-v{NODE}-darwin-arm64.tar.gz', '5ed4db0fcf1eaf84d91ad12462631d73bf4576c1377e192d222e48026a902640'),
    'chrome.zip': (f'https://storage.googleapis.com/chrome-for-testing-public/{CHROME}/mac-arm64/chrome-headless-shell-mac-arm64.zip', '1db16c16e72bedfa747ed01c207a3fe8ee7370c35f2094279eb8878c996e8c79'),
}
REPOSITORY = 'https://github.com/nexu-io/openmotion.git'
SOURCE = ROOT / 'Resources/PackagingRuntime'


def digest(file):
    h = hashlib.sha256()
    with file.open('rb') as f:
        for chunk in iter(lambda: f.read(4 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def run(*args, cwd=None):
    subprocess.run(args, cwd=cwd, check=True)


def asset(name, url, expected):
    target = CACHE / name
    if target.is_file() and digest(target) == expected:
        return target
    part = target.with_suffix('.download')
    run('/usr/bin/curl', '-fLsS', '--retry', '2', '--max-time', '300', url, '-o', part)
    if digest(part) != expected:
        raise RuntimeError(f'{name} failed the pinned SHA-256 check')
    part.replace(target)
    return target


def source_checkout():
    supplied = os.environ.get('SREC_OPENMOTION_SOURCE')
    if supplied:
        src = Path(supplied).expanduser().resolve()
        if not src.is_dir() or subprocess.check_output(['git', '-C', src, 'rev-parse', 'HEAD'], text=True).strip() != COMMIT:
            raise RuntimeError('SREC_OPENMOTION_SOURCE must be the pinned checkout at ' + COMMIT)
    else:
        src = CACHE / ('openmotion-' + COMMIT[:12])
        if not src.is_dir():
            run('git', 'init', '--quiet', src)
        head = subprocess.run(['git', '-C', src, 'rev-parse', '--verify', 'HEAD'], capture_output=True, text=True)
        if head.stdout.strip() != COMMIT:
            run('git', '-C', src, 'fetch', '--depth=1', REPOSITORY, COMMIT)
            run('git', '-C', src, 'checkout', '--detach', COMMIT)
    if not (src / 'node_modules/hyperframes/package.json').is_file() or not (src / 'studio/build/index.html').is_file():
        run('npm', 'ci', '--no-audit', '--no-fund', cwd=src)
        run('npm', 'run', 'build:studio', cwd=src)
    return src


def copy(src, dst):
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)


def assemble(stage, src):
    app = stage / 'openmotion'
    app.mkdir()
    # The upstream selector includes generated Studio assets and runtime notices.
    selector = """
      import {distributionFiles} from './scripts/distribution.ts';
      import {releaseProfile} from './shared/mcp-registry.ts';
      const files = await distributionFiles(releaseProfile,p =>
        !p.startsWith('examples/') && !p.startsWith('library/') && !p.startsWith('docs/readme/') &&
        !p.endsWith('.map') && !/^mcp-ui.*\\.(jpg|mp4)$/.test(p));
      console.log(JSON.stringify(files));
    """
    files = set(json.loads(subprocess.check_output(['node', '--experimental-strip-types','--input-type=module','-e',selector], cwd=src)))
    files.update({'LICENSE', 'package.json', 'package-lock.json', 'scripts/runtime-lock.json',
                  'docs/readme/opendesign-symbol.svg','docs/readme/opendesign-symbol-dark.svg',
                  'docs/readme/opendesign-symbol-auto.svg'})
    files.update(str(p.relative_to(src)) for p in (src/'library/templates/catalog').rglob('*') if p.is_file() and p.suffix in ('.json','.md','.txt'))
    dirty = set(subprocess.check_output(['git','diff','--name-only',COMMIT,'--'],cwd=src,text=True).splitlines())
    for rel in sorted(files):
        if rel in dirty:
            (app/rel).parent.mkdir(parents=True,exist_ok=True)
            (app/rel).write_bytes(subprocess.check_output(['git','show',COMMIT+':'+rel],cwd=src))
        else:
            copy(src/rel,app/rel)
    # SREC's local card editor never needs to install an account helper on launch.
    server = app/'server.ts'
    original = server.read_text()
    needle = 'if (!process.env.NODE_TEST_CONTEXT) gateway.account.prefetch();'
    if original.count(needle) != 1:
        raise RuntimeError('OpenMotion startup contract changed')
    server.write_text(original.replace(needle, '// SREC local editor disables account-helper prefetch.'))
    lock = json.loads((app/'package-lock.json').read_text())
    for rel, spec in lock['packages'].items():
        if not rel.startswith('node_modules/') or spec.get('dev'):
            continue
        path = src/rel
        if not path.exists() and spec.get('optional'):
            continue
        if not path.is_dir():
            raise RuntimeError(f'Missing build dependency {rel}; run npm ci in {src}')
        shutil.copytree(path, app/rel, dirs_exist_ok=True, ignore=shutil.ignore_patterns('node_modules','*.map','.DS_Store'))
    native = json.loads((app/'scripts/runtime-lock.json').read_text())['targets']['mac-arm64']
    for binary in ('ffmpeg','ffprobe'):
        spec = native[binary]
        archive = asset(binary+'.zip',spec['url'],spec['sha256'])
        with zipfile.ZipFile(archive) as z:
            target=stage/'bin'/binary
            target.parent.mkdir(exist_ok=True)
            with z.open(spec['executable']) as i, target.open('wb') as o:
                shutil.copyfileobj(i,o)
            target.chmod(0o755)
    with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
        node=asset('node.tgz',*ASSETS['node.tgz'])
        run('/usr/bin/tar','-xzf',node,'-C',tmp, f'node-v{NODE}-darwin-arm64/bin/node',f'node-v{NODE}-darwin-arm64/LICENSE')
        node_root=Path(tmp)/f'node-v{NODE}-darwin-arm64'
        copy(node_root/'bin/node',stage/'bin/node')
        copy(node_root/'LICENSE',stage/'LICENSE-Node.txt')
        chrome=asset('chrome.zip',*ASSETS['chrome.zip'])
        run('/usr/bin/unzip','-oq',chrome,'-d',tmp)
        shutil.move(Path(tmp)/'chrome-headless-shell-mac-arm64',stage/'chrome')
    (stage/'FFmpeg-LICENSE.txt').write_bytes(subprocess.check_output([stage/'bin/ffmpeg','-hide_banner','-L'],stderr=subprocess.STDOUT))


MACHO_MAGIC = {b'\xcf\xfa\xed\xfe', b'\xce\xfa\xed\xfe', b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf'}
# Under the hardened runtime V8 needs JIT pages; keep whatever the vendor already granted.
JIT_ENTITLEMENTS = ('com.apple.security.cs.allow-jit', 'com.apple.security.cs.allow-unsigned-executable-memory')


def notarizable(path):
    info = subprocess.run(['codesign', '-dvv', path], capture_output=True, text=True).stderr
    return ('Authority=Developer ID Application:' in info and '\nTimestamp=' in info
            and '(runtime)' in info)


def release_sign(tgz, signer):
    """Apple's notary service unpacks runtime.tgz; every Mach-O inside needs a Developer ID
    signature with the hardened runtime and a secure timestamp. Vendor binaries that already
    qualify (Node.js, FFmpeg) keep their original signature."""
    import plistlib
    with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
        tree = Path(tmp) / 'runtime'
        tree.mkdir()
        run('/usr/bin/tar', '-xzf', tgz, '-C', tree)
        signed = []
        for f in sorted(tree.rglob('*')):
            if f.is_symlink() or not f.is_file():
                continue
            with f.open('rb') as h:
                if h.read(4) not in MACHO_MAGIC:
                    continue
            if subprocess.run(['lipo', '-info', f], capture_output=True).returncode != 0:
                continue  # Java class files share the fat-binary magic
            if notarizable(f):
                continue
            args = ['codesign', '--force', '--options', 'runtime', '--timestamp', '--sign', signer]
            current = subprocess.run(['codesign', '-d', '--entitlements', '-', '--xml', f],
                                     capture_output=True).stdout
            entitlements = plistlib.loads(current) if current.strip() else {}
            if f.name == 'chrome-headless-shell':
                entitlements.update({key: True for key in JIT_ENTITLEMENTS})
            if entitlements:
                plist = Path(tmp) / (f.name + '.entitlements')
                plist.write_bytes(plistlib.dumps(entitlements))
                args += ['--entitlements', plist]
            run(*args, f)
            if not notarizable(f):
                raise RuntimeError(f'{f} still fails the notarization signature check')
            signed.append(str(f.relative_to(tree)))
        packed = Path(tmp) / 'runtime.tgz'
        run('/usr/bin/tar', '--no-xattrs', '--no-mac-metadata', '-czf', packed, '-C', tree, '.')
        shutil.move(packed, tgz)
    print('Developer ID re-signed in runtime.tgz:', ', '.join(signed) or 'none')


def build(destination):
    CACHE.mkdir(parents=True,exist_ok=True)
    key=digest(Path(__file__))[:16]
    artifact=CACHE/('motion-'+key+'.tgz')
    gsap=CACHE/('gsap-'+key+'.min.js')
    with (CACHE/'motion-build.lock').open('w') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        if not artifact.is_file() or not gsap.is_file():
            src=source_checkout()
            with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
                stage=Path(tmp)
                assemble(stage,src)
                copy(stage/'openmotion/node_modules/gsap/dist/gsap.min.js',gsap)
                packed=artifact.with_suffix('.new')
                run('/usr/bin/tar','--no-xattrs','--no-mac-metadata','-czf',packed,'-C',stage,'.')
                packed.replace(artifact)
        destination.mkdir(parents=True,exist_ok=True)
        for name in ('bridge.sh','bridge.mjs','NOTICES.txt'):
            copy(SOURCE/name,destination/name)
        copy(artifact,destination/'runtime.tgz')
        copy(gsap,destination/'gsap.min.js')
        if os.environ.get('SREC_CODESIGN_RELEASE') == '1':
            release_sign(destination/'runtime.tgz', os.environ['SREC_SIGNING_IDENTITY'])
        (destination/'runtime.sha256').write_text(digest(destination/'runtime.tgz')+'\n')
    print('SREC offline motion runtime:', round(artifact.stat().st_size/1048576,1),'MiB')


if __name__=='__main__':
    build(Path(sys.argv[1]).resolve())
