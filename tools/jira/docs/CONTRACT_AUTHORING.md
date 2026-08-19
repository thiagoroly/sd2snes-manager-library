# Autoria de contratos

## Princípio

O contrato descreve um plano revisável. Ele pode combinar criação, refinamento, comentários, evidências, responsáveis, vínculos e múltiplas transições efetivamente cumpridas.

Operações são executadas sequencialmente. Antes de cada escrita o aplicador consulta novamente a issue; transições são redescobertas no estado atual.

## Defina primeiro o estado final

Todo contrato que contém transições deve declarar:

```json
{
  "deliveryAudience": "user-facing",
  "finalTargetStatus": "Pronto para homologação"
}
```

A política deste projeto possui dois destinos seguros:

| Tipo de entrega | `deliveryAudience` | Estado final |
| --- | --- | --- |
| Valor perceptível ao usuário, sujeito a validação e feedback | `user-facing` | `Pronto para homologação` |
| Melhoria interna de arquitetura, engenharia, automação ou qualidade | `internal-technical` | `Pronto para produção` |

O estado final não autoriza pular testes, evidências ou validadores do workflow. Ele define até onde o mesmo contrato deve avançar depois que cada etapa estiver comprovadamente cumprida.

Regras de planejamento:

- escolha o público e o alvo antes de gerar as operações;
- inclua todas as transições intermediárias no mesmo contrato;
- declare `expectedStatus` e `targetStatus` em cada transição;
- não pare em `Pronto para teste`, `Em teste` ou outro estado intermediário apenas para pedir novo export;
- `Em desenvolvimento` é a única parada intermediária permitida quando ainda não existe Merge Request: mantenha `finalTargetStatus` no destino real, declare `executionTargetStatus: "Em desenvolvimento"` e `pendingEvidence: ["merge-request"]`;
- solicite nova descoberta somente quando o Apply encontrar bloqueio real, campo obrigatório desconhecido ou alteração externa do workflow.

## Proteção de estado

Use:

```json
{
  "operation": "transitionIssue",
  "issueKey": "PROJETO-10",
  "expectedStatus": "Em desenvolvimento",
  "targetStatus": "Pronto para teste"
}
```

Quando mais de um estado de origem for legítimo, use `expectedStatuses`.

## Usuário autenticado

Use `@currentUser` em atribuições e campos lógicos:

```json
{
  "operation": "updateIssue",
  "issueKey": "PROJETO-10",
  "testOwner": "@currentUser"
}
```

Os nomes lógicos dependem de `fieldMappings`: `refinementOwner`, `developmentOwner`, `testOwner`, `homologationOwner` e `productionOwner`.

## Assignee obrigatório nas transições

Nenhuma issue pode ser transicionada com Assignee vazio. O contrato deve garantir a atribuição ao executor antes de cada mudança de estado:

```json
{
  "operation": "assignIssue",
  "issueKey": "PROJETO-10",
  "assignee": "@currentUser"
},
{
  "operation": "transitionIssue",
  "issueKey": "PROJETO-10",
  "expectedStatus": "Backlog",
  "targetStatus": "Pronto para refinamento"
}
```

Regras obrigatórias:

- coloque `assignIssue` imediatamente antes de cada `transitionIssue`;
- só omita essa operação quando o preflight online tiver confirmado que o Assignee já é o próprio executor imediatamente antes da transição;
- em transições encadeadas, repita a atribuição entre as etapas, porque o workflow ou uma automação pode limpar o campo;
- não presuma que `developmentOwner`, `refinementOwner` ou outro campo lógico substitui o Assignee do Jira;
- se a atribuição falhar, interrompa o plano antes da transição.

## Campos de transição

```json
{
  "operation": "transitionIssue",
  "issueKey": "PROJETO-10",
  "transitionId": "231",
  "targetStatus": "Em produção",
  "transitionFields": {
    "customfield_10202": { "id": "10506" }
  }
}
```

Mesmo quando a API marca um campo como opcional, regras ocultas podem exigir valor em execução. O preflight reduz riscos, mas não promete conhecer todos os validadores internos.

## Múltiplas etapas

Uma execução pode conter várias operações e transições. Inclua novamente `assignIssue` antes de cada transição encadeada, além dos campos que o workflow possa limpar entre etapas. Não declare como cumprida uma etapa sem evidência.

Por padrão, a última operação `transitionIssue` deve terminar em `finalTargetStatus`. Quando o MR ainda não existe, `executionTargetStatus` pode interromper a execução em `Em desenvolvimento`; o destino real continua declarado em `finalTargetStatus` e `pendingEvidence` deve registrar `merge-request`.

## Gates de evidência

Para sair de `Em desenvolvimento`, inclua antes da transição uma operação `recordDevelopmentEvidence` para a mesma issue com ao menos um Merge Request real:

```json
{
  "operation": "recordDevelopmentEvidence",
  "issueKey": "PTI2310-149",
  "repository": "grupo/srde",
  "branch": "feature/PTI2310-149-e2e",
  "targetBranch": "desenvolvimento",
  "mergeRequests": [
    { "reference": "!149", "status": "draft" }
  ]
}
```

O agente deve pedir ao desenvolvedor a criação do MR e a referência `!IID`; não invente nem deduza o número. Sem essa informação, o contrato não pode sair de `Em desenvolvimento`.

Para sair de `Em teste`, a mesma evidência deve descrever os testes realmente executados e os resultados:

```json
"tests": [
  {
    "description": "Build completo do backend",
    "command": "mvn clean package",
    "result": "Concluído com sucesso"
  },
  {
    "description": "Suíte E2E Playwright do fluxo principal",
    "result": "5 testes aprovados e 1 diagnóstico opt-in ignorado"
  }
]
```

Não registre como teste realizado uma atividade apenas planejada. A descrição deve permitir compreender o que foi validado e qual foi o resultado.

## Higiene de texto em ADF

No Jira Cloud, o aplicador converte cada linha da string em um parágrafo ADF. Uma linha vazia também se torna um parágrafo vazio e pode produzir grandes espaços visuais.

Regras obrigatórias:

- normalize o texto para `\n`;
- remova espaços no início e no fim de cada linha;
- não use `\n\n` ou sequências maiores;
- use exatamente uma quebra de linha entre título, conteúdo e itens;
- não crie linhas vazias para simular espaçamento; o próprio Jira já separa os parágrafos;
- revise a visualização do DryRun antes do Apply.

Exemplo correto:

```json
{
  "operation": "updateIssue",
  "issueKey": "PROJETO-10",
  "description": "Contexto\nTexto do contexto.\nObjetivo\nTexto do objetivo.\nCritérios de aceite\n- Primeiro critério.\n- Segundo critério."
}
```

Evite:

```json
{
  "description": "Contexto\n\n\nTexto do contexto."
}
```

## Unicidade e responsabilidade das informações

Antes de finalizar um contrato, agrupe por issue todas as operações capazes de publicar texto: `updateIssue`, `recordDevelopmentEvidence`, `addComment`, `transitionIssue.comment` e comentários de `logWork`. Classifique cada informação e escolha um único destino.

| Informação | Destino preferencial |
| --- | --- |
| Objetivo, escopo e critérios vigentes | `updateIssue` |
| Repositório, branch, MR, build, testes e documentação | `recordDevelopmentEvidence` |
| Decisão de negócio, bloqueio, exceção ou orientação operacional nova | `addComment` |
| Justificativa exclusiva da mudança de status | `transitionIssue.comment` |
| Atividade e tempo efetivamente trabalhados | `logWork` |

Regras de deduplicação:

- um fato deve ser publicado uma única vez na mesma execução;
- não combine `recordDevelopmentEvidence` com um `addComment` ou comentário de transição que apenas reescreva build, testes, MR ou merge;
- quando a evidência já estiver no card, uma transição normalmente não precisa de comentário;
- correções de conteúdo vigente devem atualizar o campo correspondente, não acrescentar um novo comentário repetindo a versão correta;
- quando um comentário redundante já existir e a ferramenta não oferecer exclusão segura, não crie um terceiro comentário de correção; trate a remoção manualmente e preserve o contrato seguinte sem redundância.

Checklist antes do Apply:

1. há alguma string com duas ou mais quebras consecutivas?
2. mais de uma operação publica o mesmo MR, build, teste, status ou conclusão?
3. o comentário de transição acrescenta informação realmente exclusiva?
4. o `addComment` contém contexto que não cabe em descrição, evidência ou trabalho?
5. a saída do DryRun está legível e sem parágrafos vazios?
