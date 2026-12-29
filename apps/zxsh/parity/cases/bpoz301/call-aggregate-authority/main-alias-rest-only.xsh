proc main(...names:List[Str]) { print ${names.join("+")} }
let begin=main
let names=["a","b"]
begin(@names)
