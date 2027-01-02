##! The final private-output adoption guards for the native reference driver.
##! No reference producer, qualification, or release authority lives here.

## The exact scope, inventory digest and verification-product identities.
export type ReferenceIdentity = {platform: Str, revision: Str, tests_sha256: Str, xsh_sha256: Str, xsht_sha256: Str, xsh_test_helper_sha256: Str}
## Original committed bytes and identity, kept across the producer call.
export type Snapshot = {tests: Str, reference: Str, identity: ReferenceIdentity}

proc identity(receipt: Str) -> Result[ReferenceIdentity] {
  json.decode(receipt)?.require()
}

proc check_receipt(row: ReferenceIdentity, tests: Str, revision: Str) {
  fail "the reference receipt names another scope" unless row.platform == "linux-x86-64-musl" and row.revision == revision
  fail "the reference receipt does not match its tests.tsv" unless row.tests_sha256 == hash.sha256(bytes.from_text(tests)).hex()
}

## Capture before reference generation so the old identity cannot silently
## move while the independent producer is running.
export proc snapshot(target: Path, revision: Str) -> Result[Snapshot, Error] {
  fail "the committed inventory is not regular files" unless fs.stat(target / "tests.tsv", follow_symlinks: false)?.kind == "file" and fs.stat(target / "reference.json", follow_symlinks: false)?.kind == "file"
  let tests = (target / "tests.tsv").read_text()?
  let reference = (target / "reference.json").read_text()?
  let before = identity(reference)?
  check_receipt(before, tests, revision)
  {tests: tests, reference: reference, identity: before}
}

## Adopt a private preview only after the prior hashes/outcomes, receipt
## consistency and original snapshot all match. Retain the already equal TSV.
export proc adopt(target: Path, staged: Path, before: Snapshot) -> Result[Str, Error] {
  fail "the private preview is not regular files" unless fs.stat(staged / "tests.tsv", follow_symlinks: false)?.kind == "file" and fs.stat(staged / "reference.json", follow_symlinks: false)?.kind == "file"
  let new_reference = (staged / "reference.json").read_text()?
  let after = identity(new_reference)?
  let staged_tests = (staged / "tests.tsv").read_text()?
  fail "the committed inventory has other outcomes" unless before.tests == staged_tests
  fail "the committed inventory is of other binaries (xsh_sha256)" unless before.identity.xsh_sha256 == after.xsh_sha256
  fail "the committed inventory is of other binaries (xsht_sha256)" unless before.identity.xsht_sha256 == after.xsht_sha256
  fail "the committed inventory is of other binaries (xsh_test_helper_sha256)" unless before.identity.xsh_test_helper_sha256 == after.xsh_test_helper_sha256
  check_receipt(after, staged_tests, before.identity.revision)
  fail "the committed inventory is not regular files" unless fs.stat(target / "tests.tsv", follow_symlinks: false)?.kind == "file" and fs.stat(target / "reference.json", follow_symlinks: false)?.kind == "file"
  fail "the committed inventory changed during reference generation" unless before.tests == (target / "tests.tsv").read_text()? and before.reference == (target / "reference.json").read_text()?
  (target / "reference.json").write_atomic(new_reference)
  new_reference
}
