$outDir = "corpus_current"
New-Item -ItemType Directory -Force $outDir | Out-Null
$skip = "\\(corpus_current|corpus_big|corpus_failed|decomp_out|decomp_out_baseline|decompiler_dev|_old_build|node_modules|zig-lib|\.git)\\"

foreach ($arg in $args) {
    $want = $arg -replace '\.mch$', ''
    $hits = @()
    if (Test-Path "$want.mch") {
        $hits = @(Get-Item "$want.mch")
    } else {
        $leaf = Split-Path $want -Leaf
        $hits = @(Get-ChildItem -Recurse -Filter "$leaf.mch" | Where-Object { $_.FullName -notmatch $skip })
    }
    if ($hits.Count -eq 0) {
        Write-Host "FAIL  $arg (no such file)" -ForegroundColor Red
        continue
    }
    if ($hits.Count -gt 1) {
        Write-Host "FAIL  $arg (several files match, give a path):" -ForegroundColor Red
        $hits | ForEach-Object { Write-Host "        $($_.FullName)" }
        continue
    }

    $f = $hits[0]
    $rel = $f.FullName.Substring((Get-Location).Path.Length + 1)
    $name = ($rel -replace '\.mch$', '') -replace '[\\/]', '__'
    $out = Join-Path $outDir $name

    Remove-Item "$out.ll" -ErrorAction SilentlyContinue
    & python mocha_compile.py $f.FullName $out 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0 -and (Test-Path "$out.ll")) {
        Write-Host "OK    $name" -ForegroundColor Green
        Remove-Item "$out.exe" -ErrorAction SilentlyContinue
    } else {
        Write-Host "FAIL  $name" -ForegroundColor Red
    }
}