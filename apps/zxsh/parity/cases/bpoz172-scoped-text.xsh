p"scope-child".mkdir()?
p"scope-child/marker".write("scoped")?
cd (p"scope-child") {
  env ({BPOZ172_CHILD: "inner", BPOZ172_SHADOW: "scope"}) {
    let got = run.text BPOZ172_SHADOW=launch /bin/sh -c "echo \"\$BPOZ172_CHILD:\$BPOZ172_SHADOW:\$(cat marker 2>/dev/null)\""
    print ${got.trim()}
  }
}
