param(
    [int]$Port = $(if ($env:E2E_SERVER_PORT) { [int]$env:E2E_SERVER_PORT } else { 18080 })
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$root = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$testResourcesDirectory = (Resolve-Path (Join-Path $root "src\test\resources")).Path
$e2eConfiguration = Join-Path $testResourcesDirectory "application-e2e.yml"

if (-not (Test-Path $e2eConfiguration -PathType Leaf)) {
    throw "Configuração E2E não encontrada: $e2eConfiguration"
}

# O spring-boot:test-run executa a aplicação com o runtime classpath de teste,
# incluindo target/test-classes. Isso permite iniciar o entry point E2E sem
# adicionar classes de suporte ao artefato de produção. A localização externa
# explícita garante que o mesmo profile, porta e isolamento usados no teste de
# contexto sejam usados também pelo servidor iniciado pelo Playwright.
$configurationDirectoryUri = [System.Uri]::new(
    $testResourcesDirectory + [System.IO.Path]::DirectorySeparatorChar
).AbsoluteUri

$env:E2E_SERVER_PORT = [string]$Port
$env:SERVER_PORT = [string]$Port
$env:SERVER_ADDRESS = "127.0.0.1"
$env:SPRING_PROFILES_ACTIVE = "e2e"
$env:SPRING_CONFIG_ADDITIONAL_LOCATION = "optional:$configurationDirectoryUri"

# O runtime E2E precisa ser determinístico mesmo quando a máquina do desenvolvedor
# possui flags SRDE_FEATURES_* definidas para testes manuais. Variáveis de ambiente
# têm precedência sobre application-e2e.yml, então fixamos explicitamente o conjunto
# sintético esperado pelo Playwright.
$env:SRDE_FEATURES_SPELLING_ENABLED = "true"
$env:SRDE_FEATURES_REFERENCES_ENABLED = "true"
$env:SRDE_FEATURES_TERMS_ENABLED = "false"
$env:SRDE_FEATURES_REWRITE_ENABLED = "false"
$env:SRDE_FEATURES_MARKETING_ENABLED = "false"
$env:SRDE_FEATURES_ORIGINAL_ENABLED = "false"
$env:SRDE_FEATURES_AUDIO_ENABLED = "false"
$env:SRDE_FEATURES_INDEX_ENABLED = "false"

Push-Location $root
try {
    & mvn `
        "-DskipTests" `
        "-Dspring-boot.run.main-class=br.com.senac.iaeditora.e2e.SrdeE2eApplication" `
        spring-boot:test-run
    if ($LASTEXITCODE -ne 0) {
        throw "Falha ao iniciar o SRDE no profile e2e. Código: ${LASTEXITCODE}"
    }
} finally {
    Pop-Location
}
