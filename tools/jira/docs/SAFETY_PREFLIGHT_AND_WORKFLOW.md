# Segurança, preflight e workflow

## Descobertas consolidadas

Permissões gerais não garantem a disponibilidade de uma transição. O workflow pode depender de Assignee, responsáveis, status do Epic pai, campos de tela e validadores ocultos. Algumas transições e automações também limpam o Assignee. Por isso, toda transição deve ser precedida por atribuição explícita a `@currentUser`, salvo confirmação online de que o próprio executor já é o Assignee naquele ponto exato do plano.

## Preflight

O preflight online verifica:

- projeto efetivo;
- proteções por chave e título;
- status atual esperado;
- existência da issue;
- transição realmente disponível naquele instante;
- tentativa de reexecutar uma transição cujo destino já é o estado atual;
- referências a usuários ignorados;
- contrato já aplicado pelo mesmo SHA-256.

O Apply repete a validação antes de cada operação. Isso permite várias etapas em um único comando sem confiar em um snapshot antigo. Antes de executar `transitionIssue`, o plano deve assegurar que a issue possui Assignee e que ele corresponde ao executor; Assignee vazio é bloqueio, não condição a ser tolerada.

## Limite

O Jira pode executar validadores que não aparecem integralmente nos metadados. Quando uma operação falhar, pare, leia a auditoria, diagnostique a regra e ajuste o plano; nunca repita cegamente.

## Escolha do estado-alvo

O estado-alvo é definido pela natureza da entrega, não pela conveniência do próximo passo disponível:

- mudanças com valor perceptível ao usuário param em `Pronto para homologação`, preservando sua oportunidade de validar e fornecer feedback;
- melhorias internas destinadas ao time técnico podem seguir até `Pronto para produção`, desde que testes, evidências e validações técnicas estejam concluídos.

Isso reduz contratos e exports sem reduzir controles. O Apply redescobre as transições antes de cada etapa e interrompe no primeiro bloqueio real.

## Gates que impedem avanço automático

- `Em desenvolvimento` → qualquer estado posterior exige uma referência real de Merge Request em `recordDevelopmentEvidence.mergeRequests`. O agente deve pedir o `!IID` e orientar a criação do MR; sem isso, a execução termina em `Em desenvolvimento`.
- `Em teste` → qualquer estado posterior exige `recordDevelopmentEvidence.tests`, com descrição dos testes efetivamente realizados e seus resultados.

Esses gates são validados localmente antes do DryRun online, evitando escrever estados que não possuem evidência suficiente.

## Produção

Estar em “Pronto para produção” não significa que a publicação aconteceu. Clients de autenticação, banco, secrets, variáveis, DNS, pipeline e demais dependências precisam estar concluídos e validados antes de avançar.

## DryRun de etapas encadeadas

Quando um plano contém várias transições para a mesma issue, apenas a primeira pode ser validada integralmente contra o estado atual do Jira. As etapas seguintes dependem do estado produzido pelas operações anteriores.

O DryRun online deve:

- validar integralmente a primeira operação disponível no estado atual;
- conferir se o `expectedStatus` das etapas seguintes coincide com o estado planejado;
- sinalizar que a consulta online dessas etapas foi adiada;
- não afirmar que validadores futuros já foram satisfeitos;
- revalidar cada operação imediatamente antes de aplicá-la;
- reaplicar `assignIssue` antes de cada transição encadeada quando a etapa anterior puder ter limpado o responsável;
- interromper no primeiro bloqueio sem tentar saltar a etapa.

Para permitir a simulação do encadeamento, transições intermediárias devem declarar `targetStatus`. O uso exclusivo de `transitionId` não informa ao DryRun qual será o próximo estado.
