type Probe = module { export pure value(arg: Int) -> Int; export let constant: Int }
p"helper.xsh".write("##! A module.\n## Return the argument.\nexport pure value(arg: Int) -> Int { arg }\n## A constant.\nexport let constant: Int = 7\n")

proc argument() -> Int {
  print "argument evaluated"
  return 23
}

proc main(...words: List[Bytes]) {
  let loaded = module.load(p"helper.xsh")?.require(Probe)?
  print ${loaded.constant}
  if words.len() > 1 { return }
  print ${loaded.value(argument())}
}
