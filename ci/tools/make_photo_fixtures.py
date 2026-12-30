"""صور حرة (CC0 / ملكية عامة من مجموعة scikit-image: رائد فضاء ناسا، مصوّر، قطة، قهوة، صاروخ) ونسخها المكررة لاختبار «الصور المكررة» وعزل الخلفية."""
import io, os, random, shutil, sys
import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFont
import skimage.data as D
out='test/fixtures/photos'; shutil.rmtree(out,ignore_errors=True); os.makedirs(out+'/واتساب')
F='assets/fonts/NotoNaskhArabic-Regular.ttf'
src={n:Image.fromarray(getattr(D,n)()).convert('RGB') for n in ['astronaut','camera','cat','coffee','rocket']}
def jpg(im,name,q=88): im.save(f'{out}/{name}','JPEG',quality=q)
for n,i in src.items():
    w,h=i.size; s=512/max(w,h); jpg(i.resize((round(w*s),round(h*s)),Image.LANCZOS),f'{n}.jpg')
shutil.copy(f'{out}/astronaut.jpg',f'{out}/واتساب/IMG-20261231-WA0001.jpg')     # نفس الملف باسم آخر
shutil.copy(f'{out}/cat.jpg',f'{out}/cat - نسخة.jpg'); shutil.copy(f'{out}/cat.jpg',f'{out}/واتساب/قطة.jpg')
a=Image.open(f'{out}/coffee.jpg'); jpg(a.resize((a.width//2,a.height//2),Image.LANCZOS),'واتساب/قهوة.jpg',45)  # أصغر وأضعف
b=Image.open(f'{out}/rocket.jpg'); ImageEnhance.Brightness(b).enhance(1.15).save(f'{out}/rocket مضيئة.png')     # صيغة وإضاءة أخرى
words='كتاب رسمي إلى مديرية الموضوع يرجى التفضل بالاطلاع واتخاذ ما يلزم مع التقدير قسم الإدارة المالية رقم التاريخ المرفقات نسخة منه المدير العام'.split()
for k in (1,3,6):   # صفحات مختلفة بنفس الترويسة: ليست مكررة
    random.seed(k); im=Image.new('L',(620,877),'white'); d=ImageDraw.Draw(im); f=ImageFont.truetype(F,17); d.rectangle((30,30,590,100),outline=40,width=3); d.text((210,40),'جمهورية العراق',font=ImageFont.truetype(F,24),fill=30); y=140
    for l in range(random.randint(14,22)): d.text((50,y),' '.join(random.choice(words) for _ in range(random.randint(5,11))),font=f,fill=0); y+=random.choice([30,30,35])
    jpg(im,f'صفحة {k}.jpg',60)
open(f'{out}/تالفة.jpg','wb').write(open(f'{out}/cat.jpg','rb').read()[:900])
Image.new('RGB',(200,150),'white').save(f'{out}/بيضاء1.png'); Image.new('RGB',(200,150),(250,250,250)).save(f'{out}/بيضاء2.png')
