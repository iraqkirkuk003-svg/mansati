# مرجع وأهداف اصطناعية للمدقق، مصنوعة ببرامج خارجية، وبكل صف فرق معروف مسبقاً
import json, datetime, csv, io, openpyxl, docx
F='test/fixtures/'
H=['ت','الرقم الإحصائي','الاسم','اسم الأم','الرتبة','المحافظة','التولد']
ref=[
 ['94512077','سامر عطية نوري فالح','فاطمة كاظم جواد','عريف','بغداد',datetime.date(1990,5,3)],
 ['83664120','وليد كامل منصور إبراهيم','زينب علي حسين','نائب ضابط / د ممتازة','القادسية',datetime.date(1988,11,20)],
 ['71900345','عبدالامير ثامر راضي حمدان','سعاد محمد صالح','رئيس عرفاء','كربلاء',datetime.date(1985,1,15)],
 ['66001234','حيدر جاسم محمد علي','نجلاء حسن عبد','جندي اول','البصرة',datetime.date(1995,7,30)],
 ['55123987','مصطفى احمد كريم سلمان','هدى عبدالله فاضل','شرطي','نينوى',datetime.date(1999,12,1)],
 ['44111222','علي حسين عباس خضير','امل رزاق جبار','عريف','ذي قار',datetime.date(1992,2,29)],
 ['33222111','كرار صباح نوري عيسى','رنا كامل حميد','شرطي','واسط',datetime.date(1997,4,4)],
 ['33222111','كرار صباح نوري عيسى','رنا كامل حميد','شرطي','ميسان',datetime.date(1997,4,4)],
 ['22333444','زيد ماجد عادل رشيد','سلمى فارس كاظم','عريف','بابل',datetime.date(1993,9,9)],
 ['12345678','حسن فلاح مهدي صالح','ايمان جواد كريم','نائب عريف','الأنبار',datetime.date(1991,6,6)],
]
wb=openpyxl.Workbook(); ws=wb.active; ws.title='المرجع'; ws.sheet_view.rightToLeft=True
ws.append(H)
for i,r in enumerate(ref,1):
    ws.append([i]+r)
    ws.cell(ws.max_row,7).number_format='yyyy-mm-dd'
wb.save(F+'synth_ref.xlsx')

# (القيم بالهدف, الحالة المتوقعة, الفروق المتوقعة {حقل: real|spell})
T=[
 (['٩٤٥١٢٠٧٧','سامر عطية نوري فالح','فاطمة كاظم جواد','عريف','بغداد','3/5/1990'],'match',{}),
 (['83664120','وليد كامل منصور ابراهيم','زينب علي حسين','ن ض/ممتازة','الديوانية','20-11-1988'],'match',{'name':'spell','rank':'spell','gov':'spell'}),
 (['71900345','عبد الأمير ثامر راضي حمدان','سعاد محمد صالح','عريف','كربلاء','1985/01/15'],'diff',{'name':'spell','rank':'real'}),
 (['66001234.0','حيدر  جاسم محمد علي','نجلاء حسن عبد','جندي اول','محافظة البصرة','30.07.1995'],'match',{'gov':'spell'}),  # مسافتين بالاسم مو فرق كتابة
 (['55123987','مصطفى احمد كريم سلمان','هدى عبد الله فاضل','شرطي','بابل','1999-12-01'],'diff',{'mother':'spell','gov':'real'}),
 (['44111222','علي حسين عباس خضير','امل رزاق جبار','عريف','ذي قار','1/3/1992'],'diff',{'birth':'real'}),
 (['33222111','كرار صباح نوري عيسى','رنا كامل حميد','شرطي','واسط','4/4/1997'],'conflict',{}),
 (['12345679','حسن فلاح مهدي صالح','ايمان جواد كريم','نائب عريف','الأنبار','6/6/1991'],'conflict',{'stat':'real'}),
 (['99999999','شخص غير موجود بالمرجع','—','جندي','بغداد','1/1/2000'],'missing',{}),
]
rows=[H]+[[str(i)]+t[0] for i,t in enumerate(T,1)]
wb=openpyxl.Workbook(); ws=wb.active; ws.title='الهدف'; ws.sheet_view.rightToLeft=True
for r in rows: ws.append(r)
wb.save(F+'synth_target.xlsx')
d=docx.Document(); d.add_paragraph('قائمة الأفراد للتدقيق')
t=d.add_table(rows=len(rows),cols=len(H))
for i,r in enumerate(rows):
    for j,v in enumerate(r): t.cell(i,j).text=v
d.save(F+'synth_target.docx')
buf=io.StringIO(); csv.writer(buf).writerows(rows)
open(F+'synth_target.csv','w',encoding='utf-8-sig',newline='').write(buf.getvalue())
fields=['seq','stat','name','mother','rank','gov','birth']
json.dump({'fields':fields,'ref':[[r[0],r[1],r[2],r[3],r[4],r[5].isoformat()] for r in ref],
           'rows':[{'values':t[0],'status':t[1],'diffs':t[2]} for t in T],'refNotFound':['22333444']},
          open(F+'synth_expected.json','w',encoding='utf-8'),ensure_ascii=False,indent=1)
