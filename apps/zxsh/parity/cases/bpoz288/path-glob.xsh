let root = fs.tempdir()?.host_path()?
proc show(label: Str, r: Result[List[Path]]) [io] {
  match r {
    Ok(found) => print f"{label}: {found.len()} {[f"{p}".replace(f"{root}", with: "ROOT") for p in found].join(",")}"
    Err(e) => print f"{label}: err {e.message.replace(f"{root}", with: "ROOT")}"
  }
}
fp"{root}/d/sub".mkdir(parents: true)
fp"{root}/xx01".write("a")
fp"{root}/xx00".write("b")
fp"{root}/.xxh".write("c")
fp"{root}/d/xx02".write("d")
fp"{root}/d/sub/xx03".write("e")
show("flat", fp"{root}".glob("xx*"))
show("hidden", fp"{root}".glob(".x*"))
show("nested", fp"{root}".glob("*/xx*"))
show("slash root", fp"{root}/".glob("xx0[01]"))
show("deep", fp"{root}".glob("**/xx*"))
show("rglob", fp"{root}".rglob("xx*"))
show("none", fp"{root}".glob("zz*"))
show("literal", fp"{root}".glob("d/xx02"))
show("missing root", fp"{root}/nope".glob("*"))
show("empty", fp"{root}".glob(""))
show("slashes", fp"{root}".glob("//"))
show("absolute", fp"{root}".glob("/xx*"))
print fp"{root}".glob("xx*")?.len()
assert fp"{root}".glob("keep-*")?.is_empty()
