#!/usr/bin/env xsh
# Compare the output contract against both an independent oracle and a candidate.
# The shell is only a descriptor setup shim: it execs the requested binary.
# The FIFO is a synchronization barrier, never the child's stdout. The pipe
# reader closes stdin before releasing the writer to exec, so EPIPE is certain.
const CLOSED = "exec \"$1\" \"$2\" 1>&-"
const WAIT_FOR_READER = "IFS= read -r ready < \"$3\" || exit 125; exec \"$1\" \"$2\""
const RELEASE_WRITER = "exec 0<&-; printf 'ready\\n' > \"$1\""

type Outcome = {code: Int, stdout: Bytes, stderr: Bytes}
type Case = {name: Str, source: Str, output: Str, expected: Outcome}

proc observe(binary: Path, operand: Str, output: Str, fifo: Path) -> Result[Outcome] {
  let target = binary.display()
  if output == "pipe" {
    let result = run.capture --bytes --timeout=30s /bin/sh -c $WAIT_FOR_READER sh $target $operand $fifo | run /bin/sh -c $RELEASE_WRITER sh $fifo
    let first = result.status.segments[0]
    let reader = result.status.segments[1]
    if reader.kind.require(Str)? != "exit" or reader.code.require(Int)? != 0 {
      fail "pipe reader failed"
    }
    let kind = first.kind.require(Str)?
    if kind != "exit" and kind != "signal" { fail "pipe writer failed to start" }
    let raw = first.code.require(Int)?
    let code = if kind == "signal" { 0 - raw } else { raw }
    return Ok(Outcome(code:, stdout: result.stdout, stderr: result.stderr))
  }
  let result = if output == "closed" {
    run.capture --bytes --timeout=30s /bin/sh -c $CLOSED sh $target $operand
  } else {
    run.capture --bytes --timeout=30s $target $operand
  }
  # subprocess.returncode is negative for a signal, not a shell status.
  let code = if result.status.signaled() { 0 - result.status.signal_number()? } else { result.status.exit_code()? }
  Ok(Outcome(code:, stdout: result.stdout, stderr: result.stderr))
}

pure byte_repr(data: Bytes) -> Str {
  var single = false
  var double = false
  for b in data {
    if b == 39 { single = true }
    if b == 34 { double = true }
  }
  let quote = if single and !double { "\"" } else { "'" }
  var text = "b" + quote
  for b in data {
    if b == 92 { text += "\\\\" } else if b == 9 { text += "\\t" } else if b == 10 { text += "\\n" } else if b == 13 { text += "\\r" } else if (b == 39 and quote == "'") or (b == 34 and quote == "\"") {
      text += "\\" + bytes.from_ints([b])?.decode_lossy()
    } else if b >= 32 and b < 127 {
      text += bytes.from_ints([b])?.decode_lossy()
    } else {
      text += "\\x" + bytes.from_ints([b])?.hex()
    }
  }
  text + quote
}

pure repr(value: Outcome) -> Str {
  f"({value.code}, {byte_repr(value.stdout)}, {byte_repr(value.stderr)})"
}

proc compare(name: Str, reference: Outcome, candidate: Outcome, expected: Outcome, show_expected: Bool = true) -> Bool {
  if reference != expected or candidate != reference {
    if show_expected {
      print f"{name}: expected {repr(expected)}, reference {repr(reference)}, candidate {repr(candidate)}"
    } else {
      print f"{name}: reference {repr(reference)}, candidate {repr(candidate)}"
    }
    return false
  }
  print f"{name}: matched"
  true
}

proc usage() {
  eprint "usage: zxsh-checked-output.xsh --reference REFERENCE --candidate CANDIDATE --echo-script ECHO_SCRIPT"
}

proc drive(reference: Path, candidate: Path, echo_script: Path) -> Result[Bool] {
  let root = (module.path() ?? p"scripts/zxsh-checked-output.xsh").parent().parent()
  let scratch = root / ".work/tmp"
  scratch.mkdir()
  let work = fs.tempdir_in(scratch)?
  defer { work.close() }
  let directory = work.host_path()?
  let fifo = directory / "reader-closed"
  fs.mknod(fifo, "fifo", 0o600)
  # Match Python's subprocess default, which restores SIGPIPE before exec.
  process.set_signal_action("PIPE", "default")
  let large = "a".repeat(100000)?
  let empty = b""
  let cases: List[Case] = [
    {name: "bytes", source: "io.write_stdout(\"A\")?\nio.write_stdout_bytes(b\"\\x00\\xff\")?\nio.flush_stdout()?\n", output: "capture", expected: Outcome(code: 0, stdout: b"A\x00\xff", stderr: empty)},
    {name: "ordering", source: "print \"first\"\nio.write_stdout(\"middle\")?\nprint \"last\"\nio.flush_stdout()?\n", output: "capture", expected: Outcome(code: 0, stdout: b"first\nmiddlelast\n", stderr: empty)},
    {name: "large", source: "io.write_stdout(\"" + large + "\")?\nio.flush_stdout()?\n", output: "capture", expected: Outcome(code: 0, stdout: bytes.from_text(large), stderr: empty)},
    {name: "empty", source: "match io.flush_stdout() {\n Err(_) => { exit 40 }\n Ok(_) => { exit 0 }\n}\n", output: "closed", expected: Outcome(code: 0, stdout: empty, stderr: empty)},
    {name: "write", source: "match io.write_stdout(\"" + large + "\") {\n Err(_) => { exit 40 }\n Ok(_) => { exit 0 }\n}\n", output: "closed", expected: Outcome(code: 0, stdout: empty, stderr: empty)},
    {name: "flush", source: "io.write_stdout(\"payload\")?\nmatch io.flush_stdout() {\n Err(failure) => { if failure.errno == 9 { exit 41 }; exit 40 }\n Ok(_) => { exit 0 }\n}\n", output: "closed", expected: Outcome(code: 41, stdout: empty, stderr: empty)},
    {name: "pipe", source: "io.write_stdout(\"payload\")?\nmatch io.flush_stdout() {\n Err(failure) => { if failure.errno == 32 { exit 42 }; exit 40 }\n Ok(_) => { exit 0 }\n}\n", output: "pipe", expected: Outcome(code: 42, stdout: empty, stderr: empty)},
    {name: "print", source: "print \"payload\"\n", output: "closed", expected: Outcome(code: 0, stdout: empty, stderr: empty)},
  ]
  var passed = true
  for case in cases {
    let script = directory / (case.name + ".xsh")
    script.write(case.source)
    let first = observe(reference, script.display(), case.output, fifo)?
    let second = observe(candidate, script.display(), case.output, fifo)?
    if !compare(case.name, first, second, case.expected)? { passed = false }
  }
  for case in [
    {output: "closed", expected: Outcome(code: 1, stdout: empty, stderr: b"echo: write error: Bad file descriptor\n")},
    {output: "pipe", expected: Outcome(code: 141, stdout: empty, stderr: empty)},
  ] {
    let first = observe(reference, echo_script.display(), case.output, fifo)?
    let second = observe(candidate, echo_script.display(), case.output, fifo)?
    if !compare("echo-" + case.output, first, second, case.expected)? { passed = false }
  }
  let expected = Outcome(code: 1, stdout: empty, stderr: b"xsh: failed to write stdout: Broken pipe (os error 32)\n")
  for flag in ["--help", "-h", "--version", "-V"] {
    let first = observe(reference, flag, "pipe", fifo)?
    let second = observe(candidate, flag, "pipe", fifo)?
    if !compare(flag + " broken pipe", first, second, expected, show_expected: false)? { passed = false }
  }
  Ok(passed)
}

var reference: Str? = null
var candidate: Str? = null
var echo_script: Str? = null
var i = 0
while i < args.len() {
  let arg = args[i]
  if arg == "--help" or arg == "-h" {
    print "usage: zxsh-checked-output.xsh --reference REFERENCE --candidate CANDIDATE --echo-script ECHO_SCRIPT"
    exit 0
  }
  let parts = arg.split("=", maxsplit: 1)
  let key = parts[0]
  if key not in ["--reference", "--candidate", "--echo-script"] { usage(); exit 2 }
  var value = ""
  if parts.len() == 2 { value = parts[1] } else {
    i += 1
    if i >= args.len() or args[i].starts_with("--") { usage(); exit 2 }
    value = args[i]
  }
  if key == "--reference" { reference = value } else if key == "--candidate" { candidate = value } else { echo_script = value }
  i += 1
}
if reference == null or candidate == null or echo_script == null { usage(); exit 2 }
let ref_absolute = path.absolute(fp"{reference}")?
let candidate_absolute = path.absolute(fp"{candidate}")?
let echo_absolute = path.absolute(fp"{echo_script}")?
let ref_path = ref_absolute.resolve() ?? ref_absolute
let candidate_path = candidate_absolute.resolve() ?? candidate_absolute
let echo_path = echo_absolute.resolve() ?? echo_absolute
match drive(ref_path, candidate_path, echo_path) {
  Ok(passed) => { exit 1 unless passed }
  Err(error) => { eprint f"checked-output: {error.message}"; exit 1 }
}
