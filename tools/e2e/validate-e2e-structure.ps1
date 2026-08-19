param(
    [switch]$SkipNodeValidation
)

. (Join-Path $PSScriptRoot "common-e2e.ps1")
$root = Get-SrdeRepositoryRoot
$e2e = Join-Path $root "e2e"

$required = @(
    "e2e\package.json",
    "e2e\package-lock.json",
    "e2e\playwright.config.ts",
    "e2e\tsconfig.json",
    "e2e\AGENTS.md",
    "e2e\fixtures\test.ts",
    "e2e\fixtures\documento-ortografia.docx.base64.txt",
    "e2e\support\global-setup.ts",
    "e2e\tests\seed.spec.ts",
    "e2e\tests\identity-and-features.spec.ts",
    "e2e\tests\upload-validation.spec.ts",
    "e2e\tests\review-download.spec.ts",
    "e2e\tests\diagnostic-artifacts.spec.ts",
    "tools\e2e\start-srde-e2e.ps1",
    "tools\e2e\show-e2e-report.ps1",
    "tools\e2e\verify-failure-artifacts.ps1",
    "src\test\resources\application-e2e.yml",
    "src\test\java\br\com\senac\iaeditora\e2e\SrdeE2eApplication.java",
    "src\test\java\br\com\senac\iaeditora\e2e\E2eProfileConfiguration.java",
    "src\test\java\br\com\senac\iaeditora\e2e\E2eReadinessController.java",
    "src\test\java\br\com\senac\iaeditora\e2e\E2eProfileContextTest.java"
)

$missing = @($required | Where-Object { -not (Test-Path (Join-Path $root $_)) })
if ($missing.Count -gt 0) {
    throw "Estrutura E2E incompleta: $($missing -join ', ')"
}

$startScriptPath = Join-Path $root "tools\e2e\start-srde-e2e.ps1"
$startScript = Get-Content $startScriptPath -Raw
$requiredStartupMarkers = @(
    "application-e2e.yml",
    "SPRING_CONFIG_ADDITIONAL_LOCATION",
    "SERVER_ADDRESS",
    "SERVER_PORT",
    "spring-boot.run.main-class=br.com.senac.iaeditora.e2e.SrdeE2eApplication",
    "spring-boot:test-run"
)
$missingStartupMarkers = @($requiredStartupMarkers | Where-Object { -not $startScript.Contains($_) })
if ($missingStartupMarkers.Count -gt 0) {
    throw "Bootstrap E2E não garante configuração e porta determinísticas: $($missingStartupMarkers -join ', ')"
}

$legacyFixturePath = Join-Path $root "e2e\fixtures\documento-ortografia.docx.base64"
if (Test-Path $legacyFixturePath) {
    throw "Fixture legada sem extensão textual ainda presente: $legacyFixturePath"
}

$snapshotScriptPath = Join-Path $root "tools\export-git.ps1"
$snapshotScript = Get-Content $snapshotScriptPath -Raw
$requiredSnapshotExclusions = @(
    '".tools"',
    '"playwright-report"',
    '"test-results"',
    '"blob-report"',
    '".generated"',
    '".auth"'
)
$missingSnapshotExclusions = @($requiredSnapshotExclusions | Where-Object { -not $snapshotScript.Contains($_) })
if ($missingSnapshotExclusions.Count -gt 0) {
    throw "Snapshot para agentes pode incluir artefatos E2E gerados: $($missingSnapshotExclusions -join ', ')"
}

$forbiddenPatterns = @(
    @{ Pattern = "waitForTimeout\s*\("; Message = "waitForTimeout não é permitido" },
    @{ Pattern = "Thread\.sleep\s*\("; Message = "Thread.sleep não é permitido" },
    @{ Pattern = "https://srde\."; Message = "A suíte não pode apontar para produção" }
)

$sourceFiles = Get-ChildItem $e2e -Recurse -File -Include *.ts,*.md,*.json |
    Where-Object { $_.FullName -notmatch "node_modules|playwright-report|test-results" }
$directPlaywrightTestImports = Get-ChildItem (Join-Path $e2e "tests") -File -Filter *.ts |
    Select-String -Pattern '@playwright/test'
if ($directPlaywrightTestImports) {
    throw "Specs devem importar a fixture de isolamento em e2e/fixtures/test.ts."
}
foreach ($rule in $forbiddenPatterns) {
    $ruleMatches = $sourceFiles | Select-String -Pattern $rule.Pattern
    if ($ruleMatches) {
        throw "$($rule.Message): $((($ruleMatches.Path | Select-Object -Unique) -join ", "))"
    }
}

if (-not $SkipNodeValidation) {
    Assert-Node22
    if (-not (Test-Path (Join-Path $e2e "node_modules"))) {
        throw "Dependências ausentes. Execute install-e2e.ps1 antes da validação TypeScript."
    }
    Push-Location $e2e
    try {
        Invoke-NpmCommand -Arguments @("run", "test:types")
    } finally {
        Pop-Location
    }
}

Write-Host "[OK] Estrutura, políticas e TypeScript E2E validados." -ForegroundColor Green
