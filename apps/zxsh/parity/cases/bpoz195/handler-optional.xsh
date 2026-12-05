proc bad(value: Int?) [] { guard let found = value else { |failure| print $failure; return }; print $found }
