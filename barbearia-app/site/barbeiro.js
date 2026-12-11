// Agenda do barbeiro: dia, fechamento com valor cobrado, pendentes, avulsos e bloqueios.
"use strict";

const app = document.getElementById("app");
const OFF = CFG.FUSO_OFFSET;
const inicioDoDia = (ymd) => `${ymd}T00:00:00${OFF}`;
const CAMPOS = "id,inicio,fim,status,cliente_nome,cliente_tel,origem,token,preco_centavos,valor_cobrado_centavos,forma_pagamento,profissional_id,premio_usado,servicos(nome),profissionais(nome)";
const st = { dia: hojeLocal(), servicos: [], profs: [], filtro: null, config: {}, itens: [], pendentes: [], bloqueios: [], fila: [],
  manuais: [], cancelados: 0, confirmandoCancelar: null, fechando: null, canal: null, carregando: 0 };
const temEquipe = () => st.profs.filter((p) => p.ativo).length > 1;
const nomeProf = (id) => st.profs.find((p) => p.id === id)?.nome || "";

// Opções (ex.: "Barba · Só o pezinho") logo depois do serviço principal
function ordemServicos(lista) {
  const porId = new Map(lista.map((s) => [s.id, s]));
  const chave = (s) => { const p = s.pai_id ? porId.get(s.pai_id) : null; return [p ? p.ordem : s.ordem, p ? p.id : s.id, p ? 1 : 0, s.ordem, s.id]; };
  return [...lista].sort((a, b) => { const x = chave(a), y = chave(b); for (let i = 0; i < x.length; i++) if (x[i] !== y[i]) return x[i] - y[i]; return 0; });
}

// ---------- Início ----------
async function entrar() {
  const [servs, profs, conf] = await Promise.all([
    sb.from("servicos").select("*").order("ordem").order("id"),
    sb.from("profissionais").select("id,nome,ativo").order("ordem").order("id"),
    sb.from("config").select("fidelidade_meta,fidelidade_premio,nome,retorno_dias,link_avaliacao").eq("id", 1)
  ]);
  st.servicos = ordemServicos(servs.data || []);
  st.profs = profs.data || [];
  st.config = conf.data?.[0] || {};
  st.filtro = temEquipe() ? ler("agenda-filtro", null) : null;
  if (st.filtro && !st.profs.some((p) => p.id === st.filtro && p.ativo)) st.filtro = null;
  montarAgenda();
  carregar();
  assinarTempoReal();
}

let secPendentes, secDias, secNumeros, secLista, secManuais, secFiltro, secFila;
function montarAgenda() {
  secPendentes = el("div");
  secManuais = el("div");
  secFiltro = el("div");
  secFila = el("div");
  secDias = el("div");
  secNumeros = el("div", { class: "numeros" });
  secLista = el("div", { "aria-live": "polite" });
  const dataAvulsa = el("input", { type: "date", id: "data-avulsa", "aria-label": "Ir para a data",
    onchange: (e) => { if (e.target.value) mudarDia(e.target.value); } });
  limpar(app).append(
    secManuais,
    secPendentes,
    el("section", {}, secDias, el("div", { class: "data-avulsa" }, el("span", { class: "rotulo", text: "Outra data" }), dataAvulsa)),
    secFiltro,
    secNumeros,
    secLista,
    secFila,
    painelNovo(),
    painelBloqueio());
  desenharDias();
  desenharFiltro();
}

// Filtro por profissional (só aparece quando há mais de um)
function desenharFiltro() {
  if (!temEquipe()) { limpar(secFiltro); return; }
  const opcoes = [{ id: null, nome: "Todos" }, ...st.profs.filter((p) => p.ativo)];
  preencher(secFiltro, el("div", { class: "chips rolagem", role: "group", "aria-label": "Ver agenda de" }, opcoes.map((p) =>
    el("button", { type: "button", class: "chip", "aria-pressed": String(st.filtro === p.id),
      onclick: () => { st.filtro = p.id; guardar("agenda-filtro", p.id); desenharFiltro(); carregar(); } }, p.nome))));
}

function mudarDia(ymd) { st.dia = ymd; st.confirmandoCancelar = null; st.fechando = null; desenharDias(); carregar(); }

function desenharDias() {
  const hoje = hojeLocal();
  const dias = [];
  for (let i = -3; i <= 30; i++) dias.push(addDias(hoje, i));
  if (!dias.includes(st.dia)) dias.push(st.dia);
  const faixa = faixaDias(dias, st.dia, () => true, mudarDia);
  limpar(secDias).append(el("h2", { text: dataCurta(st.dia) + (st.dia === hoje ? " · hoje" : "") }), faixa);
  requestAnimationFrame(() => rolarDiaSelecionado(faixa));
}

// ---------- Dados ----------
async function carregar() {
  const pedido = ++st.carregando;
  const ini = inicioDoDia(st.dia), fim = inicioDoDia(addDias(st.dia, 1));
  const agora = new Date().toISOString();
  const filtrar = (q) => (st.filtro ? q.eq("profissional_id", st.filtro) : q);
  const [ags, blqs, pend, fila, manuais] = await Promise.all([
    filtrar(sb.from("agendamentos").select(CAMPOS).gte("inicio", ini).lt("inicio", fim)).order("inicio"),
    (st.filtro ? sb.from("bloqueios").select("id,inicio,fim,motivo,profissional_id").or(`profissional_id.is.null,profissional_id.eq.${st.filtro}`)
               : sb.from("bloqueios").select("id,inicio,fim,motivo,profissional_id")).lt("inicio", fim).gt("fim", ini).order("inicio"),
    filtrar(sb.from("agendamentos").select(CAMPOS).in("status", ["marcado", "confirmado"]).lt("fim", agora)
      .gte("inicio", new Date(Date.now() - 60 * 86400000).toISOString())).order("inicio"),
    sb.rpc("fila_do_dia", { p_dia: st.dia }),
    CFG.WHATSAPP_AUTOMATICO ? Promise.resolve({ data: [] }) : sb.rpc("mensagens_manuais")
  ]);
  if (pedido !== st.carregando) return;
  st.fila = fila.data || [];
  st.manuais = manuais.data || [];
  const e = ags.error || blqs.error || pend.error;
  if (e) {
    if (/JWT|token/i.test(e.message || "")) { location.reload(); return; }
    limpar(secLista).append(el("p", { class: "vazio", text: msgErro(e) }));
    return;
  }
  st.itens = (ags.data || []).filter((a) => a.status !== "cancelado");
  st.cancelados = (ags.data || []).length - st.itens.length;
  st.bloqueios = blqs.data || [];
  st.pendentes = pend.data || [];
  desenharManuais();
  desenharPendentes();
  desenharNumeros();
  desenharLista();
  desenharFila();
  const novo = document.querySelector("#n-encaixes")?.closest("details");
  if (novo?.open && painelNovo.recarregar) painelNovo.recarregar();
}

// Enquanto o WhatsApp automático não está ligado: o sistema separa as mensagens
// do dia (convite de retorno, pedido de avaliação, vaga aberta) e o barbeiro envia com um toque.
const NOMES_MANUAIS = { retorno: "Convite de retorno", avaliacao: "Pedir avaliação", vaga_aberta: "Avisar vaga aberta" };
function desenharManuais() {
  limpar(secManuais);
  if (CFG.WHATSAPP_AUTOMATICO || !st.manuais.length) return;
  const texto = (m) => (m.tipo === "retorno" ? msgRetorno(m.dados) : m.tipo === "avaliacao" ? msgAvaliacao(m.dados) : msgVaga(m.dados));
  secManuais.append(el("details", { class: "painel", open: st.manuais.length <= 3 },
    el("summary", {}, `${st.manuais.length} mensage${st.manuais.length > 1 ? "ns" : "m"} para enviar`),
    el("div", { class: "pend-corpo" },
      el("p", { class: "nota", text: "O app separou estas mensagens. Toque em Enviar, mande no WhatsApp e volte: ela sai da lista." }),
      el("div", { class: "agenda" }, st.manuais.map((m) => el("div", { class: "item" },
        el("div", { class: "hora" }, el("small", { class: "data", text: NOMES_MANUAIS[m.tipo] || m.tipo })),
        el("div", {},
          el("div", { class: "quem", text: m.dados?.cliente_nome || "" }),
          el("div", { class: "info", text: telBonito(m.destino) }),
          el("div", { class: "acoes" },
            el("a", { class: "wpp larga", target: "_blank", rel: "noopener", href: waLink(m.destino, texto(m)),
              onclick: () => setTimeout(() => marcarManual(m, true), 400) }, "Enviar no WhatsApp"),
            el("button", { type: "button", class: "larga", onclick: () => marcarManual(m, false) }, "Não enviar")))))))));
}
async function marcarManual(m, enviada) {
  const { error } = await sb.rpc("marcar_mensagem", { p_id: m.id, p_enviada: enviada });
  if (error) { toast(msgErro(error)); return; }
  st.manuais = st.manuais.filter((x) => x.id !== m.id);
  desenharManuais();
}

// Fila de espera do dia escolhido
function desenharFila() {
  limpar(secFila);
  if (!st.fila.length) return;
  secFila.append(el("section", { class: "cartao" },
    el("h3", { class: "sub", text: `Fila de espera · ${st.fila.length}` }),
    el("p", { class: "nota", text: CFG.WHATSAPP_AUTOMATICO
      ? "Quando um horário deste dia é cancelado, os 3 primeiros da fila recebem aviso no WhatsApp."
      : "Quando um horário deste dia é cancelado, os 3 primeiros da fila aparecem em \"mensagens para enviar\"." }),
    el("div", { class: "agenda" }, st.fila.map((f) => el("div", { class: "item" },
      el("div", { class: "hora" }, el("small", { class: "data", text: f.status === "avisado" ? "avisado" : "na fila" })),
      el("div", {},
        el("div", { class: "quem", text: f.cliente_nome }),
        el("div", { class: "info", text: [f.servico, f.profissional ? `com ${f.profissional}` : null, f.cliente_tel ? telBonito(f.cliente_tel) : null].filter(Boolean).join(" · ") }),
        f.cliente_tel ? el("div", { class: "acoes" }, el("a", { class: "wpp larga", target: "_blank", rel: "noopener",
          href: waLink(f.cliente_tel, msgVaga({ cliente_nome: f.cliente_nome, dia: st.dia, barbearia: st.config.nome || nomeCompleto() })) }, "Avisar que abriu vaga")) : null))))));
}

// Atendimentos que já passaram e ninguém fechou: sem isso, os relatórios mentem
function desenharPendentes() {
  limpar(secPendentes);
  const lista = st.pendentes.filter((a) => ymdDe(a.inicio) !== st.dia);
  if (!lista.length) return;
  secPendentes.append(el("details", { class: "painel alerta", open: lista.length <= 3 || lista.some((a) => a.id === st.fechando || a.id === st.confirmandoCancelar) },
    el("summary", {}, `${lista.length} sem fechamento`),
    el("div", { class: "pend-corpo" },
      el("p", { class: "nota", text: "Atendimentos que já passaram e não foram marcados como concluídos ou falta. Feche para os números da gestão ficarem certos." }),
      el("div", { class: "agenda" }, lista.map((a) => itemAgendamento(a, true))))));
}

function desenharNumeros() {
  const naoFaltou = st.itens.filter((a) => a.status !== "faltou");
  const previsto = naoFaltou.reduce((t, a) => t + (a.preco_centavos || 0), 0);
  const conc = st.itens.filter((a) => a.status === "concluido");
  const realizado = conc.reduce((t, a) => t + (a.valor_cobrado_centavos || 0), 0);
  const faltas = st.itens.filter((a) => a.status === "faltou").length;
  limpar(secNumeros).append(
    el("div", { class: "numero" }, el("b", { text: brl(previsto).replace(",00", "") }), el("span", { text: `previsto · ${naoFaltou.length} atend.` })),
    el("div", { class: "numero" }, el("b", { text: brl(realizado).replace(",00", "") }), el("span", { text: `recebido · ${conc.length} concl.` })),
    el("div", { class: "numero" + (faltas ? " ruim" : "") }, el("b", { text: faltas }), el("span", { text: faltas === 1 ? "falta" : "faltas" })));
}

const SELOS = { confirmado: ["conf", "confirmou"], concluido: ["ok", "concluído"], faltou: ["falta", "faltou"] };

function desenharLista() {
  const linhas = [
    ...st.itens.map((a) => ({ t: new Date(a.inicio).getTime(), no: itemAgendamento(a) })),
    ...st.bloqueios.map((b) => ({ t: new Date(b.inicio).getTime(), no: itemBloqueio(b) }))
  ].sort((x, y) => x.t - y.t).map((x) => x.no);
  preencher(secLista,
    linhas.length ? el("div", { class: "agenda" }, linhas) : el("p", { class: "vazio", text: "Nenhum atendimento neste dia." }),
    st.cancelados ? el("p", { class: "nota", text: `${st.cancelados} cancelado${st.cancelados > 1 ? "s" : ""} neste dia.` }) : null);
}
const redesenhar = () => { desenharPendentes(); desenharLista(); };

function itemAgendamento(a, comData) {
  const nomeServ = a.servicos?.nome || "";
  const ativo = a.status === "marcado" || a.status === "confirmado";
  const selo = SELOS[a.status];
  const info = [nomeServ, brl(a.preco_centavos || 0), a.cliente_tel ? telBonito(a.cliente_tel) : "sem telefone"].join(" · ");
  const filhos = [
    el("div", { class: "quem" }, a.cliente_nome, selo ? el("span", { class: "selo " + selo[0], text: selo[1] }) : null,
      a.origem === "barbeiro" ? el("span", { class: "selo neutro", text: "manual" }) : null,
      temEquipe() && !st.filtro ? el("span", { class: "selo prof", text: a.profissionais?.nome || nomeProf(a.profissional_id) }) : null,
      a.premio_usado ? el("span", { class: "selo ok", text: "prêmio" }) : null),
    el("div", { class: "info", text: info })
  ];
  if (a.status === "concluido") {
    const partes = [`Recebido ${brl(a.valor_cobrado_centavos)}`];
    if (a.valor_cobrado_centavos !== a.preco_centavos) partes.push(descricaoDesconto(a.preco_centavos, a.valor_cobrado_centavos).toLowerCase());
    if (a.forma_pagamento) partes.push(FORMAS[a.forma_pagamento]);
    filhos.push(el("div", { class: "recebido", text: partes.join(" · ") }));
  }

  if (st.fechando === a.id) {
    filhos.push(painelFechamento(a));
  } else {
    const acoes = [];
    if (ativo) {
      if (!CFG.WHATSAPP_AUTOMATICO && a.cliente_tel && !comData) {
        acoes.push(el("a", { class: "wpp larga", target: "_blank", rel: "noopener",
          href: waLink(a.cliente_tel, msgConfirmacao({ nome: a.cliente_nome, servico: nomeServ, inicio: a.inicio, preco_centavos: a.preco_centavos, token: a.token })) },
          "Enviar confirmação no WhatsApp"));
      }
      acoes.push(
        el("button", { type: "button", class: "concluir", onclick: () => { st.fechando = a.id; st.confirmandoCancelar = null; redesenhar(); } }, "Concluído"),
        el("button", { type: "button", onclick: () => mudarStatus(a, { status: "faltou" }) }, "Faltou"));
      acoes.push(st.confirmandoCancelar === a.id
        ? el("button", { type: "button", class: "confirmar-cancelar larga", onclick: () => mudarStatus(a, { status: "cancelado", cancelado_por: "barbeiro" }) }, "Toque de novo para cancelar")
        : el("button", { type: "button", class: "larga", onclick: () => { st.confirmandoCancelar = a.id; st.fechando = null; redesenhar(); } }, "Cancelar horário"));
    } else {
      if (a.status === "concluido") acoes.push(el("button", { type: "button", onclick: () => { st.fechando = a.id; redesenhar(); } }, "Corrigir valor"));
      acoes.push(el("button", { type: "button", class: a.status === "concluido" ? "" : "larga", onclick: () => mudarStatus(a, { status: "marcado", cancelado_por: null }) }, "Desfazer"));
    }
    filhos.push(el("div", { class: "acoes" }, acoes));
  }

  return el("div", { class: "item" + (ativo ? "" : " apagado") },
    el("div", { class: "hora" }, comData ? el("small", { class: "data", text: dataDe(a.inicio) }) : null,
      fmtHora(a.inicio), el("small", { text: "até " + fmtHora(a.fim) })),
    el("div", {}, filhos));
}

// Fechamento: valor em reais; o sistema calcula o desconto e a porcentagem
function painelFechamento(a) {
  const preco = a.preco_centavos || 0;
  let forma = a.forma_pagamento || null;
  let premio = !!a.premio_usado;
  const campo = el("input", { id: "valor-" + a.id, inputmode: "decimal", autocomplete: "off",
    value: valorCampo(a.valor_cobrado_centavos ?? preco), "aria-describedby": "calc-" + a.id,
    onfocus: (e) => e.target.select(), oninput: atualizar });
  const calc = el("div", { id: "calc-" + a.id, class: "calc", "aria-live": "polite" });
  const confirmar = el("button", { type: "button", class: "btn", onclick: salvar });
  const chips = el("div", { class: "chips", role: "group", "aria-label": "Forma de pagamento" },
    ["pix", "dinheiro", "cartao"].map((f) => el("button", { type: "button", class: "chip", "aria-pressed": String(forma === f),
      onclick: (e) => {
        forma = forma === f ? null : f;
        chips.querySelectorAll(".chip").forEach((c) => c.setAttribute("aria-pressed", "false"));
        if (forma) e.currentTarget.setAttribute("aria-pressed", "true");
      } }, FORMAS[f])));

  function atualizar() {
    const v = centavosDe(campo.value);
    if (v == null) { calc.textContent = "Digite o valor recebido"; calc.className = "calc"; confirmar.disabled = true; confirmar.textContent = "Confirmar"; return; }
    let texto = `Tabela ${brl(preco)} · ${descricaoDesconto(preco, v)}`;
    if (v === 0) texto += " · cortesia";
    // Erro de digitação comum: valor muito acima do preço (ex.: 600 em vez de 60)
    const exagero = preco > 0 && v > preco * 3;
    if (exagero) texto += " · Valor bem acima da tabela, confira antes de confirmar";
    calc.textContent = texto;
    calc.className = "calc" + (exagero ? " alerta-valor" : v < preco ? " desconto" : v > preco ? " acrescimo" : "");
    confirmar.disabled = false;
    confirmar.textContent = `Confirmar ${brl(v)}`;
  }
  async function salvar() {
    const v = centavosDe(campo.value);
    if (v == null) return;
    confirmar.disabled = true;
    await mudarStatus(a, { status: "concluido", valor_cobrado_centavos: v, forma_pagamento: forma, premio_usado: premio });
  }
  atualizar();
  requestAnimationFrame(() => campo.focus());
  // Cartão fidelidade: se o cliente completou, oferece usar o prêmio aqui mesmo
  const caixaPremio = el("div", { "aria-live": "polite" });
  if (st.config.fidelidade_meta > 0 && a.cliente_tel && a.status !== "concluido") {
    sb.rpc("fidelidade_cliente", { p_tel: a.cliente_tel }).then(({ data: f }) => {
      if (!f || !f.meta) return;
      if (f.selos >= f.meta) {
        preencher(caixaPremio, el("div", { class: "aviso-ok" },
          el("b", { text: `Prêmio disponível: ${f.premio}` }), ` (${f.selos} de ${f.meta} selos). `,
          el("button", { type: "button", class: "link-simples", onclick: (e) => {
            premio = !premio;
            if (premio) campo.value = valorCampo(0);
            e.currentTarget.textContent = premio ? "Prêmio aplicado · desfazer" : "Usar o prêmio agora";
            atualizar();
          } }, "Usar o prêmio agora")));
      } else {
        preencher(caixaPremio, el("p", { class: "nota", text: `Fidelidade: este atendimento será o selo ${f.selos + 1} de ${f.meta}.` }));
      }
    });
  }
  return el("div", { class: "fechamento" },
    caixaPremio,
    el("div", { class: "campo" }, el("label", { for: "valor-" + a.id, text: "Valor recebido (R$)" }), campo),
    calc,
    el("span", { class: "rotulo", text: "Forma de pagamento" }),
    chips,
    confirmar,
    el("button", { type: "button", class: "btn secundario", onclick: () => { st.fechando = null; redesenhar(); } }, "Voltar"));
}

function itemBloqueio(b) {
  return el("div", { class: "item bloqueio" },
    el("div", { class: "hora" }, fmtHora(b.inicio), el("small", { text: "até " + fmtHora(b.fim) })),
    el("div", {},
      el("div", { class: "quem" }, b.motivo || "Horário bloqueado", el("span", { class: "selo neutro", text: "bloqueio" }),
        temEquipe() ? el("span", { class: "selo prof", text: b.profissional_id ? nomeProf(b.profissional_id) : "todos" }) : null),
      el("div", { class: "acoes" }, el("button", { type: "button", class: "larga", onclick: () => liberar(b) }, "Liberar horário"))));
}

async function mudarStatus(a, mudanca) {
  st.confirmandoCancelar = null;
  const { error } = await sb.from("agendamentos").update(mudanca).eq("id", a.id);
  if (error) { toast(msgErro(error)); redesenhar(); return; }
  st.fechando = null;
  toast({ concluido: "Atendimento fechado", faltou: "Falta registrada", cancelado: "Horário cancelado", marcado: "Alteração desfeita" }[mudanca.status]);
  carregar();
}

async function liberar(b) {
  const { error } = await sb.from("bloqueios").delete().eq("id", b.id);
  if (error) { toast(msgErro(error)); return; }
  toast("Horário liberado");
  carregar();
}

// ---------- Novo atendimento (ligou, chegou na hora ou já foi atendido) ----------
function painelNovo() {
  const sel = el("select", { id: "n-servico" }, st.servicos.filter((s) => s.ativo).map((s) =>
    el("option", { value: s.id, text: `${s.nome} · ${brl(s.preco_centavos)}` })));
  const hhmmAgora = () => { const d = new Date(); return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`; };
  // Aceita qualquer minuto (ex.: 11:11): quem atendeu sabe a hora certa
  const hora = el("input", { id: "n-hora", type: "time", step: "60", value: hhmmAgora(), required: true,
    oninput: () => marcarEncaixe() });
  // Horários que cabem na agenda do dia para o serviço escolhido, inclusive os que já passaram
  const encaixes = el("div", { class: "chips", id: "n-encaixes", role: "group", "aria-label": "Horários que cabem na agenda" });
  const notaEncaixe = el("p", { class: "nota", id: "n-encaixes-nota" });
  const marcarEncaixe = () => encaixes.querySelectorAll(".chip").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.hora === hora.value)));
  const escolher = (h) => { hora.value = h; marcarEncaixe(); };
  let pedidoEncaixe = 0;
  async function carregarEncaixes() {
    const meu = ++pedidoEncaixe;
    const args = { p_servico: Number(sel.value), p_dia: st.dia };
    if (selProf) args.p_prof = Number(selProf.value);
    const { data, error } = await sb.rpc("horarios_barbeiro", args);
    if (meu !== pedidoEncaixe) return;
    const hoje = st.dia === hojeLocal();
    const lista = error ? [] : (data || []).map((x) => x.hora);
    const botoes = lista.map((h) => el("button", { type: "button", class: "chip", "data-hora": h, onclick: () => escolher(h) }, h));
    if (hoje) botoes.unshift(el("button", { type: "button", class: "chip", "data-hora": "agora", onclick: () => escolher(hhmmAgora()) }, "Agora"));
    preencher(encaixes, ...botoes);
    notaEncaixe.textContent = error ? "Não deu para carregar os horários livres. Digite o horário no campo acima."
      : lista.length ? "Toque num horário que cabe na agenda deste dia (inclusive os que já passaram) ou digite qualquer outro no campo acima."
      : "Nenhum horário livre que caiba este serviço neste dia. Se precisar, digite o horário no campo acima.";
    marcarEncaixe();
  }
  painelNovo.recarregar = carregarEncaixes;
  const nome = el("input", { id: "n-nome", autocomplete: "off", maxlength: "60", required: true });
  const tel = el("input", { id: "n-tel", type: "tel", inputmode: "numeric", autocomplete: "off", placeholder: "Opcional",
    oninput: (e) => { e.target.value = mascaraTel(e.target.value); } });
  const jaAtendido = el("input", { id: "n-feito", type: "checkbox", class: "check", onchange: () => { blocoValor.hidden = !jaAtendido.checked; preencherValor(); } });
  const valor = el("input", { id: "n-valor", inputmode: "decimal", autocomplete: "off" });
  const formaSel = el("select", { id: "n-forma" }, [["", "Forma de pagamento"], ["pix", "Pix"], ["dinheiro", "Dinheiro"], ["cartao", "Cartão"]].map(([v, t]) => el("option", { value: v, text: t })));
  const blocoValor = el("div", { class: "dupla", hidden: true },
    el("div", { class: "campo" }, el("label", { for: "n-valor", text: "Valor recebido" }), valor),
    el("div", { class: "campo" }, el("label", { for: "n-forma", text: "Pagamento" }), formaSel));
  const preencherValor = () => { const s = st.servicos.find((x) => x.id === Number(sel.value)); if (s) valor.value = valorCampo(s.preco_centavos); };
  sel.addEventListener("change", preencherValor);
  sel.addEventListener("change", () => carregarEncaixes());
  const erro = el("div", { class: "erro", role: "alert", hidden: true });
  const selProf = seletorProf("n-prof", false);
  if (selProf) selProf.addEventListener("change", () => carregarEncaixes());

  const form = el("form", { class: "form", onsubmit: async (e) => {
    e.preventDefault(); erro.hidden = true;
    const falha = (t) => { erro.textContent = t; erro.hidden = false; };
    if (nome.value.trim().length < 2) return falha(ERROS.NOME_INVALIDO);
    if (tel.value && !telValido(tel.value)) return falha(ERROS.TELEFONE_INVALIDO);
    const registro = {
      servico_id: Number(sel.value), cliente_nome: nome.value.trim(), cliente_tel: tel.value ? telParaWa(tel.value) : null,
      inicio: `${st.dia}T${hora.value}:00${OFF}`, origem: "barbeiro", aceita_whatsapp: !!tel.value && !jaAtendido.checked
    };
    if (selProf) registro.profissional_id = Number(selProf.value);
    if (jaAtendido.checked) {
      const v = centavosDe(valor.value);
      if (v == null) return falha("Informe o valor recebido.");
      Object.assign(registro, { status: "concluido", valor_cobrado_centavos: v, forma_pagamento: formaSel.value || null });
    }
    const { error } = await sb.from("agendamentos").insert(registro);
    if (error) return falha(msgErro(error));
    nome.value = ""; tel.value = ""; jaAtendido.checked = false; blocoValor.hidden = true;
    toast(registro.status === "concluido" ? "Atendimento registrado" : "Atendimento adicionado");
    carregar();
  } },
    el("div", { class: "campo" }, el("label", { for: "n-servico", text: "Serviço" }), sel),
    selProf ? el("div", { class: "campo" }, el("label", { for: "n-prof", text: "Profissional" }), selProf) : null,
    el("div", { class: "dupla" },
      el("div", { class: "campo" }, el("label", { for: "n-hora", text: "Horário" }), hora),
      el("div", { class: "campo" }, el("label", { for: "n-tel", text: "WhatsApp" }), tel)),
    encaixes,
    notaEncaixe,
    el("div", { class: "campo" }, el("label", { for: "n-nome", text: "Nome do cliente" }), nome),
    el("label", { class: "opcao" }, jaAtendido, "Já foi atendido (registrar o pagamento)"),
    blocoValor,
    el("p", { class: "nota", text: "Com WhatsApp, o cliente entra no histórico e nos relatórios por cliente. Sem ele, conta só no faturamento." }),
    erro,
    el("button", { class: "btn", type: "submit" }, "Adicionar no dia selecionado"));
  const painel = el("details", { class: "painel" }, el("summary", {}, "Novo atendimento"), form);
  painel.addEventListener("toggle", () => { if (painel.open) carregarEncaixes(); });
  return painel;
}

// Seletor de profissional (só existe quando há equipe). Começa no filtro da agenda.
function seletorProf(id, comTodos) {
  if (!temEquipe()) return null;
  const opcoes = st.profs.filter((p) => p.ativo).map((p) => [String(p.id), p.nome]);
  if (comTodos) opcoes.unshift(["", "Barbearia toda (todos)"]);
  return el("select", { id }, opcoes.map(([v, t]) => el("option", { value: v, text: t,
    selected: st.filtro ? v === String(st.filtro) : (comTodos ? v === "" : false) })));
}

// ---------- Bloqueios ----------
function painelBloqueio() {
  const ini = el("input", { id: "b-ini", type: "time", step: "900", value: "09:00" });
  const dur = el("select", { id: "b-dur" },
    [["30", "30 min"], ["60", "1 hora"], ["120", "2 horas"], ["180", "3 horas"], ["dia", "Dia inteiro"]].map(([v, t]) => el("option", { value: v, text: t })));
  const motivo = el("input", { id: "b-motivo", maxlength: "80", placeholder: "Ex.: médico, folga, feriado" });
  const erro = el("div", { class: "erro", role: "alert", hidden: true });
  const selProf = seletorProf("b-prof", true);
  const form = el("form", { class: "form", onsubmit: async (e) => {
    e.preventDefault(); erro.hidden = true;
    let inicio, fim;
    if (dur.value === "dia") { inicio = inicioDoDia(st.dia); fim = inicioDoDia(addDias(st.dia, 1)); }
    else {
      inicio = `${st.dia}T${ini.value}:00${OFF}`;
      fim = new Date(new Date(inicio).getTime() + Number(dur.value) * 60000).toISOString();
    }
    const { error } = await sb.from("bloqueios").insert({ inicio, fim, motivo: motivo.value.trim(),
      profissional_id: selProf && selProf.value ? Number(selProf.value) : null });
    if (error) { erro.textContent = msgErro(error); erro.hidden = false; return; }
    motivo.value = "";
    toast("Horário bloqueado");
    carregar();
  } },
    el("div", { class: "dupla" },
      el("div", { class: "campo" }, el("label", { for: "b-ini", text: "Início" }), ini),
      el("div", { class: "campo" }, el("label", { for: "b-dur", text: "Duração" }), dur)),
    selProf ? el("div", { class: "campo" }, el("label", { for: "b-prof", text: "Bloquear para" }), selProf) : null,
    el("div", { class: "campo" }, el("label", { for: "b-motivo", text: "Motivo (opcional)" }), motivo),
    erro,
    el("button", { class: "btn secundario", type: "submit" }, "Bloquear no dia selecionado"),
    el("p", { class: "nota", text: "O período bloqueado some da tela de agendamento dos clientes." }));
  return el("details", { class: "painel" }, el("summary", {}, "Bloquear horário"), form);
}

// ---------- Atualização automática ----------
function assinarTempoReal() {
  if (st.canal) sb.removeChannel(st.canal);
  st.canal = sb.channel("agenda")
    .on("postgres_changes", { event: "*", schema: "public", table: "agendamentos" }, (p) => {
      if (p.eventType === "INSERT" && p.new && p.new.origem === "site") toast("Novo agendamento recebido");
      if (!st.fechando) carregar(); // não atrapalha quem está digitando um valor
    })
    .subscribe();
}
document.addEventListener("visibilitychange", () => {
  if (!document.hidden && !document.getElementById("nav").hidden && !st.fechando) carregar();
});

exigirBarbeiro(entrar);
