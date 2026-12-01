proc runtime_default() [io] -> Int { print DEFAULT_EXECUTED; 4 }
cli main(jobs = runtime_default()) [io] { print BODY_EXECUTED }
