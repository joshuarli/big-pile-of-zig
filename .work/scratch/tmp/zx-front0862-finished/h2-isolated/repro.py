import hashlib, json, os, pathlib, signal, subprocess, sys
p=pathlib.Path
base=p(__file__).parent
root=p('../retarget-6aa5a740').resolve()
receipt=json.loads((root/'.work/tmp/zxsh-parity/receipts/20261220T064322Z-selection-2032793.json').read_bytes())
case=root/'apps/zxsh/parity/cases/bpoz259/h2-transfers.xsh'
expected=(root/'.work/tmp/zxsh-parity/evidence/20261220T064322Z-selection-2032793/local__bpoz259__h2-transfers/reference.stdout').read_bytes()
for key in sys.argv[3:]:
    exe=p(receipt[key]['path']) if key in receipt else p(key).resolve()
    digest=hashlib.sha256(exe.read_bytes()).hexdigest()
    if key in receipt: assert digest==receipt[key]['sha256']
    print(key,digest,flush=True)
    for i in range(int(sys.argv[2])):
        wd=base/f'{sys.argv[1]}-{exe.name}-{i}'
        wd.mkdir()
        (wd/'tmp').mkdir()
        env=dict(PATH='/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin',HOME=str(wd),TMPDIR=str(wd/'tmp'),LANG='C.UTF-8',LC_ALL='C.UTF-8')
        proc=subprocess.Popen([exe,case],cwd=wd,env=env,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True)
        try: out,err=proc.communicate(timeout=15)
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid,signal.SIGKILL)
            out,err=proc.communicate()
        (wd/'stdout').write_bytes(out)
        (wd/'stderr').write_bytes(err)
        ok=not proc.returncode and out==expected and err==b'' and (wd/'h2-out/proto.txt').read_bytes()==b'h2 connection 3'
        print(i,'ok' if ok else (proc.returncode,out[:160],err[:140]),flush=True)
