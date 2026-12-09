test first {
  assert 1 + 1 == 2
}

test selected {
  assert 2 + 2 == 4
}

test unselected_failure {
  assert 1 == 2
}

test last {
  assert true
}
