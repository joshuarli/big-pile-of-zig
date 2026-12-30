"""Synthetic byte/path controls for the exact proof copy functions (no program execution)."""
import ast
import hashlib
import json
import os
import pathlib
import shutil
import stat
import tempfile
from unittest import mock
from pathlib import Path

path=Path(__file__).with_name('parity.copy.py')
tree=ast.parse(path.read_text())
names={'native_copy_identity','verify_native_copy','verified_native_copy','native_tools','bind_native_copy_pins'}
body=[n for n in tree.body if isinstance(n,ast.FunctionDef) and n.name in names or isinstance(n,ast.AnnAssign) and isinstance(n.target,ast.Name) and n.target.id in {'_native_copy_evidence','_native_copy_pins'}]
assert len(body)==7
exec(compile(ast.Module(body=body,type_ignores=[]),str(path),'exec'),globals())
rows=[]
def check(label,fn):
    try: fn(); rows.append({'name':label,'status':'pass'})
    except BaseException as exc:
        rows.append({'name':label,'status':'fail','detail':type(exc).__name__+': '+str(exc)})
def refuse(fn):
    try:fn()
    except (OSError,ValueError):return
    raise AssertionError('unexpected admission')
def data(p,b=b'proof bytes\0\x01',mode=0o700):
    p.write_bytes(b);p.chmod(mode);return p

def private(p):p.mkdir(mode=0o700);return p

with tempfile.TemporaryDirectory(dir=path.parent,prefix='private-copy-') as d:
    root=Path(d).resolve(); source=private(root/'source')
    def new(label):return private(root/label)
    original=data(source/'original',mode=0o555); info=native_copy_identity(original.lstat()); before_fds=len(os.listdir('/proc/self/fd'))
    def ordinary():
        dst=new('ordinary')/'tool'
        with mock.patch.object(os,'link',side_effect=AssertionError('copy must never call hardlink')):
            verified_native_copy(original,dst)
        verify_native_copy(dst)
        assert dst.read_bytes()==original.read_bytes() and stat.S_IMODE(dst.stat().st_mode)==0o500
        assert dst.stat().st_ino!=original.stat().st_ino and native_copy_identity(original.lstat())==info
    check('readable-executable-copy-distinct-inode',ordinary)
    check('source-missing',lambda:refuse(lambda:verified_native_copy(source/'missing',new('missing')/'tool')))
    (source/'linked').symlink_to(original)
    check('source-symlink',lambda:refuse(lambda:verified_native_copy(source/'linked',new('symlink')/'tool')))
    (root/'ancestor-link').symlink_to(source)
    check('source-ancestor-symlink',lambda:refuse(lambda:verified_native_copy(root/'ancestor-link/original',new('ancestor')/'tool')))
    check('source-nonexec',lambda:refuse(lambda:verified_native_copy(data(source/'nonexec',mode=0o600),new('nonexec')/'tool')))
    check('source-directory',lambda:refuse(lambda:verified_native_copy(source,new('dir')/'tool')))
    os.mkfifo(source/'fifo',0o700)
    check('source-fifo',lambda:refuse(lambda:verified_native_copy(source/'fifo',new('fifo')/'tool')))
    def exists():
        dst=data(new('exists')/'tool',b'sentinel');refuse(lambda:verified_native_copy(original,dst));assert dst.read_bytes()==b'sentinel'
    check('destination-existing-preserved',exists)
    def symlink_dest():
        dst=new('dsym')/'tool';dst.symlink_to(original);refuse(lambda:verified_native_copy(original,dst));assert dst.is_symlink() and original.read_bytes()==b'proof bytes\0\x01'
    check('destination-symlink-preserved',symlink_dest)
    target=new('linked-parent-target');(root/'linked-parent').symlink_to(target)
    check('destination-parent-symlink',lambda:refuse(lambda:verified_native_copy(original,root/'linked-parent/tool')))
    wide=new('wide');wide.chmod(0o755)
    check('destination-nonprivate',lambda:refuse(lambda:verified_native_copy(original,wide/'tool')))
    def changed_source(replace=False):
        label='replaced-source' if replace else 'mutated-source';src=data(source/label);dst=new(label)/'tool';original_copy=shutil.copyfileobj
        def change(src_io,dst_io,**kw):
            original_copy(src_io,dst_io,**kw)
            if replace:data(source/'replacement',b'proof bytes\0\x01').replace(src)
            else:src.write_bytes(b'changed during copy')
        with mock.patch.object(shutil,'copyfileobj',side_effect=change):refuse(lambda:verified_native_copy(src,dst))
        assert not dst.exists()
    check('source-mutated-mid-copy-no-output',lambda:changed_source(False))
    check('source-replaced-mid-copy-no-output',lambda:changed_source(True))
    def changed_dest(kind):
        dst=new('after-'+kind)/'tool';verified_native_copy(original,dst);verify_native_copy(dst)
        if kind=='bytes':dst.chmod(0o700);dst.write_bytes(b'changed');dst.chmod(0o500)
        elif kind=='removed':dst.unlink()
        elif kind=='symlink':dst.unlink();dst.symlink_to(original)
        else:dst.chmod(0o700)
        refuse(lambda:verify_native_copy(dst))
    for kind in ('bytes','removed','symlink','mode'):check('post-invocation-'+kind,lambda k=kind:changed_dest(k))
    def sibling_tools():
        bins=new('bins')
        for name in ('zxsh','zxsht','xsh-test-helper'):data(bins/name,name.encode(),0o555)
        staged=native_tools(bins/'zxsht',root/'tools')
        assert set(staged)=={'xsh','xsht','xsh-test-helper'}
        for n,file in staged.items():verify_native_copy(file);assert file.read_bytes()==(bins/({'xsh':'zxsh','xsht':'zxsht'}.get(n,n))).read_bytes()
    check('exact-triplet-private-staging',sibling_tools)
    def missing_sibling():
        bins=new('miss-bins');data(bins/'zxsht');refuse(lambda:native_tools(bins/'zxsht',root/'miss-tools'))
    check('missing-sibling-refusal',missing_sibling)
    def symlink_helper():
        bins=new('sym-bins');data(bins/'zxsht');data(bins/'zxsh');(bins/'xsh-test-helper').symlink_to(source/'missing');refuse(lambda:native_tools(bins/'zxsht',root/'sym-tools'))
    check('dangling-helper-refusal',symlink_helper)
    check('no-fd-leak',lambda: (_ for _ in ()).throw(AssertionError('FD leak')) if len(os.listdir('/proc/self/fd'))!=before_fds else None)
    check('source-identity-unchanged',lambda: (_ for _ in ()).throw(AssertionError('source changed')) if native_copy_identity(original.lstat())!=info else None)
    def pinned_triplet():
        _native_copy_evidence.clear()
        pins=new('pin-bins')
        products={data(pins/name,name.encode(),0o555):hashlib.sha256(name.encode()).hexdigest() for name in ('zxsh','zxsht','xsh-test-helper')}
        bind_native_copy_pins(products)
        staged=native_tools(pins/'zxsht',root/'pin-tools')
        nested=new('nested')/'zxsht';verified_native_copy(staged['xsht'],nested);verify_native_copy(nested)
        assert nested.read_bytes()==b'zxsht'
        refuse(lambda:verified_native_copy(original,new('unpinned')/'tool'))
        helper=pins/'xsh-test-helper';helper.unlink()
        check('bound-missing-helper-refusal',lambda:refuse(lambda:native_tools(pins/'zxsht',root/'pin-missing-helper')))
        data(helper,b'xsh-test-helper',0o555)
        changed=pins/'zxsht';changed.chmod(0o700);changed.write_bytes(b'not admitted');changed.chmod(0o555)
        refuse(lambda:verified_native_copy(changed,new('wrong-pin')/'tool'))
        refuse(lambda:bind_native_copy_pins(products))
    check('pinned-triplet-and-nested-copy-refuse-unpinned-or-wrong-digest',pinned_triplet)

result={'classification':'actual synthetic regular-byte staging only; no execution of program or fixture; exact extracted AST functions','source_sha256':hashlib.sha256(path.read_bytes()).hexdigest(), 'uid':os.geteuid(),'cap_eff':next(l.split()[1] for l in Path('/proc/self/status').read_text().splitlines() if l.startswith('CapEff:')), 'controls':rows}
print(json.dumps(result,indent=2));raise SystemExit(any(r['status']!='pass' for r in rows))
