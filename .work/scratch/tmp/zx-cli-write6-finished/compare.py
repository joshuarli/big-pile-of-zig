from pathlib import Path
from subprocess import run, PIPE
from os import pipe, close
reference = Path("../xsh-linux-6aa5a740/target/x86_64-unknown-linux-musl/verification/xsh")
candidate = Path("zig-out/bin/zxsh")
def launch(tool, args, stream, stderr=PIPE):
    p = run([tool, *args], stdout=stream, stderr=stderr, timeout=15)
    return p.returncode, p.stdout, p.stderr
def compare(args,stream,code,stderr=PIPE):
    expected=launch(reference,args,stream,stderr)
    assert expected[0]==code, expected
    actual=launch(candidate,args,stream,stderr)
    assert actual==expected,(args,actual,expected)
    print(args, code, expected[2])
with open('/dev/full','wb') as full:
    for args in [[], ['--help'],['-h'],['--version'],['-V']]:
        compare(args,PIPE,0)
        compare(args,full,1)
    compare(['--version','extra'],full,2)
    compare(['--help'],full,1,full)
    read, write=pipe()
    close(read)
    try:
        compare(['-h'],write,1)
    finally:
        close(write)
