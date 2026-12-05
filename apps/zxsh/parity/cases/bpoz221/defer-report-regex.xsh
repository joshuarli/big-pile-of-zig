pure without_paths(report: Str) -> Str {
  rx"/[^ \n]*/script\.xsh-[0-9]+".replace(report, with: "script")
}
print ${without_paths("err: cleanup failed\n  /tmp/café/script.xsh-1:5:3\n  /tmp/test/script.xsh-2:8:2")}
