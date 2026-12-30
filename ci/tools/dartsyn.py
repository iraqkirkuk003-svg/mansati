import sys,tree_sitter_language_pack as t,tree_sitter as ts
L=t.get_language('dart'); p=ts.Parser(L)
bad=0
for f in sys.argv[1:]:
    src=open(f,'rb').read(); tree=p.parse(src)
    errs=[]
    def walk(n):
        if n.type=='ERROR' or n.is_missing: errs.append(n)
        for c in n.children: walk(c)
    walk(tree.root_node)
    if errs:
        bad+=1
        for e in errs[:3]:
            l=e.start_point[0]; print(f'{f}:{l+1}: {"MISSING" if e.is_missing else "ERROR"} {src.splitlines()[l][:110].decode("utf8","ignore")}')
print('files',len(sys.argv)-1,'bad',bad)
