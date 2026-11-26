let root = fs.tempdir()?
let base = root.host_path()?
fp"{base}/a.txt".write("alpha\n")
fp"{base}/b.txt".write("beta\n")
let outcome = patch.apply(base, fp"inputs/reject.patch".read_text()?)
var kind = "other"
if test.error_kind(outcome, "patch-apply") is Ok { kind = "patch-apply" }
let a = fp"{base}/a.txt".read_text()?
let b = fp"{base}/b.txt".read_text()?
fp"effects/observed.txt".write(f"kind={kind}\n{a}{b}")
print $kind
print $a
print $b
