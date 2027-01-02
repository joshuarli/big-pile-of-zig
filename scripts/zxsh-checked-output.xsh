#!/usr/bin/env xsh
# Compare the output contract against both an independent oracle and a candidate.
# Shell shims only arrange descriptors before exec. Two FIFOs let the pipe
# reader close before the writer execs, without leaving an unowned pipeline.
const WRITER = "exec 2>\"$5\"; case \"$3\" in capture) exec \"$1\" \"$2\" >\"$4\" ;; closed) exec \"$1\" \"$2\" 1>&- ;; pipe) exec 3>\"$4\"; IFS= read -r ready < \"$6\" || exit 125; exec \"$1\" \"$2\" 1>&3 ;; *) exit 125 ;; esac"
const PIPE_READER = "exec 3<\"$1\"; exec 3<&-; printf 'ready\\n' > \"$2\""
const CAPTURE_READER = "exec cat < \"$1\" > \"$2\""

enum OutputMode: Str { Capture = "capture", Closed = "closed", Pipe = "pipe" }
type Outcome = {code: Int, stdout: Bytes, stderr: Bytes}
type EchoCase = {output: OutputMode, expected: Outcome}
type Case = {name: Str, source: Str, output: OutputMode, expected: Outcome}

proc interrupted(signal: Str, work: FsRoot) {
  work.close()
  eprint "checked-output: interrupted; comparison incomplete"
  io.flush_stderr()
  process.set_signal_action(signal, "default")
  process.kill(process.current_pid()?, signal:)
  fail "signal did not terminate process"
}
proc check_interrupt(work: FsRoot) {
  let signals = unix.take_signals()?
  if !signals.is_empty() { interrupted(signals[0], work) }
  Ok(())
}
# Each reader and writer is owned independently. The oracle still sees pipe
# descriptors for captured output, while the readers drain into private files.
proc wait_owned(child: ProcessHandle, writer: ProcessHandle, output_reader: ProcessHandle, error_reader: ProcessHandle, work: FsRoot) -> Result[Status] {
  var ticks = 0
  loop {
    let signals = unix.take_signals()?
    if !signals.is_empty() {
      writer.cancel(signal: "KILL")?
      output_reader.cancel(signal: "KILL")?
      error_reader.cancel(signal: "KILL")?
      interrupted(signals[0], work)
    }
    if let done = process.wait_timeout([child], 50ms)? { return Ok(done.status) }
    ticks += 1
    if ticks >= 600 { fail "observation timed out" }
  }
}
proc observe(binary: Path, operand: Str, output: OutputMode, fifo: Path, work: FsRoot) -> Result[Outcome] {
  check_interrupt(work)
  if !(binary.exists()?) { fail f"cannot launch {binary}: executable does not exist" }
  if !(binary.executable()?) { fail f"cannot launch {binary}: not an executable file" }
  let dir = work.host_path()?
  let stdout = dir / "observed-stdout"
  let stderr = dir / "observed-stderr"
  let data = dir / "output-pipe"
  let errors = dir / "error-pipe"
  let mode = match output { Capture => "capture", Closed => "closed", Pipe => "pipe" }
  let reader_plan = match output {
    Capture => process.command_argv("/bin/sh", ["sh", "-c", CAPTURE_READER, "sh", data.display(), stdout.display()])
    Closed => process.command_argv("/bin/sh", ["sh", "-c", "exit 0"])
    Pipe => process.command_argv("/bin/sh", ["sh", "-c", PIPE_READER, "sh", data.display(), fifo.display()])
  }
  let error_reader = spawn process.command_argv("/bin/sh", ["sh", "-c", CAPTURE_READER, "sh", errors.display(), stderr.display()])?
  defer { error_reader.cancel(signal: "KILL") }
  let output_reader = spawn reader_plan?
  defer { output_reader.cancel(signal: "KILL") }
  let writer = spawn process.command_argv("/bin/sh", ["sh", "-c", WRITER, "sh", binary.display(), operand, mode, data.display(), errors.display(), fifo.display()])?
  defer { writer.cancel(signal: "KILL") }
  let status = wait_owned(writer, writer, output_reader, error_reader, work)?
  let out_status = wait_owned(output_reader, writer, output_reader, error_reader, work)?
  let err_status = wait_owned(error_reader, writer, output_reader, error_reader, work)?
  if !out_status.exited_with(0) or !err_status.exited_with(0) { fail "output reader failed" }
  let code = if status.signaled() { 0 - status.signal_number()? } else { status.exit_code()? }
  let captured = if output == .Capture { stdout.read_bytes()? } else { b"" }
  Ok(Outcome(code:, stdout: captured, stderr: stderr.read_bytes()?))
}

proc emit(text: Str) -> Result[Unit] {
  io.write_stdout(text)?
  io.flush_stdout()?
  Ok(())
}
proc output(text: Str) {
  emit(text) ?? { |failure| eprint "checked-output: failed to write stdout"; exit 120 }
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
      output(f"{name}: expected {repr(expected)}, reference {repr(reference)}, candidate {repr(candidate)}\n")
    } else {
      output(f"{name}: reference {repr(reference)}, candidate {repr(candidate)}\n")
    }
    return false
  }
  output(f"{name}: matched\n")
  true
}

pure usage() -> Str {
  "usage: zxsh-checked-output.xsh [-h] --reference REFERENCE --candidate CANDIDATE --echo-script ECHO_SCRIPT"
}
proc usage_error(message: Str) {
  eprint (usage())
  eprint f"zxsh-checked-output.xsh: error: {message}"
  exit 2
}
proc help() -> Str {
  usage() + "\n\nCompare checked output behavior against an independent reference.\n\noptions:\n  -h, --help            show this help message and exit\n  --reference REFERENCE  reference XSH executable\n  --candidate CANDIDATE  candidate XSH executable\n  --echo-script ECHO_SCRIPT\n                        unchanged core/echo.xsh in the pinned XSH checkout\n"
}

proc drive(reference: Path, candidate: Path, echo_script: Path) -> Result[Bool] {
  let root = (module.path() ?? p"scripts/zxsh-checked-output.xsh").parent().parent()
  let scratch = root / ".work/tmp"
  scratch.mkdir()?
  let work = fs.tempdir_in(scratch)?
  defer { work.close() }
  let directory = work.host_path()?
  let fifo = directory / "reader-closed"
  fs.mknod(fifo, "fifo", 0o600)?
  fs.mknod(directory / "output-pipe", "fifo", 0o600)?
  fs.mknod(directory / "error-pipe", "fifo", 0o600)?
  # Match Python's subprocess default, which restores SIGPIPE before exec.
  process.set_signal_action("PIPE", "default")
  let large = "a".repeat(100000)?
  let empty = b""
  let cases: List[Case] = [
    {name: "bytes", source: "io.write_stdout(\"A\")?\nio.write_stdout_bytes(b\"\\x00\\xff\")?\nio.flush_stdout()?\n", output: .Capture, expected: Outcome(code: 0, stdout: b"A\x00\xff", stderr: empty)},
    {name: "ordering", source: "print \"first\"\nio.write_stdout(\"middle\")?\nprint \"last\"\nio.flush_stdout()?\n", output: .Capture, expected: Outcome(code: 0, stdout: b"first\nmiddlelast\n", stderr: empty)},
    {name: "large", source: "io.write_stdout(\"" + large + "\")?\nio.flush_stdout()?\n", output: .Capture, expected: Outcome(code: 0, stdout: bytes.from_text(large), stderr: empty)},
    {name: "empty", source: "match io.flush_stdout() {\n Err(_) => { exit 40 }\n Ok(_) => { exit 0 }\n}\n", output: .Closed, expected: Outcome(code: 0, stdout: empty, stderr: empty)},
    {name: "write", source: "match io.write_stdout(\"" + large + "\") {\n Err(_) => { exit 40 }\n Ok(_) => { exit 0 }\n}\n", output: .Closed, expected: Outcome(code: 0, stdout: empty, stderr: empty)},
    {name: "flush", source: "io.write_stdout(\"payload\")?\nmatch io.flush_stdout() {\n Err(failure) => { if failure.errno == 9 { exit 41 }; exit 40 }\n Ok(_) => { exit 0 }\n}\n", output: .Closed, expected: Outcome(code: 41, stdout: empty, stderr: empty)},
    {name: "pipe", source: "io.write_stdout(\"payload\")?\nmatch io.flush_stdout() {\n Err(failure) => { if failure.errno == 32 { exit 42 }; exit 40 }\n Ok(_) => { exit 0 }\n}\n", output: .Pipe, expected: Outcome(code: 42, stdout: empty, stderr: empty)},
    {name: "print", source: "print \"payload\"\n", output: .Closed, expected: Outcome(code: 0, stdout: empty, stderr: empty)},
  ]
  var passed = true
  for case in cases {
    let script = directory / (case.name + ".xsh")
    script.write(case.source)?
    let first = observe(reference, script.display(), case.output, fifo, work)?
    let second = observe(candidate, script.display(), case.output, fifo, work)?
    if !compare(case.name, first, second, case.expected)? { passed = false }
  }
  let echo_cases: List[EchoCase] = [
    {output: .Closed, expected: Outcome(code: 1, stdout: empty, stderr: b"echo: write error: Bad file descriptor\n")},
    {output: .Pipe, expected: Outcome(code: 141, stdout: empty, stderr: empty)},
  ]
  for case in echo_cases {
    let first = observe(reference, echo_script.display(), case.output, fifo, work)?
    let second = observe(candidate, echo_script.display(), case.output, fifo, work)?
    if !compare("echo-" + (if case.output == .Closed { "closed" } else { "pipe" }), first, second, case.expected)? { passed = false }
  }
  let expected = Outcome(code: 1, stdout: empty, stderr: b"xsh: failed to write stdout: Broken pipe (os error 32)\n")
  for flag in ["--help", "-h", "--version", "-V"] {
    let first = observe(reference, flag, .Pipe, fifo, work)?
    let second = observe(candidate, flag, .Pipe, fifo, work)?
    if !compare(flag + " broken pipe", first, second, expected, show_expected: false)? { passed = false }
  }
  check_interrupt(work)
  Ok(passed)
}

var reference: Str? = null
var candidate: Str? = null
var echo_script: Str? = null
var i = 0
while i < args.len() {
  let arg = args[i]
  if arg == "--help" or arg == "-h" {
    output(help())
    exit 0
  }
  let parts = arg.split("=", maxsplit: 1)
  let key = parts[0]
  if key not in ["--reference", "--candidate", "--echo-script"] { usage_error("unrecognized arguments: " + arg) }
  var value = ""
  if parts.len() == 2 { value = parts[1] } else {
    i += 1
    if i >= args.len() or args[i].starts_with("-") { usage_error(f"argument {key}: expected one argument") }
    value = args[i]
  }
  if key == "--reference" { reference = value } else if key == "--candidate" { candidate = value } else { echo_script = value }
  i += 1
}
let missing: List[Str] = collect {
  if reference == null { yield "--reference" }
  if candidate == null { yield "--candidate" }
  if echo_script == null { yield "--echo-script" }
}
if !missing.is_empty() { usage_error("the following arguments are required: " + missing.join(separator: ", ")) }
let ref_absolute = path.absolute(fp"{reference ?? ""}")?
let candidate_absolute = path.absolute(fp"{candidate ?? ""}")?
let echo_absolute = path.absolute(fp"{echo_script ?? ""}")?
let ref_path = ref_absolute.resolve() ?? ref_absolute
let candidate_path = candidate_absolute.resolve() ?? candidate_absolute
let echo_path = echo_absolute.resolve() ?? echo_absolute
unix.signal_setup(["INT", "TERM"])
match drive(ref_path, candidate_path, echo_path) {
  Ok(passed) => { exit 1 unless passed }
  Err(error) => { eprint f"checked-output: {error.message}"; exit 1 }
}
