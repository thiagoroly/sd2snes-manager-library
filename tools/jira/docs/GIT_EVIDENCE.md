# Evidência de desenvolvimento no Git

## Sequência

1. localizar, criar ou refinar a issue;
2. obter a chave Jira;
3. criar a branch antes da primeira alteração;
4. publicar após o primeiro commit válido;
5. criar imediatamente MR Draft para `desenvolvimento`;
6. informar o `!IID` ao agente;
7. registrar a evidência no Jira.

Exemplo:

```text
feature/PROJETO-123-autenticacao-rhsso
Draft: PROJETO-123 — Implementar autenticação RHSSO
```

## Contrato

```json
{
  "operation": "recordDevelopmentEvidence",
  "issueKey": "PROJETO-123",
  "repository": "grupo/projeto",
  "branch": "feature/PROJETO-123-autenticacao-rhsso",
  "targetBranch": "desenvolvimento",
  "mergeRequests": [
    { "reference": "!42", "role": "principal", "status": "draft" }
  ]
}
```

Quando o desenvolvedor não informar o MR, o agente deve orientar a criação do Merge Request para a branch de destino e solicitar a referência real `!IID`. Até que ela exista, o contrato pode avançar somente até `Em desenvolvimento`, usando `executionTargetStatus: "Em desenvolvimento"` e `pendingEvidence: ["merge-request"]`. Trabalhos sem alteração versionada usam `notApplicableReason`; alterações em manifests, scripts, configuração ou documentação versionada continuam exigindo MR.

## Testes executados

Quando o plano atravessa a etapa `Em teste`, `recordDevelopmentEvidence` deve incluir `tests`. Cada item informa ao menos o que foi testado e o resultado observado:

```json
"tests": [
  {
    "description": "Validação estrutural e TypeScript E2E",
    "command": ".\tools\e2e\validate-e2e-structure.ps1",
    "result": "Concluída com sucesso"
  },
  {
    "description": "Fluxos Playwright da fundação E2E",
    "result": "5 aprovados e 1 diagnóstico opt-in ignorado"
  }
]
```

O agente deve descrever testes efetivamente realizados; não substitua evidência por uma estratégia futura de testes.

## Evidência como fonte única

`recordDevelopmentEvidence` é o registro canônico para repositório, branch, destino, MR, implementação, build, testes e documentação. Depois de incluí-lo no plano:

- não replique o mesmo resumo em `addComment`;
- não repita build, testes, merge ou MR em `transitionIssue.comment`;
- omita o comentário da transição quando ele apenas disser que o desenvolvimento ou a homologação foi concluído;
- use outro comentário somente para uma decisão, exceção, bloqueio ou orientação que não faça parte da evidência técnica.

Uma integração futura com pipeline poderá obter repositório, branch, MR e resultado automaticamente a partir das variáveis do GitLab, sem dispensar critérios funcionais e de homologação.
