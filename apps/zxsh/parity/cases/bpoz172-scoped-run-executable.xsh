p"scope-child".mkdir()?
p"local-tool".write("not executable")?
p"scope-child/local-tool".write("#!/bin/sh\nprintf '%s' \"$BPOZ172_CHILD\"")?
run /bin/chmod +x scope-child/local-tool
cd (p"scope-child") {
  env ({BPOZ172_CHILD: "inner", PATH: [p"."]}) {
    let direct = run.text ./local-tool
    let searched = run.text local-tool
    print ${direct} ${searched}
  }
}
