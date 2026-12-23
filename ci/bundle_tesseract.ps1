# قارئ العربي بدون إنترنت (قسم الأرشفة) باللابتوب: برنامج Tesseract يتنسخ جنب nexa.exe بمجلد tesseract.
# ملف اللغة العربية داخل البرنامج نفسه (assets/tessdata) فهنا بس البرنامج ومكتباته.
$ErrorActionPreference = 'Stop'
$dst = 'build\windows\x64\runner\Release\tesseract'
$src = "$env:ProgramFiles\Tesseract-OCR"
if (-not (Test-Path "$src\tesseract.exe")) { choco install tesseract --no-progress -y | Out-Null }
if (-not (Test-Path "$src\tesseract.exe")) { throw 'تعذّر تنصيب Tesseract' }
New-Item -ItemType Directory -Force -Path $dst | Out-Null
Copy-Item "$src\tesseract.exe" $dst -Force
Copy-Item "$src\*.dll" $dst -Force
& "$dst\tesseract.exe" --version
if ($LASTEXITCODE -ne 0) { throw 'Tesseract المنسوخ ما يشتغل' }
"{0:N1} MB" -f ((Get-ChildItem $dst -Recurse | Measure-Object Length -Sum).Sum / 1MB)
# فحص حقيقي: القارئ المنسوخ يقرا العربي (صورة سطر موضوع من كتاب اختبار، بيانات وهمية)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$o = & "$dst\tesseract.exe" test\fixtures\ocr_ara_subject.png stdout -l ara --psm 6 --tessdata-dir assets\tessdata 2>$null
"قراءة الاختبار: $o"
if (-not ($o -match 'تعميم')) { throw 'القارئ ما قرا العربي باللابتوب' }
