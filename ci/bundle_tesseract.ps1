# قارئ العربي بدون إنترنت (قسم الأرشفة) باللابتوب: Tesseract يتنسخ جنب nexa.exe بمجلد tesseract.
# الإصدار مثبّت على 5.3.3: إصدارات 5.5 تطلّع العربي فارغ (مجرّب على 5.5.0 و5.5.3).
# ملف اللغة العربية داخل البرنامج نفسه (assets/tessdata)، وهنا بس البرنامج والمكتبات الي يحتاجها.
$ErrorActionPreference = 'Stop'
$dst = 'build\windows\x64\runner\Release\tesseract'
$src = "$env:ProgramFiles\Tesseract-OCR"
$want = '5.3.3.20231005'
choco install tesseract --version $want --allow-downgrade --no-progress -y | Out-Null
if (-not (Test-Path "$src\tesseract.exe")) { throw 'تعذّر تنصيب Tesseract' }
& "$src\tesseract.exe" --version

# المكتبات الي يحتاجها فعلاً (تتبع الاعتماديات من tesseract.exe)، مو كل مكتبات أدوات التدريب
$dumpbin = Get-ChildItem "${env:ProgramFiles}\Microsoft Visual Studio" -Recurse -Filter dumpbin.exe -ErrorAction SilentlyContinue |
  Where-Object { $_.FullName -match 'Hostx64\\x64' } | Select-Object -First 1
$need = New-Object System.Collections.Generic.HashSet[string]
$queue = New-Object System.Collections.Generic.Queue[string]
$queue.Enqueue('tesseract.exe')
while ($queue.Count -gt 0) {
  $f = $queue.Dequeue()
  if (-not $need.Add($f.ToLower())) { continue }
  if ($dumpbin) {
    $deps = & $dumpbin.FullName /nologo /dependents "$src\$f" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '\.dll$' }
  } else { $deps = Get-ChildItem "$src\*.dll" | ForEach-Object { $_.Name } }
  foreach ($d in $deps) { if (Test-Path "$src\$d") { $queue.Enqueue($d) } }
}
New-Item -ItemType Directory -Force -Path $dst | Out-Null
foreach ($f in $need) { Copy-Item "$src\$f" $dst -Force }
"الملفات: $($need.Count) • {0:N1} MB" -f ((Get-ChildItem $dst -Recurse | Measure-Object Length -Sum).Sum / 1MB)
& "$dst\tesseract.exe" --version
if ($LASTEXITCODE -ne 0) { throw 'Tesseract المنسوخ ما يشتغل' }

# فحص حقيقي: القارئ المنسوخ يقرا العربي (سطر موضوع من كتاب اختبار، بيانات وهمية)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$o = & "$dst\tesseract.exe" test\fixtures\ocr_ara_subject.png stdout -l ara --psm 6 --tessdata-dir assets\tessdata 2>$null
"قراءة الاختبار: $o"
if (-not ($o -match 'تعميم')) { throw 'القارئ ما قرا العربي باللابتوب' }
