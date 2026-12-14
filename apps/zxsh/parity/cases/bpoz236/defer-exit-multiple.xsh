defer { error.fail("one")? }
defer { error.fail("two")? }
exit 7
