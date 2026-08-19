# Ciclo de desenvolvimento com agentes

## Entrada

O trabalho pode começar por uma issue existente ou por um objetivo ainda não registrado. O agente localiza o item, avalia sua prontidão e propõe refinamento ou criação quando necessário.

## Preparação Git

Depois de obter a chave Jira, o agente informa:

- nome exato da branch;
- branch de destino;
- título do Merge Request;
- momento do primeiro push;
- momento de criação do MR.

Padrão:

```text
feature/CHAVE-123-resumo-curto
Draft: CHAVE-123 — Título da tarefa
```

Prefixos usuais: `feature`, `fix`, `refactor`, `chore`, `docs` e `spike`. O MR Draft deve ser criado logo após o primeiro push para `desenvolvimento`. Antes de encerrar o desenvolvimento, o agente solicita a referência `!IID` caso ainda não tenha sido informada.

## Execução e evidências

Durante o trabalho, o agente pode refinar outros itens ainda não desenvolvidos quando a análise revelar dependências, sobreposição ou melhor decomposição. O backlog é mutável; o histórico já executado deve permanecer rastreável.

Cada etapa registrada no Jira precisa de evidência proporcional:

- refinamento: escopo, critérios, dependências e plano;
- desenvolvimento: código, MR, build e testes;
- teste: cenários e resultados;
- homologação: aceite e ambiente correspondente;
- produção: publicação efetiva e dependências operacionais concluídas.

## Entrega

O agente entrega patch incremental, roteiro de teste, fixtures quando aplicáveis, atualização documental e plano Jira revisável. O fluxo Jira deve usar uma única execução interativa para validar, confirmar e aplicar múltiplas operações sequenciais com redescoberta entre transições.
