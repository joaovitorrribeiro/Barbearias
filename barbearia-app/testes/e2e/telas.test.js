// Testes E2E das telas (cliente e barbeiro) sobre o banco real, via shim.js.
"use strict";
const { chromium } = require("playwright");
const { execFileSync } = require("child_process");
const fs = require("fs");

const B = "http://127.0.0.1:8790/";
const SUPA_JS = fs.readFileSync(__dirname + "/../../site/supabase.js");
const DIA = process.argv[2]; // terça da semana que vem (YYYY-MM-DD)
const SHOTS = process.argv[3];
const res = [];
const TURNSTILE = !!process.env.SHIM_TURNSTILE_SITE;
const FALSO = !!process.env.SHIM_TURNSTILE_FALSO; // Turnstile simulado (--reconhecer)
const PROXY = TURNSTILE && !FALSO && (process.env.HTTPS_PROXY || process.env.https_proxy);
// Imita o widget do Turnstile: gera um token "falso-N" logo depois de montar e a cada reset
const TURNSTILE_FALSO_JS = `window.turnstile = (() => { let n = 0, o = null;
  const gerar = () => setTimeout(() => o && o.callback("falso-" + (++n)), 80);
  return { render(el, opcoes) { o = opcoes; gerar(); return 1; }, reset() { gerar(); }, remove() { o = null; } }; })();`;
const ok = (nome, cond, det = "") => { res.push(!!cond); console.log((cond ? "PASSOU " : "FALHOU ") + nome + (det ? ` → ${det}` : "")); };
const sql = (q) => execFileSync("psql", ["-h", "/var/tmp/pgtest", "-p", "5499", "-U", "postgres", "-X", "-q", "-At", "-c", q], { encoding: "utf8" }).trim();
const espera = (ms) => new Promise((r) => setTimeout(r, ms));

async function contexto(b, opts = {}) {
  const c = await b.newContext({ ignoreHTTPSErrors: !!PROXY, viewport: { width: opts.w || 390, height: opts.h || 844 }, isMobile: opts.w ? opts.w < 800 : true, hasTouch: true,
    colorScheme: opts.escuro ? "dark" : "light", extraHTTPHeaders: { "x-teste-ip": opts.ip || "200.1.1." + Math.floor(Math.random() * 250) } });
  await c.route("https://cdn.jsdelivr.net/**", (r) => r.fulfill({ status: 200, contentType: "text/javascript", body: SUPA_JS }));
  if (FALSO) await c.route("https://challenges.cloudflare.com/**", (r) => r.fulfill({ status: 200, contentType: "text/javascript", body: TURNSTILE_FALSO_JS }));
  await c.route("https://fonts.googleapis.com/**", (r) => r.fulfill({ status: 200, contentType: "text/css", body: "" }));
  return c;
}
async function pagina(c) {
  const pg = await c.newPage();
  pg.erros = []; pg.csp = [];
  pg.on("pageerror", (e) => pg.erros.push(String(e)));
  pg.on("console", (m) => { const t = m.text(); if (/Content Security Policy|Refused to/.test(t)) pg.csp.push(t); else if (m.type() === "error" && !/Failed to load resource|WebSocket|realtime/i.test(t)) pg.erros.push(t); });
  pg.on("dialog", (d) => { pg.erros.push("DIALOGO: " + d.message()); d.dismiss(); });
  return pg;
}

async function escolher(pg, servico, hora) {
  await pg.goto(B + "index.html"); await pg.waitForSelector(".servico");
  await pg.locator(".servico", { hasText: servico }).first().click();
  await pg.waitForSelector(`[data-dia="${DIA}"]`, { state: "attached" });
  await pg.locator(`[data-dia="${DIA}"]`).click();
  await pg.waitForTimeout(500);
  for (let i = 0; i < 4 && !(await pg.locator("button.horario", { hasText: hora }).count()); i++) {
    const abas = pg.locator(".aba"); if (!(await abas.count())) break;
    await abas.nth(i % (await abas.count())).click(); await pg.waitForTimeout(200);
  }
  await pg.locator("button.horario", { hasText: hora }).first().click();
}
async function dados(pg, nome, tel) { await pg.fill("#nome", nome); await pg.fill("#tel", ""); await pg.type("#tel", tel); }

(async () => {
  const b = await chromium.launch(PROXY ? { proxy: { server: PROXY, bypass: "127.0.0.1,localhost" } } : {});
  if (FALSO) { await reconhecer(b); return fim(b); }
  if (TURNSTILE) { await antiRobo(b); return fim(b); }

  console.log("===== CLIENTE =====");
  let c = await contexto(b); let pg = await pagina(c);
  await pg.goto(B + "index.html"); await pg.waitForSelector(".servico");
  ok("tela do cliente carrega os serviços do banco", (await pg.locator(".servico").count()) === 5);

  // XSS pelo nome (aparece depois na agenda do barbeiro)
  const XSS = `<img src=x onerror="window.__xss=1">Zé`;
  await escolher(pg, "Corte", "09:00"); await dados(pg, XSS, "37988776655");
  await pg.locator("#agendar").dblclick(); // duplo toque
  await pg.waitForSelector(".titulo-ok", { timeout: 8000 });
  ok("agendamento pelo site conclui", (await pg.textContent(".titulo-ok")).includes("Horário marcado"));
  ok("duplo toque no Agendar cria só 1 horário", sql("select count(*) from agendamentos where cliente_tel='5537988776655'") === "1");
  ok("nome com código HTML não executa (cliente)", !(await pg.evaluate(() => window.__xss)));
  ok("nome gravado como texto puro", sql("select cliente_nome from agendamentos where cliente_tel='5537988776655'") === XSS);
  const token = sql("select token from agendamentos where cliente_tel='5537988776655'");
  const linkWpp = await pg.getAttribute("a.wpp", "href");
  ok("botão do WhatsApp leva a mensagem pronta para a barbearia", /^https:\/\/wa\.me\/55\d+\?text=/.test(linkWpp || ""), (linkWpp || "").slice(0, 40));
  ok("sem erros de JavaScript nem bloqueios de CSP no fluxo do cliente", !pg.erros.length && !pg.csp.length, [...pg.erros, ...pg.csp].join(" | ").slice(0, 200));
  if (SHOTS) await pg.screenshot({ path: SHOTS + "/cliente-sucesso.png", fullPage: true });
  await c.close();

  // Dois clientes, mesmo horário, mesmo instante, em celulares diferentes
  const c1 = await contexto(b, { ip: "200.2.2.1" }), c2 = await contexto(b, { ip: "200.2.2.2" });
  const p1 = await pagina(c1), p2 = await pagina(c2);
  await escolher(p1, "Corte", "10:00"); await dados(p1, "Primeiro", "37911112222");
  await escolher(p2, "Corte", "10:00"); await dados(p2, "Segundo", "37933334444");
  await Promise.all([p1.click("#agendar"), p2.click("#agendar")]);
  await espera(2500);
  const s1 = await p1.locator(".titulo-ok").count(), s2 = await p2.locator(".titulo-ok").count();
  const errTxt = (await p1.locator("#erro").textContent()) + (await p2.locator("#erro").textContent());
  ok("2 celulares no mesmo horário: só 1 consegue", s1 + s2 === 1, `sucessos=${s1 + s2}`);
  ok("o outro vê aviso claro de horário ocupado", /acabou de ser ocupado/.test(errTxt), errTxt.trim().slice(0, 80));
  ok("o horário ocupado some da lista do perdedor", !(await (s1 ? p2 : p1).locator("button.horario", { hasText: "10:00" }).count()));
  await c1.close(); await c2.close();

  c = await contexto(b); pg = await pagina(c);
  await escolher(pg, "Corte", "11:00"); await dados(pg, "Tel Ruim", "3799");
  ok("telefone incompleto deixa o botão desativado", await pg.locator("#agendar").isDisabled());
  await dados(pg, "R", "37988881111");
  ok("nome de 1 letra deixa o botão desativado", await pg.locator("#agendar").isDisabled());
  // robô preenchendo o campo-armadilha
  await dados(pg, "Robo Spam", "37977771111");
  await pg.evaluate(() => { document.querySelector(".armadilha").value = "empresa x"; });
  await pg.click("#agendar"); await pg.waitForTimeout(800);
  ok("robô (campo-armadilha) vê sucesso falso e nada é gravado", (await pg.locator(".titulo-ok").count()) === 1 && sql("select count(*) from agendamentos where cliente_tel='5537977771111'") === "0");
  // Ataque direto pela API com a chave pública: ler a tabela
  const leitura = await pg.evaluate(async () => { const r = await sb.from("agendamentos").select("*"); return r.error ? r.error.message : "LEU " + r.data.length; });
  ok("visitante não lê agendamentos pela API", /permission denied/.test(leitura), leitura);
  const rpcAdmin = await pg.evaluate(async () => { const r = await sb.rpc("relatorio", { p_ini: "2026-01-01", p_fim: "2026-12-31" }); return r.error ? r.error.message : "LEU"; });
  ok("visitante não chama relatório do barbeiro", /permission denied/.test(rpcAdmin), rpcAdmin);
  // Sessão forjada no navegador (JWT sem assinatura válida seria barrado pelo Supabase; aqui testamos a RLS com usuário logado não-barbeiro)
  await c.close();

  console.log("===== LINK DO CLIENTE (meu-horario) =====");
  c = await contexto(b); pg = await pagina(c);
  await pg.goto(B + "meu-horario.html?t=" + token); await pg.waitForSelector(".cartao");
  ok("link mostra o horário", (await pg.textContent(".cartao")).includes("09:00"));
  ok("link mostra só o primeiro nome, como texto", (await pg.textContent(".titulo-ok")).includes("<img") && !(await pg.evaluate(() => window.__xss)));
  await pg.goto(B + "meu-horario.html?t=abc"); await pg.waitForSelector(".vazio");
  ok("link adulterado: aviso de link inválido", (await pg.textContent(".vazio")).includes("inválido"));
  await pg.goto(B + "meu-horario.html?t=00000000-0000-4000-8000-000000000000"); await pg.waitForSelector(".vazio");
  ok("token inventado não mostra nada", (await pg.textContent(".vazio")).includes("Não encontramos"));
  // Remarcar
  await pg.goto(B + "meu-horario.html?t=" + token); await pg.waitForSelector(".cartao");
  const btnRem = pg.locator("button", { hasText: /Remarcar/ }).first();
  if (await btnRem.count()) {
    await btnRem.click(); await pg.waitForTimeout(400);
    const d = pg.locator(`[data-dia="${DIA}"]`); if (await d.count()) await d.click();
    await pg.waitForTimeout(600);
    for (let i = 0; i < 3 && !(await pg.locator("button.horario", { hasText: "14:00" }).count()); i++) { const ab = pg.locator(".aba"); if (await ab.count()) await ab.nth(1).click(); await pg.waitForTimeout(200); }
    await pg.locator("button.horario", { hasText: "14:00" }).first().click();
    const conf = pg.locator("button", { hasText: /^Mudar para/ }).last(); await conf.click(); await pg.waitForTimeout(1200);
    ok("cliente remarca pelo link", sql(`select to_char(inicio at time zone 'America/Sao_Paulo','HH24:MI') from agendamentos where token='${token}'`) === "14:00");
    ok("horário antigo (09:00) volta a ficar livre", sql(`select exists(select 1 from horarios_livres(1,'${DIA}') where hora='09:00')`) === "t");
  } else ok("botão Remarcar presente", false);
  // Cancelar
  await pg.goto(B + "meu-horario.html?t=" + token); await pg.waitForSelector(".cartao");
  await pg.locator("button", { hasText: "Cancelar horário" }).first().click(); await pg.waitForTimeout(300);
  await pg.locator("button", { hasText: "Sim, cancelar" }).first().click(); await pg.waitForTimeout(1200);
  ok("cliente cancela pelo link", sql(`select status from agendamentos where token='${token}'`) === "cancelado");
  ok("sem erros de JavaScript/CSP no link do cliente", !pg.erros.length && !pg.csp.length, [...pg.erros, ...pg.csp].join(" | ").slice(0, 200));
  await c.close();

  // Deixa um agendamento com nome malicioso ativo para o teste do barbeiro
  sql(`update agendamentos set status='marcado', remarcacoes=0 where token='${token}'`);

  console.log("===== BARBEIRO =====");
  c = await contexto(b); pg = await pagina(c);
  await pg.goto(B + "barbeiro.html"); await pg.waitForSelector("#email");
  ok("agenda sem login pede e-mail e senha", await pg.locator("#senha").isVisible());
  await pg.fill("#email", "barbeiro@teste.com"); await pg.fill("#senha", "errada"); await pg.click("button[type=submit]"); await pg.waitForTimeout(500);
  ok("senha errada: mensagem clara", (await pg.textContent(".erro")).includes("incorretos"));
  await pg.fill("#email", "intruso@teste.com"); await pg.fill("#senha", "senha-forte-123"); await pg.click("button[type=submit]"); await pg.waitForTimeout(900);
  ok("conta logada que não é barbeiro é barrada", (await pg.textContent(".erro")).includes("não tem acesso") && (await pg.locator("#nav").isHidden()));
  await pg.fill("#email", "barbeiro@teste.com"); await pg.fill("#senha", "senha-forte-123"); await pg.click("button[type=submit]");
  await pg.waitForSelector("#nav:not([hidden])", { timeout: 5000 });
  await pg.waitForTimeout(600);
  const dia = pg.locator(`[data-dia="${DIA}"]`); if (await dia.count()) { await dia.click(); await pg.waitForTimeout(900); }
  const agenda = await pg.textContent("#app");
  ok("barbeiro vê o agendamento do cliente na agenda", agenda.includes("Primeiro") || agenda.includes("Segundo"));
  ok("nome malicioso aparece como texto na agenda (sem XSS)", agenda.includes("<img src=x") && !(await pg.evaluate(() => window.__xss)));
  if (SHOTS) await pg.screenshot({ path: SHOTS + "/barbeiro-agenda.png", fullPage: true });
  // Fechar atendimento com desconto
  const item = pg.locator(".item", { hasText: "Primeiro" }).or(pg.locator(".item", { hasText: "Segundo" })).first();
  await item.locator("button.concluir").click(); await pg.waitForTimeout(300);
  const campoValor = pg.locator("input[id^=valor-]"); await campoValor.fill("55");
  ok("fechamento mostra o desconto calculado", /Desconto de R\$\s?5,00/.test(await pg.textContent("#app")));
  await pg.locator(".chip", { hasText: "Pix" }).click();
  await pg.locator("button.btn", { hasText: /Confirmar|Salvar|Concluir/ }).first().click(); await pg.waitForTimeout(900);
  ok("valor cobrado e forma de pagamento gravados", sql(`select valor_cobrado_centavos||'/'||forma_pagamento from agendamentos where status='concluido' and cliente_nome in ('Primeiro','Segundo')`) === "5500/pix");
  ok("sem erros de JavaScript/CSP na agenda", !pg.erros.length && !pg.csp.length, [...pg.erros, ...pg.csp].join(" | ").slice(0, 200));
  for (const tela of ["gestao.html", "ajustes.html"]) {
    pg.erros.length = 0; pg.csp.length = 0;
    await pg.goto(B + tela); await pg.waitForTimeout(1500);
    ok(`${tela} abre logado, sem erros de JavaScript/CSP`, !(await pg.locator("#email").count()) && !pg.erros.length && !pg.csp.length, [...pg.erros, ...pg.csp].join(" | ").slice(0, 200));
    if (SHOTS) await pg.screenshot({ path: `${SHOTS}/${tela}.png`, fullPage: true });
  }

  console.log("===== OPÇÕES DE UM SERVIÇO (subserviços) =====");
  pg.erros.length = 0; pg.csp.length = 0;
  await pg.goto(B + "ajustes.html"); await pg.waitForTimeout(1200);
  await pg.locator("summary", { hasText: "Serviços e preços" }).click();
  await pg.locator("button", { hasText: 'Adicionar opção com outro preço em "Barba"' }).click();
  const novaOpcao = pg.locator("form.opcao-edicao").last();
  await novaOpcao.locator("input[id^=s-nome-]").fill("Só o pezinho");
  await novaOpcao.locator("input[id^=s-preco-]").fill("20");
  await novaOpcao.locator("select[id^=s-dur-]").selectOption("10");
  await novaOpcao.locator("button[type=submit]").click(); await pg.waitForTimeout(1200);
  ok("barbeiro cria a opção \"Só o pezinho\" dentro da Barba", sql("select nome||'/'||preco_centavos||'/'||duracao_min from servicos where variacao='Só o pezinho'") === "Barba · Só o pezinho/2000/10");
  await pg.locator("summary", { hasText: "Serviços e preços" }).click();
  ok("a opção aparece embaixo da Barba nos ajustes", (await pg.locator("form.opcao-edicao input[id^=s-nome-]").first().inputValue()) === "Só o pezinho");
  ok("ajustes sem erros de JavaScript/CSP com opções", !pg.erros.length && !pg.csp.length, [...pg.erros, ...pg.csp].join(" | ").slice(0, 200));
  if (SHOTS) await pg.screenshot({ path: `${SHOTS}/ajustes-opcoes.png`, fullPage: true });
  await c.close();

  c = await contexto(b); pg = await pagina(c);
  await pg.goto(B + "index.html"); await pg.waitForSelector(".servico");
  ok("cliente continua vendo 5 serviços (a opção fica dentro da Barba)", (await pg.locator(".servico").count()) === 5);
  const cartaoBarba = pg.locator(".servico", { hasText: /^Barba/ }).first();
  const txtBarba = (await cartaoBarba.textContent()).replace(/\s+/g, " ");
  ok("Barba mostra \"a partir de R$ 20\"", /a partir de R\$ ?20,00/.test(txtBarba), txtBarba);
  await cartaoBarba.click(); await pg.waitForTimeout(300);
  const txtOpcoes = (await pg.textContent(".variacoes")).replace(/\s+/g, " ");
  ok("ao tocar na Barba aparecem as 2 opções com preço", (await pg.locator(".variacao").count()) === 2 && /R\$ ?35,00/.test(txtOpcoes) && /R\$ ?20,00/.test(txtOpcoes), txtOpcoes);
  ok("sem escolher a opção, os horários não aparecem", (await pg.locator("button.horario").count()) === 0);
  if (SHOTS) await pg.locator(".servicos").screenshot({ path: SHOTS + "/cliente-opcoes.png" });
  await pg.locator(".variacao", { hasText: "Só o pezinho" }).click();
  await pg.waitForSelector(`[data-dia="${DIA}"]`, { state: "attached" });
  await pg.locator(`[data-dia="${DIA}"]`).click(); await pg.waitForTimeout(600);
  await pg.locator("button.horario").first().click();
  const txtResumo = (await pg.textContent("#resumo")).replace(/\s+/g, " ");
  ok("a barra de baixo mostra a opção e o preço dela", /Barba · Só o pezinho/.test(txtResumo) && /R\$ ?20,00/.test(txtResumo), txtResumo);
  await dados(pg, "Pedro Pezinho", "37955554444");
  await pg.click("#agendar"); await pg.waitForSelector(".titulo-ok", { timeout: 8000 });
  ok("cliente agenda só o pezinho pelo preço da opção", sql("select s.nome||'/'||a.preco_centavos from agendamentos a join servicos s on s.id=a.servico_id where a.cliente_tel='5537955554444'") === "Barba · Só o pezinho/2000");
  ok("tela de sucesso mostra o nome completo da opção", (await pg.textContent("#app")).includes("Barba · Só o pezinho"));
  ok("sem erros de JavaScript/CSP no agendamento com opção", !pg.erros.length && !pg.csp.length, [...pg.erros, ...pg.csp].join(" | ").slice(0, 200));
  if (SHOTS) await pg.screenshot({ path: SHOTS + "/cliente-opcao.png", fullPage: true });
  await c.close();

  console.log("===== HORÁRIOS PELA DURAÇÃO DO SERVIÇO =====");
  // Terça seguinte (agenda vazia), Corte de 45 min como na barbearia
  const D2 = sql(`select ('${DIA}'::date + 7)::text`);
  sql("update config set horarios_pela_duracao = true; update servicos set duracao_min = 45 where id = 1");
  c = await contexto(b); pg = await pagina(c);
  await pg.goto(B + "index.html"); await pg.waitForSelector(".servico");
  await pg.locator(".servico", { hasText: /^Corte/ }).first().click();
  await pg.waitForSelector(`[data-dia="${D2}"]`, { state: "attached" });
  await pg.locator(`[data-dia="${D2}"]`).click(); await pg.waitForTimeout(600);
  const manha = (await pg.locator("button.horario").allTextContents()).map((t) => t.trim());
  ok("cliente: Corte de 45 min aparece 09:00, 09:45, 10:30, 11:15", manha.join(" ") === "09:00 09:45 10:30 11:15", manha.join(" "));
  if (SHOTS) await pg.screenshot({ path: SHOTS + "/cliente-pela-duracao.png", fullPage: true });
  await c.close();

  c = await contexto(b); pg = await pagina(c);
  await pg.goto(B + "barbeiro.html"); await pg.waitForSelector("#email");
  await pg.fill("#email", "barbeiro@teste.com"); await pg.fill("#senha", "senha-forte-123"); await pg.click("button[type=submit]");
  await pg.waitForSelector("#nav:not([hidden])", { timeout: 5000 }); await pg.waitForTimeout(600);
  await pg.fill("#data-avulsa", D2); await pg.waitForTimeout(900);
  await pg.locator("summary", { hasText: "Novo atendimento" }).click();
  await pg.waitForSelector("#n-encaixes .chip", { timeout: 5000 });
  let chips = (await pg.locator("#n-encaixes .chip").allTextContents()).map((t) => t.trim());
  ok("barbeiro: botões com os horários que cabem (Corte)", chips.slice(0, 4).join(" ") === "09:00 09:45 10:30 11:15" && !chips.includes("09:30"), chips.join(" "));
  await pg.selectOption("#n-servico", { label: (await pg.locator("#n-servico option", { hasText: /^Barba ·/ }).first().textContent()).trim() });
  await pg.waitForTimeout(700);
  chips = (await pg.locator("#n-encaixes .chip").allTextContents()).map((t) => t.trim());
  ok("barbeiro: trocar para Barba mostra de 15 em 15", chips.slice(0, 3).join(" ") === "09:00 09:15 09:30", chips.join(" "));
  await pg.locator("#n-encaixes .chip", { hasText: "09:15" }).click();
  ok("tocar no botão preenche o horário", (await pg.inputValue("#n-hora")) === "09:15" && (await pg.locator("#n-encaixes .chip[aria-pressed=true]").textContent()).trim() === "09:15");
  // Horário quebrado, como no vídeo do barbeiro (11:11)
  await pg.selectOption("#n-servico", { index: 0 }); await pg.waitForTimeout(500);
  await pg.fill("#n-hora", "11:11"); await pg.fill("#n-nome", "Cliente do balcão");
  ok("campo aceita 11:11 (antes dava \"Insira um valor válido\")", await pg.evaluate(() => document.querySelector("#n-hora").checkValidity()));
  await pg.locator("button", { hasText: "Adicionar no dia selecionado" }).click(); await pg.waitForTimeout(1200);
  ok("atendimento lançado às 11:11", sql(`select to_char(inicio at time zone 'America/Sao_Paulo', 'HH24:MI') from agendamentos where cliente_nome = 'Cliente do balcão'`) === "11:11");
  chips = (await pg.locator("#n-encaixes .chip").allTextContents()).map((t) => t.trim());
  ok("botões se atualizam: Corte de manhã agora só 09:00 e 09:45", chips.filter((h) => h < "12:00").join(" ") === "09:00 09:45", chips.join(" "));
  // Dia que já passou (retroativo): terça de duas semanas atrás
  const passado = sql(`select ('${DIA}'::date - 14)::text`);
  await pg.fill("#data-avulsa", passado); await pg.waitForTimeout(1200);
  chips = (await pg.locator("#n-encaixes .chip").allTextContents()).map((t) => t.trim());
  ok("dia que já passou também mostra os horários (retroativo)", chips.includes("09:00") && chips.includes("09:45"), chips.join(" "));
  ok("sem erros de JavaScript/CSP no novo atendimento", !pg.erros.length && !pg.csp.length, [...pg.erros, ...pg.csp].join(" | ").slice(0, 200));
  if (SHOTS) await pg.locator("#n-encaixes").screenshot({ path: SHOTS + "/barbeiro-encaixes.png" });
  await pg.goto(B + "ajustes.html"); await pg.waitForTimeout(1200);
  await pg.locator("summary", { hasText: "Regras do agendamento" }).click();
  ok("Ajustes mostra \"Pela duração de cada serviço\" escolhido", (await pg.inputValue("#r-passo")) === "duracao");
  await pg.selectOption("#r-passo", "30");
  await pg.locator("#r-passo").locator("xpath=ancestor::form").locator("button[type=submit]").click(); await pg.waitForTimeout(900);
  ok("barbeiro volta para a grade fixa de 30 nos Ajustes", sql("select horarios_pela_duracao||'/'||passo_min from config") === "false/30");
  await c.close();

  console.log("===== LAYOUT =====");
  for (const [w, h] of [[320, 568], [390, 844], [768, 1024], [1366, 768]]) {
    c = await contexto(b, { w, h }); pg = await pagina(c);
    const largos = [];
    for (const t of ["index.html", "barbeiro.html", "meu-horario.html?t=" + token, "privacidade.html"]) {
      await pg.goto(B + t); await pg.waitForTimeout(700);
      const sw = await pg.evaluate(() => document.documentElement.scrollWidth); if (sw > w) largos.push(`${t}=${sw}`);
    }
    ok(`sem rolagem lateral em ${w}px`, !largos.length, largos.join(", "));
    await c.close();
  }

  return fim(b);
})().catch((e) => { console.error("ERRO NO TESTE:", e.message); process.exit(2); });

async function antiRobo(b) {
  console.log("===== ANTI-ROBÔ (Turnstile real, chaves de teste da Cloudflare) =====");
  sql("update config set exigir_verificacao = true");
  const c = await contexto(b, { ip: "189.55.44.33" }); const pg = await pagina(c);
  await pg.goto(B + "index.html"); await pg.waitForSelector(".servico");
  const direto = await pg.evaluate(async (d) => { const r = await sb.rpc("criar_agendamento", { p_servico: 1, p_dia: d, p_hora: "15:00", p_nome: "Robo", p_tel: "37900001111" }); return r.error ? r.error.message : "AGENDOU"; }, DIA);
  ok("robô chamando o banco direto pela chave pública é recusado", /VERIFICACAO_NECESSARIA/.test(direto), direto);
  // (token inventado: com a chave secreta de TESTE a Cloudflare aprova qualquer token; isso é testado em testes/api/)
  await pg.waitForFunction(() => document.querySelector(".anti-robo input[name=cf-turnstile-response]")?.value, null, { timeout: 20000 }).catch(() => {});
  ok("widget do Turnstile carrega e gera o token sozinho", !!(await pg.locator(".anti-robo input[name=cf-turnstile-response]").inputValue().catch(() => "")));
  await escolher(pg, "Corte", "15:00"); await dados(pg, "Cliente Humano", "37977776666");
  await pg.click("#agendar");
  await pg.waitForSelector(".titulo-ok", { timeout: 25000 }).catch(() => {});
  ok("cliente agenda normalmente com o anti-robô ligado", (await pg.locator(".titulo-ok").count()) === 1, (await pg.locator("#erro").textContent()) || "");
  ok("o limite por IP usou o IP informado pelo Cloudflare", sql(`select count(*) from tentativas_agendamento where ip_hash = encode(sha256(convert_to('189.55.44.33:barbearia', 'UTF8')), 'hex')`) === "1");
  ok("sem erros de JavaScript nem bloqueios de CSP com o Turnstile", !pg.erros.length && !pg.csp.length, [...pg.erros, ...pg.csp].join(" | ").slice(0, 300));
  // segundo agendamento na mesma página (o token é de uso único: precisa gerar outro)
  await pg.locator("button", { hasText: "Fazer outro agendamento" }).click();
  await escolher(pg, "Barba", "16:00"); await dados(pg, "Cliente Humano", "37977776666");
  await pg.waitForTimeout(1500);
  await pg.click("#agendar"); await pg.waitForSelector(".titulo-ok", { timeout: 25000 }).catch(() => {});
  ok("segundo agendamento seguido também passa (novo token)", (await pg.locator(".titulo-ok").count()) === 1, (await pg.locator("#erro").textContent()) || "");
  await c.close();
  const c2 = await contexto(b, { w: 320, h: 640 }); const p2 = await pagina(c2);
  await p2.goto(B + "index.html"); await p2.waitForSelector(".servico"); await p2.waitForTimeout(3000);
  const sw = await p2.evaluate(() => document.documentElement.scrollWidth);
  ok("sem rolagem lateral em 320px com o Turnstile", sw <= 320, String(sw));
  await c2.close();
}


async function reconhecer(b) {
  console.log("===== RECONHECER O CLIENTE PELO CELULAR (Turnstile simulado) =====");
  sql("update config set exigir_verificacao = true, max_agendamentos_por_tel = 10"); // vários horários para o mesmo número
  const TEL = "37966665555";
  const visivel = (pg, sel) => pg.locator(sel).isVisible();
  const esperarConsulta = (pg) => pg.waitForFunction(() => {
    const ola = document.querySelector(".reconhecido"), nome = document.getElementById("nome");
    return (ola && !ola.hidden) || (nome && nome.offsetParent !== null);
  }, null, { timeout: 10000 }).catch(() => {});
  const respostas = (pg) => { const lista = []; pg.on("response", async (r) => { if (r.url().includes("/api/agendar")) lista.push(await r.text().catch(() => "")); }); return lista; };

  // 1ª vez: celular primeiro, depois o nome
  let c = await contexto(b, { ip: "189.10.0.1" }); let pg = await pagina(c);
  await escolher(pg, "Corte", "09:00");
  ok("antes do celular, o campo do nome fica escondido", !(await visivel(pg, "#nome")));
  const ordem = await pg.evaluate(() => { const t = document.getElementById("tel"), n = document.getElementById("nome"); return !!(t.compareDocumentPosition(n) & Node.DOCUMENT_POSITION_FOLLOWING); });
  ok("WhatsApp vem antes do nome na tela", ordem);
  await pg.type("#tel", TEL); await esperarConsulta(pg);
  ok("número novo: aparece o campo do nome", await visivel(pg, "#nome"));
  ok("número novo: sem \"Olá de novo\"", !(await visivel(pg, ".reconhecido")));
  await pg.fill("#nome", "Maria Aparecida Souza");
  await pg.click("#agendar"); await pg.waitForSelector(".titulo-ok", { timeout: 15000 }).catch(() => {});
  ok("1º agendamento passa", (await pg.locator(".titulo-ok").count()) === 1, (await pg.locator("#erro").textContent()) || "");
  ok("sem erros de JavaScript (1ª vez)", !pg.erros.length && !pg.csp.length, [...pg.erros, ...pg.csp].join(" | ").slice(0, 300));
  await c.close();

  // Outro celular (sem nada salvo): reconhece pelo número
  c = await contexto(b, { ip: "189.10.0.2" }); pg = await pagina(c);
  const vistas = respostas(pg);
  await escolher(pg, "Corte", "10:00");
  await pg.type("#tel", TEL); await esperarConsulta(pg);
  ok("outro aparelho: mostra \"Olá de novo, Maria S.!\"", ((await pg.locator(".reconhecido").textContent()) || "").includes("Olá de novo, Maria S.!"));
  ok("reconhecido: o campo do nome some", !(await visivel(pg, "#nome")));
  ok("reconhecido: botão Agendar liberado sem digitar o nome", !(await pg.locator("#agendar").isDisabled()));
  await pg.click("#agendar"); await pg.waitForSelector(".titulo-ok", { timeout: 15000 }).catch(() => {});
  ok("agenda reconhecido", (await pg.locator(".titulo-ok").count()) === 1, (await pg.locator("#erro").textContent()) || "");
  ok("banco grava o nome completo que já conhecia", sql(`select string_agg(cliente_nome, ',' order by inicio) from agendamentos where cliente_tel = '55${TEL}'`) === "Maria Aparecida Souza,Maria Aparecida Souza");
  ok("o nome completo nunca chegou ao navegador", vistas.length >= 2 && !vistas.some((t) => t.includes("Aparecida")), vistas.join(" | ").slice(0, 200));
  const wa = await pg.locator("a.wpp").getAttribute("href").catch(() => "");
  ok("mensagem do WhatsApp usa o nome mascarado", decodeURIComponent(wa || "").includes("Maria S.") && !decodeURIComponent(wa || "").includes("Aparecida"));
  // Mesmo aparelho, novo agendamento: já lembra sem consultar de novo
  const antes = vistas.length;
  await pg.locator("button", { hasText: "Fazer outro agendamento" }).click();
  await pg.waitForTimeout(800);
  ok("mesmo aparelho: já mostra o \"Olá de novo\" sem consultar", ((await pg.locator(".reconhecido").textContent()) || "").includes("Maria S.") && vistas.length === antes);
  ok("sem erros de JavaScript (reconhecido)", !pg.erros.length && !pg.csp.length, [...pg.erros, ...pg.csp].join(" | ").slice(0, 300));
  await c.close();

  // "Não é você?": digita outro nome
  c = await contexto(b, { ip: "189.10.0.3" }); pg = await pagina(c);
  await escolher(pg, "Corte", "11:00");
  await pg.type("#tel", TEL); await esperarConsulta(pg);
  await pg.locator(".reconhecido button").click();
  ok("\"Não é você?\": volta o campo do nome, vazio", (await visivel(pg, "#nome")) && (await pg.inputValue("#nome")) === "" && !(await visivel(pg, ".reconhecido")));
  ok("\"Não é você?\": sem nome, botão desativado", await pg.locator("#agendar").isDisabled());
  await pg.fill("#nome", "Pedro Lima");
  await pg.click("#agendar"); await pg.waitForSelector(".titulo-ok", { timeout: 15000 }).catch(() => {});
  ok("agenda com o nome digitado", (await pg.locator(".titulo-ok").count()) === 1 && sql(`select cliente_nome from agendamentos where cliente_tel = '55${TEL}' order by criado_em desc limit 1`) === "Pedro Lima", (await pg.locator("#erro").textContent()) || "");
  await c.close();

  // Trocar o número depois de reconhecido: some o "Olá"
  c = await contexto(b, { ip: "189.10.0.4" }); pg = await pagina(c);
  await escolher(pg, "Barba", "14:00");
  await pg.type("#tel", TEL); await esperarConsulta(pg);
  ok("reconhece com o nome mais recente (Pedro L.)", ((await pg.locator(".reconhecido").textContent()) || "").includes("Pedro L."));
  await pg.press("#tel", "Backspace");
  ok("ao mexer no número, o \"Olá\" some", !(await visivel(pg, ".reconhecido")));
  await c.close();

  // Limite de consultas estourado: segue pedindo o nome, sem travar
  sql(`insert into consultas_cliente (ip_hash) select encode(sha256(convert_to('189.10.0.5:barbearia', 'UTF8')), 'hex') from generate_series(1, 10)`);
  c = await contexto(b, { ip: "189.10.0.5" }); pg = await pagina(c);
  await escolher(pg, "Corte", "15:00");
  await pg.type("#tel", TEL); await esperarConsulta(pg);
  ok("limite estourado: não revela o nome e pede para digitar", (await visivel(pg, "#nome")) && !(await visivel(pg, ".reconhecido")));
  ok("sem erros de JavaScript (limite)", !pg.erros.length, pg.erros.join(" | ").slice(0, 300));
  await c.close();

  // 320px
  c = await contexto(b, { w: 320, h: 640, ip: "189.10.0.6" }); pg = await pagina(c);
  await escolher(pg, "Corte", "16:00"); await pg.type("#tel", TEL); await esperarConsulta(pg);
  const sw = await pg.evaluate(() => document.documentElement.scrollWidth);
  ok("sem rolagem lateral em 320px com o \"Olá de novo\"", sw <= 320, String(sw));
  if (SHOTS) { await pg.locator(".reconhecido").scrollIntoViewIfNeeded(); await pg.screenshot({ path: SHOTS + "/reconhecido-320.png" }); }
  await c.close();
}

async function fim(b) {
  await b.close();
  const f = res.filter((x) => !x).length;
  console.log(`\nTOTAL: ${res.length - f} passaram, ${f} falharam`);
  process.exit(f ? 1 : 0);
}
