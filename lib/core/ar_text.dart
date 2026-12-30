/// قطعة تُقرأ من اليسار (حجم ملف، أبعاد، تاريخ) داخل سطر عربي: تبقى بترتيبها مهما كان ما حولها.
String ltr(String s) => '\u2066$s\u2069';

/// العدد مع معدوده بصيغة عربية صحيحة: صورة واحدة، صورتان، 3 صور، 11 صورة.
String countAr(int n, {required String one, required String two, required String few, required String many}) => switch (n) {
      1 => one,
      2 => two,
      _ => n % 100 >= 3 && n % 100 <= 10 ? '$n $few' : '$n $many',
    };

String imagesCount(int n) => countAr(n, one: 'صورة واحدة', two: 'صورتان', few: 'صور', many: 'صورة');
