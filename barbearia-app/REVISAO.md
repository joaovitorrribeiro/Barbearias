# Revisão e autocrítica do app da barbearia

Este documento registra os pontos fracos encontrados no protótipo e no processo, e o que foi feito em cada um.

## 1. Segurança

| Ponto fraco no protótipo | Risco | Como ficou |
|---|---|---|
| Dados só no celular de quem usava | Agendamentos não chegavam ao barbeiro | Banco de dados Supabase com atualização em tempo real |
| Nenhuma proteção contra dois clientes no mesmo horário | Horário duplicado | Trava no próprio banco (`sem_sobreposicao`): mesmo dois cliques no mesmo segundo, só um entra. Testado |
| Regras de horário só na tela | Qualquer pessoa poderia mandar um horário inventado (10:07, domingo, hora do almoço) | Todas as regras rodam no servidor (`horarios_livres` e `criar_agendamento`). Testado |
| Nomes inseridos com `innerHTML` | Um "nome" com código malicioso rodaria na tela do barbeiro (XSS) | Todo texto entra com `textContent`; o site ainda tem política de segurança (CSP) que bloqueia scripts de fora |
| Agenda e telefones visíveis a qualquer um | Vazamento de dados pessoais (LGPD) | Visitantes não leem nenhuma tabela. Só o usuário cadastrado como barbeiro vê a agenda. Testado com visitante e com usuário logado que não é o barbeiro |
| Sem limite de agendamentos | Trote ou robô lotando a agenda | Máximo de 2 horários futuros por telefone, 30 agendamentos por hora pelo site e um campo-armadilha invisível para robôs |
| Cancelamento sem regra | Cliente cancela 5 minutos antes | Cancelamento pelo site só até 2h antes (configurável); depois disso, o botão leva ao WhatsApp da barbearia |
| Link de gerenciamento | Alguém adivinhar o link de outro cliente | Cada agendamento tem um código aleatório de 122 bits, impossível de adivinhar |
| Chaves e segredos | Vazamento da chave mestra | O site usa só a chave pública; a chave mestra (`service_role`) existe apenas no servidor. Segredo do agendador guardado no cofre do Supabase |
| Webhook do WhatsApp aberto | Alguém fingir ser a Meta e cancelar horários | Assinatura de cada mensagem conferida; só o número dono do horário consegue confirmar ou cancelar |
| Fuso horário do celular | Cliente em outro fuso veria horários errados | Datas calculadas sempre no fuso de Minas Gerais |

## 2. Layout no celular

| Problema | Como ficou |
|---|---|
| Página estourava a largura e ficava com cara de site de computador | Corrigido e conferido em 390px de largura, sem rolagem lateral |
| Tela inteira redesenhada a cada toque (perdia a posição e o teclado) | Só a parte que mudou é atualizada; o que foi digitado não se perde |
| Botão de confirmar no fim da página | Barra fixa embaixo com resumo e preço, sempre à vista |
| Campos pequenos e zoom automático no iPhone | Campos com 16px e toques com no mínimo 44px |
| Telefone sem formato | Máscara automática `(37) 9 9999-9999` e teclado numérico |
| Celulares com notch e barra de gestos | Respeita as bordas seguras da tela |
| Não instalava como app | Pode ser adicionado à tela inicial, com ícone próprio (um para cliente e outro para a agenda do barbeiro) |
| Tema escuro | Segue o modo do celular automaticamente |

## 3. WhatsApp automático

| Ponto fraco | Como ficou |
|---|---|
| Mensagem pedia "1 ou 2" logo após agendar | Confirmação só informa; a pergunta vai no lembrete, com botões |
| Envio dependia de alguém clicar | Fila de mensagens no banco: cada agendamento já gera confirmação, aviso ao barbeiro e lembrete 3h antes. Hoje elas ficam registradas; ao ligar a API, saem sozinhas |
| Mensagens velhas disparando ao ligar a API | Mensagens que perderam o sentido (lembrete de horário que já passou, confirmação com mais de 2h) são descartadas |
| Falha de envio silenciosa | Até 5 tentativas com intervalo crescente; o erro fica registrado |
| Cancelamento não avisava ninguém | Cancelamento do cliente cancela o lembrete e avisa o barbeiro |
| Transição para o automático | Uma chave no `config.js` (`WHATSAPP_AUTOMATICO`) troca os botões manuais pelo envio automático |

## 4. Coisas que estavam esquecidas e foram incluídas

- **Atendimento manual**: o barbeiro adiciona na agenda o cliente que ligou ou chegou na hora.
- **Bloqueios**: folga, médico, feriado ou dia inteiro, e o horário some para os clientes.
- **Remarcar e cancelar pelo cliente**: link próprio, enviado na confirmação.
- **Faltas e concluídos**: base para medir resultado e para o portfólio (taxa de faltas antes e depois dos lembretes).
- **Aviso de privacidade (LGPD)**: página explicando o uso do nome e do WhatsApp.
- **Configurações sem mexer em código**: horários, dias, almoço, antecedência e serviços ficam em tabelas editáveis no painel do Supabase.

## 5. Pontos fracos que continuam e decisões pendentes

1. **Número de WhatsApp (o mais importante)**: o barbeiro atende no número pessoal. Um número ligado à API oficial, em geral, não pode continuar sendo usado normalmente no aplicativo comum ao mesmo tempo. Caminhos: um chip novo só da barbearia (recomendado) ou verificar na hora da configuração se o recurso de uso simultâneo com o WhatsApp Business atende o caso. Precisa ser decidido antes de ligar o automático.
2. **Custos da API**: a Meta cobra por mensagem enviada pela empresa (confirmação e lembrete). Combinar com o dono quem paga. Os valores devem ser conferidos na página de preços da Meta na hora de ativar.
3. **Plano gratuito do Supabase**: projetos gratuitos parados por cerca de uma semana são pausados. Com uso diário isso não deve ocorrer, mas vale acompanhar; o plano pago elimina o risco.
4. **Pagamento antecipado ou sinal**: não existe. Se as faltas continuarem altas, dá para adicionar Pix depois.
5. **Mais de um barbeiro**: resolvido na rodada de melhorias (seção 7).
6. **Contrato com o cliente do projeto**: mesmo sendo gratuito, registrar por escrito o escopo, a autorização para usar no portfólio e o que será cobrado depois (manutenção, mensagens, novas funções).
7. **Texto de privacidade**: revisar com o dono antes de publicar.
8. **Testes reais**: antes de divulgar, fazer uma semana de teste com clientes conhecidos.

## 6. Gestão: olhar crítico de quem usa

O barbeiro trabalha sozinho, com as mãos ocupadas e o celular no balcão. Gestão que exige digitar muito ou ler gráficos complexos simplesmente não é usada. Por isso:

| Ponto fraco | Risco real | Como ficou |
|---|---|---|
| Relatório só é tão bom quanto o fechamento | Barbeiro esquece de marcar "concluído" e o faturamento sai menor que o real | Aviso fixo no topo da agenda com os atendimentos passados sem fechamento; a Gestão também avisa que os números podem estar incompletos |
| Fechar com desconto em porcentagem | Ninguém calcula porcentagem no balcão | Digita o valor recebido (R$ 55); o sistema mostra "desconto de R$ 5,00 (8,3%)". Sem mexer, vale o preço de tabela: um toque só |
| Mudança de preço apagaria o histórico | Aumentar o corte para R$ 70 faria os cortes antigos aparecerem como R$ 70 | O preço fica gravado em cada atendimento |
| Cliente que chega sem agendar | Fica fora do faturamento | Atendimento avulso, com telefone opcional, já registrado como pago |
| Mesmo cliente com nomes diferentes ("Pedro", "Pedro S.") | Histórico dividido | O telefone identifica o cliente; a ficha mostra os nomes usados |
| Números soltos não dizem o que fazer | Barbeiro olha e não sabe agir | Frases automáticas: quanto as faltas custaram, quanto da agenda ficou vazia, dia mais forte e mais fraco |
| Só olhar o mês atual não mostra se está melhorando | Sem referência | Comparação automática com o período anterior do mesmo tamanho |
| Cliente fiel que some não é percebido | Receita perdida em silêncio | Lista de clientes sumidos: vinham com frequência, passaram do intervalo de costume e não têm horário marcado, com botão para chamar no WhatsApp |
| Contador ou planilha própria | Retrabalho | Exportação do período em planilha (abre no Excel e no Google Planilhas) |

### O que mais importa para o barbeiro (em ordem)
1. **Faturamento do mês e comparação**: responde "estou ganhando mais ou menos?".
2. **Faltas e quanto custaram**: é dinheiro perdido que o lembrete do WhatsApp ataca diretamente. É o melhor número para mostrar o valor do app no portfólio.
3. **Clientes sumidos**: recuperar um cliente que vinha a cada 15 dias vale mais do que qualquer promoção.
4. **Agenda ocupada, dias e horários fracos**: mostra onde cabe promoção (ex.: terça de manhã).
5. **Ticket médio e descontos**: mostra se os descontos estão saindo do controle.

### O que ficou de fora de propósito (próximos passos possíveis)
- **Despesas e lucro** (aluguel, produtos, luz): é a pergunta seguinte ("quanto sobra?"), mas exige que ele lance gastos; vale fazer quando ele já estiver usando o fechamento todo dia.
- **Meta mensal** com barra de progresso na agenda.
- **Venda de produtos** (pomada, óleo): hoje não tem onde lançar.
- **Mensagem automática para sumidos e aniversariantes** pela API: é mensagem de marketing, com custo maior e regras próprias da Meta; por ora o convite é manual pelo botão.
- **Comissão**, caso entre outro barbeiro.

## 7. Melhorias a partir da pesquisa de mercado

A pesquisa com 64 barbearias mostrou onde os concorrentes falham (conta obrigatória, app para baixar, link escondido) e o que falta para vender o app a outras barbearias. O que entrou (`supabase/melhorias.sql`, 113 testes em `testes/t-melhorias.sql`):

| Melhoria | Como funciona | Cuidado tomado |
|---|---|---|
| Equipe | Cada profissional tem agenda, dias de folga e WhatsApp próprios. O cliente escolhe um ou "qualquer um"; com "qualquer um", o sistema escolhe quem tem menos atendimentos no dia | Trava contra horário duplicado passou a ser por profissional, no próprio banco. Com uma pessoa só, o passo nem aparece (o app do Rollian continua igual) |
| Próximos horários | Aparecem só quando o dia escolhido está lotado: até 4 sugestões de outros dias, junto com a fila de espera | Primeiro ficavam sempre no topo, mas repetiam a grade de horários e poluíam a tela; agora só ajudam quando o cliente iria travar |
| Remarcar pelo link | Mesmo serviço e profissional, outro dia ou hora, sem perder a vez | Limite de remarcações por horário (Ajustes); o horário antigo é liberado e avisa a fila |
| Fila de espera | Dia lotado → "me avise se abrir vaga". Quando alguém cancela ou remarca, os 3 primeiros da fila são avisados | Máximo de 3 dias na fila por telefone; quem agenda primeiro fica com a vaga |
| Lembrete de retorno | X dias depois do atendimento, convite para voltar | Só com a caixa marcada pelo cliente (começa desmarcada, como pede a LGPD); sai da lista pelo link ou pelo botão da mensagem; não sai se ele já marcou outro horário |
| Pedido de avaliação | Uma mensagem com o link do Google, 2h depois do primeiro atendimento concluído | Uma única vez por cliente, só entre 9h e 20h |
| Cartão fidelidade | A cada N atendimentos concluídos, um prêmio. O cliente vê os selos no link; a agenda avisa no fechamento | Só o barbeiro consulta e aplica o prêmio |
| Página da barbearia | Atalhos de WhatsApp, Instagram e mapa no topo; "sobre", horário, pagamento e avaliação no fim | O WhatsApp pessoal de cada profissional nunca aparece para o cliente (testado) |
| Mensagens com um toque | Sem o WhatsApp automático, a agenda lista os convites e avisos do dia com a mensagem pronta | Só o barbeiro vê; cada uma sai da lista ao ser enviada ou descartada |
| Resultados do app | Gestão mostra quantos agendaram sozinhos, remarcaram, vieram da fila, voltaram após convite, e números por profissional | Serve de argumento de venda para a próxima barbearia |
| Nova barbearia em ~1 hora | `ferramentas/nova-barbearia.py` gera site, cores, ícones e SQL inicial | Cores com contraste conferido automaticamente |

| Confirmação por código (opcional) | Ligada em Ajustes, o cliente confirma o WhatsApp com um código de 6 números na primeira vez em cada celular; o celular fica lembrado por 90 dias e ganha a página "Meus horários" | Desligada por padrão (o app do Rollian não muda). O código é gerado e enviado na hora pelo robô `enviar-codigo` e nunca fica gravado em texto; a chave do celular também só fica como resumo. 5 tentativas por código, 3 códigos por número a cada 15 min, 10 por endereço por hora. 37 testes em `testes/t-codigo.sql` |

**Limites que continuam (próximos passos):**

1. **Login por profissional**: hoje há uma conta de acesso que vê a agenda de todos (filtro por profissional). Para cada barbeiro ver só a própria agenda e os próprios números, falta um login por pessoa.
2. **Preço ou serviço por profissional**: todos fazem todos os serviços pelo mesmo preço.
3. **Logo e cores** são trocadas por arquivo (o script faz isso), não pelo app.
4. **Clube de assinatura** com cobrança automática ficou para quando houver 3 a 5 barbearias usando: é o que mais prende o cliente, mas exige cobrança recorrente e regras de uso.
5. **Custo das mensagens**: retorno, avaliação e vaga aberta são mensagens a mais na API oficial; o lembrete de retorno tende a ser cobrado como Marketing. Entra no preço do app.
6. **Avaliações**: as regras do Google proíbem oferecer desconto ou brinde em troca de avaliação. O app só pede; não vincule o pedido ao cartão fidelidade.
7. **Fidelidade** conta só atendimentos com telefone; o avulso sem telefone não ganha selo.


## Auditoria de 23/11/2026

Revisão completa do banco, das funções do WhatsApp e das telas antes de colocar no ar.

| Ponto | O que mudou | Por quê |
|---|---|---|
| Permissões das tabelas | O visitante não tem mais acesso nenhum às tabelas (antes: acesso negado pela RLS, agora negado já na permissão). O barbeiro recebe só o que precisa | Defesa em dobro e não depender dos padrões do Supabase, que podem mudar em projetos novos |
| Fila de espera | Ganhou o mesmo limite por conexão do agendamento | Sem ele, daria para encher a fila com números de terceiros e fazer o WhatsApp da barbearia mandar mensagem para eles |
| Limite por conexão | 8 por hora e 20 por dia (antes 4 e 10) | Operadoras de celular colocam muitos clientes no mesmo endereço de internet; o limite antigo podia barrar cliente de verdade |
| Botões do WhatsApp | O número do cliente é comparado com e sem o 9 da frente | Para celulares antigos, o WhatsApp às vezes informa o número sem o 9, e o botão Confirmar/Cancelar era ignorado |
| Cancelar pelo botão do WhatsApp | Passa a respeitar o prazo mínimo de Ajustes, igual ao site | Antes dava para cancelar pelo botão até a hora do corte |
| Exportar planilha | Busca em páginas | O Supabase entrega no máximo 1.000 linhas por vez; períodos longos saíam cortados sem aviso |
| Agenda ocupada (Gestão) | Soma cada profissional e usa o horário das datas especiais | Com equipe, a ocupação passava de 100% |
| Ajustes | Valor salvo que não está na lista vira opção | Evita trocar uma regra sem querer ao salvar outra |

Testes: segurança 53, regras 54, correções 16, melhorias 113, código 37, auditoria 24 e telas 35, todos passando.

**Recomendações que dependem de você, no painel:**
1. Desligar "Allow new users to sign up" no Supabase (README, etapa 2, item 4).
2. Ativar a proteção de senha vazada e exigir senha forte em Authentication → Policies, se o plano permitir.
3. Quando a rede permitir, fixar o arquivo do supabase-js com `integrity` (SRI) ou hospedá-lo junto do site.


## Auditoria de 01/12/2026 (testes de segurança, concorrência e telas)

Todos os testes antigos foram rodados de novo num Postgres 16 limpo (297 verificações) e foram criados dois conjuntos novos: `testes/t-concorrencia.sh` (operações simultâneas) e `testes/e2e/` (telas do cliente e do barbeiro no navegador, sobre o banco real, com a CSP ligada). Hospedagem trocada da Vercel (plano gratuito proíbe uso comercial) para o Cloudflare Pages: `vercel.json` virou `site/_headers`.

| Achado | Gravidade | Como ficou |
|---|---|---|
| Limite de horários por telefone furava com pedidos simultâneos: 5 pedidos ao mesmo tempo do mesmo número criaram 5 horários (limite 2) | Média | Corrigido: pedidos que mexem na agenda passam um de cada vez (`travar_agenda`, milissegundos) |
| Bloqueio e agendamento no mesmo instante entravam os dois, deixando cliente marcado dentro do bloqueio | Média | Corrigido (mesma trava, nos gatilhos de agendamento e de bloqueio) |
| Com equipe, dois clientes em "qualquer profissional" no mesmo horário: o 2º era recusado mesmo com outro profissional livre | Baixa | Corrigido (a escolha do profissional acontece dentro da trava) |
| "Desfazer" o cancelamento de um horário que, nesse meio-tempo, foi bloqueado deixava o atendimento dentro do bloqueio | Baixa | Corrigido: reativar confere os bloqueios de novo (`HORARIO_BLOQUEADO`) |
| Biblioteca do Supabase vinda de CDN, autorizada na CSP | Baixa | Corrigido: `site/supabase.js` servido pelo próprio site; CSP só aceita scripts do site |
| Teste "dia no passado recusado" falhava entre 21h e 0h (usava a data UTC) | Só no teste | Corrigido o teste |
| Lotar a agenda com agendamentos falsos: com o cabeçalho `X-Forwarded-For` forjado, 60 agendamentos falsos em 1 hora foram aceitos, a terça inteira ficou lotada e, depois, um cliente de verdade recebeu `MUITAS_TENTATIVAS` | **Alta** (se o Supabase repassar o cabeçalho forjado; mesmo sem isso, basta usar várias conexões) | **Resolvido no código** (falta ligar no ar, README 4.4): agendar e fila passam pela função `/api/agendar` do Cloudflare Pages, que confere o Turnstile e informa o IP real; com `exigir_verificacao` ligada, o banco recusa pedidos diretos pela chave pública. Testado: `t-protecao.sql`, `testes/api/` e `e2e/rodar.sh --turnstile` |
| Barbeiro consegue marcar "Concluído" num horário futuro | Baixa (UX) | Pendente: avaliar se o botão deve aparecer só depois do início |
| Confirmação por código: com IP forjado, o teto global é 200 códigos/hora, o que pode virar custo na Meta | Média (só se a função for ligada) | Pendente: o envio do código (`enviar-codigo`) ainda não passa pelo Turnstile; fazer isso antes de ligar a função |

Confirmado sem problemas: visitante não lê nenhuma tabela nem chama funções do barbeiro; conta logada que não é barbeiro não vê nada; nenhuma função interna está exposta; toda função `security definer` tem `search_path` fixo; XSS pelo nome do cliente não executa nem na tela do cliente, nem no link, nem na agenda do barbeiro; planilha exportada protege contra fórmulas; 30 celulares no mesmo horário → só 1 agenda; remarcar e agendar ao mesmo tempo → sem duplicidade; robôs de envio em paralelo não duplicam mensagens; força bruta no código de 6 dígitos para em 5 tentativas mesmo com 60 chutes simultâneos; webhook do WhatsApp confere a assinatura da Meta em tempo constante.
