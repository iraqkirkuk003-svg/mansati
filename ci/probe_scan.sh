#!/bin/bash
# يبني نسخة debug و release ببرنامج يجرب GmsDocumentScanning.getClient عند الفتح ويكتب النتيجة بالـ logcat
set -e
main_kt=$(find android/app/src/main -name 'MainActivity.kt' | head -n1)
python3 - "$main_kt" <<'PY'
import sys
p=sys.argv[1]; t=open(p).read()
probe='''
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            val o = com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions.Builder().build()
            com.google.mlkit.vision.documentscanner.GmsDocumentScanning.getClient(o)
            android.util.Log.i("NEXA_PROBE", "getClient OK")
        } catch (e: Throwable) {
            android.util.Log.e("NEXA_PROBE", "getClient FAIL", e)
        }
    }
'''
i=t.index('class MainActivity : FlutterFragmentActivity() {')+len('class MainActivity : FlutterFragmentActivity() {')
t=t[:i]+probe+t[i:]
open(p,'w').write(t)
PY
g=android/app/build.gradle.kts
printf '\ndependencies {\n    implementation("com.google.android.gms:play-services-mlkit-document-scanner:16.0.0")\n}\n' >> $g
