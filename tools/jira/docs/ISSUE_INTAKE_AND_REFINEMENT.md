# Entrada, refinamento e reorganização do backlog

## Prontidão

Antes do código, verifique objetivo, contexto, escopo, critérios de aceite, dependências, estratégia de testes e estimativa quando aplicável. A issue pode estar:

- pronta para desenvolvimento;
- pronta após pequenos ajustes;
- necessitando refinamento;
- bloqueada;
- ainda inexistente.

O agente propõe a versão enriquecida e solicita uma única confirmação no plano interativo.

## Refinamento transversal

Análises de uma tarefa podem melhorar outros itens ainda não desenvolvidos. Eles podem receber novo título, descrição, prioridade, estimativa, dependências, divisão ou consolidação.

Antes de alterar, procure sinais de trabalho já iniciado: commits, branch, MR, comentários, tempo, deploy ou testes. Após início de desenvolvimento, preserve o histórico; mova trabalho adicional para novos itens e explique a mudança.

## Divisão e cancelamento

Use subtarefas quando as partes têm implementação ou teste próprios, mas continuam subordinadas ao mesmo resultado. Use histórias separadas para entregas independentes. Checklists servem a passos pequenos e inseparáveis.

Prefira cancelamento com comentário e vínculo de substituição. Exclusão automática não é permitida, salvo correção imediata de item criado por engano na própria execução, sem atividade, e com confirmação explícita.
