"""بصمة كلمة مرور صاحب نيكسا (من سر NEXA_OWNER_PASS) تنحط بالبناء بدل الكلمة نفسها."""
import hashlib, os
p = os.environ.get('NEXA_OWNER_PASS', '').strip()
print(hashlib.pbkdf2_hmac('sha256', p.encode('utf-8'), b'nexa-owner-v1', 120000).hex() if p else '')
