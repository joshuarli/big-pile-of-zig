#!/usr/bin/env python3
"""Retain exact native symbol bytes and raw disassembly; never normalize identity."""
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import sys

root = Path(sys.argv[1])
dst = root / "receipts" / "disassembly"
dst.mkdir(exist_ok=False)
targets = (
    "eval.Machine.runInstructions", "eval.Machine.share", "eval.Machine.release",
    "eval.Machine.transferOutward", "eval.Machine.transferToGlobal",
    "eval.Machine.checkWithin", "eval.Machine.stopPoint", "eval.Machine.checkWorkerStopAt",
    "eval.Machine.execute", "eval.Machine.executeTest", "eval.run", "eval.runTest",
)
def sha(raw):
    return hashlib.sha256(raw).hexdigest()

def functions(path):
    data = path.read_bytes()
    header = struct.unpack_from("<16sHHIQQQIHHHHHH", data)
    assert data[:6] == b"\x7fELF\x02\x01" and header[2] == 62
    _, _, _, _, _, _, shoff, _, _, _, _, entsize, count, si = header
    assert entsize == 64 and 0 < count < 65535 and shoff + count * entsize <= len(data)
    rows = [struct.unpack_from("<IIQQQQIIQQ", data, shoff + i*entsize) for i in range(count)]
    def section(row):
        assert row[4] + row[5] <= len(data)
        return data[row[4]:row[4]+row[5]]
    def name_at(strings, offset):
        assert offset < len(strings)
        return strings[offset:strings.index(0, offset)]
    names = section(rows[si])
    result = {}
    tabs = [r for r in rows if name_at(names, r[0]) == b".symtab"]
    assert len(tabs) == 1
    tab = tabs[0]
    assert tab[9] == 24 and tab[5] % 24 == 0
    symtab = section(tab)
    strings = section(rows[tab[6]])
    for off in range(0,len(symtab),24):
        st_name, info, _, ndx, addr, size = struct.unpack_from("<IBBHQQ", symtab, off)
        if info & 15 != 2 or ndx >= count or not size: continue
        row = rows[ndx]
        if name_at(names,row[0]) != b".text": continue
        name = name_at(strings, st_name).decode("utf-8", errors="replace")
        if name not in targets: continue
        assert name not in result and addr >= row[3] and addr + size <= row[3] + row[5]
        pos = row[4] + addr - row[3]
        body = data[pos:pos+size]
        assert len(body) == size
        result[name] = {"addr":addr, "size":size, "sha256":sha(body)}
    return result

proof = {}
for tool in ("zxsh","zxsht"):
    records = {}
    for arm in ("baseline","off"):
        path = root / "products" / arm / "bin" / tool
        records[arm] = functions(path)
        for name, row in records[arm].items():
            out = subprocess.check_output([
                "objdump","-d","-w","--start-address="+hex(row["addr"]),
                "--stop-address="+hex(row["addr"]+row["size"]),str(path)
            ])
            (dst / f"{tool}.{arm}.{name}.txt").write_bytes(out)
            row["raw_disassembly_sha256"] = sha(out)
    match = {}
    for name in targets:
        a=records["baseline"].get(name); b=records["off"].get(name)
        match[name] = None if a is None or b is None else a["sha256"] == b["sha256"]
    assert records["baseline"] and records["off"]
    proof[tool] = {"symbols":records,"raw_bytes_equal":match}
(dst/"functions.json").write_text(json.dumps(proof,sort_keys=True,indent=2)+"\n")
print(json.dumps({k:v["raw_bytes_equal"] for k,v in proof.items()}, sort_keys=True))
