pure selected(outcome: Result[Int]) { let value = if let Ok(selected) = outcome { selected + 1 } else { 0 }; value }
