proc main(name:Str="default",...names:List[Str]) { print ${name} ${names.join("+")} }
let begin=main
let names=["a","b"]
begin("fixed", @names)
