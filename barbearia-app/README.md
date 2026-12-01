# App de agendamento da barbearia

Sistema de agendamento online com área do barbeiro e WhatsApp automático preparado.

```
barbearia-app/
├── site/                       → o que vai para a internet (Vercel)
│   ├── index.html              → tela do cliente (agendar)
│   ├── meu-horario.html        → link do cliente para ver, remarcar ou cancelar
│   ├── meus-horarios.html      → próximos horários e cartão fidelidade do cliente
│   ├── barbeiro.html           → agenda do barbeiro (com senha)
│   ├── gestao.html             → relatórios de gestão (com senha)
│   ├── ajustes.html            → serviços, preços, horários e regras (com senha)
│   ├── nova-senha.html         → troca de senha pelo link do e-mail
│   ├── privacidade.html        → aviso de privacidade (LGPD)
│   ├── config.js               → chaves do banco, nome do cliente e opções
│   ├── marca/                  → logo, ícones e cores do cliente (tema.css)
│   └── ...                     → estilos, scripts, ícones, regras de segurança
├── supabase/
│   ├── schema.sql              → banco de dados (rodar uma vez)
│   ├── gestao.sql              → fechamento e relatórios (rodar depois do schema)
│   ├── melhorias.sql           → equipe, remarcar, fila, retorno, avaliação, fidelidade (rodar depois do gestao)
│   ├── ativar-whatsapp.sql     → rodar só quando ligar o WhatsApp automático
│   └── functions/              → robôs do WhatsApp (envio e respostas)
├── ferramentas/
│   └── nova-barbearia.py       → prepara o app para outra barbearia em minutos
├── testes/                     → testes automáticos do banco e das telas
├── README.md                   → este guia
└── REVISAO.md                  → autocrítica e pontos pendentes
```

Os nomes de menus do Supabase, GitHub e Vercel podem mudar um pouco com o tempo; se algo não estiver exatamente onde o guia diz, procure pelo nome parecido.

---

## Etapa 1 · Banco de dados (Supabase) · ~20 min

1. Crie uma conta em **supabase.com** e clique em **New project**.
   - Nome: `barbearia`
   - Senha do banco: gere uma forte e **guarde** em lugar seguro
   - Região: **South America (São Paulo)**
2. Com o projeto criado, abra **SQL Editor** → **New query**.
3. Copie **todo** o conteúdo de `supabase/schema.sql`, cole e clique em **Run**. Deve aparecer "Success".
3b. Abra outra **New query**, cole **todo** o conteúdo de `supabase/gestao.sql` e clique em **Run**. Ele acrescenta o fechamento com valor cobrado e os relatórios de gestão. Pode ser rodado também num banco que já está em uso, sem perder dados.
3c. Abra mais uma **New query**, cole **todo** o conteúdo de `supabase/melhorias.sql` e clique em **Run**. Ele acrescenta equipe (mais de um profissional), remarcação pelo link, próximos horários, fila de espera, lembrete de retorno (vem desligado; dá para ligar em Ajustes), pedido de avaliação, cartão fidelidade, datas especiais (abrir a agenda num dia avulso) e o painel de resultados. Também pode ser rodado num banco em uso.
4. Confira em **Table Editor**: devem existir as tabelas `config`, `servicos`, `agendamentos`, `bloqueios`, `mensagens`, `admins`, `profissionais`, `lista_espera` e `datas_especiais`.
5. Em `config`, ajuste `nome` para `Rollian Denis Barbearia` (é o nome usado nas mensagens de WhatsApp) e preencha o `endereco`. Os horários e dias já estão como combinado: terça a sábado, 9h às 19h, almoço 12h às 13h.
6. Em `profissionais`, troque o nome `Barbeiro` por `Rollian`. Isso também pode ser feito depois, no app, em **Ajustes → Equipe**.

## Etapa 2 · Login do barbeiro · ~5 min

1. Vá em **Authentication** → **Users** → **Add user** → **Create new user**.
   Use o e-mail do barbeiro e uma senha forte. Marque para confirmar o e-mail automaticamente.
2. Copie o **UID** do usuário criado.
3. No **SQL Editor**, rode (trocando pelo UID copiado):
   ```sql
   insert into public.admins (user_id) values ('COLE-O-UID-AQUI');
   ```
4. **Importante para a segurança:** em **Authentication** → **Sign In / Providers** (ou **Settings**), **desligue "Allow new users to sign up"**. Assim ninguém consegue criar conta por conta própria.
5. Em **Authentication** → **URL Configuration**, coloque em **Site URL** o endereço do site (da etapa 4) e adicione em **Redirect URLs** o endereço `https://SEU-ENDERECO.vercel.app/nova-senha.html`. É o que faz o "Esqueci minha senha" funcionar.
6. Use uma senha forte e exclusiva para o barbeiro (12 caracteres ou mais) e não a salve em celular compartilhado.

## Etapa 3 · Ligar o site ao banco · ~5 min

1. No Supabase, abra **Project Settings** → **API** (ou **Data API**).
2. Copie a **Project URL** e a chave **anon / public**.
3. Abra `site/config.js` e cole nos campos `SUPABASE_URL` e `SUPABASE_ANON_KEY`.
   - A chave `anon` é pública por natureza. **Nunca** use a `service_role` no site.

## Etapa 4 · Publicar o site (GitHub + Vercel) · ~20 min

1. Crie uma conta em **github.com** e um repositório novo, por exemplo `barbearia-app` (pode ser privado).
2. Clique em **uploading an existing file** e arraste **todo o conteúdo** da pasta `barbearia-app` (as pastas `site` e `supabase` e os arquivos .md). Clique em **Commit changes**.
3. Crie uma conta em **vercel.com** entrando com o GitHub.
4. **Add New** → **Project** → escolha o repositório `barbearia-app`.
5. Em **Root Directory**, escolha a pasta **`site`** (neste repositório: **`barbearia-app/site`**). Framework: **Other**. Clique em **Deploy**.
6. Em um minuto você recebe um endereço como `barbearia-app.vercel.app`.
   - Cliente: `https://SEU-ENDERECO.vercel.app`
   - Barbeiro: `https://SEU-ENDERECO.vercel.app/barbeiro.html` (a Gestão fica no menu do topo)
7. Para trocar o endereço por algo como `barbeariadoze.vercel.app`: **Settings** → **Domains**.

Toda alteração enviada ao GitHub publica o site de novo automaticamente.

## Etapa 5 · Testes antes de mostrar · ~20 min

Use dois celulares (um como cliente, outro como barbeiro):

- [ ] Cliente agenda um corte → aparece na hora na agenda do barbeiro
- [ ] Outro cliente tenta o mesmo horário → o horário não aparece mais
- [ ] Relaxamento (1h30) não oferece horários que invadem o almoço ou passam das 19h
- [ ] Domingo e segunda aparecem fechados
- [ ] Cliente abre "Remarcar ou cancelar", cancela → horário volta a ficar livre
- [ ] Barbeiro marca concluído, faltou, desfaz
- [ ] Ao concluir, informa R$ 55 num corte de R$ 60 → aparece "desconto de R$ 5,00 (8,3%)"
- [ ] Atendimento que passou sem fechamento aparece no aviso "sem fechamento" no topo da agenda
- [ ] Atendimento avulso sem telefone, já marcado como atendido, entra no faturamento da Gestão
- [ ] Gestão: faturamento, ticket médio, descontos e faltas batem com o que foi lançado
- [ ] Gestão: busca de cliente por nome e por telefone, ficha do cliente e exportação da planilha
- [ ] Ajustes: mudar o preço de um serviço e conferir que aparece para o cliente
- [ ] Ajustes: tirar o almoço ou mudar o horário e conferir os horários oferecidos
- [ ] Login: "Esqueci minha senha" chega no e-mail e o link abre a tela de nova senha
- [ ] Limite contra robôs: do mesmo celular, o 5º agendamento seguido dentro de 1 hora é recusado (confirma que o Supabase está repassando o endereço de conexão)
- [ ] Barbeiro adiciona um atendimento manual e bloqueia um horário
- [ ] Botões de WhatsApp abrem a conversa certa com a mensagem pronta
- [ ] Num dia lotado, aparecem os "Próximos horários livres" de outros dias; tocar em um já escolhe dia e hora
- [ ] Pelo link do horário, o cliente remarca para outro dia; o horário antigo fica livre
- [ ] Num dia sem vaga, o cliente entra na fila de espera; ao cancelar um horário desse dia, ele aparece em "mensagens para enviar" na agenda
- [ ] Ajustes → Equipe: com 2 profissionais aparece o passo "Profissional"; com 1, some
- [ ] Ajustes → Página da barbearia: Instagram, mapa e avaliação aparecem na tela do cliente
- [ ] Cartão fidelidade ligado: o link do horário mostra os selos; ao completar, o fechamento oferece "Usar o prêmio"
- [ ] Gestão mostra "O que o app fez no período"
- [ ] No celular, "Adicionar à tela inicial" instala o app

Para instalar no celular: no Android, menu do Chrome → **Adicionar à tela inicial**. No iPhone, Safari → **Compartilhar** → **Adicionar à Tela de Início**. O barbeiro deve fazer isso a partir da página `barbeiro.html`.

---

## Etapa 6 · WhatsApp automático (quando decidirem ativar)

Até aqui, o site já funciona com botões que abrem o WhatsApp com a mensagem pronta. Para os envios saírem sozinhos:

### 6.1 Decisões antes de começar
- **Número**: leia o item 1 de "Pontos fracos" no `REVISAO.md`. O recomendado é um chip só da barbearia.
- **Custo**: a Meta cobra por mensagem enviada pela empresa. Confira os valores atuais na página de preços da plataforma WhatsApp Business.

### 6.2 Configurar na Meta
1. Crie uma conta em **business.facebook.com** e, em **developers.facebook.com**, crie um app do tipo **Business** com o produto **WhatsApp**.
2. Adicione e verifique o número da barbearia.
3. Gere um **token de acesso permanente** (usuário do sistema) e anote o **Phone number ID** e o **App Secret**.
4. Crie e envie para aprovação estes modelos de mensagem, categoria **Utilidade**, idioma **Português (BR)**, com os nomes exatamente assim:

**`confirmacao_agendamento`**
```
Olá, {{1}}! Seu horário está marcado ✂️

{{2}}
{{3}}, às {{4}}
Valor: {{5}}

Para remarcar ou cancelar: {{6}}
```

**`lembrete_agendamento`** (com 3 botões de resposta rápida: `Confirmo presença`, `Preciso remarcar`, `Cancelar`, nessa ordem)
```
Oi, {{1}}! Passando para lembrar do seu {{2}} hoje às {{3}}. Você confirma presença?
```

**`novo_agendamento`** (vai para o barbeiro)
```
📅 Novo agendamento

Cliente: {{1}}
WhatsApp: {{2}}
Serviço: {{3}}
Dia: {{4}}
Horário: {{5}}
Valor: {{6}}
```

**`agendamento_cancelado`** (vai para o barbeiro)
```
❌ Agendamento cancelado pelo cliente

Cliente: {{1}}
Serviço: {{2}}
Dia: {{3}}
Horário: {{4}}
```

Modelos das melhorias, também na categoria **Utilidade**, exceto o `lembrete_retorno`: por chamar o cliente de volta, a Meta costuma classificá-lo como **Marketing**, que custa mais por mensagem.

**`agendamento_remarcado`** (vai para o profissional)
```
🔁 Agendamento remarcado pelo cliente

Cliente: {{1}}
Serviço: {{2}}
Novo dia: {{3}}
Novo horário: {{4}}
```

**`vaga_aberta`** (para quem está na fila de espera)
```
Oi, {{1}}! Abriu um horário em {{2}} na {{3}}. Quem agendar primeiro fica com a vaga: {{4}}
```

**`pedido_avaliacao`**
```
Oi, {{1}}! Obrigado pela visita na {{2}} ✂️ Se gostou do atendimento, sua avaliação no Google ajuda muito: {{3}}
```

**`lembrete_retorno`** (com 1 botão de resposta rápida: `Parar lembretes`)
```
Oi, {{1}}! Já faz {{2}} dias do seu último {{3}} aqui na {{4}}. Bora deixar o visual em dia? Agende em: {{5}}
```

Com mais de um profissional, o nome dele vai junto do serviço nas mensagens ("Corte com Lucas"), sem precisar mudar os modelos.

**`codigo_acesso`** (só se for usar a confirmação por código): crie na categoria **Autenticação**, com o botão **Copiar código**. Nessa categoria a Meta monta o texto padrão ("*123456* é o seu código de verificação"); escolha português e, se quiser, a validade de 10 minutos.

### 6.3 Publicar os robôs no Supabase
No computador, com o Node.js instalado, dentro da pasta `barbearia-app`:

```bash
npx supabase login
npx supabase link --project-ref SEU-PROJECT-REF
npx supabase functions deploy enviar-whatsapp --no-verify-jwt
npx supabase functions deploy whatsapp-webhook --no-verify-jwt
npx supabase functions deploy enviar-codigo
npx supabase secrets set \
  WA_TOKEN="token-permanente-da-meta" \
  WA_PHONE_NUMBER_ID="id-do-numero" \
  WA_APP_SECRET="app-secret-da-meta" \
  WA_VERIFY_TOKEN="invente-uma-frase-secreta" \
  CRON_SECRET="invente-outro-segredo-longo" \
  SITE_URL="https://SEU-ENDERECO.vercel.app"
```

O `--no-verify-jwt` é necessário porque a Meta e o agendador não têm login no Supabase; a proteção desses robôs é feita pela assinatura da Meta e pelo `CRON_SECRET`. O `enviar-codigo` é chamado pelo próprio site, por isso fica com a verificação padrão e só aceita pedidos vindos do `SITE_URL`.

### 6.4 Ligar
1. Na Meta, em **WhatsApp → Configuration → Webhook**, informe:
   - URL: `https://SEU-PROJETO.supabase.co/functions/v1/whatsapp-webhook`
   - Verify token: o mesmo `WA_VERIFY_TOKEN`
   - Assine o campo **messages**.
2. Abra `supabase/ativar-whatsapp.sql`, troque `SEU-PROJETO` e o segredo (o mesmo `CRON_SECRET`) e rode no SQL Editor.
3. Em `site/config.js`, mude `WHATSAPP_AUTOMATICO` para `true` e envie ao GitHub.
3b. Opcional (planos pagos): em **Ajustes → Regras do agendamento**, ligue **Confirmar o WhatsApp do cliente com código**. Na primeira vez em cada celular, o cliente recebe um código de 6 números antes de agendar; o celular fica lembrado por 90 dias. Teste com o seu número antes de divulgar.
4. Faça um agendamento de teste e acompanhe a tabela `mensagens`: o status deve passar de `pendente` para `enviada`.

### Problemas comuns
- Mensagens ficam em `erro`: veja a coluna `erro`. Os mais comuns são modelo ainda não aprovado, nome do modelo diferente ou número de destino não habilitado no modo de teste da Meta.
- Nada sai da fila: confira as execuções com `select * from cron.job_run_details order by start_time desc limit 20;`.

---

## Novo cliente (outra barbearia)

Cada barbearia recebe uma cópia própria, com banco e endereço próprios. O script faz a parte chata (nome em todas as telas, cores com contraste conferido, logo e ícones provisórios, `config.js` e um SQL inicial com nome, WhatsApp, equipe e horários):

```bash
python3 ferramentas/nova-barbearia.py \
  --nome "Ramos Barber Club" --curto "Ramos" --complemento "Barber Club" \
  --whatsapp "37 99156-2769" --cor "#C9A227" \
  --endereco "R. do Níquel, 831 - Niterói, Divinópolis" \
  --instagram ramosbarberclub --equipe "Ramos,Lucas"
```

Ele cria `../clientes/ramos-barber-club/` com a pasta `site/`, o `inicial.sql` e um `LEIA-ME.txt` com o passo a passo. Depois:

1. Supabase novo: rode `schema.sql`, `gestao.sql`, `melhorias.sql` e o `inicial.sql` gerado (etapa 1).
2. Login do barbeiro (etapa 2) e chaves no `config.js` (etapa 3, ou passe `--supabase-url` e `--supabase-anon` ao script).
3. Publique a pasta `site/` gerada na Vercel (etapa 4).
4. O próprio barbeiro termina no app, em **Ajustes**: serviços e preços, equipe, página da barbearia, retorno e fidelidade.
5. Quando tiver a logo definitiva, troque `site/marca/logo.svg`, `icone.svg` e os PNG.

Tempo estimado para uma barbearia nova: cerca de 1 hora, a maior parte criando as contas.

---

## Reforços de segurança recomendados (quando o site estiver no ar)

1. **Verificação anti-robô (Cloudflare Turnstile, gratuita):** é a proteção mais forte contra alguém lotar a agenda com agendamentos falsos usando muitas conexões diferentes. Exige criar uma conta na Cloudflare; com as chaves em mãos, a integração é rápida.
2. **Biblioteca do Supabase fixada (feito em 01/12/2026):** o site usa `site/supabase.js` (supabase-js 2.45.4, tirado do pacote oficial do npm), e o `vercel.json` não autoriza mais scripts de nenhum CDN. Para atualizar a biblioteca, troque esse arquivo por uma versão nova do pacote `@supabase/supabase-js` (`dist/umd/supabase.js`) e rode os testes das telas.
3. **Backup:** no plano gratuito do Supabase não há backup automático com restauração fácil. Exporte a planilha da Gestão todo mês, ou considere o plano pago quando o app estiver gerando renda.
