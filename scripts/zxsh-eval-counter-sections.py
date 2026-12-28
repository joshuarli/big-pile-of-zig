#!/usr/bin/env python3
"""Static musl and exact native executable-section diagnostic; no timing."""
import hashlib, json, struct, sys
from pathlib import Path
root=Path(sys.argv[1]); sys.path.insert(0,sys.argv[2])
from zxsh_native import require_musl, require_static_linux
def hashes(path):
    data=path.read_bytes()
    assert data[:6] == b'\x7fELF\x02\x01'
    h=struct.unpack_from('<16sHHIQQQIHHHHHH',data)
    shoff, entsize, count, strindex=h[6],h[11],h[12],h[13]
    assert entsize == 64 and 0 < count < 65535 and 0 <= strindex < count and shoff+count*entsize <= len(data)
    rows=[struct.unpack_from('<IIQQQQIIQQ',data,shoff+i*entsize) for i in range(count)]
    st=rows[strindex]; assert st[4]+st[5] <= len(data)
    names=data[st[4]:st[4]+st[5]]
    code=[]
    for row in rows:
        at=row[0]; assert at<len(names)
        end=names.index(0,at)
        if names[at:end] != b'.text': continue
        assert row[2] & 4 and row[4]+row[5] <= len(data)
        code.append(data[row[4]:row[4]+row[5]])
    assert len(code)==1 and code[0]
    return {"size":len(data),"binary_sha256":hashlib.sha256(data).hexdigest(),
            "text_bytes":len(code[0]),"text_sha256":hashlib.sha256(code[0]).hexdigest()}
result={}
for arm in ("baseline","off","on"):
    result[arm]={}
    for name in ("zxsh","zxsht","xsh-test-helper"):
        path=root/"products"/arm/"bin"/name
        (require_static_linux if name == "xsh-test-helper" else require_musl)(path)
        result[arm][name]=hashes(path)
match={name:{k:result["baseline"][name][k]==result["off"][name][k] for k in ("binary_sha256","text_sha256")} for name in ("zxsh","zxsht","xsh-test-helper")}
(root/"receipts"/"sections.json").write_text(json.dumps({"products":result,"baseline_off_equal":match},indent=2,sort_keys=True)+"\n")
print(json.dumps(match,sort_keys=True))
