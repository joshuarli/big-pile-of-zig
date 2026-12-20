test interferes { |ctx| run sh -c "rmdir \"$1\"; : > \"$1\"" -- ${ctx.temp_root.display()} }
test unstarted { |_| }
test fails { |ctx| run sh -c "rmdir \"$1\"; : > \"$1\"" -- ${ctx.temp_root.display()}; assert false }
