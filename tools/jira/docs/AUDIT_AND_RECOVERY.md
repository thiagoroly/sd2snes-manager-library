# Auditoria e recuperação

## Saídas locais

- `_jira_updates_applied/`: auditorias detalhadas de sucesso ou falha;
- `_jira_state/applied-contracts.json`: ledger compacto de SHA-256 aplicados;
- `_jira_export/`: contexto e descoberta temporários;
- `jira-update/`: planos locais pendentes.

As pastas são ignoradas pelo Git. `_jira_state` não deve ser limpo junto com exportações temporárias, pois impede a reaplicação acidental do mesmo contrato.

## Falha parcial

Operações Jira não são uma transação única. Quando a operação N falha, as anteriores podem ter sido aplicadas. Leia a auditoria parcial, redescubra o estado e gere um novo contrato apenas para o restante. Não reexecute o plano completo.

## Reaplicação excepcional

`-AllowReplay` existe somente para recuperação revisada. Antes de usá-lo, confirme que comentários, trabalho, vínculos, criações e transições são idempotentes ou já foram removidos do novo plano.
