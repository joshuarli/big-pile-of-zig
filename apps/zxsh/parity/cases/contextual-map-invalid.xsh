test invalid_maps { |ctx|
  test.expect(ctx, "pure labels(flag: Bool) -> Map[Str?] {\n  if flag { {[\"a\"]: null} } else { ctx \"scope\" { {[7]: \"x\"} } }\n}\n", status: 2, stderr: ["expected Str, found Int"])?
  test.expect(ctx, "pure labels(flag: Bool) -> Map[Str?] {\n  if flag { {[\"a\"]: null} } else { ctx \"scope\" { {[\"x\"]: true} } }\n}\n", status: 2, stderr: ["expected Str?, found Bool"])?
}
