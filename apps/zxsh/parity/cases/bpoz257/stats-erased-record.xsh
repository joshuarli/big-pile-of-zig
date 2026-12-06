pure isrec(v: Any) -> Bool { v is Record }
pure ismap(v: Any) -> Bool { v is Map[Any] }
pure mk() -> Any {
  let empty: Map[Int] = {}
  {blanks: 1, blobs: empty, code: 2, comments: 3}
}
pure t1() -> Bool {
  let empty: Map[Int] = {}
  let s: Any = {blanks: 1, blobs: empty, code: 2, comments: 3}
  isrec(s)
}
pure t2() -> Bool { isrec(mk()) }
pure t3() -> Bool {
  let empty: Map[Int] = {}
  let s: Any = {blanks: 1, blobs: empty, code: 2, comments: 3}
  ismap(s)
}
pure t4() -> Bool {
  let empty: Map[Int] = {}
  let s: Any = {blanks: 1, blobs: empty, code: 2, comments: 3}
  s.require(Record) is Ok(_)
}
pure t5() -> Bool {
  let empty: Map[Int] = {}
  let s = {blanks: 1, blobs: empty, code: 2, comments: 3}
  let a: Any = s
  a is Record
}
pure t6() -> Bool {
  let s: Any = {blanks: 1, blobs: {}, code: 2, comments: 3}
  s is Record
}
pure t7() -> Bool {
  let n: Map[Int] = {x: 1}
  let s: Any = {comments: 3, blobs: n, code: 2, blanks: 1}
  s is Record
}
pure t8() -> Bool {
  let n: Map[Str] = {x: "1"}
  let s: Any = {comments: 3, blobs: n, code: 2, blanks: 1}
  s is Record
}
print (t1())
print (t2())
print (t3())
print (t4())
print (t5())
print (t6())
print (t7())
print (t8())
pure isrec_top(v: Any) -> Bool { v is Record }
pure made() -> Any {
  let empty: Map[Int] = {}
  {blanks: 1, blobs: empty, code: 2, comments: 3}
}
let empty: Map[Int] = {}
let top: Any = {blanks: 1, blobs: empty, code: 2, comments: 3}
print (top is Record)
print (isrec_top(top))
let returned = made()
print (returned is Record)
print (isrec_top(returned))
