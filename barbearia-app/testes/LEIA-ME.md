# Testes automáticos

- `t-seguranca.sql`: 53 ataques ao banco (visitante e usuário logado tentando ler, alterar, virar administrador, abusar das funções).
- `t-regras.sql`: 54 verificações de horários, almoço, bloqueios, cancelamento, fechamento e conferência dos relatórios contra contas independentes.
- `t-melhorias.sql`: 113 verificações de equipe, próximos horários, remarcação, fila de espera, retorno, avaliação, fidelidade, resultados e segurança das novas funções.
- `t-codigo.sql`: 37 verificações da confirmação por código (desligada não muda nada; ligada exige o código; força bruta, bombardeio de códigos, chave de outro número, validade de 90 dias, sair do celular, LGPD).
- `t-auditoria.sql`: 24 verificações da auditoria de 23/11 (permissões explícitas nas tabelas, o barbeiro continua fazendo tudo, limite por conexão no agendamento e na fila de espera, capacidade da agenda com equipe e datas especiais, robôs do WhatsApp).
- `t-correcoes.sql`: correções da rodada de testes (telefone com zero, nome com caracteres invisíveis, limite por conexão, lembretes em horário decente, exclusão de dados).
- `t-telas.py`: 35 verificações das telas no navegador (7 tamanhos de tela, ataques pelo nome do cliente, entradas inválidas, duplo toque, acessibilidade, modo escuro), rodando sobre a demonstração.
- `t-concorrencia.sh`: 13 verificações de operações simultâneas (30 celulares no mesmo horário, limite por telefone com pedidos ao mesmo tempo, bloqueio x agendamento, "qualquer profissional", remarcar x agendar, cancelar x remarcar, robôs de envio em paralelo, força bruta no código).
- `e2e/rodar.sh`: 37 verificações das telas no navegador sobre o banco real (cliente, link do cliente e barbeiro; XSS pelo nome, duplo toque, 2 celulares no mesmo horário, login de conta sem acesso, fechamento com desconto, CSP do `_headers` ativa e endereços sem `.html`, como no Cloudflare Pages, 4 larguras de tela). O `e2e/shim.js` faz o papel do Supabase localmente, com os mesmos papéis (anon/authenticated) e a mesma RLS. Substitui o `t-telas.py`, que depende de uma pasta de demonstração que não veio no projeto.
- `t-protecao.sql`: 17 verificações do anti-robô no banco (com `exigir_verificacao` ligada, só o servidor do site agenda; IP do Cloudflare usado no limite, cabeçalho forjado ignorado; barbeiro e remarcação continuam funcionando).
- `t-cliente.sql`: 28 verificações do reconhecimento pelo celular (só o servidor do site consulta, nome mascarado, nome mais recente, cliente apagado deixa de ser reconhecido, limite por IP e geral, IP só como resumo).
- `t-subservicos.sql`: 32 verificações das opções de um serviço (Barba → "Só o pezinho" com preço e duração próprios; só o barbeiro cadastra; nada de opção dentro de opção; renomear o serviço renomeia as opções; serviço desligado esconde e bloqueia as opções). O `e2e/rodar.sh` também cria uma opção pelos Ajustes e agenda por ela (11 verificações).
- `t-horarios.sql`: 29 verificações dos horários pela duração do serviço (Corte 45 min de 45 em 45, Barba de 15 em 15, recomeça logo depois de um horário marcado, lançamento quebrado às 11:11, bloqueio, data especial, grade fixa ainda disponível; `horarios_barbeiro` só para o barbeiro e mostrando dias que já passaram). O `e2e/rodar.sh` também confere os botões de horário no Novo atendimento e o campo aceitando 11:11 (12 verificações). O `banco.sh` deixa a grade fixa ligada porque os testes mais antigos foram escritos para ela.
- `e2e/rodar.sh --reconhecer`: 23 verificações das telas com um Turnstile simulado (sem internet): celular antes do nome, "Olá de novo, Maria S.!" em outro aparelho, nome completo nunca chega ao navegador, "Não é você?", limite de consultas estourado, 320px.
- `api/agendar.test.mjs`: 43 verificações da função `/api/agendar` do Cloudflare Pages (Turnstile reprovado, token de outro site, consulta do cliente sem vazar o nome completo, "sou eu" usando o nome do banco, Origin estranho, IP do navegador ignorado, entradas malformadas, erros do banco sem detalhes internos). Rode com `node testes/api/agendar.test.mjs`.
- `banco.sh`: sobe um Postgres local imitando o Supabase e carrega schema, gestão e melhorias para rodar os testes do banco.

Cada linha dos testes do banco imprime PASSOU ou FALHOU.

Ordem para rodar tudo (cada arquivo SQL num banco recém-criado):

```bash
for t in seguranca regras correcoes melhorias codigo auditoria protecao cliente subservicos horarios; do testes/banco.sh; testes/banco.sh sql testes/t-$t.sql | grep -c PASSOU; done
testes/banco.sh && testes/t-concorrencia.sh
testes/banco.sh && testes/e2e/rodar.sh
testes/banco.sh && testes/e2e/rodar.sh --reconhecer  # reconhecer o cliente pelo celular (Turnstile simulado)
testes/banco.sh && testes/e2e/rodar.sh --turnstile   # anti-robô com o Turnstile real (precisa de internet)
node testes/api/agendar.test.mjs
```
