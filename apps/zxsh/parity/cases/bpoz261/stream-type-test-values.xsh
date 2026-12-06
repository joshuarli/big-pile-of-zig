proc kinds(value: Any) -> List[Str] {
  [f"{value is Stream[Int]}", f"{value is Stream[Str]}", f"{value is Stream[List[Int]]}", f"{value is Stream[Any]}"]
}
let number: Any = 1
let items: Any = [1, 2]
let record: Any = {name: "x"}
print (kinds(number).join(" "))
print (kinds(items).join(" "))
print (kinds(record).join(" "))
print (number is Stream[Int])
