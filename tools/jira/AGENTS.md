# Instruções para agentes — Jira Agent Kit

Leia este arquivo antes de qualquer escrita no Jira.

## Fontes de configuração

A configuração efetiva é composta em camadas:

1. perfil organizacional: `profiles/senac-jira.profile.json`;
2. perfil versionado do projeto: `project-profile.json`;
3. configuração local e secreta: `agent-jira.local.json`.

Somente conexão, autenticação e privacidade são sobrescritas localmente. Regras de projeto, campos, proteções e descoberta permanecem versionadas. Credenciais e identificadores pessoais nunca entram nos perfis versionados.

## Entrada de trabalho

- Localize a issue informada.
- Caso não exista, proponha e crie uma nova issue sob o Epic correto.
- Caso exista, avalie sua prontidão antes de implementar.
- Refine título, descrição, critérios, dependências, estimativa e testes quando necessário.
- Análises podem refinar outras issues ainda não desenvolvidas.
- Após início de desenvolvimento, preserve o significado e o histórico já executado.
- Prefira cancelamento justificado ou substituição à exclusão.

## Itens institucionais do Epic

Estes títulos são sempre somente leitura:

- Catálogo de serviços;
- Arquitetura, Middleware e SI;
- Matriz de atendimento;
- Repasse de conhecimento.

Eles podem ser lidos, inclusive comentários e anexos permitidos pela exportação, para obter informações de ambiente, segurança, banco, DNS, RHSSO, acessos e dependências. Nunca os edite, transicione, atribua, comente, vincule automaticamente, cancele ou use como pai de novos itens.

## Contratos e workflow

- Nunca infira IDs de transição.
- Use descoberta e preflight online.
- Defina o público da entrega e o estado final antes de escrever as operações do contrato.
- Para entregas que geram valor perceptível ao usuário, use `deliveryAudience: "user-facing"` e pare em `Pronto para homologação`, para que o usuário possa validar e dar feedback.
- Para melhorias internas de arquitetura, engenharia, automação ou qualidade, use `deliveryAudience: "internal-technical"` e avance até `Pronto para produção` após as validações técnicas.
- Uma execução deve consolidar todas as transições necessárias até o estado final; não crie um contrato por etapa intermediária.
- Antes de sair de `Em desenvolvimento`, peça ao desenvolvedor que crie o Merge Request para a branch de destino e informe a referência real `!IID`. Registre-a em `recordDevelopmentEvidence`. Sem MR, limite o contrato a `executionTargetStatus: "Em desenvolvimento"` e declare `pendingEvidence: ["merge-request"]`.
- Antes de sair de `Em teste`, registre em `recordDevelopmentEvidence.tests` a descrição dos testes efetivamente executados e o resultado de cada um. Não use promessas, planos futuros ou nomes genéricos de suíte como evidência.
- Não solicite novo export de contexto ou capacidades entre transições intermediárias. Redescubra durante o Apply e só interrompa quando houver bloqueio real, validador desconhecido ou mudança externa de estado.
- Antes de cada transição, consulte novamente o estado e as transições disponíveis.
- Use `expectedStatus` ou `expectedStatuses` para proteger o ponto de partida.
- Interrompa no primeiro bloqueio real.
- Não publique enquanto existirem dependências operacionais pendentes.
- Toda transição exige Assignee explícito. Inclua `assignIssue` com `assignee: "@currentUser"` imediatamente antes de cada `transitionIssue`, exceto quando o preflight tiver confirmado que a issue já está atribuída ao próprio executor naquele ponto exato do plano.
- Em operações encadeadas, presuma que cada transição pode limpar o Assignee. Repita `assignIssue` antes da transição seguinte; não dependa da atribuição feita no início do contrato.
- Se a issue estiver sem responsável ou atribuída a outra pessoa, interrompa ou atribua corretamente antes de transicionar. Nunca avance uma issue com Assignee vazio.
- Use `@currentUser` em vez de inserir identificadores pessoais no contrato.
- Use ADF para textos no Jira Cloud. Em strings de contrato, cada linha vira um parágrafo; não insira linhas vazias entre títulos, parágrafos ou itens. Use uma única quebra de linha para separar blocos lógicos.
- Antes de aplicar, revise todas as operações que publicam texto na mesma issue. Cada fato deve aparecer uma única vez.
- `recordDevelopmentEvidence` é a fonte canônica para repositório, branch, MR, build, testes e documentação. Não repita essas evidências em `addComment` nem em `transitionIssue.comment`.
- Use `addComment` somente para contexto novo que não pertença à evidência técnica, como decisão de negócio, bloqueio, exceção ou orientação operacional.
- Use `transitionIssue.comment` apenas quando a transição exigir uma justificativa própria e não redundante; caso contrário, omita o campo.
- Não reaplique contratos concluídos; o ledger local bloqueia o mesmo SHA-256.

## Git e evidência

Antes de código, a issue deve existir e estar refinada. O agente fornece branch e título do MR com a chave Jira. O MR Draft nasce após o primeiro push para `desenvolvimento`. Quando o `!IID` não tiver sido informado, solicite-o antes de considerar o desenvolvimento concluído.

Use `recordDevelopmentEvidence` para registrar repositório, branch, destino e MR. Para tarefas sem alteração versionada, registre `notApplicableReason`.

## Execução recomendada

```powershell
.\tools\jira\invoke-jira-plan.ps1 `
    -InputFile .\jira-update\plano.local.json
```

O comando faz DryRun online, mostra o plano, pede confirmação e revalida cada operação durante o Apply. Use `-DryRun` para somente validar e `-Apply -NonInteractive` apenas em automações expressamente autorizadas.

## Privacidade e segurança

- Nunca coloque token, cabeçalho Authorization, e-mail ou account ID no contrato.
- Usuários ignorados permanecem legíveis apenas para preservar estado, mas não podem ser expostos ou modificados.
- Issues protegidas por chave ou título continuam somente leitura.
- Não sobrescreva campos existentes silenciosamente.
- Datas reais e derivadas precisam de evidência; previsões precisam de fonte confirmada.
