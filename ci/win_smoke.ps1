# تشغيل حقيقي للنسخة المبنية قبل نشرها: تُفتح، ترسم، يكتمل الفتح، وتُغلق بلا بقايا. الفشل يوقف النشر.
param([string]$Dir = 'build\windows\x64\runner\Release')
$ErrorActionPreference = 'Stop'
$app = (Resolve-Path $Dir).Path
$log = "$env:APPDATA\com.nexa\nexa\startup.log"
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
foreach ($k in 1..3) {
  if (Test-Path $log) { Remove-Item $log -Force }
  $p = Start-Process "$app\NEXA.exe" -WorkingDirectory $app -PassThru
  $ok = $false
  foreach ($i in 1..60) {
    Start-Sleep -Milliseconds 500; $p.Refresh()
    if ($p.HasExited) { throw "البرنامج أُغلق وحده عند الفتح (الرمز $($p.ExitCode))" }
    if ($p.MainWindowHandle -ne 0 -and (Test-Path $log) -and ((Get-Content $log -Raw -Encoding utf8) -match 'فُتح البرنامج')) { $ok = $true; break }
  }
  if (-not $ok) { throw 'لم يكتمل فتح البرنامج خلال 30 ثانية' }
  Start-Sleep 4
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $i = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($i); $g.CopyFromScreen(0, 0, 0, 0, $i.Size)
  $seen = @{}
  for ($x = 20; $x -lt $b.Width - 20; $x += 7) { for ($y = 60; $y -lt $b.Height - 60; $y += 7) { $seen[$i.GetPixel($x, $y).ToArgb()] = 1 } }
  $g.Dispose(); $i.Dispose()
  Write-Host "تشغيل ${k}: ألوان الشاشة $($seen.Count)، مكبرة"
  if ($seen.Count -lt 25) { throw "الشاشة فارغة: $($seen.Count) لون فقط" }
  $p.CloseMainWindow() | Out-Null
  if (-not $p.WaitForExit(6000)) { throw 'البرنامج بقي في الخلفية بعد إغلاق نافذته' }
}
Get-Content $log -Encoding utf8
