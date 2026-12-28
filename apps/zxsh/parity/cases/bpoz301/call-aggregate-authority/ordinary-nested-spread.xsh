proc other(name:Str="default",more:Str="next") {print $name $more}
let start=other
start(@["x",@["y"]])
