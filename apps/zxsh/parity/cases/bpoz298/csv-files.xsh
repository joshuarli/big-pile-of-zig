let root = fs.tempdir()?.host_path()?
let rs = f"{root}"
let f = fp"{root}/a.csv"
csv.write(f, [{a: "1"}])?
match csv.write(f, [{a: "2"}]) {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message.replace(rs, with: "ROOT")}"
}
match csv.write(f, [{a: 2.5}], overwrite: true, delimiter: "\n") {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message}"
}
match csv.read(fp"{root}/missing.csv") {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message.replace(rs, with: "ROOT")}"
}
fp"{root}/bad.csv".write(b"a\n\xff\n")
match csv.read(fp"{root}/bad.csv") {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message.replace(rs, with: "ROOT")}"
}
match csv.decode("a,b\n1,2\n", headers: true, delimiter: ",") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match codec.decode("tsv", "a\tb\n1\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
test.error_kind(csv.write(f, [{a: "2"}]), "fs-write")
test.error_kind(codec.encode("tsv", [[""]]), "CodecError.UnsupportedValue")
test.error_kind(csv.encode([{a: "x"}], delimiter: "\n"), "CodecError.Options")
test.error_kind(csv.encode([{a: "x"}, {a: "y", b: "z"}]), "CodecError.UnsupportedValue")
print "done"
