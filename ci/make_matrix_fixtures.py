# مصادر اختبار التحويل: تنصنع ببرامج خارجية (openpyxl / python-docx / python-pptx) مو بنيكسا نفسه
import json, openpyxl, docx, pptx
from docx.shared import Pt
from pptx.util import Inches
F='test/fixtures/'
people=[
 ['الرقم الإحصائي','الاسم','الرتبة','المحافظة','الراتب'],
 [94512077,'سامر عطيه نوري فالح الحسني','ن ض/6','ذي قار',1250.5],
 [83664120,'وليد كامل منصور إبراهيم','عريف','البصرة',980],
 [71900345,'عبدالامير ثامر راضي حمدان','رئيس عرفاء','كركوك',1100],
 ['007','Quarterly Report','Sergeant','Baghdad',0],
]
wb=openpyxl.Workbook(); ws=wb.active; ws.title='الأفراد'; ws.sheet_view.rightToLeft=True
for r in people: ws.append(r)
ws['A5'].number_format='@'; ws['A5'].value='007'
ws2=wb.create_sheet('ملخص'); ws2.sheet_view.rightToLeft=True
ws2.append(['البند','العدد']); ws2.append(['المجموع الكلي',3]); ws2.append(['ملاحظات','لا يوجد'])
wb.save(F+'matrix_source.xlsx')

d=docx.Document()
d.add_heading('تقرير الجرد الشهري',1)
d.add_paragraph('هذا تقرير تجريبي لاختبار التحويل بين الصيغ.')
d.add_paragraph('English line: Inventory 2026 total 3.')
t=d.add_table(rows=len(people),cols=5)
for i,r in enumerate(people):
    for j,v in enumerate(r): t.cell(i,j).text=str(v)
d.add_paragraph('نهاية التقرير — الصفحة الأخيرة.')
d.save(F+'matrix_source.docx')

p=pptx.Presentation()
s=p.slides.add_slide(p.slide_layouts[1]); s.shapes.title.text='عرض نتائج التدقيق'
s.placeholders[1].text='مطابق: 9\nمختلف: 27\nSummary slide'
s2=p.slides.add_slide(p.slide_layouts[5]); s2.shapes.title.text='جدول الأفراد'
tb=s2.shapes.add_table(len(people),5,Inches(0.3),Inches(1.5),Inches(9),Inches(3)).table
for i,r in enumerate(people):
    for j,v in enumerate(r): tb.cell(i,j).text=str(v)
p.save(F+'matrix_source.pptx')

import csv,io
buf=io.StringIO(); w=csv.writer(buf)
for r in people: w.writerow(r)
w.writerow(['1,234','نص فيه "اقتباس"','x','y','z'])
open(F+'matrix_source.csv','w',encoding='utf-8-sig',newline='').write(buf.getvalue())
open(F+'matrix_source.txt','w',encoding='utf-8').write('سطر عربي أول: الجرد الشهري\nSecond line in English\nالرقم 94512077 والمحافظة البصرة\n')
json.dump({'people':[[str(x) for x in r] for r in people]},open(F+'matrix_expected.json','w'),ensure_ascii=False)
