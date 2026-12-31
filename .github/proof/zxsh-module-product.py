#!/usr/bin/env python3
import hashlib,json,sys,zipfile
from pathlib import Path
PRODUCT=(18308357757, 53597729, '1acc3ce8ae4ffde7e24495a600ce0aad05defbc78978ed3ffb28bb6d7e891f43')
MEMBERS={'products.sha256': [225, '68bad5b33af7b0788316fb2a81bfca89fdf0e1dd3c9a1f6467336ad74fa65d5a'], 'zxsht': [94493864, 'fc90b81139e2b7a6ba72a43f5dbbbb3e684d828bd78a9e50ef46c6057b8ce1ce'], 'compiler': [7, 'cd81ec19767ffb807bada6d48578a18d77a29adb394e09e9cdfcd5ea9eebb6a2'], 'host': [106, '06f25083b05db3a69bcf2bc118f00a44bb06ffca2a63780e9d3720a7d5e9576a'], 'build.log': [1331, '52862470bd5e82f4d286e309adc0409a7af3ed21996acfa7219e205f41080550'], 'zxsh': [78988216, '700a56c1ccf73d576b6d80b09de67283e245d0f39a6f453897b3cb37d915b092'], 'xsh-test-helper': [4720488, '132c01041d406f91d4830133ef7dcc4eba6c8efd39ccd89f2e593b0bc8116185'], 'product.json': [444, 'e928187600be626ddba73a7ea782468beec294bfea19006e65752e30aa4254f7']}
JOB={'id': 163814745123, 'run_id': 52913013916, 'run_attempt': 1, 'runner_name': 'GitHub Actions 1000080417', 'runner_id': 1000080417, 'head_sha': 'b1daa04f60a40e909ad23a1d381c1369bb310108', 'status': 'completed', 'conclusion': 'success', 'name': 'product'}
META={'schema': 1, 'state': 'verification-only', 'source': 'e3da6c236b72cc664929b8401e3b54cbc176fac3', 'tree': 'a8bb0284c3caff32d6b66cb9a50ef69c2570fa88', 'reference': 'b29303014216eda9e3ec3625f37d1b89d9003c34', 'run': '52913013916', 'attempt': '1', 'driver': 'b1daa04f60a40e909ad23a1d381c1369bb310108', 'runner': 'GitHub Actions 1000080417', 'target': 'x86_64-linux-musl', 'optimize': 'ReleaseSafe', 'native_tests': True}
NAMES=('zxsh', 'zxsht', 'xsh-test-helper')
def sha(d):return hashlib.sha256(d).hexdigest()
def req(ok,msg):
    if not ok:raise SystemExit(msg)
a,j,r=map(Path,sys.argv[1:])
data=a.read_bytes()
req((len(data),sha(data))==PRODUCT[1:],"archive identity")
actual=json.loads(j.read_bytes()); req(actual==JOB,"producer job identity")
e=r/"evidence"; dest=e/"products"; dest.mkdir()
with zipfile.ZipFile(a) as z:
    req(len(z.namelist())==len(MEMBERS) and set(z.namelist())==set(MEMBERS) and z.testzip() is None,"ZIP members or CRC")
    for n,row in MEMBERS.items():
        d=z.read(n)
        req((len(d),sha(d))==tuple(row),n+" identity")
        if n=="product.json":req(json.loads(d)==META,"producer metadata")
        p=(dest/n) if n in NAMES else (e/("producer-"+n))
        p.write_bytes(d)
        if n in NAMES:p.chmod(0o755)
(e/"producer-job.json").write_text(json.dumps(actual,sort_keys=True)+"\n")
for suffix,val in zip(("id","bytes","sha256"),PRODUCT):
    (e/("producer-artifact."+suffix)).write_text(str(val)+"\n")
