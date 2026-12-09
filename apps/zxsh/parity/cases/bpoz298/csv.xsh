match csv.decode("name,age\nAda,37\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("name,age\nAda,37\n", headers: false) {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("name;age\nAda;37\n", delimiter: ";") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("name,name\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("name,age\nAda\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("name\n\"Ada\"tail\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("name\nAda\n", delimiter: "") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("name\nAda\n", delimiter: "é") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("name\nAda\n", delimiter: "\"") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("name\nAda\n", delimiter: ";;") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("", headers: false) {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a,b\n1,2") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a,b\n\n1,2\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\n\"x\ny\"\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\n\"x\"\"y\"\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\n\"unterminated\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a,b\n1,2,3\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\nx\"y\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a,b\r\n1,2\r\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\n\\N\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a,,b\n1,2,3\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("\n\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\n\n\nb\n", headers: false) {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a, b\n1, 2\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\n1\r2\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\tb\n1\t2\n", delimiter: "\t") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "one", b: "two"}, {a: "three", b: "four"}], columns: ["b", "a"]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "one", b: "two"}, {b: "four", a: "three"}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "one", b: "two"}, {a: "three"}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "one", b: "two"}, {a: "three", b: "four", c: "five"}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "one"}], columns: ["a", "b"]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "one", b: "two", c: "three"}], columns: ["a", "b"]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "one"}], columns: ["a", "a"]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{value: "=1+2"}], escape_formulas: true) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{value: "=1+2"}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{v: "a,b", w: "q\"x", x: "l\nm", y: "", z: " s "}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([["a", "b"], ["c", "d"]]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([["a", "b"], ["c"]]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([["a", "b"]], columns: ["a"]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: 1, b: 1.5, c: true, d: null}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: [1]}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: {b: "c"}}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: b"x"}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([1]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([], columns: ["a", "b"]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "x"}], delimiter: ";") {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "x;y"}], delimiter: ";") {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "x"}], delimiter: "\n") {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "+1", b: "-1", c: "@x", d: "\tx", e: "\rx", f: "x=1"}], escape_formulas: true) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode("s") {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode({a: "b"}) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: 1.0e300}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{"": "x"}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "x"}], headers: false) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: "é"}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match codec.decode("tsv", "a\tb\nx\\ty\t\\N\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match codec.decode("tsv", "a\tb\n\"q\"\tz\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match codec.decode("tsv", "a\n\\n\\r\\\\\\q\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match codec.decode("tsv", "a\tb\nx\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match codec.decode("tsv", "\u{feff}a\n1\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match codec.encode("tsv", [{a: "x\ty", b: null, c: "q\"z", d: "l\nm\r\\"}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match codec.encode("tsv", [{a: ""}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match codec.encode("tsv", [["", ""]]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match codec.encode("tsv", [[""]]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match codec.encode("tsv", [{a: "=1"}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([[""]]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([["", "x"]]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([{a: null}]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([["#x", "y"]]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.encode([["a b", "c"]]) {
  Ok(t) => print f"ok [{t}]"
  Err(e) => print f"err {e.message}"
}
match csv.decode("\u{feff}a\n1\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\n\"x\r\ny\"\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\n\"\"\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a,b\n,\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\n\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\r\n\r\n1\r\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a,b\n1,\"2\"\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\n\" x\"\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
match csv.decode("a\n \"x\"\n") {
  Ok(v) => print f"ok {json.encode(v)?}"
  Err(e) => print f"err {e.message}"
}
