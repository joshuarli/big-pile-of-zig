#!/usr/bin/env xsh
##! The real shared adoption guard, using disposable target/staging files.
##! With no args, run a tiny fixture. Four file args supply the archived
##! committed TSV/receipt and independently generated preview TSV/receipt.
use zxsh_reference_adoption as adoption

type Fixture = {tests: Str, previous: Str, next: Str, revision: Str}
type Pair = {target: Path, staged: Path}
type FileState = {bytes: Bytes, ino: Int, mode: Int, mtime: Int}
type Mutation = {name: Str, tests: Str, receipt: Str, message: Str}

proc fixture() -> Result[Fixture] {
  if args.is_empty() {
    let revision = "b29303014216eda9e3ec3625f37d1b89d9003c34"
    let tests = "id\toutcome\na::first\tpassed\nb::second\tskipped: fixture\n"
    let common = {
      platform: "linux-x86-64-musl",
      revision: revision,
      tests_sha256: hash.sha256(bytes.from_text(tests)).hex(),
      xsh_sha256: hash.sha256(b"fixture-xsh").hex(),
      xsht_sha256: hash.sha256(b"fixture-xsht").hex(),
      xsh_test_helper_sha256: hash.sha256(b"fixture-helper").hex(),
      events_sha256: hash.sha256(b"original-events").hex(),
    }
    let previous = json.encode(common, pretty: true)? + "\n"
    let next = previous.replace(hash.sha256(b"original-events").hex(), with: hash.sha256(b"independent-events").hex())
    return {tests: tests, previous: previous, next: next, revision: revision}
  }
  fail "expected OLD_TESTS OLD_RECEIPT PREVIEW_TESTS PREVIEW_RECEIPT" unless args.len() == 4
  let tests = fp"{args[0]}".read_text()?
  let previous = fp"{args[1]}".read_text()?
  let next = fp"{args[3]}".read_text()?
  assert tests == fp"{args[2]}".read_text()?, "archive selection is not the expected byte-identical preview"
  let row = json.decode(previous)?.require(adoption.ReferenceIdentity)?
  {tests: tests, previous: previous, next: next, revision: row.revision}
}

proc create(root: Path, label: Str, input: Fixture) -> Result[Pair] {
  let target = root / label / "target"
  let staged = root / label / "staged"
  target.mkdir()
  staged.mkdir()
  (target / "tests.tsv").write(input.tests, mode: 0o644)
  (target / "reference.json").write(input.previous, mode: 0o640)
  (staged / "tests.tsv").write(input.tests)
  (staged / "reference.json").write(input.next)
  {target: target, staged: staged}
}

proc state(path: Path) -> Result[FileState] {
  let st = fs.stat(path)?
  {bytes: path.read_bytes()?, ino: st.ino, mode: st.mode, mtime: st.mtime_ns}
}

proc verify_rejected(pair: Pair, before: adoption.Snapshot, message: Str) {
  let tests = state(pair.target / "tests.tsv")?
  let reference = state(pair.target / "reference.json")?
  let entries = fs.walk(pair.target, gitignore: false, hidden: true) |> count()
  match adoption.adopt(pair.target, pair.staged, before) {
    Ok(_) => fail "invalid preview was adopted",
    Err(problem) => assert message == "" or message in problem.message, problem.message,
  }
  assert state(pair.target / "tests.tsv")? == tests, "rejected preview rewrote tests.tsv"
  assert state(pair.target / "reference.json")? == reference, "rejected preview rewrote reference.json"
  assert (fs.walk(pair.target, gitignore: false, hidden: true) |> count()) == entries, "rejected preview left a temporary file"
}

proc controls() {
  let input = fixture()?
  assert input.previous != input.next, "paired input must have a distinct preview receipt"
  let temp = fs.tempdir()?
  defer { temp.close() }
  let root = temp.host_path()?

  let good = create(root, "matching", input)?
  let before = adoption.snapshot(good.target, input.revision)?
  let old_tests = state(good.target / "tests.tsv")?
  let old_ref = state(good.target / "reference.json")?
  let staged_ref = state(good.staged / "reference.json")?
  let staged_tests = state(good.staged / "tests.tsv")?
  let good_entries = fs.walk(good.target, gitignore: false, hidden: true) |> count()
  let result = adoption.adopt(good.target, good.staged, before)?
  assert result == input.next and (good.target / "reference.json").read_text()? == input.next
  assert state(good.target / "tests.tsv")? == old_tests, "matching TSV was rewritten"
  let accepted = state(good.target / "reference.json")?
  assert accepted.mode == old_ref.mode and accepted.ino != old_ref.ino, "expected atomic replacement preserving mode"
  assert state(good.staged / "reference.json")? == staged_ref and state(good.staged / "tests.tsv")? == staged_tests
  assert (fs.walk(good.target, gitignore: false, hidden: true) |> count()) == good_entries, "successful adoption left a temporary file"

  const zero = "0000000000000000000000000000000000000000000000000000000000000000"
  let identity = before.identity
  let variants: List[Mutation] = [
    {name: "different-tests", tests: input.tests + "z::new\tpassed\n", receipt: input.next, message: "other outcomes"},
    {name: "different-xsh", tests: input.tests, receipt: input.next.replace(identity.xsh_sha256, with: zero), message: "other binaries (xsh_sha256)"},
    {name: "different-xsht", tests: input.tests, receipt: input.next.replace(identity.xsht_sha256, with: zero), message: "other binaries (xsht_sha256)"},
    {name: "different-helper", tests: input.tests, receipt: input.next.replace(identity.xsh_test_helper_sha256, with: zero), message: "other binaries (xsh_test_helper_sha256)"},
    {name: "invalid-json", tests: input.tests, receipt: "{not JSON", message: ""},
    {name: "missing-field", tests: input.tests, receipt: input.next.replace("\"xsh_sha256\"", with: "\"missing_sha256\""), message: ""},
    {name: "false-tests-digest", tests: input.tests, receipt: input.next.replace(identity.tests_sha256, with: zero), message: "does not match its tests.tsv"},
    {name: "wrong-platform", tests: input.tests, receipt: input.next.replace("linux-x86-64-musl", with: "unknown"), message: "another scope"},
    {name: "wrong-revision", tests: input.tests, receipt: input.next.replace(identity.revision, with: "1111111111111111111111111111111111111111"), message: "another scope"},
  ]
  for variant in variants {
    let pair = create(root, variant.name, input)?
    let captured = adoption.snapshot(pair.target, input.revision)?
    (pair.staged / "tests.tsv").write(variant.tests)
    (pair.staged / "reference.json").write(variant.receipt)
    verify_rejected(pair, captured, variant.message)
  }

  let stale_ref = create(root, "stale-ref", input)?
  let old = adoption.snapshot(stale_ref.target, input.revision)?
  (stale_ref.target / "reference.json").write(input.next)
  verify_rejected(stale_ref, old, "changed during reference generation")

  let stale_tests = create(root, "stale-tests", input)?
  let old_tests_snapshot = adoption.snapshot(stale_tests.target, input.revision)?
  (stale_tests.target / "tests.tsv").write(input.tests + "z::other\tpassed\n")
  verify_rejected(stale_tests, old_tests_snapshot, "changed during reference generation")

  let missing = create(root, "missing-preview", input)?
  let missing_snapshot = adoption.snapshot(missing.target, input.revision)?
  (missing.staged / "reference.json").remove()
  verify_rejected(missing, missing_snapshot, "")

  let linked = create(root, "linked-preview", input)?
  let linked_snapshot = adoption.snapshot(linked.target, input.revision)?
  (linked.staged / "reference.json").remove()
  (linked.staged / "reference.json").symlink(to: linked.target / "reference.json")
  verify_rejected(linked, linked_snapshot, "not regular files")

  let broken = create(root, "broken-prior", input)?
  (broken.target / "reference.json").write("bad prior receipt")
  let broken_tests = state(broken.target / "tests.tsv")?
  let broken_ref = state(broken.target / "reference.json")?
  let broken_entries = fs.walk(broken.target, gitignore: false, hidden: true) |> count()
  assert !(adoption.snapshot(broken.target, input.revision) is Ok(_))
  assert state(broken.target / "tests.tsv")? == broken_tests and state(broken.target / "reference.json")? == broken_ref
  assert (fs.walk(broken.target, gitignore: false, hidden: true) |> count()) == broken_entries

  # A real publication error: read-only parent stops atomic temp creation.
  # Scoped to this disposable owned directory, with mode restored even on abort.
  fail "run the atomic publication failure control as a non-root user" unless fs.stat(root)?.uid != 0
  let unwritable = create(root, "read-only-target", input)?
  let unwritable_snapshot = adoption.snapshot(unwritable.target, input.revision)?
  unwritable.target.chmod(0o555)
  defer { unwritable.target.chmod(0o755) }
  verify_rejected(unwritable, unwritable_snapshot, "")
  unwritable.target.chmod(0o755)
  print "reference adoption: exact atomic receipt, untouched TSV, 15 rejected controls with unchanged target, mode, inode, mtime, no temporary files"
}

controls()
