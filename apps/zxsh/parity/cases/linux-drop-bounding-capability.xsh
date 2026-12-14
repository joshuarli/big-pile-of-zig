let state = linux.privileges()?
for number in [-1, 64] {
  if let Err(failure) = linux.drop_bounding_capability(number) {
    print $failure.message
  } else { assert false }
}
if ! (8 in state.effective) {
  if let Err(failure) = linux.drop_bounding_capability(0) {
    assert failure.errno == 1
    print $failure.message
  } else { assert false }
}
