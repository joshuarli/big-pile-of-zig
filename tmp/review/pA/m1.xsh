pure make() -> Map[Int] {
  let x = 1
  {answer: x}
}
let m: Map[Int]? = {a: 1}
print ${make().get("answer")?}
