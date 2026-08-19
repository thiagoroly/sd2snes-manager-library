# Jira Agent Kit — módulo local

Integração local, declarativa e reutilizável entre agentes de IA e Jira. O runtime do SRDE não acessa o Jira.

## Comando principal

```powershell
.\tools\jira\invoke-jira-plan.ps1 -InputFile .\jira-update\plano.local.json
```

O orquestrador:

1. valida o contrato e sua política de estado-alvo;
2. consulta o Jira sem escrever;
3. valida proteções, status e transições atuais;
4. apresenta todas as operações;
5. pede confirmação;
6. aplica sequencialmente, revalidando cada etapa;
7. interrompe no primeiro bloqueio;
8. grava auditoria e ledger antirreexecução.

## Estado-alvo e quantidade de contratos

Contratos com transições devem declarar `deliveryAudience` e `finalTargetStatus`. O padrão do projeto é:

- `user-facing` → `Pronto para homologação`, preservando validação e feedback do usuário;
- `internal-technical` → `Pronto para produção`, para melhorias internas já validadas tecnicamente.

O contrato deve conter o caminho completo até esse alvo. Estados intermediários são etapas da mesma execução, não motivo para novos contratos ou novos exports.

A exceção é o gate de evidência do desenvolvimento: sem Merge Request real, o plano pode chegar apenas a `Em desenvolvimento`. O contrato mantém o destino real em `finalTargetStatus`, usa `executionTargetStatus: "Em desenvolvimento"` e declara `pendingEvidence: ["merge-request"]`. Para sair de `Em teste`, a evidência deve listar os testes executados e seus resultados.

## Estrutura

| Caminho | Finalidade |
| --- | --- |
| `AGENTS.md` | Regras obrigatórias para agentes. |
| `profiles/senac-jira.profile.json` | Peculiaridades organizacionais reutilizáveis. |
| `project-profile.json` | Mapeamentos e proteções deste projeto. |
| `agent-jira.local.json` | URL, autenticação e usuários ignorados; não versionado. |
| `schemas/` | Contratos formais. |
| `docs/` | Autoria, refinamento, evidências, segurança e auditoria. |
| `invoke-jira-plan.ps1` | DryRun, confirmação e Apply em uma execução. |

Os scripts legados em `tools/` continuam disponíveis como base e compatibilidade.

## Descoberta de capacidades

`tools/discover-jira-capabilities.ps1` usa `mainEpic` do perfil do projeto para descobrir automaticamente o próprio Epic e todos os seus filhos diretos antes de consultar transições e metadados de edição. As listas `transitionIssueKeys` e `editMetadataIssueKeys` permanecem disponíveis apenas para acrescentar issues fora desse Epic; não é necessário atualizá-las quando uma nova Story é criada sob o Epic principal.

## Teste local do kit

```powershell
.\tools\jira\test-jira-tooling.ps1
```

O teste não acessa a rede; valida a composição dos perfis, as proteções institucionais e a leitura dos JSONs versionados.
