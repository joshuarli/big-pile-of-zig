p"scope-child".mkdir()?
p"scope-child/marker".write("scoped")?
cd (p"scope-child") {
  env ({BPOZ172_CHILD: "inner"}) {
    let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "echo \"$BPOZ172_CHILD:$(cat marker 2>/dev/null)\""])
    print ${process.run(plan)?.exit_code()?}
  }
}
run /bin/sh -c "echo \"\${BPOZ172_CHILD-unset}\"; test ! -e marker"
