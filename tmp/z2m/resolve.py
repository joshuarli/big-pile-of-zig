import re,sys
def res(path, fn):
    s=open(path).read()
    m=re.search(r'<<<<<<< ours\n(.*?)\|\|\|\|\|\|\| base\n(.*?)=======\n(.*?)>>>>>>> theirs\n', s, re.S)
    s=s[:m.start()]+fn(m.group(1),m.group(2),m.group(3))+s[m.end():]
    assert '<<<<<<<' not in s
    open(path,'w').write(s)
res('apps/zxsh/src/check.zig', lambda o,b,t: o+"                var empty_set = false;\n")
def lower(o,b,t):
    i=o.index('        if (self.facts.module_keys'); j=o.index('        if (self.facts.cli_default_records')
    return o[i:j]+t
res('apps/zxsh/src/lower.zig', lower)
def parser(o,b,t):
    lines=o.splitlines(True)
    return lines[0]+lines[1]+t.splitlines(True)[1]
res('apps/zxsh/src/parser.zig', parser)
