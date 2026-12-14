test test_list_assignment_rejects_immutable_temporary_and_non_list_roots { |ctx|
  for source in [
    """let values = [1]
values[0] = 2
""",
    """var values = [1]
values["first"] = 2
""",
    """var values = [1]
values[0] = "two"
""",
    """var text = "abc"
text[0] = "z"
""",
    """var data = b"abc"
data[0] = 0
""",
    """[1, 2][0] = 3
""",
    """var values = [1]
values[0..1] = [2]
""",
  ] {
    let output = test.run_script(ctx, source)?
    assert ! output.success
    assert "err[" in output.stderr
  }
}

