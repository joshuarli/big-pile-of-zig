let root = fs.tempdir()?
let base = root.host_path()?
fp"{base}/original.txt".write(fp"inputs/original.txt".read_text()?)
let applied = patch.apply(base, fp"inputs/patch.txt".read_text()?)?
let content = fp"{base}/original.txt".read_text()?
let escape = """--- /dev/null
+++ ../escape.txt
@@ -0,0 +1 @@
+bad
"""
let outcome = patch.apply(base, escape)
var escape_kind = "other"
if test.error_kind(outcome, "patch-path") is Ok { escape_kind = "patch-path" }
fp"effects/observed.txt".write(f"files={applied.files}\nhunks={applied.hunks}\n{content}escape={escape_kind}\n")
print $applied.files
print $applied.hunks
print $content
print $escape_kind
