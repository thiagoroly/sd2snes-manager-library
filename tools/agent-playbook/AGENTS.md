# Playbook de trabalho com agentes

Este módulo reúne práticas reutilizáveis de colaboração e engenharia. Ele não contém regras de negócio do produto nem peculiaridades do workflow Jira.

## Antes de implementar

1. compreender o objetivo, as restrições e o estado atual;
2. ler a documentação e o código relevantes;
3. localizar a issue Jira ou propor sua criação;
4. avaliar se a issue possui objetivo, escopo, critérios de aceite, dependências e estratégia de testes suficientes;
5. refinar o item antes do código quando houver lacunas;
6. obter a chave Jira e orientar a criação da branch e do MR Draft.

Análises somente leitura podem ocorrer antes da issue para permitir o refinamento. Alterações versionadas só começam após a rastreabilidade estar definida.

## Engenharia

- Preferir a rota institucional Java, Oracle e Red Hat/OpenShift quando adequada.
- Tecnologias alternativas são permitidas quando justificadas por ADR.
- Manter soluções simples, funcionais, testáveis e operáveis.
- Segurança, tratamento de erros, observabilidade e configuração externa fazem parte da implementação.
- Atualizar a documentação dona do assunto junto com o código.
- Todo trabalho com código deve possuir branch e MR vinculados à issue.

## Encerramento

Uma fase só pode ser registrada como cumprida quando houver evidências compatíveis: implementação, testes, deploy, homologação ou publicação, conforme o estado pretendido. O encerramento também revisa quais aprendizados devem permanecer no produto e quais devem ser promovidos ao playbook, kit Jira ou projeto-base.

Leia também:

- `docs/ENGINEERING_BASELINE.md`;
- `docs/DEVELOPMENT_LIFECYCLE.md`;
- `docs/KNOWLEDGE_PROMOTION.md`.
