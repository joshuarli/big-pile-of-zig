proc main(name:Str="default",...names:List[Str]) { print ${name} ${names.join("+")} }
let names=["a","b"]
main(@names)
