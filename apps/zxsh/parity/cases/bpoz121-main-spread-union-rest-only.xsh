proc main(...xs: List[Str]) { print ${xs.len()} }
let xs: List[Union[Str, Int]] = ["ok"]
main(@xs)
