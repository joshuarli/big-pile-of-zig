pure previous(value) { value - 1 }
pure forwarded(value) { previous(value) }
print forwarded(2s)
