# Reads a FastMM event log and fails (exit 1) when it holds anything that is not listed in
# expected.txt: leaks at exit and memory errors alike. Prints those blocks without the
# memory dump.
param([string]$Log, [string]$Expected)
$text = Get-Content -Raw $Log
$blocks = [regex]::Split($text, '(?m)^-{20,}.*$') | Where-Object { $_.Trim() }
$patterns = @(Get-Content $Expected | Where-Object { $_ -and -not $_.StartsWith('#') })
$bad = @()
foreach ($b in $blocks) {
  if ($b -match 'This application has leaked memory') { continue }      # the summary
  $known = $false
  foreach ($p in $patterns) { if ($b -match $p) { $known = $true; break } }
  if (-not $known) { $bad += $b }
}
if ($bad.Count -gt 0) {
  foreach ($b in $bad) {
    foreach ($line in ($b.Trim() -split "`r?`n")) {
      if ($line -match '^Current memory dump') { break }
      $line
    }
    ''
  }
  Write-Host ("{0} unexpected block(s) in {1}" -f $bad.Count, $Log)
  exit 1
}
Write-Host ("FastMM: nothing unexpected in {0} ({1} known Indy block(s) ignored)" -f $Log, ($blocks.Count - 1))
exit 0
