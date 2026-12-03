pure inferred_text_pattern_alias(subject: Str) {
  if let f"{matched_text}" as whole = subject {
    matched_text + whole
  } else {
    ""
  }
}

test test_private_pure_inference_text_hole_capture_under_alias {
  assert inferred_text_pattern_alias("ready") == "readyready"
}
