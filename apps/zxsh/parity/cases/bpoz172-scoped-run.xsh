p"scope-child".mkdir()?
p"scope-child/marker".write("scoped")?
cd (p"scope-child") {
  env ({BPOZ172_CHILD: "inner"}) {
    run /bin/sh -c "echo \"\$BPOZ172_CHILD:\$(cat marker 2>/dev/null)\""
  }
}
run /bin/sh -c "echo \"\${BPOZ172_CHILD-unset}\"; test ! -e marker"
