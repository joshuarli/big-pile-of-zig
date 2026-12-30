"""Independently validate the same-program external worker receipt of the actual selected product; no re-execution."""
import hashlib
import json
import pathlib
import struct
import sys

def sha(b):
    return hashlib.sha256(b).digest()
def u64(n):
    return struct.pack("<Q", n)
def frame(b):
    return u64(len(b)) + b

class Reader:
    def __init__(self, data):
        self.data = data
        self.i = 0
    def take(self, n):
        assert 0 <= n <= len(self.data) - self.i
        result = self.data[self.i:self.i+n]
        self.i += n
        return result
    def u32(self):
        return struct.unpack("<I", self.take(4))[0]
    def u64(self):
        return struct.unpack("<Q", self.take(8))[0]
    def byte(self):
        return self.take(1)[0]
    def framed(self, limit=1024*1024):
        n = self.u32()
        assert 0 <= n <= limit
        return self.take(n)
    def done(self):
        assert self.i == len(self.data)

def unique(pairs):
    result = {}
    for k,v in pairs:
        assert k not in result
        result[k] = v
    return result

receipt, source = [pathlib.Path(p) for p in sys.argv[1:]]
selection = json.loads((receipt/"selection.json").read_bytes(), object_pairs_hook=unique)
oracle = source/"docs/evidence/raw/bpoz291-b293-scratch-denominator.json"
oracle_bytes = oracle.read_bytes()
assert sha(oracle_bytes).hex() == selection["oracle_sha256"]
expected = json.loads(oracle_bytes, object_pairs_hook=unique)
expected_rows = {row["file"]:row for row in expected["source_coverage"]}
assert set(expected_rows) == set(selection["fixtures"]) == {"tests/xsh/basic.xsh", "tests/xsh/tooling-test.xsh"}
raw_path = receipt/"selected-worker-raw.receipt"
assert raw_path.is_file() and not raw_path.is_symlink()
assert raw_path.stat().st_mode & 0o777 == 0o600 and raw_path.stat().st_nlink == 1
raw = raw_path.read_bytes()
assert 0 < len(raw) <= 16 * 1024 * 1024
assert sha(raw).hex() == (receipt/"selected-worker-raw.sha256").read_text().split()[0]
r = Reader(raw)
assert r.take(8) == b"ZXRW0001"
nonce, fingerprint, program_digest, snapshot_digest, metadata_digest = [r.take(32) for _ in range(5)]
(code_len, function, root_start, root_len, body_start, body_len, procedure_pc, statement_pc, failure_pc, return_pc,
 def_start, def_end, assert_start, assert_end) = plan = [r.u32() for _ in range(14)]
legacy = r.byte()
assigned_id = r.framed(4096)
manifest = r.framed()
assert assigned_id == b"tests/xsh/basic.xsh::test_pass" and legacy == 1
assert 0 < code_len <= 256*1024 and function > 0
assert (root_start,root_len,body_len) == (0,1,6)
assert 0 < body_start < code_len and body_start + body_len <= code_len
assert procedure_pc == statement_pc == body_start
assert failure_pc == body_start+4 and return_pc == body_start+5
assert (def_start,def_end,assert_start,assert_end) == (0,34,26,32)
bits_len = (code_len+7)//8
assert bits_len + 8*code_len <= 16*1024*1024
# Actual response header carries same one-use nonce and worker fingerprint.
assert r.take(8) == b"ZSLCREC1"
assert r.take(32) == nonce and r.take(32) == fingerprint
assert r.u32() == function and r.u32() == bits_len and r.u32() == code_len and r.byte() == 0
bits = r.take(bits_len)
counters = [r.u64() for _ in range(code_len)]
required = {0,body_start,body_start+1,body_start+2,body_start+3,body_start+5}
assert len(required)==6 and sum(counters)==6
assert all(n == (i in required) for i,n in enumerate(counters))
assert all(bool(bits[i//8] & (1 << (i%8))) == (i in required) for i in range(bits_len*8))
# Independent raw manifest parse plus exact authored metadata oracle.
m=Reader(manifest)
assert m.u32()==2 and r.u32()==2
path_root=None
direct=pathlib.PurePosixPath((receipt/"direct-work-root").read_text().strip())
scope_in = bytearray(b"zxsht.coverage.discovered-sources.v1\x00"+u64(2))
meta_in = bytearray(b"zxsht.coverage.authored-denominator.v1\x00"+u64(2))
per_file=[]
for relative in sorted(expected_rows):
    relative_b=relative.encode()
    assert r.framed()==relative_b
    absolute_b=r.framed()
    absolute=pathlib.PurePosixPath(absolute_b.decode("utf-8",errors="strict"))
    assert absolute.is_absolute() and absolute_b==str(absolute).encode() and ".." not in absolute.parts
    assert absolute.parts[-3:]==pathlib.PurePosixPath(relative).parts
    root=absolute.parents[2]
    # Real product worker inherits the ordinary project cwd; unlike the
    # proof-only unit this is not a synthetic .zig-cache/tmp project.
    assert root==direct
    if path_root is None:
        path_root=root
    else:
        assert root==path_root
    reported=r.byte()
    assert reported==1
    f=receipt/"overlay"/pathlib.PurePosixPath(relative).name
    data=f.read_bytes()
    assert sha(data).hex()==selection["fixtures"][relative]["sha256"]
    # Full canonical manifest includes every original discovered path, size,
    # exact source content SHA and report flag in canonical lexical order.
    assert m.framed()==absolute_b and m.u64()==len(data) and m.take(32)==sha(data) and m.byte()==reported
    scope_in += frame(absolute_b)+frame(data)+bytes([reported])
    source_hash=r.take(32)
    assert source_hash==sha(b"zxsh-denominator-source-v1\x00"+frame(absolute_b)+frame(data))
    meta_in += frame(relative_b)+bytes([reported])+source_hash
    row=expected_rows[relative]
    line_count=r.u32()
    assert line_count==row["executable_lines"]
    lines=[r.u32() for _ in range(line_count)]
    assert lines==sorted(set(row["executable_line_numbers"])) and len(lines)==line_count
    meta_in += u64(line_count)+b"".join(u64(n) for n in lines)
    proc_count=r.u32()
    assert proc_count==row["total_procs"]
    meta_in += u64(proc_count)
    procs=[]
    for _ in range(proc_count):
        name=r.framed(4096)
        line=r.u32()
        assert name and line>0
        name.decode("utf-8",errors="strict")
        meta_in += frame(name)+u64(line)
        procs.append((name,line))
    assert [n for n,_ in procs]==sorted(set(n for n,_ in procs))
    if relative.endswith("/basic.xsh"):
        assert (b"test_pass",1) in procs
    branch_count=r.u32()
    assert branch_count==len(row["branches"])
    meta_in += u64(branch_count)
    branches=[]
    for _ in range(branch_count):
        start,end,line=r.u32(),r.u32(),r.u32()
        kind=r.framed(16)
        arms=r.u32()
        assert 0 <= start < end <= len(data) and line>0
        meta_in += u64(start)+u64(end)+u64(line)+frame(kind)+u64(arms)
        branches.append((start,end,line,kind.decode(),arms))
    assert len(set(branches))==branch_count
    exp=[]
    for branch in row["branches"]:
        labels=branch["arms"]
        kind=branch["kind"]
        if kind=="if":
            assert set(labels)=={"else",*(f"arm:{i}" for i in range(len(labels)-1))}
        elif kind in {"bool","loop"}:
            assert set(labels)=={"true","false"}
        elif kind=="try":
            assert set(labels)=={"continue","exit"}
        else:
            raise AssertionError(kind)
        exp.append((branch["start_offset"],branch["end_offset"],branch["line"],kind,len(labels)))
    assert branches==sorted(exp)
    assert sum(b[-1] for b in branches)==row["total_branch_arms"]
    per_file.append({"file":relative,"lines":line_count,"procedures":proc_count,"branch_points":branch_count,"arms":sum(b[-1] for b in branches)})
m.done();r.done()
assert sha(scope_in)==snapshot_digest and sha(meta_in)==metadata_digest
leaf=sha(b"zxsht.coverage.selected-leaf.v1\x00"+program_digest+snapshot_digest+frame(assigned_id)+b"".join(u64(n) for n in plan))
assert sha(b"zxsht.coverage.selected-worker.v1\x00"+leaf+metadata_digest+frame(manifest)+bytes([legacy]))==fingerprint
# Program identity is the actual linked canonical digest independently
# recomputed by parent and worker; this validator does not serialize IR.
result={"classification":"ACTUAL_EXTERNAL_SELECTED_TEXT_COVERAGE_RECEIPT","raw_sha256":sha(raw).hex(),"sources":per_file,"program_digest":program_digest.hex(),"discovery_digest":snapshot_digest.hex(),"metadata_digest":metadata_digest.hex(),"worker_fingerprint":fingerprint.hex(),"code_len":code_len,"selected":function,"observed_pcs":sorted(required),"dispatch_total":sum(counters),"legacy_refused":True}
(receipt/"selected-worker-raw-admission.json").write_text(json.dumps(result,indent=2)+"\n")
print("actual external selected worker receipt validated: exact original 2-source denominator, 6 full dispatches, bound nonce/identity")
