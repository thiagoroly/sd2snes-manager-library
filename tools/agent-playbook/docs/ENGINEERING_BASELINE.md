# Baseline de engenharia

## Rota preferencial

A base tecnológica institucional preferencial é:

- Java para aplicações e serviços;
- Oracle para persistência relacional corporativa;
- Red Hat/OpenShift para execução e operação.

Essa combinação é uma rota pavimentada, não uma proibição. Outra tecnologia pode ser adotada quando houver justificativa técnica, operacional ou de negócio registrada em ADR, considerando suporte, segurança, manutenção, competências disponíveis, integração, licenciamento, observabilidade e continuidade.

## Arquitetura

- Começar pela solução mais simples que satisfaça o problema.
- Separar responsabilidades sem criar camadas ou serviços sem necessidade comprovada.
- Externalizar configuração e secrets.
- Projetar falhas, timeouts, retentativas e limites conscientemente.
- Evitar acoplar automações de desenvolvimento ao runtime do produto.
- Registrar decisões relevantes e suas consequências.

## Segurança

- Nunca versionar credenciais, tokens, chaves ou dados pessoais desnecessários.
- Aplicar menor privilégio, validação de entrada, proteção de logs e defaults seguros.
- Recursos de diagnóstico e homologação devem permanecer desabilitados por padrão fora dos ambientes apropriados.
- Alterações em autenticação, autorização, dados ou infraestrutura exigem testes específicos.

## Qualidade

- Testes automatizados cobrem regras e regressões relevantes.
- Testes funcionais manuais complementam fluxos de interface, documentos e integrações.
- Build, testes, pipeline e deploy são evidências diferentes; uma não substitui automaticamente a outra.
- Fixtures sintéticas são preferíveis a documentos reais para regressão.

## Documentação

A documentação versionada é a fonte durável. Deve explicar estado atual, arquitetura, regras, decisões, operação, testes e limitações. Jira registra o recorte operacional, as evidências e o histórico do trabalho.
