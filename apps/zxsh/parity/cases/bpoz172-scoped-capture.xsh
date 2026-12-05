p"scope-child".mkdir()?
p"scope-child/marker".write("scoped")?
cd (p"scope-child") {
  env ({BPOZ172_CHILD: "inner"}) {
    let text = run.capture --text /bin/sh -c "printf '%s:' \"\$BPOZ172_CHILD\"; cat marker; printf diagnostic >&2"
    print ${text.status.ok} ${text.stdout} ${text.stderr}
    let binary = run.capture --bytes /bin/sh -c "printf '%s:' \"\$BPOZ172_CHILD\"; cat marker; printf diagnostic >&2"
    print ${binary.status.ok} ${binary.stdout.utf8()?} ${binary.stderr.utf8()?}
  }
}
