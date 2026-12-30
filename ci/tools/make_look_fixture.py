"""ملف إكسل فيه كل أشكال التنسيق (بيانات وهمية) لمقارنة طباعة نيكسا مع LibreOffice."""
import datetime, io
from openpyxl import Workbook
from openpyxl.styles import *
from openpyxl.styles.colors import Color
from openpyxl.formatting.rule import *
from openpyxl.chart import *
from openpyxl.drawing.image import Image as XI
from openpyxl.worksheet.pagebreak import Break
from openpyxl.comments import Comment
wb=Workbook(); w=wb.active; w.title='كشف الرواتب'; w.sheet_view.rightToLeft=True
thin=Side(style='thin'); box=Border(left=thin,right=thin,top=thin,bottom=thin)
w.merge_cells('A1:G1'); w['A1']='كشف رواتب شهر كانون الأول 2026'; w['A1'].font=Font(name='Arial',size=18,bold=True,color='FFFFFF'); w['A1'].fill=PatternFill('solid',fgColor='1F3864'); w['A1'].alignment=Alignment(horizontal='center',vertical='center'); w.row_dimensions[1].height=36
w.merge_cells('A2:G2'); w['A2']='قسم الإدارة المالية — شعبة الحسابات (نموذج وهمي) NEXA 2026'; w['A2'].alignment=Alignment(horizontal='center'); w['A2'].font=Font(italic=True,color=Color(theme=1,tint=0.35))
h=['ت','الاسم الكامل','القسم','الراتب الاسمي','نسبة الضريبة','تاريخ التعيين','الملاحظات']
for i,t in enumerate(h,1):
    c=w.cell(4,i,t); c.font=Font(bold=True); c.fill=PatternFill('solid',fgColor=Color(theme=4,tint=0.6)); c.border=box; c.alignment=Alignment(horizontal='center',vertical='center',wrap_text=True)
names=['سعد حسن علي','علي كريم جاسم','مريم سعد محمود','Ahmed Ali Hassan','زينب محمد رضا','كرار جاسم','نور الهدى عبد الله','حيدر فاضل','رنا قاسم','عمر خالد']
deps=['الإدارة','المالية','الموارد البشرية']
for i,n in enumerate(names):
    r=5+i; vals=[i+1,n,deps[i%3],650000+i*137500.5,0.03+i*0.012,datetime.date(2010+i,(i*5)%12+1,(i*7)%27+1),['ممتاز','ملاحظة طويلة تلتف على أكثر من سطر داخل الخلية نفسها مع رقم 2026/15','',None][i%4]]
    for j,v in enumerate(vals,1):
        c=w.cell(r,j,v); c.border=box
        if j==4: c.number_format='#,##0 "د.ع"'
        if j==5: c.number_format='0.0%'
        if j==6: c.number_format='yyyy/mm/dd'
        if j==7: c.alignment=Alignment(wrap_text=True,vertical='top')
        if j==1: c.alignment=Alignment(horizontal='center')
w['B15']='المجموع'; w['B15'].font=Font(bold=True); w['D15']='=SUM(D5:D14)'; w['D15'].number_format='#,##0 "د.ع"'; w['D15'].font=Font(bold=True,underline='double'); w['D15'].border=Border(top=Side(style='medium'),bottom=Side(style='double',color='C00000'))
for c,x in zip('ABCDEFG',[5,22,16,18,11,13,26]): w.column_dimensions[c].width=x
w.conditional_formatting.add('D5:D14',CellIsRule(operator='greaterThan',formula=['1500000'],font=Font(color='9C0006'),fill=PatternFill(bgColor='FFC7CE')))
w.conditional_formatting.add('E5:E14',ColorScaleRule(start_type='min',start_color='F8696B',mid_type='percentile',mid_value=50,mid_color='FFEB84',end_type='max',end_color='63BE7B'))
w['A17']='نص طويل جداً يمتد فوق الخلايا الفارغة المجاورة كما في إكسل تماماً'
w['A18']='عمودي'; w['A18'].alignment=Alignment(text_rotation=90); w.row_dimensions[18].height=48
w['B18']='x'; w['B18'].font=Font(strike=True,size=20,color='00B050'); w['C18']='يسار'; w['C18'].alignment=Alignment(horizontal='left',vertical='center'); w['D18']=-1234.5; w['D18'].number_format='#,##0.00;[Red]-#,##0.00'; w['E18']='متقطع'; w['E18'].border=Border(left=Side(style='dashed',color='FF0000'),right=Side(style='thick',color='0070C0'),top=Side(style='dotted'),bottom=Side(style='mediumDashed'))
w['F18']=True; w['G18']='=1/0'; w['F18'].comment=Comment('تعليق للتجربة','NEXA')
from PIL import Image as PI, ImageDraw
im=PI.new('RGBA',(160,80),(0,0,0,0)); d=ImageDraw.Draw(im); d.ellipse((4,4,76,76),fill=(31,56,100,255)); d.rectangle((90,10,150,70),fill=(192,0,0,200)); b=io.BytesIO(); im.save(b,'PNG'); b.seek(0)
w.add_image(XI(b),'F20')
ch=BarChart(); ch.title='الرواتب حسب الموظف'; ch.add_data(Reference(w,min_col=4,min_row=4,max_row=14),titles_from_data=True); ch.set_categories(Reference(w,min_col=2,min_row=5,max_row=14)); ch.width=16; ch.height=8; w.add_chart(ch,'A20')
w.print_title_rows='4:4'; w.page_setup.orientation='landscape'; w.page_setup.paperSize=9; w.sheet_properties.pageSetUpPr.fitToPage=True; w.page_setup.fitToWidth=1; w.page_setup.fitToHeight=0
w.oddHeader.left.text='يسار الرأس'; w.oddHeader.right.text='يمين الرأس'; w.oddFooter.center.text='صفحة &P من &N'
w.freeze_panes='C5'
# ورقة إنجليزية طويلة بلا إعداد
e=wb.create_sheet('Long')
e.append(['No','Item','Qty','Price','Total'])
for i in range(1,121): e.append([i,f'Item {i}',i%9+1,round(3.5*i,2),f'=C{i+1}*D{i+1}'])
for c in e[1]: c.font=Font(bold=True)
# بقية الرسوم
g=wb.create_sheet('رسوم'); g.sheet_view.rightToLeft=True
for r in [['الشهر','2025','2026'],['كانون الثاني',120,150],['شباط',90,130],['آذار',160,110],['نيسان',140,190],['أيار',200,170]]: g.append(r)
def mk(C,anc,t,**k):
    c=C(); c.title=t; c.add_data(Reference(g,min_col=2,max_col=1+k.pop('n',2),min_row=1,max_row=6),titles_from_data=True); c.set_categories(Reference(g,min_col=1,min_row=2,max_row=6)); c.width=13; c.height=7
    for a,v in k.items(): setattr(c,a,v)
    g.add_chart(c,anc)
mk(LineChart,'A9','خطوط'); mk(PieChart,'H9','دائرة',n=1); mk(BarChart,'A25','مكدّس',grouping='stacked',overlap=100); mk(BarChart,'H25','أشرطة',type='bar'); mk(AreaChart,'A41','مساحة',grouping='stacked'); mk(DoughnutChart,'H41','حلقة',n=1)
wb.save('/tmp/look_raw.xlsx')
