from PIL import Image
import glob,sys
def grid(files,out,w,cols):
    ims=[Image.open(f).convert('RGB') for f in files]
    ims=[i.resize((w,int(i.height*w/i.width)),Image.LANCZOS) for i in ims]
    h=max(i.height for i in ims); rows=-(-len(ims)//cols)
    s=Image.new('RGB',((w+6)*cols,(h+6)*rows),'magenta')
    for k,i in enumerate(ims): s.paste(i,((k%cols)*(w+6),(k//cols)*(h+6)))
    s.save(out); print(out,s.size,[f[:50] for f in files])
g=lambda p: sorted(glob.glob('/tmp/sh/responsive/'+p))
no=lambda L: [f for f in L if 'checker_' not in f and '_light_' not in f and '_gold' not in f and 'small' not in f]
if __name__=='__main__':
    grid(no(g('laptop_home*')),'/tmp/sh/h1.png',1000,2)
    L=[f for f in no(g('laptop_*')) if 'home' not in f]
    grid(L[:9],'/tmp/sh/l1.png',680,3); grid(L[9:],'/tmp/sh/l2.png',680,3)
    P=no(g('phone_*'))
    P=[f for f in P if 'home' in f]+[f for f in P if 'home' not in f]
    grid(P[:7],'/tmp/sh/p1.png',330,7); grid(P[7:],'/tmp/sh/p2.png',290,8)
    grid(g('laptop_light*')+g('laptop_gold*'),'/tmp/sh/t1.png',680,3)
    grid(g('phone_light*')+g('phone_gold*'),'/tmp/sh/t2.png',330,6)
