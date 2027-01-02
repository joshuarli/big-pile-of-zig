#!/usr/bin/env xsh
##! Fast negative controls for the private native inventory preview.
##! Run with pinned Rust XSH; SCRATCH is a writable directory outside /tmp.

type Observation = {code: Int, output: Str, errors: Str}

proc invoke(driver: Path, command: List[Str]) -> Result[Observation] {
  let runtime = applet.current_exe()?
  let argv = [runtime.display(), driver.display(), @command]
  let result = process.capture(process.command_argv(runtime, argv, timeout: 10s))?
  {code: result.status.shell_code()?, output: result.stdout as Str, errors: result.stderr as Str}
}

proc rejected(driver: Path, command: List[Str], out: Path, message: Str) {
  let got = invoke(driver, command)?
  assert got.code != 0 and got.output == "" and message in got.errors, got.output + got.errors
  assert ! out.exists()?, f"unexpected output at {out}"
}

proc controls() {
  fail "usage: test-zxsh-native-inventory-preview.xsh SCRATCH" unless args.len() == 1
  let driver = process.script_path()?.resolve()?.parent() / "zxsh-reference.xsh"
  let temporary = fs.tempdir_in(fp"{args[0]}")?
  defer { temporary.close() }
  let root = temporary.host_path()?
  let repo = root / "not-a-reference"
  repo.mkdir()
  let events = root / "events.jsonl"
  events.write("")
  let description = root / "provenance.json"
  let out = root / "preview"
  let revision = "b29303014216eda9e3ec3625f37d1b89d9003c34"
  let command = ["inventory-preview", repo.display(), out.display(), revision, events.display(), description.display()]
  let valid = json.encode({
    revision: revision,
    build: {command: "fixture"},
    toolchain: {rustc: "fixture"},
    environment: {native_run: {tmpdir: "/srv/zxsh-reference/scratch"}},
  })?
  description.write(valid.replace(revision, with: "0000000000000000000000000000000000000000"))
  rejected(driver, command, out, "provenance names another revision")
  description.write(valid.replace(r"""{"command":"fixture"}""", with: "{}"))
  rejected(driver, command, out, "missing provenance fields")
  description.write(valid.replace("/srv/zxsh-reference/scratch", with: "relative"))
  rejected(driver, command, out, "absolute environment.native_run.tmpdir")
  description.write(valid.replace("/srv/zxsh-reference/scratch", with: "/tmp/test"))
  rejected(driver, command, out, "scratch must be outside /tmp")
  description.write(valid.replace("/srv/zxsh-reference/scratch", with: "/tmp/../tmp/test"))
  rejected(driver, command, out, "scratch must be outside /tmp")
  let alias = root / "alias"
  alias.symlink(to: p"/tmp")
  description.write(valid.replace("/srv/zxsh-reference/scratch", with: f"{alias}/fixture"))
  rejected(driver, command, out, "scratch must be outside /tmp")
  description.write("not JSON")
  let malformed = invoke(driver, command)?
  assert malformed.code != 0 and malformed.output == "" and malformed.errors != "" and ! out.exists()?
  description.write(valid)
  let no_product = invoke(driver, command)?
  assert no_product.code != 0 and no_product.output == "" and no_product.errors != "" and ! out.exists()?
  out.mkdir()
  (out / "sentinel").write("untouched\n")
  let existing = invoke(driver, command)?
  assert existing.code != 0 and existing.output == "" and "refusing existing output" in existing.errors
  assert (out / "sentinel").read_text()? == "untouched\n"
  assert ! (out / "tests.tsv").exists()? and ! (out / "reference.json").exists()?
  print "zxsh native inventory preview: nine provenance, product and destination rejection controls passed"
}

controls()
