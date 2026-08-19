# Referência operacional detalhada do Jira Agent Kit

Este documento define o fluxo local e genérico para sincronizar o contexto de desenvolvimento com o Jira sem acoplar o Jira ao runtime da aplicação.

## Objetivos

- fornecer ao agente um retrato atual do código e do board;
- transformar refinamentos descobertos durante a implementação em operações Jira revisáveis;
- evitar atualização manual duplicada entre documentação, código e Jira;
- manter credenciais fora do repositório;
- exigir revisão humana antes de qualquer escrita no Jira;
- permitir reutilização em outros projetos, boards e repositórios.

## Princípios

1. A integração roda somente por scripts locais.
2. O Spring Boot não consulta nem altera o Jira.
3. O token nunca é salvo no JSON de configuração.
4. A exportação é somente leitura.
5. O comando recomendado faz DryRun online, pede confirmação e aplica no mesmo processo.
6. O Apply revalida cada operação e interrompe no primeiro bloqueio.
7. Cada execução aplicada gera auditoria e ledger antirreexecução locais.
8. Um plano pode refletir várias etapas efetivamente cumpridas no mesmo recorte de trabalho.

## Arquivos

| Arquivo | Responsabilidade |
| --- | --- |
| `tools/jira-common.ps1` | Funções compartilhadas de autenticação, HTTP, JSON e compatibilidade. |
| `tools/export-context.ps1` | Interface principal; gera um ZIP único com snapshot Git, contexto Jira, capabilities e manifesto. |
| `tools/export-git.ps1` | Exporta isoladamente o snapshot seguro do repositório em um ZIP. |
| `tools/export-jira.ps1` | Orquestra contexto e capabilities Jira e gera um ZIP único para diagnóstico. |
| `tools/export-jira-context.ps1` | Exporta projeto, tipos de issue, campos customizados, vínculos, board, sprints quando aplicáveis e issues. |
| `tools/discover-jira-capabilities.ps1` | Descobre permissões, campos obrigatórios, transições e metadados de edição sem alterar o Jira. |
| `tools/apply-jira-update.ps1` | Motor de validação, preflight e aplicação declarativa. |
| `tools/jira/invoke-jira-plan.ps1` | Orquestra DryRun online, confirmação e Apply em uma execução. |
| `tools/jira/project-profile.json` | Configuração versionada específica do projeto. |
| `tools/jira/profiles/senac-jira.profile.json` | Política organizacional reutilizável. |
| `tools/jira/agent-jira.local.example.json` | Modelo de configuração sem credenciais. |
| `tools/jira/jira-update.example.json` | Exemplo de contrato de escrita. |
| `tools/jira/agent-jira.local.json` | Configuração local real; não deve ser versionada. |
| `_context_export/` | Pacotes ZIP consolidados e individuais; não versionados. |
| `_jira_export/` | Saídas dos exportadores Jira especializados quando executados diretamente; não versionadas. |
| `_jira_updates_applied/` | Auditorias locais de operações aplicadas ou parcialmente aplicadas. |

## 1. Configuração local

Copie o exemplo:

```powershell
Copy-Item .\tools\jira\agent-jira.local.example.json .\tools\jira\agent-jira.local.json
```

Edite apenas o arquivo local.

### Campos principais

```json
{
  "baseUrl": "https://jira.exemplo.interno",
  "projectKey": "SRDE",
  "boardId": 123,
  "restApiPath": "/rest/api/2",
  "agileApiPath": "/rest/agile/1.0",
  "searchPath": "/rest/api/2/search",
  "contentFormat": "adf"
}
```

- `baseUrl`: endereço base, sem barra final.
- `projectKey`: chave do projeto.
- `boardId`: opcional. Quando ausente, projeto e issues continuam sendo exportados.
- `restApiPath`: normalmente `/rest/api/2` em Jira Server/Data Center e integrações compatíveis.
- `agileApiPath`: API do Jira Software.
- `searchPath`: endpoint legado de pesquisa JQL, mantido para compatibilidade com Jira Data Center e instalações antigas.
- `enhancedSearchPath`: endpoint paginado por `nextPageToken`, usado pelo Jira Cloud atual.
- `searchMode`: `auto` tenta a busca aprimorada e recua para a busca legada quando o endpoint não existe; também aceita `enhanced` ou `legacy`.
- `contentFormat`: manter `adf` no Jira Cloud; texto de contratos é convertido para Atlassian Document Format pelo aplicador.
- `assigneeIdentifier`: geralmente `name` em Jira Server/Data Center ou `accountId` em Jira Cloud.

O ID do board costuma aparecer na URL:

```text
.../boards/123
...RapidBoard.jspa?rapidView=123
```

### Autenticação

#### Basic

```json
"authentication": {
  "type": "basic",
  "username": "usuario@exemplo.com.br",
  "tokenEnvVar": "JIRA_API_TOKEN"
}
```

Defina a credencial apenas na sessão atual:

```powershell
$env:JIRA_API_TOKEN = "SEU_TOKEN_OU_SENHA_DE_APLICACAO"
```

Para persistir no perfil do usuário do Windows:

```powershell
[Environment]::SetEnvironmentVariable(
    "JIRA_API_TOKEN",
    "SEU_TOKEN_OU_SENHA_DE_APLICACAO",
    "User"
)
```

Feche e abra o terminal após persistir a variável. Não registre o valor em commits, prints, logs ou conversas.

#### Bearer/PAT

```json
"authentication": {
  "type": "bearer",
  "tokenEnvVar": "JIRA_API_TOKEN"
}
```

#### Sem autenticação adicional

Somente quando a infraestrutura já autentica a chamada por outro mecanismo:

```json
"authentication": {
  "type": "none"
}
```

## 2. Exportação do contexto

Execute:

```powershell
.\tools\export-jira-context.ps1
```

Ou indique outro arquivo:

```powershell
.\tools\export-jira-context.ps1 `
    -ConfigFile .\tools\jira\agent-jira.local.json `
    -MaxIssues 100
```

Saídas:

```text
_jira_export/
  srde-jira-context-AAAAMMDD-HHMMSS.json
  srde-jira-context-AAAAMMDD-HHMMSS.md
  srde-jira-context-AAAAMMDD-HHMMSS-report.txt
```

O JSON é a fonte estruturada. O Markdown facilita revisão humana e leitura pelo agente. O relatório apresenta contagens.

A exportação tenta incluir:

- dados do projeto e tipos de issue;
- catálogo de campos customizados;
- tipos de vínculo;
- board e, para boards Scrum, sprints ativas/futuras;
- resumo, descrição e critérios de aceite;
- status, responsável, labels e componentes;
- pai, subtarefas e vínculos;
- comentários retornados pela pesquisa Jira;
- campos adicionais configurados.

Se o usuário não tiver permissão para board, sprints, campos ou vínculos, essas seções geram aviso e o restante continua quando possível. Boards Kanban não consultam o endpoint de sprints.

## 3. Mapeamento de campos customizados

Na primeira exportação, `fieldMappings` pode permanecer vazio. O arquivo gerado lista os campos customizados disponíveis.

Depois identifique os IDs usados pelo projeto:

```json
"fieldMappings": {
  "acceptanceCriteria": "customfield_12345",
  "storyPoints": "customfield_10016",
  "epicLink": "customfield_10014",
  "sprint": "customfield_10020"
}
```

Não presuma IDs de outro Jira. Eles variam por instalação.

Campos específicos que precisem aparecer no contexto podem ser adicionados:

```json
"additionalFields": [
  "customfield_14500",
  "customfield_14501"
]
```

## 4. Contrato de atualização

### Metadados de estado-alvo

Contratos que transicionam issues devem declarar o público e o destino final:

```json
{
  "schemaVersion": 1,
  "projectKey": "PTI2310",
  "deliveryAudience": "internal-technical",
  "finalTargetStatus": "Pronto para produção",
  "operations": []
}
```

O perfil do projeto associa `user-facing` a `Pronto para homologação` e `internal-technical` a `Pronto para produção`. Use um único contrato para as etapas já comprovadas e dependa da redescoberta sequencial do Apply em vez de gerar novos contratos e exports.

Quando o MR ainda não existe, mantenha o destino real em `finalTargetStatus`, defina `executionTargetStatus` como `Em desenvolvimento` e declare `pendingEvidence: ["merge-request"]`. Para ultrapassar `Em desenvolvimento`, inclua `recordDevelopmentEvidence.mergeRequests`; para ultrapassar `Em teste`, inclua `recordDevelopmentEvidence.tests` com descrição e resultado.

Estrutura mínima:

```json
{
  "schemaVersion": 1,
  "projectKey": "SRDE",
  "operations": []
}
```

### Operações suportadas

#### Criar issue

```json
{
  "operation": "createIssue",
  "operationId": "historia-identidade",
  "issueType": "História",
  "summary": "Adequar identidade do SRDE",
  "description": "Remover referências à identidade anterior.",
  "acceptanceCriteria": "A interface e as mensagens identificam o sistema como SRDE.",
  "storyPoints": 3,
  "labels": ["srde", "identidade"]
}
```

`operationId` é uma referência local. Operações posteriores podem usar `issueRef` sem conhecer previamente a chave gerada.

#### Criar subtarefa ou item filho

```json
{
  "operation": "createIssue",
  "operationId": "tarefa-ui",
  "issueType": "Subtarefa",
  "parentRef": "historia-identidade",
  "summary": "Atualizar textos da interface"
}
```

Também é possível usar `parentKey` quando a chave já existe.

#### Atualizar issue

```json
{
  "operation": "updateIssue",
  "issueKey": "SRDE-10",
  "summary": "Novo resumo",
  "description": "Descrição atualizada",
  "labels": ["srde", "prioridade-alta"]
}
```

Para campos não previstos pelo contrato, use `fields`:

```json
"fields": {
  "customfield_14500": "valor"
}
```

#### Adicionar comentário

```json
{
  "operation": "addComment",
  "issueKey": "SRDE-10",
  "body": "Build e testes automatizados concluídos com sucesso."
}
```

#### Transicionar status

```json
{
  "operation": "transitionIssue",
  "issueKey": "SRDE-10",
  "targetStatus": "Concluído"
}
```

O script consulta as transições disponíveis. Quando nomes forem ambíguos, use `transitionId`.

#### Atribuir responsável

```json
{
  "operation": "assignIssue",
  "issueKey": "SRDE-10",
  "assignee": "usuario"
}
```

Também pode ser enviado um objeto Jira completo, por exemplo `{ "accountId": "..." }`.

#### Adicionar ou remover labels

```json
{
  "operation": "modifyLabels",
  "issueKey": "SRDE-10",
  "add": ["validado"],
  "remove": ["em-analise"]
}
```

#### Relacionar issues

```json
{
  "operation": "linkIssues",
  "linkType": "Relates",
  "inwardIssueKey": "SRDE-10",
  "outwardIssueKey": "SRDE-11"
}
```

Use exatamente um nome listado na exportação do projeto.

#### Registrar trabalho

```json
{
  "operation": "logWork",
  "issueKey": "SRDE-10",
  "timeSpent": "2h",
  "comment": "Implementação e testes locais."
}
```

A operação depende das permissões e configurações de apontamento do projeto.

## 5. DryRun e confirmação interativa

Fluxo recomendado em uma única execução:

```powershell
.\tools\jira\invoke-jira-plan.ps1 `
    -InputFile .\jira-update\srde-fase-01.local.json
```

O comando executa DryRun online, apresenta o plano, solicita confirmação e somente então chama o Apply. Para apenas validar, use `-DryRun`.

O DryRun valida:

- versão do contrato;
- projeto de destino;
- operações conhecidas;
- propriedades obrigatórias;
- referências locais e ordem das operações;
- resumo do que seria executado.

Sem `-OnlinePreflight`, o motor valida apenas contrato e política local. O orquestrador usa preflight online para consultar o estado e as transições sem escrever.

## 6. Aplicação

Em automações não interativas expressamente autorizadas:

```powershell
.\tools\jira\invoke-jira-plan.ps1 `
    -InputFile .\jira-update\srde-fase-01.local.json `
    -Apply -NonInteractive
```

As operações são sequenciais e revalidadas. Se uma falhar, o script interrompe o restante. O Jira não oferece transação única para esse conjunto, portanto alterações anteriores podem já ter sido efetivadas.

O script registra uma auditoria local:

```text
_jira_updates_applied/
  srde-fase-01-applied-AAAAMMDD-HHMMSS.json
```

Em falha após alguma alteração:

```text
_jira_updates_applied/
  srde-fase-01-failed-AAAAMMDD-HHMMSS.json
```

Esse arquivo permite identificar o ponto exato de interrupção antes de repetir ou corrigir o contrato.

## 7. Fluxo completo por fase

### Entrada

```powershell
.\tools\export-context.ps1
.\tools\export-jira.ps1
```

Compartilhe com o agente:

- snapshot ZIP;
- relatório do snapshot;
- contexto Jira JSON;
- contexto Jira Markdown;
- logs e fixtures relevantes.

### Saída do agente

Para cada recorte de implementação, a entrega pode conter:

```text
patch/
  srde-fase-01-identidade.patch

jira-update/
  srde-fase-01-identidade.json
```

O patch altera código e documentação. O contrato Jira reflete histórias, tarefas, comentários, refinamentos e transições.

### Aplicação e validação

```powershell
.\tools\apply-patch.ps1 -FileName srde-fase-01-identidade.patch
mvn test
.\tools\apply-jira-update.ps1 `
    -InputFile .\jira-update\srde-fase-01-identidade.json `
    -DryRun
```

Somente após validar tecnicamente:

```powershell
.\tools\apply-jira-update.ps1 `
    -InputFile .\jira-update\srde-fase-01-identidade.json `
    -Apply
```

## 8. Segurança

Nunca versionar ou compartilhar:

- `tools/jira/agent-jira.local.json`;
- token, senha ou PAT;
- cabeçalho `Authorization`;
- auditorias que contenham dados internos não revisados;
- exportações Jira sem revisão de confidencialidade.

Antes de enviar o contexto para um agente, revise descrições, comentários e nomes de usuários. O script remove credenciais, mas não tem como decidir se o conteúdo funcional do Jira é confidencial.

## 9. Limitações da primeira versão

- A busca usa paginação por `nextPageToken` no Jira Cloud e mantém fallback por `startAt` para instalações legadas.
- Nomes de tipos, status e vínculos dependem da configuração local do Jira.
- Comentários exportados são os retornados pelo campo `comment` da pesquisa; a primeira versão não percorre separadamente todas as páginas de comentários de cada issue.
- Escritas sequenciais não são atômicas.
- Anexos não são exportados nem enviados.
- Criação e alteração de sprint não fazem parte do contrato inicial.
- O script não cria campos, workflows, boards ou permissões administrativas.


## Usuarios ignorados e itens somente leitura

A configuracao local pode declarar `ignoredUsers` por `displayName`, `emailAddress`, `accountId` ou `name`. Esses usuarios continuam sendo lidos pela API para que o script preserve o estado existente, mas sua identidade e seus comentarios nao entram no contexto exportado. O aplicador tambem bloqueia atribuicoes para esses usuarios, referencias textuais a eles e mudancas automaticas de responsavel quando a issue ja estiver atribuida a um usuario ignorado.

A lista `writeProtection.protectedIssueKeys` torna issues especificas somente leitura para os scripts. Elas continuam presentes na exportacao, mas nao podem receber comentarios, transicoes, labels, vinculos, apontamentos ou atualizacoes automaticas.

## 10. Descoberta de capacidades antes da primeira escrita

Antes de criar o primeiro contrato real de um projeto, execute a descoberta somente leitura:

```powershell
.\tools\discover-jira-capabilities.ps1
```

Por padrao, quando `mainEpic` esta configurado no perfil do projeto, o discovery consulta automaticamente o proprio Epic e todos os seus filhos diretos. Assim, novas Stories, tarefas ou itens institucionais adicionados ao Epic passam a entrar no levantamento sem manutencao manual de chaves.

A configuracao pode ajustar esse comportamento e adicionar issues extras fora do Epic:

```json
"discovery": {
  "issueTypes": ["Story", "Tarefa", "Sub-task"],
  "autoDiscoverEpicChildren": true,
  "includeMainEpic": true,
  "transitionIssueKeys": [],
  "editMetadataIssueKeys": [],
  "pageSize": 100,
  "allowedValuesLimit": 50
}
```

`transitionIssueKeys` e `editMetadataIssueKeys` sao listas *aditivas*: nao substituem os filhos descobertos automaticamente. Use-as apenas para incluir issues adicionais que nao sejam filhas do `mainEpic`. Para projetos sem Epic principal, desabilite `autoDiscoverEpicChildren` e informe as listas explicitamente.

A busca dos filhos usa JQL `parent = <mainEpic>` com paginacao e o mesmo mecanismo de fallback entre busca enhanced/legacy usado pelo export de contexto. O script tambem usa os endpoints paginados de metadados de criacao do Jira Cloud. A listagem de tipos e a listagem de campos possuem colecoes distintas (`issueTypes` e `fields`), tratadas explicitamente pelo exportador.

O script exporta:

- identidade da conta autenticada;
- permissoes de leitura e escrita relevantes;
- campos disponiveis e obrigatorios por tipo de issue;
- valores permitidos, quando informados pelo Jira;
- transicoes disponiveis no Epic principal, em seus filhos diretos e nas issues adicionais configuradas;
- campos editaveis no mesmo escopo resolvido automaticamente.

As saidas sao gravadas em `_jira_export` como JSON, Markdown e relatorio. Nenhuma issue e alterada.

O catalogo completo de campos customizados continua no JSON de contexto. Para evitar um Markdown excessivamente grande, ele fica oculto por padrao. Para inclui-lo novamente:

```json
"export": {
  "includeCustomFieldCatalogInMarkdown": true
}
```

A exportacao tambem ignora registros de comentario completamente vazios retornados pela API.
