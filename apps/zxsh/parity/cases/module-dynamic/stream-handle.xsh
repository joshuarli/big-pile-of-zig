type Counter = module { export pure add(value: Int) -> Int }
stream rows() [] -> Stream[Int] {
  yield 1
  yield 2
}
p"helper.xsh".write("##! A module.\nlet offset = 10\n## Add.\nexport pure add(value: Int) -> Int { offset + value }\n")
let m = module.load(p"helper.xsh")?.require(Counter)?
for item in rows() { print ${m.add(item)} }
