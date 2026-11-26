let root = fs.tempdir()?
let base = root.host_path()?
let outside = f"{base}/../outside"
fp"{outside}".mkdir()
fp"{outside}/sentinel".write("outside\n")
fp"{base}/link".symlink(to: fp"{outside}")
let text = """--- /dev/null
+++ link/new.txt
@@ -0,0 +1 @@
+bad
"""
let outcome = patch.apply(base, text)
var kind = "other"
if test.error_kind(outcome, "patch-escape") is Ok { kind = "patch-escape" }
let written = fp"{outside}/new.txt".exists()?
let sentinel = fp"{outside}/sentinel".read_text()?
fp"effects/observed.txt".write(f"{kind}\n{written}\n{sentinel}")
print $kind
print $written
print $sentinel
