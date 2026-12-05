p"scope-child".mkdir()?
p"scope-child/input".write("scoped")?
cd (p"scope-child") {
  env ({BPOZ172_CHILD: "inner"}) {
    run /bin/sh -c "printf '%s:' \"\$BPOZ172_CHILD\"; cat; printf diagnostic >&2" < input > output 2> errors
    let text = run.text /bin/cat < input
    print ${text}
    let binary = run.bytes /bin/cat < input
    print ${binary.utf8()?}
    let status = run.status /bin/cat < input >> output
    print ${status.ok}
    let cap = run.capture --text /bin/cat < input
    print ${cap.stdout}
  }
}
print ${p"scope-child/output".read_text()?} ${p"scope-child/errors".read_text()?}
