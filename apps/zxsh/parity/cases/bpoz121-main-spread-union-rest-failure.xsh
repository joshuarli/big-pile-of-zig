proc main(name: Str, ...xs: List[Str]) { print ${name} }
let xs: List[Union[Str, Int]] = ["ok", 1]
main(@xs)
