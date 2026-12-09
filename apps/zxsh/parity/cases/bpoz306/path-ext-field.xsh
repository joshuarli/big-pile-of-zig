const sources = [p"main.c", p"util.c", p"README", p"dir/a.tar.gz", p".bashrc"]
let objects = [fp"{src}.o" for src in sources if src.ext == "c"]
print f"{objects.len()}"
for src in sources {
  print f"[{src.ext}]"
}
