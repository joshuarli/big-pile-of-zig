p"scope-child".mkdir()?
p"scope-child/marker".write("scoped")?
cd (p"scope-child") {
  env ({BPOZ172_CHILD: "inner"}) {
    let got = run.status /bin/sh -c "test \"\$BPOZ172_CHILD\" = inner && test -f marker"
    print ${got.ok}
  }
}
