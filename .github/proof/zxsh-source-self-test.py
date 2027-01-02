#!/usr/bin/env python3
"""Synthetic positive/negative controls for the generic strict verifier only."""
from copy import deepcopy
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("proof",HERE/"zxsh-source-verify.py")
v=importlib.util.module_from_spec(spec)
spec.loader.exec_module(v)
def jwrite(p,obj):
    p.parent.mkdir(parents=True,exist_ok=True)
    p.write_text(json.dumps(obj)+"\n")
def write(p,text):
    p.parent.mkdir(parents=True,exist_ok=True)
    p.write_text(text)

class Strict(unittest.TestCase):
    def setUp(self):
        self.scratch=tempfile.TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.d=Path(self.scratch.name)
        self.root="/srv/bpoz-q"
        self.f="tests/xsh/fixture.xsh"
        self.ids=[self.f+"::"+n for n in ("protected","gain","legacy")]
        self.direct_id="local/control"
        self.fixture="apps/zxsh/parity/cases/control.xsh"
        self.source={"base":"a"*40,"base_tree":"b"*40,"head":"c"*40,"head_tree":"d"*40}
        self.ref="e"*40
        self.refhash={k:(str(i)*64) for i,k in enumerate(sorted(v.REF_PRODUCTS),1)}
        self.blob="f"*40
        self.fixture_id="7"*64
        self.fixture_policy={"name":"stock","image":"oci.invalid/test@sha256:"+"8"*64,"execution":"linux-x86-64-fixture:stock","uid":1000,"gid":1000,"host_system":"Linux","host_machine":"x86_64"}
        write(self.d/"driver-revision","9"*40+"\n")
        jwrite(self.d/"executor-job.json",[{"id":1,"run_id":2,"run_attempt":1,"runner_id":3,"name":"source-pair","head_sha":"9"*40}])
        jwrite(self.d/"fixture-identity.json",{"id":self.fixture_id,"name":"/stock","image":self.fixture_policy["image"],"image_id":"sha256:"+"8"*64,"privileged":False,"security_opt":[],"sysctls":{},"label":"2.1"})
        write(self.d/"fixture-env","uid=1000(compat) gid=1000(compat) groups=1000(compat)\nLinux "+self.fixture_id[:12]+" kerneltest x86_64 GNU/Linux\nSeccomp:\t2\nCapEff:\t0000000000000000\nOpenSSL fixture\n")
        write(self.d/"host","Linux synthetic kerneltest x86_64 GNU/Linux\n")
        frozen="id\toutcome\n"+"".join(k+"\tpassed\n" for k in self.ids)
        passing=self.ids[0]+"\n"
        write(self.d/"frozen-tests.tsv",frozen);write(self.d/"frozen-passing.txt",passing)
        write(self.d/"scope-files.txt",self.f+"\n")
        write(self.d/"scope-inventory.tsv",frozen)
        write(self.d/"scope-protected.txt",passing)
        inp="local:cases/control.xsh"
        env={"XSH_PREPARED_CACHE":"off"}
        write(self.d/"direct-selection.tsv",self.direct_id+"\t"+inp+"\t[]\t"+json.dumps(env)+"\n")
        stdout=b"";stderr=b"error <CASE>:2:1\n"
        direct={"id":self.direct_id,"input":self.fixture,"args":[],"env":env,"blob":self.blob,
                "exit":2,"stdout_sha256":v.sha(stdout),"stderr_sha256":v.sha(stderr),"expected_base_difference":True,
                "baseline_exit":0,"baseline_stdout_sha256":v.sha(b""),"baseline_stderr_sha256":v.sha(b"")}
        write(self.d/"direct-expected.tsv","id\tinput\tbaseline_exit\treference_exit\treference_stdout_sha256\treference_stderr_normalized_sha256\tbaseline_exact\tbaseline_stdout_sha256\tbaseline_stderr_normalized_sha256\tbaseline_status_raw_sha256\tbaseline_stderr_raw_sha256\n"+
              self.direct_id+"\t"+inp+"\t0\t2\t"+v.sha(stdout)+"\t"+v.sha(stderr)+"\tdiffer\t"+v.sha(b"")+"\t"+v.sha(b"")+"\t"+v.sha(b"0\n")+"\t"+v.sha(b"")+"\n")
        self.scope={"schema":"bpoz.zxsh-source-scope.v2","ready":True,**self.source,
          "reference":{"source":self.ref,"tree":"1"*40,"artifact_id":1,"artifact_sha256":"2"*64,"verification_products_sha256":self.refhash},
          "inventory_sha256":v.sha(frozen.encode()),"passing_sha256":v.sha(passing.encode()),"frozen_total":3,"frozen_protected":1,
          "files":[self.f],"total":3,"protected":1,"fixture":self.fixture_policy,"changed":{self.fixture:self.blob},"driver_input_blobs":{},
          "direct":[direct],"required_gains":[self.ids[1]],"prior_baseline":{"source":"a"*40,"checker_blob":"b"*40,"product_sha256":"c"*64,"raw_receipt_sha256":"d"*64}}
        for name,key in [("scope-files.txt","scope_files_sha256"),("scope-inventory.tsv","scope_inventory_sha256"),
              ("scope-protected.txt","scope_protected_sha256"),("direct-selection.tsv","direct_selection_sha256"),
              ("direct-expected.tsv","direct_expected_sha256")]:
            self.scope[key]=v.sha(v.read(self.d/name))
        for arm in ("base","head"):
            a=self.d/arm
            write(a/"source",self.source[arm]+"\n"+self.source[arm+"_tree"]+"\n")
            write(a/"tree",("100644 blob "+self.blob+"\t"+self.fixture+"\n") if arm=="head" else "")
            products={}
            for name in v.PRODUCTS:
                text=arm+name
                write(a/"products"/name,text)
                products[name]=v.sha(text.encode())
            write(a/"products.sha256","".join(h+"  "+name+"\n" for name,h in products.items()))
            base=arm=="base"
            test=dict(zip(self.ids,["passed","unsupported" if base else "passed","differ"]))
            n={"mode":"native","finished":True,"bpoz":{"revision":self.source[arm],"tree":self.source[arm+"_tree"],"dirty":False,"changes":[]},
               "target":self.ref,"case_set":self.scope["inventory_sha256"]+" restricted to "+self.f,"native_platform":"linux-x86-64-musl","host":{"machine":"x86_64","system":"Linux","release":"kerneltest"},"execution":self.fixture_policy["execution"],"class":"qualifying",
               "reference":{"sha256":self.refhash["xsh"]},"candidate":{"origin":"build","path":self.root+"/"+arm+"/zig-out/bin/zxsht","sha256":products["zxsht"],"zxsh_sha256":products["zxsh"],"xsh_test_helper_sha256":products["xsh-test-helper"]},
               "counts":{"files":1,"tests":3,"passed":1 if base else 2,"unsupported":1 if base else 0,"differ":1,"ratchet":"held" if base else "new"},
               "cases":[{"id":"native/"+self.f,"tests":test}]}
            jwrite(a/"native.json",n);write(a/"native.status","1\n")
            stage=self.root+"/"+arm+"/.work/abc/"+self.f.replace("/","__")
            raw=a/"capture"/self.f.replace("/","__")
            pid=10 if base else 20; rid=str(pid)+"-123"
            jwrite(raw/"observation.json",{"path":self.f,"base":stage,"expected_ids":self.ids,"problems":[],"watchdog_only":False,"runner_pid":pid})
            ev=[{"event":"run_started","run_id":rid}]
            for case,result in test.items():
                ev.append({"event":"case_started","case_id":case,"run_id":rid})
                ev.append({"event":"case_finished","case_id":case,"run_id":rid,"outcome":"passed" if result=="passed" else "failed","reason":{"detail":"same at "+stage+"/file:2:1"}})
            ev.append({"event":"run_finished","run_id":rid})
            write(raw/"events.jsonl","".join(json.dumps(e)+"\n" for e in ev))
            jwrite(raw/"invocations.json",{})
            write(raw/"stdout","");write(raw/"stderr","")
        for arm in ("rust","base","head"):
            leaf=self.d/"direct"/arm/"local_control"
            write(leaf/"status","0\n" if arm=="base" else "2\n")
            write(leaf/"stdout","")
            write(leaf/"stderr","" if arm=="base" else "error "+self.root+"/head/"+self.fixture+":2:1\n")
    def verify(self):
        jwrite(self.d/"scope.json",self.scope)
        return v.verify(self.d,self.d/"scope.json",self.root)
    def assert_hold(self):
        r=self.verify()
        self.assertEqual("source-only-hold",r["disposition"]);self.assertTrue(r["failures"])
        self.assertFalse(r["strict_release_qualified"]);self.assertFalse(r["merge_authorized"])
    def test_complete_positive(self):
        r=self.verify()
        self.assertEqual("source-only-pass",r["disposition"],r)
        self.assertEqual(self.ids[1:2],r["gains"]);self.assertFalse(r["merge_authorized"])
    def test_draft_stays_hold(self):
        self.scope["ready"]=False;self.assert_hold()
    def test_missing_native(self):
        p=self.d/"head/native.json";n=v.load(p);n["cases"][0]["tests"].pop(self.ids[0]);jwrite(p,n);self.assert_hold()
    def test_protected_loss(self):
        p=self.d/"head/native.json";n=v.load(p);n["cases"][0]["tests"][self.ids[0]]="differ";n["counts"]["passed"]-=1;n["counts"]["differ"]+=1;jwrite(p,n);self.assert_hold()
    def test_changed_legacy_reason(self):
        p=self.d/"head/capture"/self.f.replace("/","__")/"events.jsonl"
        p.write_text(p.read_text().replace("same at","changed at"));self.assert_hold()
    def test_unobserved_temp_is_not_normalized(self):
        p=self.d/"head/capture"/self.f.replace("/","__")/"events.jsonl"
        p.write_text(p.read_text().replace("/file:2:1","/xsh-test-123-456-789-name/file:2:1"));self.assert_hold()
    def test_direct_raw_difference(self):
        p=self.d/"direct/head/local_control/stderr";p.write_text(p.read_text()+"other");self.assert_hold()
    def test_no_gain(self):
        p=self.d/"head/native.json";n=v.load(p);n["cases"][0]["tests"][self.ids[1]]="unsupported";n["counts"]["passed"]-=1;n["counts"]["unsupported"]+=1;jwrite(p,n);self.assert_hold()
    def test_unknown_tree_path(self):
        p=self.d/"head/tree";p.write_text(p.read_text()+"100644 blob "+"a"*40+"\tunreviewed.zig\n");self.assert_hold()
    def test_wrong_base_exit_not_a_witness(self):
        (self.d/"direct/base/local_control/status").write_text("1\n");self.assert_hold()
    def test_unrelated_base_diagnostic_not_a_witness(self):
        (self.d/"direct/base/local_control/stderr").write_text("unrelated failure\n");self.assert_hold()
    def test_wrong_fixture_uid(self):
        p=self.d/"fixture-env";p.write_text(p.read_text().replace("uid=1000","uid=0"));self.assert_hold()
    def test_fixture_privileged(self):
        p=self.d/"fixture-identity.json";n=v.load(p);n["privileged"]=True;jwrite(p,n);self.assert_hold()
    def test_wrong_candidate_origin(self):
        p=self.d/"head/native.json";n=v.load(p);n["candidate"]["origin"]="external";jwrite(p,n);self.assert_hold()
    def test_duplicate_terminal(self):
        p=self.d/"head/capture"/self.f.replace("/","__")/"events.jsonl"
        events=p.read_text().splitlines();events.insert(-1,events[-2]);p.write_text("\n".join(events)+"\n");self.assert_hold()
    def test_wrong_run_id(self):
        p=self.d/"head/capture"/self.f.replace("/","__")/"events.jsonl"
        p.write_text(p.read_text().replace("20-123","99-123",1));self.assert_hold()
    def test_false_held_with_gain(self):
        p=self.d/"head/native.json";n=v.load(p);n["counts"]["ratchet"]="held";jwrite(p,n);self.assert_hold()
    def test_inconsistent_native_rc(self):
        (self.d/"head/native.status").write_text("0\n");self.assert_hold()
    def test_race_even_with_gain(self):
        p=self.d/"head/native.json";n=v.load(p);n["counts"]["upstream_race"]=1;jwrite(p,n);self.assert_hold()
    def test_live_reference_changed(self):
        p=self.d/"head/native.json";n=v.load(p);n["cases"][0]["recorded_failures_in_reference_now"]={self.ids[1]:"failed"};jwrite(p,n);self.assert_hold()
    def test_unknown_environment(self):
        p=self.d/"head/native.json";n=v.load(p);n["counts"]["needs_environment"]=1;jwrite(p,n);self.assert_hold()
    def test_prefix_exact_component_only(self):
        self.assertEqual(v.exact_prefix("/root/arm/file:2:1","/root/arm","<arm>"),"<arm>/file:2:1")
        self.assertEqual(v.exact_prefix("/root/arm-fake/file","/root/arm","<arm>"),"/root/arm-fake/file")
        self.assertEqual(v.exact_prefix("/unrecorded/root/arm/file","/root/arm","<arm>"),"/unrecorded/root/arm/file")

if __name__=="__main__":
    real=v.load(HERE/"zxsh-source-scope.json")
    v.validate_scope(real,HERE)
    unittest.main(verbosity=2)
