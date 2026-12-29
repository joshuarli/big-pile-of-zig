proc main(name:Str="default", other:Str="next") { print $name $other }
let begin=main
begin(@["x",@["y"]])
