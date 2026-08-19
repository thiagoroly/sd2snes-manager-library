# Guia prático de trabalho com agentes de IA

Este documento define o fluxo prático de colaboração com agentes quando o projeto não pode ser compartilhado por repositório externo público.

## Regra principal

Agentes devem trabalhar sempre sobre snapshot recente e entregar patch incremental. Evite pedir reescritas amplas sem contexto ou sem snapshot.

## Antes de iniciar um novo chat

Gere o pacote completo de contexto:

```powershell
.\tools\export-context.ps1
```

O pacote inclui o snapshot Git, o estado do Jira e as capabilities da mesma execução. Para diagnóstico isolado, use `export-git.ps1` ou `export-jira.ps1`.

Envie ao agente:

- `.zip` único produzido por `export-context.ps1`;
- descrição objetiva da tarefa;
- saída de teste anterior, se houver.

Peça para o agente começar lendo:

1. `docs/CONTEXTO_AGENTE.md`;
2. `docs/ESTADO_ATUAL.md`;
3. `docs/ARQUIVOS_CHAVE.md`;
4. documento específico da área.

## Entrega esperada de uma implementação

O agente deve entregar:

- patch único;
- contrato Jira declarativo quando a fase alterar o board;
- roteiro de teste na conversa;
- fixture DOCX quando a alteração depender de documento;
- resumo do que foi alterado;
- limitações de validação, se houver.

Não é necessário entregar ZIP do projeto inteiro.

## Entrega esperada de correção

Quando o usuário envia saída de teste com falha, o agente deve:

1. diagnosticar a falha com base na saída;
2. gerar patch corretivo incremental;
3. explicar critério de sucesso esperado;
4. atualizar testes/docs quando necessário.

## Encerramento de fase

Quando o usuário confirmar que a fase está validada, o agente deve gerar patch de fechamento contendo:

- limpeza/polimento;
- atualização dos docs;
- registro da validação observada;
- próxima fase recomendada.

## Aplicar patch

```powershell
.\tools\apply-patch.ps1
```

O script procura patches na pasta `patch` e tenta aplicar com diferentes níveis de `-p`.

## Revisar e aplicar atualização Jira

Toda atualização deve passar pelo plano interativo:

```powershell
.\tools\jira\invoke-jira-plan.ps1 `
    -InputFile .\jira-update\atualizacao.local.json
```

O comando valida online, pede confirmação e aplica no mesmo processo. As regras ficam em `tools/jira/AGENTS.md`.

## Como pedir uma nova fase REFERENCES

Modelo de pedido:

```text
Este é o pacote de contexto mais atual. Siga com a próxima fase da feature REFERENCES. Antes de implementar, leia CONTEXTO_AGENTE, ESTADO_ATUAL, ARQUIVOS_CHAVE, FLUXO_REFERENCES e QUALIDADE_E_TESTES. Entregue patch, fixture DOCX e roteiro de teste.
```

## Como enviar resultado de teste

Envie:

- DOCX revisado;
- texto colado da página de explicações;
- logs relevantes do painel admin;
- observação do que parece errado.

Para REFERENCES, os dados mais úteis são:

- `REFERENCES_MVP_SUMMARY`;
- total de `entries`, `flagged`, `autoApplied`;
- `titleEmphasisAutoApplied`;
- citações sem referência;
- referências sem citação;
- detalhes por `REF-001`, `REF-002`, etc.

## O que excluir de snapshots

- `.env`;
- secrets;
- `application-local.yml` com credenciais;
- documentos reais;
- arquivos temporários grandes;
- runtimes locais em `.tools`;
- relatórios, traces, vídeos, screenshots e downloads gerados por testes E2E;
- logs completos com payload sensível;
- certificados/chaves.

## Boas práticas

- Uma tarefa por patch.
- Um contrato Jira por recorte funcional do patch.
- Executar DryRun antes de qualquer escrita no Jira.
- Preferir mudanças pequenas e testáveis.
- Pedir fixture sintética para regra documental nova.
- Confirmar que o patch aplica limpo.
- Rodar testes relevantes localmente.
- Atualizar documentação dona do assunto.
- Manter histórico longo fora da conversa quando já estiver consolidado nos docs.

## Antipadrões

- Enviar apenas trechos soltos de código quando a mudança depende do contexto.
- Pedir ao agente para “refazer tudo” sem restrição.
- Aceitar patch que altera segurança sem teste de login.
- Aceitar mudança em REFERENCES sem regressão.
- Misturar refatoração documental com feature funcional grande no mesmo patch.
