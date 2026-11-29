proc main(name: Str, ...xs: List[Str]) { print ${name} ${xs.len()} }
let xs: List[Union[Str, Int]] = ["ok", "yes"]
main(@xs)
