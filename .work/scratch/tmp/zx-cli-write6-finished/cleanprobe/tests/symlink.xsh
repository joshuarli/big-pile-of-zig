test symlink { |ctx| run sh -c "rmdir \"$1\"; ln -s \"$(pwd)/protected\" \"$1\"" -- ${ctx.temp_root.display()} }
test missing { |ctx| run rmdir ${ctx.temp_root.display()} }
