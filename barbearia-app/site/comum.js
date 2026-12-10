// Funções compartilhadas pelas telas. Todo texto vindo do usuário é
// inserido com textContent (nunca innerHTML), o que impede ataques XSS.
"use strict";

const CFG = window.APP_CONFIG;
const sb = window.supabase.createClient(CFG.SUPABASE_URL, CFG.SUPABASE_ANON_KEY);

function el(tag, attrs, ...filhos) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v == null || v === false) continue;
    if (k === "class") e.className = v;
    else if (k === "text") e.textContent = v;
    else if (k.startsWith("on")) e.addEventListener(k.slice(2), v);
    else e.setAttribute(k, v === true ? "" : v);
  }
  for (const f of filhos.flat()) {
    if (f == null || f === false) continue;
    e.append(f instanceof Node ? f : document.createTextNode(String(f)));
  }
  return e;
}
const limpar = (no) => { while (no.firstChild) no.removeChild(no.firstChild); return no; };
// Substitui o conteúdo ignorando itens vazios (null/false viravam o texto "null")
const preencher = (no, ...filhos) => { limpar(no).append(...filhos.flat().filter((f) => f != null && f !== false)); return no; };

// Aplica o nome do cliente no topo e a assinatura no rodapé, em todas as telas
(function aplicarMarca() {
  const m = CFG.MARCA || {};
  document.querySelectorAll("[data-marca-nome]").forEach((n) => { n.textContent = m.nome || "Barbearia"; });
  document.querySelectorAll("[data-marca-complemento]").forEach((n) => { n.textContent = m.complemento || ""; });
  const a = CFG.ASSINATURA || {};
  const rodape = document.querySelector("[data-assinatura]");
  if (rodape && a.texto) {
    rodape.append(a.link ? el("a", { href: a.link, target: "_blank", rel: "noopener", text: a.texto }) : a.texto);
    rodape.hidden = false;
  }
})();
const nomeCompleto = () => [CFG.MARCA?.nome, CFG.MARCA?.complemento].filter(Boolean).join(" ");

const SEMANA = ["Dom", "Seg", "Ter", "Qua", "Qui", "Sex", "Sáb"];
const MESES = ["jan", "fev", "mar", "abr", "mai", "jun", "jul", "ago", "set", "out", "nov", "dez"];

const brl = (c) => (c / 100).toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
const durTxt = (m) => (m < 60 ? `${m} min` : `${Math.floor(m / 60)}h${m % 60 ? String(m % 60).padStart(2, "0") : ""}`);

// Datas sempre no fuso da barbearia, não no do celular de quem acessa
const hojeLocal = () => new Intl.DateTimeFormat("en-CA", { timeZone: CFG.FUSO }).format(new Date());
function partes(ymd) { const [y, m, d] = ymd.split("-").map(Number); return { y, m, d }; }
function addDias(ymd, n) { const { y, m, d } = partes(ymd); return new Date(Date.UTC(y, m - 1, d + n)).toISOString().slice(0, 10); }
function diaSemana(ymd) { const { y, m, d } = partes(ymd); return new Date(Date.UTC(y, m - 1, d)).getUTCDay(); }
function dataCurta(ymd) { const { m, d } = partes(ymd); return `${SEMANA[diaSemana(ymd)]}, ${d} de ${MESES[m - 1]}`; }
const fmtHora = (iso) => new Intl.DateTimeFormat("pt-BR", { timeZone: CFG.FUSO, hour: "2-digit", minute: "2-digit" }).format(new Date(iso));
const ymdDe = (iso) => new Intl.DateTimeFormat("en-CA", { timeZone: CFG.FUSO }).format(new Date(iso));
const dataDe = (iso) => dataCurta(ymdDe(iso));

function soDigitos(v) { return String(v || "").replace(/\D/g, ""); }
// Só os números do telefone, sem zeros na frente ("037...") e sem o 55 do país
const digitosTel = (v) => soDigitos(v).replace(/^0+/, "").replace(/^55(?=\d{10,11}$)/, "");
function telParaWa(v) { const d = digitosTel(v); return d.length === 10 || d.length === 11 ? "55" + d : d; }
function mascaraTel(v) {
  const d = digitosTel(v).slice(0, 11);
  if (d.length <= 2) return d.length ? `(${d}` : "";
  if (d.length <= 6) return `(${d.slice(0, 2)}) ${d.slice(2)}`;
  if (d.length <= 10) return `(${d.slice(0, 2)}) ${d.slice(2, 6)}-${d.slice(6)}`;
  return `(${d.slice(0, 2)}) ${d.slice(2, 3)} ${d.slice(3, 7)}-${d.slice(7)}`;
}
const telValido = (v) => /^[1-9]\d\d{8,9}$/.test(digitosTel(v));
const telBonito = (v) => mascaraTel(v);

// Dinheiro digitado → centavos. Aceita "55", "55,50", "55.50", "1.200", "1.200,00", "R$ 60".
// Vírgula é sempre decimal; ponto só é decimal quando é o único e tem 1 ou 2 dígitos depois.
// Valor negativo, com mais de 2 casas ou acima de R$ 100 mil é recusado (devolve null).
function centavosDe(txt) {
  const bruto = String(txt || "").trim();
  if (!bruto || bruto.includes("-")) return null;
  const t = bruto.replace(/[^\d,.]/g, "");
  if (!/\d/.test(t) || t.split(",").length > 2) return null;
  let inteiro = t, dec = "";
  const ultimo = Math.max(t.lastIndexOf(","), t.lastIndexOf("."));
  if (ultimo >= 0) {
    const depois = t.slice(ultimo + 1);
    const pontoDecimal = t[ultimo] === "." && !t.includes(",") && t.indexOf(".") === ultimo && depois.length <= 2;
    if (t[ultimo] === "," || pontoDecimal) { inteiro = t.slice(0, ultimo); dec = depois; }
  }
  if (dec.length > 2 || /[.,]/.test(dec)) return null;
  const n = Number(inteiro.replace(/[.,]/g, "") || 0) * 100 + Number((dec + "00").slice(0, 2));
  return Number.isFinite(n) && n <= 10000000 ? n : null;
}
const valorCampo = (c) => (c / 100).toFixed(2).replace(".", ",");
const pct = (parte, total) => (total ? (parte / total * 100).toLocaleString("pt-BR", { maximumFractionDigits: 1 }) + "%" : "0%");
const FORMAS = { pix: "Pix", dinheiro: "Dinheiro", cartao: "Cartão", outro: "Outro", nao_informado: "Não informado" };
function descricaoDesconto(preco, cobrado) {
  if (cobrado == null || preco == null) return "";
  if (cobrado < preco) return `Desconto de ${brl(preco - cobrado)} (${pct(preco - cobrado, preco)})`;
  if (cobrado > preco) return `Acréscimo de ${brl(cobrado - preco)} (${pct(cobrado - preco, preco)})`;
  return "Sem desconto";
}

const ERROS = {
  NOME_INVALIDO: "Informe seu nome, com pelo menos 2 letras.",
  TELEFONE_INVALIDO: "Confira o WhatsApp com DDD, por exemplo (37) 9 9162-6434.",
  SERVICO_INVALIDO: "Esse serviço não está disponível. Atualize a página.",
  VARIACAO_INVALIDA: "Essa opção não pode ser salva assim. A opção fica dentro de um serviço principal e precisa de um nome.",
  HORARIO_INDISPONIVEL: "Esse horário acabou de ser ocupado. Escolha outro.",
  HORARIO_BLOQUEADO: "Esse horário está bloqueado na agenda.",
  LIMITE_POR_TELEFONE: "Você já tem horários marcados. Para marcar mais um, fale com a barbearia.",
  MUITAS_TENTATIVAS: "Muitos agendamentos em pouco tempo. Tente novamente mais tarde.",
  NAO_PODE_CANCELAR: "Este horário não pode mais ser cancelado pelo site. Fale com a barbearia.",
  NAO_PODE_REMARCAR: "Este horário não pode mais ser remarcado pelo site. Fale com a barbearia.",
  LIMITE_REMARCACOES: "Este horário já foi remarcado o máximo de vezes. Para mudar de novo, fale com a barbearia.",
  DIA_INVALIDO: "Esse dia não está disponível. Escolha outro.",
  NAO_ENCONTRADO: "Não encontramos este agendamento.",
  CODIGO_NECESSARIO: "Confirme seu WhatsApp com o código para continuar.",
  VERIFICACAO_FALHOU: "Não conseguimos confirmar que é uma pessoa agendando. Atualize a página e tente de novo.",
  VERIFICACAO_NECESSARIA: "O agendamento pelo site está em manutenção. Fale com a barbearia pelo WhatsApp.",
  SERVIDOR_NAO_CONFIGURADO: "O agendamento pelo site está em manutenção. Fale com a barbearia pelo WhatsApp.",
  CODIGO_ERRADO: "Código incorreto. Confira a mensagem no seu WhatsApp.",
  CODIGO_BLOQUEADO: "Muitas tentativas erradas. Peça um novo código.",
  CODIGO_EXPIRADO: "Este código venceu. Peça um novo.",
  AGUARDE_PARA_REENVIAR: "Aguarde alguns segundos para pedir outro código.",
  CODIGO_DESLIGADO: "A confirmação por código não está ligada nesta barbearia.",
  WHATSAPP_NAO_CONFIGURADO: "O envio de códigos não está disponível agora. Fale com a barbearia.",
  FALHA_ENVIO: "Não conseguimos enviar o código. Confira se o número tem WhatsApp.",
  CONFLITO_COM_AGENDAMENTO: "Já existe atendimento nesse período. Cancele o atendimento antes de bloquear.",
  sem_sobreposicao: "Já existe atendimento nesse horário.",
  SEM_PERMISSAO: "Esta conta não tem acesso.",
  PERIODO_INVALIDO: "Escolha um período de até 1 ano, com a data final depois da inicial.",
  valor_cobrado_check: "Confira o valor cobrado.",
  "Invalid login credentials": "E-mail ou senha incorretos."
};
function msgErro(e) {
  const t = (e && (e.message || e.error_description)) || "";
  for (const k in ERROS) if (t.includes(k)) return ERROS[k];
  return "Não foi possível concluir. Verifique a internet e tente de novo.";
}

// Textos das mensagens de WhatsApp (os mesmos dos modelos da API oficial)
const primeiroNome = (n) => String(n || "").trim().split(/\s+/)[0];
function linkGerenciar(token) { return new URL(`meu-horario.html?t=${token}`, location.href).href; }
const linkAgendar = () => new URL("index.html", location.href).href;
function msgConfirmacao(a) {
  return `Olá, ${primeiroNome(a.nome)}! Seu horário está marcado ✂️\n\n` +
    `${a.servico}${a.profissional ? ` com ${a.profissional}` : ""}\n${dataDe(a.inicio)}, às ${fmtHora(a.inicio)}\nValor: ${brl(a.preco_centavos)}\n\n` +
    `Para remarcar ou cancelar: ${linkGerenciar(a.token)}`;
}
function msgAvisoBarbeiro(a) {
  return `📅 Novo agendamento\n\nCliente: ${a.nome}\nWhatsApp: ${telBonito(a.tel)}\n` +
    `Serviço: ${a.servico} (${brl(a.preco_centavos)})\n${a.profissional ? `Com: ${a.profissional}\n` : ""}Dia: ${dataDe(a.inicio)}\nHorário: ${fmtHora(a.inicio)} às ${fmtHora(a.fim)}`;
}
// Mensagens que o barbeiro manda com um toque enquanto o WhatsApp automático não está ligado
function msgRetorno(d) {
  return `Oi, ${primeiroNome(d.cliente_nome)}! Já faz ${d.retorno_dias} dias do seu último ${String(d.servico || "atendimento").toLowerCase()} aqui na ${d.barbearia}. ` +
    `Bora deixar o visual em dia? ✂️\n\nAgende em: ${linkAgendar()}\n\nSe não quiser mais esse lembrete: ${linkGerenciar(d.token)}&sair=1`;
}
function msgAvaliacao(d) {
  return `Oi, ${primeiroNome(d.cliente_nome)}! Obrigado pela visita na ${d.barbearia} ✂️\n\n` +
    `Se gostou do atendimento, sua avaliação no Google ajuda muito: ${d.link_avaliacao}`;
}
function msgVaga(d) {
  return `Oi, ${primeiroNome(d.cliente_nome)}! Abriu um horário em ${dataCurta(d.dia).toLowerCase()} na ${d.barbearia}. ` +
    `Quem agendar primeiro fica com a vaga: ${linkAgendar()}`;
}
// Links da página da barbearia
const linkInstagram = (u) => `https://instagram.com/${encodeURIComponent(String(u || "").replace(/^@/, ""))}`;
const linkMapa = (info) => info.link_mapa || (info.endereco ? `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(info.endereco)}` : "");
const waLink = (numero, texto) => `https://wa.me/${numero}?text=${encodeURIComponent(texto)}`;

// ---------- Anti-robô (Cloudflare Turnstile) ----------
// Com TURNSTILE_SITE_KEY no config.js, agendar e entrar na fila passam pela função
// /api/agendar do Cloudflare Pages, que confere o Turnstile antes de falar com o banco.
// Na maioria das vezes o cliente não vê nada; só em caso suspeito aparece uma caixinha.
const antiRobo = (() => {
  const chave = CFG.TURNSTILE_SITE_KEY;
  if (!chave) return null;
  let token = null, id = null, carregando = null;
  const esperando = [];
  const carregar = () => carregando || (carregando = new Promise((ok, falhou) => {
    const s = document.createElement("script");
    s.src = "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";
    s.async = true; s.onload = ok; s.onerror = () => { carregando = null; falhou(); };
    document.head.append(s);
  }));
  return {
    async montar(caixa) {
      try { await carregar(); } catch (_) { return; }
      if (id != null) { try { window.turnstile.remove(id); } catch (_) {} }
      token = null;
      id = window.turnstile.render(caixa, {
        sitekey: chave, action: "agendar", language: "pt-br", appearance: "interaction-only",
        size: caixa.clientWidth && caixa.clientWidth < 300 ? "compact" : "flexible",
        callback: (t) => { token = t; esperando.splice(0).forEach((f) => f(t)); },
        "expired-callback": () => { token = null; },
        "error-callback": () => { token = null; return true; }
      });
    },
    // Devolve um token (espera até 20 s) e já prepara outro para o próximo envio (cada um vale uma vez)
    async token() {
      const t = token || await new Promise((ok) => { esperando.push(ok); setTimeout(() => ok(null), 20000); });
      token = null;
      if (id != null) { try { window.turnstile.reset(id); } catch (_) {} }
      return t;
    }
  };
})();

// Agendar e entrar na fila: direto no banco, ou pelo /api/agendar quando o anti-robô está ligado
async function pedidoProtegido(acao, funcaoRpc, args) {
  if (!antiRobo) return sb.rpc(funcaoRpc, args);
  const turnstile = await antiRobo.token();
  if (!turnstile) return { data: null, error: { message: "VERIFICACAO_FALHOU" } };
  try {
    const r = await fetch("/api/agendar", { method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ acao, ...args, turnstile }) });
    const j = await r.json().catch(() => null);
    return r.ok ? { data: j, error: null } : { data: null, error: { message: (j && j.message) || "FALHA" } };
  } catch (_) {
    return { data: null, error: { message: "FALHA_REDE" } };
  }
}

function guardar(chave, valor) { try { localStorage.setItem(chave, JSON.stringify(valor)); } catch (_) {} }
function ler(chave, padrao) { try { const v = localStorage.getItem(chave); return v ? JSON.parse(v) : padrao; } catch (_) { return padrao; } }

// Faixa de dias rolável (usada pelo cliente e pelo barbeiro)
// Data especial (agenda aberta numa data avulsa ou com horário diferente), ou undefined
const dataEspecial = (info, ymd) => (info?.datas_especiais || []).find((e) => e.dia === ymd);
const textoDataEspecial = (e) => `${e.abre} às ${e.fecha}` + (e.observacao ? ` · ${e.observacao}` : "");

// Faixa de dias. Dias em que a barbearia não abre nem aparecem (ficam em Ajustes).
// O último dia aparece cortado na borda e esmaecido: mostra que dá para arrastar.
// Em cima, o mês (muda ao arrastar); no computador, setas; opcional: calendário do mês.
const MESES_LONGO = ["Janeiro", "Fevereiro", "Março", "Abril", "Maio", "Junho", "Julho", "Agosto", "Setembro", "Outubro", "Novembro", "Dezembro"];
const semMovimento = () => matchMedia("(prefers-reduced-motion: reduce)").matches;
function faixaDias(dias, selecionado, aberto, aoEscolher, opcoes = {}) {
  const visiveis = dias.filter((ymd) => aberto(ymd));
  const mesDe = (ymd) => MESES_LONGO[partes(ymd).m - 1];
  const rotuloMes = el("span", { class: "dias-mes", text: visiveis.length ? mesDe(selecionado || visiveis[0]) : "" });
  const trilho = el("div", { class: "dias", role: "listbox", "aria-label": "Escolha o dia" },
    visiveis.map((ymd) =>
      el("button", {
        type: "button", class: "dia", role: "option", "aria-selected": String(ymd === selecionado),
        "aria-label": dataCurta(ymd), "data-dia": ymd, onclick: () => aoEscolher(ymd)
      }, el("span", { class: "dia-sem", text: SEMANA[diaSemana(ymd)] }), el("span", { class: "dia-num", text: partes(ymd).d }))));
  const andar = (dir) => trilho.scrollBy({ left: dir * trilho.clientWidth * 0.8, behavior: semMovimento() ? "auto" : "smooth" });
  const setaAntes = el("button", { type: "button", class: "dias-seta", "aria-label": "Dias anteriores", onclick: () => andar(-1) }, "‹");
  const setaDepois = el("button", { type: "button", class: "dias-seta", "aria-label": "Próximos dias", onclick: () => andar(1) }, "›");
  const moldura = el("div", { class: "dias-moldura" }, trilho);
  function atualizar() {
    const r = trilho.getBoundingClientRect();
    const naTela = [...trilho.children].filter((b) => { const x = b.getBoundingClientRect(); return x.right > r.left + 8 && x.left < r.right - 8; });
    if (naTela.length) {
      const a = mesDe(naTela[0].dataset.dia), b = mesDe(naTela[naTela.length - 1].dataset.dia);
      rotuloMes.textContent = a === b ? a : `${a} · ${b}`;
    }
    const inicio = trilho.scrollLeft <= 2, fim = trilho.scrollLeft + trilho.clientWidth >= trilho.scrollWidth - 2;
    setaAntes.disabled = inicio; setaDepois.disabled = fim;
    moldura.classList.toggle("no-fim", fim);
  }
  let agendado = false;
  trilho.addEventListener("scroll", () => { if (!agendado) { agendado = true; requestAnimationFrame(() => { agendado = false; atualizar(); }); } }, { passive: true });
  requestAnimationFrame(() => requestAnimationFrame(atualizar));
  return el("div", { class: "faixa" },
    el("div", { class: "faixa-topo" }, rotuloMes, el("span", { class: "dias-setas" }, setaAntes, setaDepois)),
    moldura,
    opcoes.calendario && visiveis.length ? el("button", { type: "button", class: "link-simples",
      onclick: () => abrirCalendario(visiveis, selecionado, aoEscolher) }, "Ver todas as datas no calendário") : null);
}

// Calendário do mês, para quem quer marcar mais longe. Só os dias com agenda ficam tocáveis.
function abrirCalendario(disponiveis, selecionado, aoEscolher) {
  const anterior = document.activeElement;
  const meses = [...new Set(disponiveis.map((d) => d.slice(0, 7)))];
  let i = Math.max(0, meses.indexOf((selecionado || disponiveis[0]).slice(0, 7)));
  const titulo = el("h2", { id: "cal-titulo" });
  const grade = el("div", { class: "cal-grade", role: "grid", "aria-labelledby": "cal-titulo" });
  const antes = el("button", { type: "button", class: "dias-seta", "aria-label": "Mês anterior", onclick: () => { i--; desenhar(); } }, "‹");
  const depois = el("button", { type: "button", class: "dias-seta", "aria-label": "Próximo mês", onclick: () => { i++; desenhar(); } }, "›");
  function desenhar() {
    const [y, m] = meses[i].split("-").map(Number);
    titulo.textContent = `${MESES_LONGO[m - 1]} ${y}`;
    antes.disabled = i === 0; depois.disabled = i === meses.length - 1;
    const primeiro = `${meses[i]}-01`;
    const total = new Date(Date.UTC(y, m, 0)).getUTCDate();
    const celulas = ["D", "S", "T", "Q", "Q", "S", "S"].map((d) => el("span", { class: "cal-sem", "aria-hidden": "true", text: d }));
    for (let k = 0; k < diaSemana(primeiro); k++) celulas.push(el("span"));
    for (let d = 1; d <= total; d++) {
      const ymd = `${meses[i]}-${String(d).padStart(2, "0")}`;
      const ok = disponiveis.includes(ymd);
      celulas.push(ok
        ? el("button", { type: "button", class: "cal-dia", "aria-label": dataCurta(ymd), "aria-pressed": String(ymd === selecionado),
            onclick: () => { fechar(); aoEscolher(ymd); } }, String(d))
        : el("span", { class: "cal-dia fechado", "aria-hidden": "true", text: String(d) }));
    }
    preencher(grade, celulas);
  }
  const caixa = el("div", { class: "modal-caixa", role: "dialog", "aria-modal": "true", "aria-labelledby": "cal-titulo" },
    el("div", { class: "faixa-topo" }, titulo, el("span", { class: "dias-setas visiveis" }, antes, depois)),
    grade,
    el("p", { class: "nota", text: "Dias apagados: sem atendimento ou fora do período de agendamento." }),
    el("button", { type: "button", class: "btn secundario", onclick: () => fechar() }, "Fechar"));
  const fundo = el("div", { class: "modal", onkeydown: (e) => { if (e.key === "Escape") fechar(); },
    onclick: (e) => { if (e.target === fundo) fechar(); } }, caixa);
  function fechar() { fundo.remove(); anterior?.focus?.({ preventScroll: true }); }
  desenhar();
  document.body.append(fundo);
  requestAnimationFrame(() => (grade.querySelector('[aria-pressed="true"]') || grade.querySelector("button"))?.focus());
}

// Horários em abas (Manhã, Tarde, Noite): menos botões de uma vez, tela mais limpa.
// Abre na aba do horário escolhido ou na primeira que tem vaga.
function gradeHorarios(lista, selecionada, aoEscolher) {
  let grupos = [["Manhã", lista.filter((h) => h < "12:00")], ["Tarde", lista.filter((h) => h >= "12:00" && h < "18:00")],
    ["Noite", lista.filter((h) => h >= "18:00")]];
  // Poucos horários depois das 18h ficam junto da tarde (não vale uma aba)
  if (grupos[2][1].length && grupos[2][1].length < 3) { grupos[1][1] = grupos[1][1].concat(grupos[2][1]); grupos[2][1] = []; }
  grupos = grupos.filter(([, l]) => l.length);
  let atual = Math.max(0, grupos.findIndex(([, l]) => l.includes(selecionada)));
  const caixa = el("div", { class: "grade-horarios" });
  const desenhar = () => preencher(caixa,
    grupos.length > 1
      ? el("div", { class: "abas", role: "tablist", "aria-label": "Período do dia" }, grupos.map(([nome, l], k) =>
          el("button", { type: "button", class: "aba", role: "tab", "aria-selected": String(k === atual),
            onclick: () => { atual = k; desenhar(); } }, nome, el("small", { text: ` ${l.length}` }))))
      : el("div", { class: "rotulo periodo", text: grupos[0]?.[0] || "" }),
    el("div", { class: "horarios", role: grupos.length > 1 ? "tabpanel" : null }, (grupos[atual]?.[1] || []).map((h) =>
      el("button", { type: "button", class: "horario", "aria-pressed": String(h === selecionada),
        onclick: () => { selecionada = h; desenhar(); aoEscolher(h); } }, h))));
  desenhar();
  return caixa;
}
function rolarDiaSelecionado(raiz) {
  const s = raiz.querySelector('.dia[aria-selected="true"]');
  if (s) s.scrollIntoView({ block: "nearest", inline: "center" });
}

// ---------- Confirmação do WhatsApp por código (quando a barbearia liga em Ajustes) ----------
// Depois de confirmar, este celular fica lembrado por 90 dias (a "chave" fica só aqui).
function acessoSalvo() {
  const a = ler("acesso", null);
  if (!a || !a.chave || !a.tel || new Date(a.expira_em) <= new Date()) return null;
  return a;
}
const chaveDoTel = (tel) => { const a = acessoSalvo(); return a && a.tel === telParaWa(tel) ? a.chave : null; };
const esquecerAcesso = () => { try { localStorage.removeItem("acesso"); } catch (_) {} };

async function pedirCodigo(tel) {
  const { data, error } = await sb.functions.invoke("enviar-codigo", { body: { tel: telParaWa(tel) } });
  if (!error) return { ok: true, demo: data?.demo_codigo || null };
  let corpo = null;
  try { corpo = await error.context?.json(); } catch (_) {}
  return { ok: false, erro: ERROS[corpo?.erro] || "Não foi possível enviar o código. Verifique a internet e tente de novo." };
}

// Abre a janela do código. Devolve a chave do aparelho, ou null se a pessoa cancelar.
function confirmarNumero(tel) {
  return new Promise((resolver) => {
    const anterior = document.activeElement;
    const campo = el("input", { id: "codigo", class: "campo-codigo", inputmode: "numeric", autocomplete: "one-time-code",
      maxlength: "6", pattern: "[0-9]*", "aria-describedby": "codigo-ajuda", oninput: (e) => {
        e.target.value = e.target.value.replace(/\D/g, "").slice(0, 6);
        if (e.target.value.length === 6) confirmar();
      } });
    const ajuda = el("p", { id: "codigo-ajuda", class: "nota", text: "Enviando o código…" });
    const erro = el("div", { class: "erro", role: "alert", hidden: true });
    const btn = el("button", { type: "button", class: "btn", onclick: () => confirmar() }, "Confirmar");
    const reenviar = el("button", { type: "button", class: "link-simples", disabled: true, onclick: () => enviar() }, "Reenviar código");
    const caixa = el("div", { class: "modal-caixa", role: "dialog", "aria-modal": "true", "aria-labelledby": "codigo-titulo" },
      el("h2", { id: "codigo-titulo", text: "Confirme seu WhatsApp" }),
      ajuda,
      el("div", { class: "campo" }, el("label", { for: "codigo", text: "Código de 6 números" }), campo),
      erro, btn, reenviar,
      el("button", { type: "button", class: "btn secundario", onclick: () => fechar(null) }, "Cancelar"));
    const fundo = el("div", { class: "modal", onkeydown: (e) => { if (e.key === "Escape") fechar(null); } }, caixa);
    document.body.append(fundo);
    let relogio, enviando = false;

    function fechar(chave) { clearInterval(relogio); fundo.remove(); anterior?.focus?.(); resolver(chave); }
    function contagem(seg) {
      clearInterval(relogio); reenviar.disabled = true;
      const passo = () => { reenviar.textContent = seg > 0 ? `Reenviar código em ${seg}s` : "Reenviar código"; reenviar.disabled = seg > 0; seg--; if (seg < -1) clearInterval(relogio); };
      passo(); relogio = setInterval(passo, 1000);
    }
    async function enviar() {
      erro.hidden = true; ajuda.textContent = "Enviando o código…";
      const r = await pedirCodigo(tel);
      if (!r.ok) { erro.textContent = r.erro; erro.hidden = false; ajuda.textContent = `Número: ${telBonito(tel)}`; contagem(30); return; }
      ajuda.textContent = `Enviamos um código para o WhatsApp ${telBonito(tel)}. Ele vale por 10 minutos.` +
        (r.demo ? ` (Demonstração: use ${r.demo}.)` : "");
      contagem(30);
      campo.focus();
    }
    async function confirmar() {
      if (enviando) return;
      if (!/^\d{6}$/.test(campo.value)) { erro.textContent = "Digite os 6 números do código."; erro.hidden = false; return; }
      enviando = true; btn.disabled = true; btn.textContent = "Conferindo…"; erro.hidden = true;
      const { data, error } = await sb.rpc("confirmar_codigo", { p_tel: telParaWa(tel), p_codigo: campo.value });
      enviando = false; btn.disabled = false; btn.textContent = "Confirmar";
      if (error || !data?.ok) {
        const k = error ? null : data?.erro;
        erro.textContent = error ? msgErro(error) : (ERROS[k] || ERROS.CODIGO_ERRADO) +
          (k === "CODIGO_ERRADO" && data.restantes ? ` Restam ${data.restantes} tentativa${data.restantes > 1 ? "s" : ""}.` : "");
        erro.hidden = false; campo.select();
        return;
      }
      guardar("acesso", { chave: data.chave, tel: data.tel, expira_em: data.expira_em });
      fechar(data.chave);
    }
    requestAnimationFrame(() => campo.focus());
    enviar();
  });
}
