import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/owner_lock.dart';

void main() {
  test('PBKDF2-SHA256 مطابق للمعيار وللبناء (ci/owner_hash.py)', () {
    expect(pbkdf2Sha256Hex('password', 'salt', 1), '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b');
    const h = 'd019006debddc873d023ce6ae8f322fc2483dfee2af6e6988e583bce09421117';
    expect(checkOwnerPassword('كلمة اختبار 123', h), isTrue);
    expect(checkOwnerPassword('  كلمة اختبار 123 ', h), isTrue, reason: 'المسافات بالأطراف');
    expect(checkOwnerPassword('كلمة اختبار 124', h), isFalse);
    expect(checkOwnerPassword('كلمة اختبار 123', ''), isFalse, reason: 'بدون بصمة ما يقبل شي');
    expect(ownerHash, isEmpty, reason: 'الاختبارات تنبني بدون كلمة');
  });
}
