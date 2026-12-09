let root = fs.tempdir()?.host_path()?
fp"{root}/original.txt".write("alpha\nbeta\n")
proc show(label: Str, result: Result[PatchResult]) -> Unit {
  match result {
    Ok(r) => print f"{label}: ok files {r.files} hunks {r.hunks}"
    Err(e) => print f"{label}: err {e.message}"
  }
}
show("modify", patch.apply(root, """--- original.txt
+++ original.txt
@@ -1,2 +1,3 @@
 alpha
-beta
+BETA
+gamma
"""))
print (fp"{root}/original.txt".read_text()?)
show("create", patch.apply(root, """--- /dev/null
+++ b/sub/new.txt
@@ -0,0 +1,2 @@
+one
+two
""", strip_components: 1))
print (fp"{root}/sub/new.txt".read_text()?)
show("exists", patch.apply(root, """--- /dev/null
+++ sub/new.txt
@@ -0,0 +1 @@
+again
"""))
show("overwrite", patch.apply(root, """--- /dev/null
+++ sub/new.txt
@@ -0,0 +1 @@
+again
""", overwrite: true))
print (fp"{root}/sub/new.txt".read_text()?)
show("escape", patch.apply(root, """--- /dev/null
+++ ../escape.txt
@@ -0,0 +1 @@
+bad
"""))
show("absolute", patch.apply(root, """--- /dev/null
+++ /tmp/abs.txt
@@ -0,0 +1 @@
+bad
"""))
show("mismatch", patch.apply(root, """--- original.txt
+++ original.txt
@@ -1,2 +1,2 @@
 nothing
-here
+there
"""))
show("missing", patch.apply(root, """--- absent.txt
+++ absent.txt
@@ -1 +1 @@
-a
+b
"""))
show("garbage", patch.apply(root, "not a patch at all\n"))
show("empty", patch.apply(root, ""))
show("negative", patch.apply(root, "", strip_components: -1))
show("strip", patch.apply(root, """--- a.txt
+++ a.txt
@@ -0,0 +1 @@
+x
""", strip_components: 2))
show("root", patch.apply(fp"{root}/original.txt", ""))
show("delete", patch.apply(root, """--- sub/new.txt
+++ /dev/null
@@ -1 +0,0 @@
-again
"""))
print (fp"{root}/sub/new.txt".exists()?)
show("git", patch.apply(root, """diff --git a/original.txt b/renamed.txt
similarity index 100%
rename from original.txt
rename to renamed.txt
"""))
print (fp"{root}/renamed.txt".exists()?)
show("binary", patch.apply(root, """diff --git a/x.bin b/x.bin
Binary files a/x.bin and b/x.bin differ
"""))
show("mode", patch.apply(root, """diff --git a/link b/link
new file mode 120000
--- /dev/null
+++ b/link
@@ -0,0 +1 @@
+target
""", strip_components: 1))
