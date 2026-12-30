"""Bounded exact direct source controls; no build, network or execution of formatter fixtures."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def req(ok, message):
    if not ok:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def digest(p):
    with p.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def blob(p):
    data = p.read_bytes()
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data, usedforsecurity=False).hexdigest()


def git(root, *a):
    return subprocess.check_output(["git", "-C", str(root), *a], text=True).strip()


def env_for(d, base):
    home, tmp = d / "home", d / "tmp"
    home.mkdir(exist_ok=True, mode=0o700)
    tmp.mkdir(exist_ok=True, mode=0o700)
    return {"HOME": str(home), "TMPDIR": str(tmp), "PATH": f"{base}:/usr/local/bin:/usr/bin:/bin",
            "LC_ALL": "C", "XSH_PREPARED_CACHE": "off"}


def run(tool, args, work, env, data=None):
    try:
        proc = subprocess.run([str(tool), *map(str,args)], cwd=work, env=env, input=data,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
        return {"status": proc.returncode, "stdout": proc.stdout.decode("utf-8", "strict"), "stderr": proc.stderr.decode("utf-8", "strict"), "argv": [str(tool), *map(str,args)]}
    except subprocess.TimeoutExpired as ex:
        return {"status":124,"stdout":(ex.stdout or b"").decode("utf-8","replace"),"stderr":(ex.stderr or b"").decode("utf-8","replace"),"argv":[str(tool), *map(str,args)]}


def norm(r, path, binary, check=False):
    text = r["stderr"].replace(str(path), "<script>").replace(str(binary), "<reference-product>")
    if check:
        # Only the diagnostic-free timing summary, not a general stderr filter.
        text = re.sub(r"^xsht check: [0-9]+ files? in [0-9.]+s \(thread time by stage: [^\n]+\)\n$", "", text, flags=re.M)
    return {"status": r["status"], "stdout": r["stdout"], "stderr": text}


def expected(row):
    return {k:row[k] for k in ("status","stdout","stderr")}


def diagnostic_codes_labels(text):
    codes = re.findall(r"^err\[([^\]]+)\]:", text, flags=re.M)
    labels = re.findall(r"^\s+\^+\s+([^\n]+)$", text, flags=re.M)
    return codes, labels


MISSING_SPREAD_DIGESTS = {
    ('positive_controls', 'find-receiver-mutation'): 'b34f32ef7e0e0501868eec5bc04798f44dcf84b5af2ada055db559848edd0922',
    ('positive_controls', 'find-start-snapshot'): '4d9f195e119f3b400456b308eea3a52c933d1000f103a158890a5bd11484ea01',
    ('positive_controls', 'find-start-default'): '318d87c484aa52a90f05340c32cf59aa16930f32786a86eab9287fbf0273bf47',
    ('negative_controls', 'unknown-plus-missing'): 'f7d5ec19343a32e5750c37787d578772d13d8fdca8a28d01a9a1900d98529d5d',
    ('negative_controls', 'duplicate-plus-missing'): 'ea6cf74edee97e9ea0c2a3fd421b9915fee2314928ab2406f0e7367639028ae7',
    ('negative_controls', 'unknown-after-valid'): '5668c3891eca08b9c5c525de89736eff3755a032957db282f66faf2722a9ae44',
    ('negative_controls', 'named-after-spread-dup'): '1568db1783f42a150ad1f7ebf6c41ebd56718442ecf7a61149a7dc65b381115c',
    ('negative_controls', 'unknown-explicit'): '59f17f129ab179499c019515ea11de7ba07dc71c425e3e992d61c41090595841',
    ('negative_controls', 'mixed-plain-splice'): 'acf7f8d57f84243c9b510a792c78226cea84663ec276c0787f0fcd85d5a81699',
    ('negative_controls', 'wrong-any-field'): '864754a05261089e1fa724ebdeb92f2271acb75a4b873910dd30c6545d374ec4',
    ('negative_controls', 'native-pos-after-spread'): '8106bdccfde4c8a3cfe3d4eed4fb4cc48f2853ffc0276d57b578109a6129c455',
    ('negative_controls', 'native-unknown-plus-known'): 'dda28ec0f398d986e71f1a7c8fef07ef800823c2704e02f92473d1784d811556',
    ('negative_controls', 'native-unknown-explicit'): '6c7b7db8a7c7975d0a0dca1c98f6d86ccafc2cf5423cb3a9e60da9563a35ce6a',
    ('negative_controls', 'find-missing'): '0e6fa9afeb905b899d2ea9be1c1958fc975d8536cb66b31a5ccda55e166591dc',
    ('negative_controls', 'find-wrong-start'): '8c15878d44fc6169588dcb6626cec03d0f6edcf73be758c77e16a51cf841032b',
    ('negative_controls', 'find-optional'): 'f8ae6dfe19d96050cd10bf87f96d79b3e2130f51d61e354ce3b1eb3a223db3d3',
    ('negative_controls', 'find-unknown'): 'b37f02aa4d83e996e2df35eb2dbac828da3e13a254a970caf3ab6ee1f21cc383',
    ('negative_controls', 'prefix-duplicate'): '97e59b2b2adc6b21a08472cae3ddb33cbf78bb78431118f88dc492649bf04bb3',
    ('negative_controls', 'find-duplicate'): 'c933668995da32b56b1ed13f1d928455fd337180f4d3d75d1219c53e1d61394a',
    ('negative_controls', 'prefix-explicit-unknown'): '9dcafc33ae114d294965a9340ec0c65d6f929731d3917a6721003ab2c7751756',
    ('negative_controls', 'prefix-pos-after-spread'): '4bd48ec8f2a8bdae6a949a89844fa1cd2b3486acf6c0ea68874589af6e39e66c',
    ('negative_controls', 'prefix-duplicate-spreads'): 'ab3d013fcd4ed7dd8cd0785bdf4e69ca054b40acb183323d4280b5587ef2edfb',
    ('negative_controls', 'prefix-duplicate-explicit-after'): 'c25889a3a22f79a3e1f796d93e2b28885083d0c6acbfec365d31710c08f75ce0',
    ('negative_controls', 'prefix-wrong-before'): '67c395a4342de28c724943467a17dc93287089f2300c414bc588fbef89370c1e',
    ('negative_controls', 'find-explicit-unknown'): '5de5bebf20c3f5186bdebc186ac539c680cb7d0c4b5fe3997ee4ecd3caecc2da',
    ('negative_controls', 'prefix-wide-unknown'): '70136f9d365703d729a019392a2e631cf54b4bc5f0337764068f361e7a9e2711',
    ('negative_controls', 'find-pos-after-spread'): '180fbb214ce3fc2e480beeace5a44c72310718a0c9307fe5c7c2b2cc1e700608',
    ('preserved_refusal_only_holds', 'too-many-positional'): '5e08ce3eaf9bc84f1c032d08344b633e5e5767e0c5537e95a6d5916e0c0214d0',
}


def spread_rows(receipt):
    rows = []
    missing = []
    for key, kind in (("positive_controls","strict"),("negative_controls","strict"),("runtime_controls","strict"),("preserved_refusal_only_holds","refusal-only")):
        for row in receipt[key]:
            identity = (key, row["id"])
            if "sha256" in row:
                req(identity not in MISSING_SPREAD_DIGESTS, "unexpected explicit legacy spread digest")
                source_digest = row["sha256"]
            else:
                req(identity in MISSING_SPREAD_DIGESTS, "unexpected missing legacy spread digest")
                missing.append(identity)
                source_digest = MISSING_SPREAD_DIGESTS[identity]
            rows.append((key, row["id"], kind, row["source"], source_digest, expected(row), None))
    req(missing == list(MISSING_SPREAD_DIGESTS), "legacy spread digest identity/order")
    for key, kind in (("strict_negative_controls","strict"),("refusal_only_holds","refusal-only")):
        for row in receipt["poison_followup"][key]:
            rows.append(("poison-"+key,row["id"],kind,row["source"],row["sha256"],expected(row),None))
    for row in receipt["find_integer_followup"]["actual_b293_peer_controls"]["rows"]:
        kind = "characterized-hold" if row["name"] == "uint-ordinary" else "strict"
        rows.append(("find",row["name"],kind,row["source"],row["source_sha256"],row["run"],row["check"]))
    req(len({(r[0], r[1]) for r in rows}) == len(rows), "duplicate spread identity")
    req(len(rows)==85 and sum(r[2]=="strict" for r in rows)==78 and sum(r[2]=="refusal-only" for r in rows)==6 and sum(r[2]=="characterized-hold" for r in rows)==1,"spread denominator")
    return rows


def main():
    mode = sys.argv[1]
    candidate, reference, driver, output = map(Path, sys.argv[2:])
    m = json.loads((driver/"graph-selection.json").read_text())
    req(mode in {"spread","structural","grouped"}, "unknown direct scope")
    req(os.geteuid()==os.getegid()==1000 and "CapEff:\t0000000000000000" in Path("/proc/self/status").read_text(),"fixture authority")
    req(not output.exists() and not output.is_symlink(),"absent output")
    output.mkdir(mode=0o700)
    req(git(candidate,"rev-parse","HEAD")==m["source"] and git(candidate,"rev-parse","HEAD^{tree}")==m["tree"],"candidate identity")
    req(git(reference,"rev-parse","HEAD")=="b29303014216eda9e3ec3625f37d1b89d9003c34","reference identity")
    req(not git(candidate,"status","--porcelain","--untracked-files=all") and not git(reference,"status","--porcelain","--untracked-files=all"),"dirty input")
    cand, rust = candidate/"zig-out/bin", reference/"target/x86_64-unknown-linux-musl/verification"
    candidate_sums=dict((n,s) for s,n in (line.split() for line in Path("/srv/bpoz-q/evidence/products.sha256").read_text().splitlines()))
    reference_sums={"xsh":"f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc","xsht":"31195b588f95abbe7d0a9678a82fcfe165e9e5ca032b5eac3f4054b7f39a0b6c","xsh-test-helper":"dae281e5b2e8028673de55191186ac8995d98ffb05a71364546f5fe786bc24c1"}
    def verify():
        req(set(candidate_sums)=={"zxsh","zxsht","xsh-test-helper"},"graph products")
        for base,sums in ((cand,candidate_sums),(rust,reference_sums)):
            for name,expected_hash in sums.items():
                p=base/name
                req(p.is_file() and not p.is_symlink() and digest(p)==expected_hash,"product identity "+name)
    verify()
    raw_file=output/"rows.jsonl"
    results=[]
    def publish(row):
        with raw_file.open("a") as f:
            f.write(json.dumps(row,ensure_ascii=False)+"\n")
        results.append({"id":row["id"],"kind":row["kind"],"accepted":row["accepted"]})
    with tempfile.TemporaryDirectory(dir=output.parent,prefix="direct-private-") as d:
        work=Path(d)
        arms=[("rust",rust,"xsh","xsht"),("candidate",cand,"zxsh","zxsht")]
        for arm,base,_,_ in arms: (work/arm).mkdir()
        if mode=="spread":
            receipt=driver/"spread-receipt.json"
            req(blob(receipt)=="8474d85afded194f63374471ec861194e1db4001","spread oracle")
            for group,name,kind,source,source_sha,want,check in spread_rows(json.loads(receipt.read_text())):
                req(sha(source.encode())==source_sha,"spread source pin")
                observations={}
                for arm,base,xsh,xsht in arms:
                    case=work/arm/(str(len(results))+"-case")
                    case.mkdir()
                    script=case/"case.xsh"
                    script.write_text(source)
                    env=env_for(case,base)
                    raw=run(base/xsh,[script],case,env)
                    check_raw=run(base/xsht,["check",script],case,env) if check is not None else None
                    observations[arm]={"raw":raw,"normalized":norm(raw,script,base/xsh),"check_raw":check_raw,
                                       "check_normalized":norm(check_raw,script,base/xsht,True) if check_raw is not None else None}
                a,b=observations["rust"],observations["candidate"]
                calibrated=a["normalized"]==want
                if check is not None:
                    expect_check=norm(check,Path("<script>"),Path("<reference-product>"),True)
                    calibrated &= a["check_normalized"]==expect_check
                if kind=="strict":
                    accepted=calibrated and b["normalized"]==want and (check is None or b["check_normalized"]==expect_check)
                elif kind=="refusal-only":
                    accepted=calibrated and b["normalized"]["status"]==2 and not b["normalized"]["stdout"]
                else:
                    # Existing ordinary UInt gap is observed, never counted as a fixed result.
                    accepted=calibrated
                publish({"id":group+"/"+name,"kind":kind,"accepted":bool(accepted),"observations":observations})
        elif mode=="structural":
            receipt=driver/"structural-receipt.json"
            req(blob(receipt)=="4845c8af6a38c83670c7288b0691d503b020b4b6","structural oracle")
            cases=json.loads(receipt.read_text())["reference_controls"]["raw"]["cases"]
            req(len(cases)==33,"structural denominator")
            for name,row in cases.items():
                data=row["source"].encode()
                req(sha(data)==row["sha256"],"structural source pin")
                kind="refusal-only" if name in {"pipe/dangling","pipe/before_pipe","pipe/double"} else "strict"
                observations={}
                for arm,base,xsh,xsht in arms:
                    case=work/arm/(str(len(results))+"-case")
                    case.mkdir()
                    obs=run(base/xsht,["check","--format","json","/dev/stdin"],case,env_for(case,base),data)
                    try: diag=[json.loads(line) for line in obs["stdout"].splitlines() if line]
                    except ValueError: diag=None
                    observations[arm]={"raw":obs,"diagnostics":diag}
                a,b=observations["rust"],observations["candidate"]
                calibrated=a["raw"]["status"]==row["rust"]["status"] and a["diagnostics"]==row["rust"]["diagnostics"]
                accepted=calibrated and b["raw"]["status"]==a["raw"]["status"] and (b["diagnostics"]==a["diagnostics"] if kind=="strict" else bool(b["diagnostics"]))
                publish({"id":name,"kind":kind,"accepted":bool(accepted),"observations":observations})
        else:
            receipt=driver/"grouped-receipt.json"
            req(blob(receipt)=="e80454a9740221d64eb290deaef57d8b9eaf13c9","grouped oracle")
            original=json.loads(receipt.read_text())
            rows=original["actual_grouped_accept_controls"]["rows"]
            fixture=next(row for row in original["actual_retained_format_product"]["rows"] if row["name"]=="keeps_accept_policy_expressions")
            # Original fixture bytes are copied from the pinned Rust source and separately checksum-bound.
            source=(driver/"accept-format-input.xsh").read_text()
            expected_bytes=bytes.fromhex(fixture["arms"]["reference"]["written_hex"])
            req(sha(source.encode())==fixture["input_sha256"] and sha(expected_bytes)==fixture["expected_sha256"],"grouped original fixture")
            rows=rows+[{"name":"original-format-fixture","source":source,"sha256":fixture["input_sha256"],"arms":{"reference":{"check":fixture["arms"]["reference"]["original-check"],"fmt":fixture["arms"]["reference"]["fmt"],"stable":fixture["arms"]["reference"]["stable"],"written":expected_bytes.decode()}}}]
            req(len(rows)==19,"grouped denominator")
            for row in rows:
                name=row["name"]
                req(sha(row["source"].encode())==row["sha256"],"grouped input")
                kind=("characterized-hold" if name in {"no-delimiter","unrelated-timeout","unrelated-cpumax"} else
                      "refusal-only" if name in {"duplicate-option","missing-close"} else "strict")
                ref=row["arms"]["reference"]
                observations={}
                for arm,base,xsh,xsht in arms:
                    case=work/arm/(str(len(results))+"-case")
                    case.mkdir()
                    script=case/"candidate.xsh"
                    script.write_text(row["source"])
                    env=env_for(case,base)
                    before=digest(script)
                    checked=run(base/xsht,["check",script.name],case,env)
                    checked_unchanged=digest(script)==before
                    formatted=run(base/xsht,["fmt",script.name],case,env)
                    written=script.read_text()
                    fmt_hash=digest(script)
                    stable=run(base/xsht,["fmt","--check",script.name],case,env)
                    observations[arm]={"check":checked,"fmt":formatted,"stable":stable,"written":written,
                                       "check_unchanged":checked_unchanged,"stable_unchanged":digest(script)==fmt_hash}
                a,b=observations["rust"],observations["candidate"]
                calibrated=(all(a[k]["status"]==ref[k]["status"] for k in ("check","fmt","stable")) and a["written"]==ref["written"] and a["check_unchanged"] and a["stable_unchanged"])
                if kind=="strict":
                    accepted=calibrated and all(b[k]["status"]==a[k]["status"] for k in ("check","fmt","stable")) and b["written"]==a["written"] and b["check_unchanged"] and b["stable_unchanged"]
                    if a["check"]["status"]==2:
                        # Known outer-group span difference: preserve raw span, compare exact diagnostic class and label.
                        accepted &= diagnostic_codes_labels(b["check"]["stderr"])==diagnostic_codes_labels(a["check"]["stderr"]) and bool(diagnostic_codes_labels(a["check"]["stderr"])[0])
                elif kind=="refusal-only":
                    accepted=calibrated and b["check"]["status"]==b["fmt"]["status"]==b["stable"]["status"]==2 and b["written"]==row["source"] and b["check_unchanged"] and b["stable_unchanged"]
                else:
                    accepted=calibrated
                publish({"id":name,"kind":kind,"accepted":bool(accepted),"observations":observations})
    verify()
    req(not git(candidate,"status","--porcelain","--untracked-files=all") and not git(reference,"status","--porcelain","--untracked-files=all"),"dirty input after")
    ok=all(x["accepted"] for x in results)
    (output/"result.json").write_text(json.dumps({"source":m["source"],"tree":m["tree"],"scope":mode,"rows":results,"accepted_gate":ok,
       "strict_count":sum(x["kind"]=="strict" for x in results),"refusal_only_count":sum(x["kind"]=="refusal-only" for x in results),
       "characterized_hold_count":sum(x["kind"]=="characterized-hold" for x in results),"product_hashes_unchanged":True},indent=2)+"\n")
    return 0 if ok else 1


if __name__=="__main__":
    raise SystemExit(main())
