import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'pptx_pkg.dart';

/// عرض تقديمي جديد: قالب كامل (9 تخطيطات) بالعربي من اليمين، يفتح في بوربوينت كأي عرض منشأ فيه.

const _ns = 'xmlns:a="$nsA" xmlns:r="$nsR" xmlns:p="$nsP"';
const _xml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
const _tree = '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>';

typedef _Box = (int, int, int, int);

/// خانة في القالب أو التخطيط. [levels] خصائص المستوى الأول (وبقية المستويات بلا علامات إذا [plain]).
String _ph(int id, String name, String type, {String? idx, _Box? at, String? anchor, String? level, bool plain = false, String text = '', String size = ''}) {
  final x = at == null ? '' : '<a:xfrm><a:off x="${at.$1}" y="${at.$2}"/><a:ext cx="${at.$3}" cy="${at.$4}"/></a:xfrm>';
  final lv = level == null ? '' : [for (var i = 1; i <= (plain ? 5 : 1); i++) '<a:lvl${i}pPr${plain ? ' marL="${(i - 1) * 457200}" indent="0"' : ''} ${level.split('|').first}>${plain ? '<a:buNone/>' : ''}<a:defRPr ${level.split('|').last}/></a:lvl${i}pPr>'].join();
  final body = text.isEmpty
      ? (type == 'sldNum'
          ? '<a:p><a:fld id="{B6F15528-21DE-4FAA-801E-634DDDAF4B2B}" type="slidenum"><a:rPr lang="ar-IQ"/><a:t>‹#›</a:t></a:fld><a:endParaRPr lang="ar-IQ"/></a:p>'
          : '<a:p><a:endParaRPr lang="ar-IQ"/></a:p>')
      : text;
  return '<p:sp><p:nvSpPr><p:cNvPr id="$id" name="$name"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph${type == 'obj' ? '' : ' type="$type"'}$size${idx == null ? '' : ' idx="$idx"'}/></p:nvPr></p:nvSpPr>'
      '<p:spPr>$x</p:spPr><p:txBody><a:bodyPr${anchor == null ? '' : ' anchor="$anchor"'}>${type == 'title' || type == 'ctrTitle' || type == 'body' || type == 'obj' ? '<a:normAutofit/>' : ''}</a:bodyPr><a:lstStyle>$lv</a:lstStyle>$body</p:txBody></p:sp>';
}

String _p(String t, [int lvl = 0]) => '<a:p><a:pPr${lvl == 0 ? '' : ' lvl="$lvl"'}/><a:r><a:rPr lang="ar-IQ"/><a:t>$t</a:t></a:r></a:p>';
final _titleText = _p('انقر لإضافة عنوان');
final _bodyText = [for (final (i, t) in ['انقر لإضافة نص', 'المستوى الثاني', 'المستوى الثالث', 'المستوى الرابع', 'المستوى الخامس'].indexed) _p(t, i)].join();

const _foot = [('dt', '10', 'التاريخ', (8610600, 6356350, 2743200, 365125)), ('ftr', '11', 'التذييل', (4038600, 6356350, 4114800, 365125)), ('sldNum', '12', 'رقم الشريحة', (838200, 6356350, 2743200, 365125))];
String _footers(int from, {bool master = false}) => [
      for (final (i, (t, idx, n, at)) in _foot.indexed)
        _ph(from + i, n, t, idx: master ? '${i + 2}' : idx, size: ' sz="${t == 'ftr' ? 'quarter' : (t == 'dt' ? 'half' : 'quarter')}"', at: master ? at : null, anchor: master ? 'ctr' : null, level: master ? 'algn="${t == 'dt' ? 'r' : (t == 'ftr' ? 'ctr' : 'l')}" rtl="1"|sz="1200"' : null),
    ].join();

/// النوع، الاسم، والخانات.
List<(String, String, String)> _layouts() {
  const t = (7419975, 457200, 3932237, 1600200), side = (836612, 987425, 6172200, 4873625), under = (7419975, 2057400, 3932237, 3811588);
  String title([_Box? at, String? anchor, String? lv]) => _ph(2, 'العنوان', 'title', at: at, anchor: anchor, level: lv, text: _titleText);
  return [
    ('title', 'شريحة عنوان', '${_ph(2, 'العنوان', 'ctrTitle', at: (1524000, 1122363, 9144000, 2387600), anchor: 'b', level: 'algn="ctr" rtl="1"|sz="6000"', text: _titleText)}${_ph(3, 'العنوان الفرعي', 'subTitle', idx: '1', at: (1524000, 3602038, 9144000, 1655762), level: 'algn="ctr" rtl="1"|sz="2400"', plain: true, text: _p('انقر لإضافة عنوان فرعي'))}'),
    ('obj', 'عنوان ومحتوى', '${title()}${_ph(3, 'المحتوى', 'obj', idx: '1', text: _bodyText)}'),
    ('secHead', 'عنوان مقطع', '${title((831850, 1709738, 10515600, 2852737), 'b', 'algn="r" rtl="1"|sz="6000"')}${_ph(3, 'النص', 'body', idx: '1', at: (831850, 4589463, 10515600, 1500187), level: 'algn="r" rtl="1"|sz="2400"', plain: true, text: _p('انقر لإضافة نص'))}'),
    ('twoObj', 'محتويان', '${title()}${_ph(3, 'المحتوى الأيمن', 'obj', idx: '1', size: ' sz="half"', at: (6172200, 1825625, 5181600, 4351338), text: _bodyText)}${_ph(4, 'المحتوى الأيسر', 'obj', idx: '2', size: ' sz="half"', at: (838200, 1825625, 5181600, 4351338), text: _bodyText)}'),
    (
      'twoTxTwoObj',
      'مقارنة',
      '${title((839788, 365125, 10515600, 1325563))}${_ph(3, 'عنوان الأيمن', 'body', idx: '1', at: (6172200, 1681163, 5183188, 823912), anchor: 'b', level: 'algn="r" rtl="1"|sz="2400" b="1"', plain: true, text: _p('انقر لإضافة نص'))}${_ph(4, 'المحتوى الأيمن', 'obj', idx: '2', size: ' sz="half"', at: (6172200, 2505075, 5183188, 3684588), text: _bodyText)}'
          '${_ph(5, 'عنوان الأيسر', 'body', idx: '3', size: ' sz="quarter"', at: (839788, 1681163, 5157787, 823912), anchor: 'b', level: 'algn="r" rtl="1"|sz="2400" b="1"', plain: true, text: _p('انقر لإضافة نص'))}${_ph(6, 'المحتوى الأيسر', 'obj', idx: '4', size: ' sz="quarter"', at: (839788, 2505075, 5157787, 3684588), text: _bodyText)}'
    ),
    ('titleOnly', 'عنوان فقط', title()),
    ('blank', 'فارغة', ''),
    ('objTx', 'محتوى مع تسمية', '${title(t, 'b', 'algn="r" rtl="1"|sz="3200"')}${_ph(3, 'المحتوى', 'obj', idx: '1', at: side, text: _bodyText)}${_ph(4, 'النص', 'body', idx: '2', size: ' sz="half"', at: under, level: 'algn="r" rtl="1"|sz="1600"', plain: true, text: _p('انقر لإضافة نص'))}'),
    ('picTx', 'صورة مع تسمية', '${title(t, 'b', 'algn="r" rtl="1"|sz="3200"')}${_ph(3, 'الصورة', 'pic', idx: '1', at: side, level: 'algn="r" rtl="1"|sz="3200"', plain: true, text: _p('انقر لإضافة صورة'))}${_ph(4, 'النص', 'body', idx: '2', size: ' sz="half"', at: under, level: 'algn="r" rtl="1"|sz="1600"', plain: true, text: _p('انقر لإضافة نص'))}'),
  ];
}

String _fill(String v) => '<a:solidFill><a:schemeClr val="$v"/></a:solidFill>';
String _clr(String n, String v) => '<a:$n><a:srgbClr val="$v"/></a:$n>';
String _ln(int w) => '<a:ln w="$w" cap="flat" cmpd="sng" algn="ctr">${_fill('phClr')}<a:prstDash val="solid"/><a:miter lim="800000"/></a:ln>';

final _theme = '$_xml<a:theme xmlns:a="$nsA" name="NEXA"><a:themeElements><a:clrScheme name="NEXA"><a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1><a:lt1><a:sysClr val="window" lastClr="FFFFFF"/></a:lt1>'
    '${_clr('dk2', '44546A')}${_clr('lt2', 'E7E6E6')}${_clr('accent1', '4472C4')}${_clr('accent2', 'ED7D31')}${_clr('accent3', 'A5A5A5')}${_clr('accent4', 'FFC000')}${_clr('accent5', '5B9BD5')}${_clr('accent6', '70AD47')}${_clr('hlink', '0563C1')}${_clr('folHlink', '954F72')}</a:clrScheme>'
    '<a:fontScheme name="NEXA"><a:majorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface="Arial"/></a:majorFont><a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface="Arial"/></a:minorFont></a:fontScheme>'
    '<a:fmtScheme name="NEXA"><a:fillStyleLst>${_fill('phClr') * 3}</a:fillStyleLst><a:lnStyleLst>${_ln(6350)}${_ln(12700)}${_ln(19050)}</a:lnStyleLst>'
    '<a:effectStyleLst>${'<a:effectStyle><a:effectLst/></a:effectStyle>' * 3}</a:effectStyleLst><a:bgFillStyleLst>${_fill('phClr') * 3}</a:bgFillStyleLst></a:fmtScheme></a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>';

String _masterXml(int layouts) {
  String lv(int i, int mar, int sz) => '<a:lvl${i}pPr marL="$mar" indent="-228600" algn="r" defTabSz="914400" rtl="1" eaLnBrk="1" latinLnBrk="0" hangingPunct="1"><a:lnSpc><a:spcPct val="90000"/></a:lnSpc><a:spcBef><a:spcPts val="${i == 1 ? 1000 : 500}"/></a:spcBef><a:buFont typeface="Arial"/><a:buChar char="•"/><a:defRPr sz="$sz" kern="1200">${_fill('tx1')}<a:latin typeface="+mn-lt"/><a:ea typeface="+mn-ea"/><a:cs typeface="+mn-cs"/></a:defRPr></a:lvl${i}pPr>';
  return '$_xml<p:sldMaster $_ns><p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg><p:spTree>$_tree'
      '${_ph(2, 'العنوان', 'title', at: (838200, 365125, 10515600, 1325563), anchor: 'ctr', text: _titleText)}${_ph(3, 'النص', 'body', idx: '1', at: (838200, 1825625, 10515600, 4351338), text: _bodyText)}${_footers(4, master: true)}</p:spTree></p:cSld>'
      '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>'
      '<p:sldLayoutIdLst>${[for (var i = 1; i <= layouts; i++) '<p:sldLayoutId id="${2147483648 + i}" r:id="rId$i"/>'].join()}</p:sldLayoutIdLst>'
      '<p:txStyles><p:titleStyle><a:lvl1pPr algn="r" defTabSz="914400" rtl="1" eaLnBrk="1" latinLnBrk="0" hangingPunct="1"><a:lnSpc><a:spcPct val="90000"/></a:lnSpc><a:spcBef><a:spcPct val="0"/></a:spcBef><a:buNone/><a:defRPr sz="4400" kern="1200">${_fill('tx1')}<a:latin typeface="+mj-lt"/><a:ea typeface="+mj-ea"/><a:cs typeface="+mj-cs"/></a:defRPr></a:lvl1pPr></p:titleStyle>'
      '<p:bodyStyle>${lv(1, 228600, 2800)}${lv(2, 685800, 2400)}${lv(3, 1143000, 2000)}${lv(4, 1600200, 1800)}${lv(5, 2057400, 1800)}</p:bodyStyle>'
      '<p:otherStyle>${[for (var i = 1; i <= 5; i++) '<a:lvl${i}pPr marL="${(i - 1) * 457200}" algn="r" defTabSz="914400" rtl="1" eaLnBrk="1" latinLnBrk="0" hangingPunct="1"><a:defRPr sz="1800" kern="1200">${_fill('tx1')}<a:latin typeface="+mn-lt"/><a:ea typeface="+mn-ea"/><a:cs typeface="+mn-cs"/></a:defRPr></a:lvl${i}pPr>'].join()}</p:otherStyle></p:txStyles></p:sldMaster>';
}

/// ملف بالشرائح [slides]: (محتوى الشجرة، رقم التخطيط من 1 حسب ترتيب [PptxPkg.layouts]).
Uint8List buildDeck(List<(String, int)> slides) {
  final a = Archive(), layouts = _layouts();
  void add(String n, String c) => a.add(ArchiveFile.bytes(n, utf8.encode(c)));
  String rels(List<(String, String)> l) => '$_xml<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${[for (final (i, (t, to)) in l.indexed) '<Relationship Id="rId${i + 1}" Type="$nsR/$t" Target="$to"/>'].join()}</Relationships>';
  const ct = 'application/vnd.openxmlformats-officedocument.presentationml';
  add('[Content_Types].xml', '$_xml<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/ppt/presentation.xml" ContentType="$ct.presentation.main+xml"/><Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="$ct.slideMaster+xml"/>'
      '${[for (var i = 1; i <= layouts.length; i++) '<Override PartName="/ppt/slideLayouts/slideLayout$i.xml" ContentType="$ct.slideLayout+xml"/>'].join()}<Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/><Override PartName="/ppt/tableStyles.xml" ContentType="$ct.tableStyles+xml"/>'
      '${[for (var i = 1; i <= slides.length; i++) '<Override PartName="/ppt/slides/slide$i.xml" ContentType="$ct.slide+xml"/>'].join()}</Types>');
  add('_rels/.rels', rels([('officeDocument', 'ppt/presentation.xml')]));
  add('ppt/presentation.xml', '$_xml<p:presentation $_ns saveSubsetFonts="1" rtl="1"><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>'
      '<p:sldIdLst>${[for (var i = 0; i < slides.length; i++) '<p:sldId id="${256 + i}" r:id="rId${i + 3}"/>'].join()}</p:sldIdLst><p:sldSz cx="12192000" cy="6858000"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>');
  add('ppt/_rels/presentation.xml.rels', rels([('slideMaster', 'slideMasters/slideMaster1.xml'), ('theme', 'theme/theme1.xml'), for (var i = 1; i <= slides.length; i++) ('slide', 'slides/slide$i.xml'), ('tableStyles', 'tableStyles.xml')]));
  add('ppt/slideMasters/slideMaster1.xml', _masterXml(layouts.length));
  add('ppt/slideMasters/_rels/slideMaster1.xml.rels', rels([for (var i = 1; i <= layouts.length; i++) ('slideLayout', '../slideLayouts/slideLayout$i.xml'), ('theme', '../theme/theme1.xml')]));
  for (final (i, (type, name, body)) in layouts.indexed) {
    add('ppt/slideLayouts/slideLayout${i + 1}.xml', '$_xml<p:sldLayout $_ns type="$type" preserve="1"><p:cSld name="$name"><p:spTree>$_tree$body${_footers(20)}</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>');
    add('ppt/slideLayouts/_rels/slideLayout${i + 1}.xml.rels', rels([('slideMaster', '../slideMasters/slideMaster1.xml')]));
  }
  add('ppt/theme/theme1.xml', _theme);
  add('ppt/tableStyles.xml', '$_xml<a:tblStyleLst xmlns:a="$nsA" def="{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}"/>');
  for (final (i, (body, layout)) in slides.indexed) {
    add('ppt/slides/slide${i + 1}.xml', '$_xml<p:sld $_ns><p:cSld><p:spTree>$_tree$body</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>');
    add('ppt/slides/_rels/slide${i + 1}.xml.rels', rels([('slideLayout', '../slideLayouts/slideLayout$layout.xml')]));
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(a));
}

/// أرقام التخطيطات في [buildDeck].
const layoutTitle = 1, layoutContent = 2, layoutTitleOnly = 6, layoutBlank = 7;

/// عرض جديد بشريحة عنوان واحدة فارغة.
Uint8List newDeck() {
  final pkg = PptxPkg(buildDeck(const []));
  pkg.addSlide(pkg.layouts.first.$1, 0);
  return pkg.save();
}
