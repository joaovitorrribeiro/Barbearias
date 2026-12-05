// Tela do link secreto: o cliente vê, remarca ou cancela o próprio horário,
// acompanha o cartão fidelidade e pode parar os convites de retorno.
"use strict";

const app = document.getElementById("app");
const params = new URLSearchParams(location.search);
const token = params.get("t") || "";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const NOMES_STATUS = { marcado: "Marcado", confirmado: "Presença confirmada", concluido: "Atendimento concluído", faltou: "Não compareceu", cancelado: "Cancelado" };
let info = null;
const zapBarbearia = () => info?.whatsapp || CFG.WHATSAPP_BARBEARIA;

function aviso(texto) {
  limpar(app).append(el("p", { class: "vazio", text: texto }), el("a", { class: "btn", href: "index.html" }, "Agendar um horário"));
}

async function carregar() {
  if (!UUID.test(token)) { aviso("Link inválido. Confira se o endereço foi copiado inteiro."); return; }
  const [ag, inf] = await Promise.all([sb.rpc("ver_agendamento", { p_token: token }), sb.rpc("info_publica")]);
  info = inf.data || null;
  if (ag.error) { aviso(msgErro(ag.error)); return; }
  if (!ag.data) { aviso("Não encontramos este agendamento."); return; }
  if (params.get("sair") === "1") { telaSair(ag.data); return; }
  desenhar(ag.data);
}

function cartaoHorario(a) {
  return el("div", { class: "cartao" },
    el("div", { class: "linha" }, el("span", { text: "Serviço" }), el("span", { text: a.servico })),
    a.mostrar_profissional ? el("div", { class: "linha" }, el("span", { text: "Com" }), el("span", { text: a.profissional })) : null,
    el("div", { class: "linha" }, el("span", { text: "Dia" }), el("span", { text: dataDe(a.inicio) })),
    el("div", { class: "linha" }, el("span", { text: "Horário" }), el("span", { text: `${fmtHora(a.inicio)} às ${fmtHora(a.fim)}` })),
    el("div", { class: "linha" }, el("span", { text: "Valor" }), el("span", { text: brl(a.preco_centavos) })),
    el("div", { class: "linha" }, el("span", { text: "Situação" }), el("span", { text: NOMES_STATUS[a.status] || a.status })),
    a.endereco ? el("div", { class: "linha" }, el("span", { text: "Endereço" }), el("span", { text: a.endereco })) : null);
}

// Cartão fidelidade: um selo por atendimento concluído
function cartaoFidelidade(f) {
  if (!f || !f.meta) return null;
  const selos = Math.min(f.selos, f.meta);
  const falta = f.meta - selos;
  return el("section", { class: "cartao fidelidade", "aria-label": `Cartão fidelidade: ${selos} de ${f.meta}` },
    el("h3", { class: "sub", text: "Cartão fidelidade" }),
    el("div", { class: "selos", "aria-hidden": "true" }, Array.from({ length: f.meta }, (_, i) => el("span", { class: "selo-fid" + (i < selos ? " cheio" : "") }))),
    el("p", { class: "nota", text: falta ? `${selos} de ${f.meta}. Faltam ${falta} para ganhar ${f.premio}.` : `Completo! Você ganhou ${f.premio}. Avise no próximo atendimento.` }));
}

function desenhar(a, modo) {
  const cancelado = a.status === "cancelado";
  const filhos = [
    el("p", { class: cancelado ? "titulo-aviso" : "titulo-ok", text: cancelado ? "Horário cancelado" : `Olá, ${a.nome}` }),
    cartaoHorario(a)
  ];
  const ativo = ["marcado", "confirmado"].includes(a.status);

  if (ativo && (a.pode_remarcar || a.pode_cancelar)) {
    if (modo === "cancelar") {
      filhos.push(el("div", { class: "destaque" },
        el("b", { text: "Cancelar este horário?" }),
        a.pode_remarcar ? el("span", { text: "Se for só mudar o dia ou a hora, use Remarcar: você não perde a vez." }) : null,
        el("button", { class: "btn perigo", type: "button", onclick: () => cancelar(a) }, "Sim, cancelar"),
        el("button", { class: "btn secundario", type: "button", onclick: () => desenhar(a) }, "Voltar")));
    } else {
      if (a.pode_remarcar) filhos.push(el("button", { class: "btn", type: "button", onclick: () => remarcar(a) }, "Remarcar"));
      if (a.pode_cancelar) filhos.push(el("button", { class: "btn secundario", type: "button", onclick: () => desenhar(a, "cancelar") }, "Cancelar horário"));
      if (!a.pode_remarcar && a.pode_cancelar) filhos.push(el("p", { class: "nota", text: "Este horário não pode mais ser remarcado pelo site. Para mudar, cancele e agende de novo, ou fale com a barbearia." }));
    }
  } else if (ativo) {
    filhos.push(el("p", { class: "nota", text: `Mudanças pelo site só até ${a.limite_horas}h antes. Agora, fale direto com a barbearia.` }),
      el("a", { class: "btn wpp", href: waLink(zapBarbearia(), `Olá! Preciso falar sobre meu horário de ${dataDe(a.inicio)} às ${fmtHora(a.inicio)}.`), target: "_blank", rel: "noopener" }, "Falar com a barbearia"));
  }
  if (cancelado || a.status === "concluido") filhos.push(el("a", { class: "btn", href: "index.html" }, "Agendar novo horário"));
  filhos.push(cartaoFidelidade(a.fidelidade));
  preencher(app, filhos);
}

// ---------- Remarcar: mesmo serviço e mesmo profissional, outro dia ou hora ----------
function remarcar(a) {
  const prof = info?.profissionais?.find((p) => p.id === a.profissional_id);
  const diasAbertos = prof?.dias_semana || info?.dias_semana || [0, 1, 2, 3, 4, 5, 6];
  const hoje = info?.hoje || hojeLocal();
  const dias = [];
  for (let i = 0; i <= (info?.dias_a_frente ?? 21); i++) dias.push(addDias(hoje, i));
  const aberto = (ymd) => diasAbertos.includes(diaSemana(ymd)) || !!dataEspecial(info, ymd);
  const est = { dia: ymdDe(a.inicio), hora: null, pedido: 0 };
  if (!aberto(est.dia) || !dias.includes(est.dia)) est.dia = dias.find(aberto);

  const secDias = el("div"), secHoras = el("div", { "aria-live": "polite" });
  const erro = el("div", { class: "erro", role: "alert", hidden: true });
  const confirmar = el("button", { class: "btn", type: "button", disabled: true, onclick: salvar }, "Escolha o novo horário");

  function desenharDias() {
    const faixa = faixaDias(dias, est.dia, aberto, (ymd) => { est.dia = ymd; est.hora = null; desenharDias(); carregarHoras(); }, { calendario: true });
    preencher(secDias, faixa);
    requestAnimationFrame(() => rolarDiaSelecionado(faixa));
  }
  async function carregarHoras() {
    atualizarBotao();
    const pedido = ++est.pedido;
    preencher(secHoras, el("p", { class: "carregando", text: "Buscando horários livres…" }));
    const { data, error } = await sb.rpc("horarios_para_remarcar", { p_token: token, p_dia: est.dia });
    if (pedido !== est.pedido) return;
    if (error) { preencher(secHoras, el("p", { class: "vazio", text: msgErro(error) })); return; }
    const atual = ymdDe(a.inicio) === est.dia ? fmtHora(a.inicio) : null;
    const lista = (data || []).map((r) => r.hora).filter((h) => h !== atual);
    if (!lista.length) { preencher(secHoras, el("p", { class: "vazio", text: `Sem outros horários livres em ${dataCurta(est.dia).toLowerCase()}. Escolha outro dia.` })); return; }
    preencher(secHoras, gradeHorarios(lista, est.hora, (h) => { est.hora = h; atualizarBotao(); }));
  }
  function atualizarBotao() {
    confirmar.disabled = !est.hora;
    confirmar.textContent = est.hora ? `Mudar para ${dataCurta(est.dia)}, ${est.hora}` : "Escolha o novo horário";
  }
  async function salvar() {
    erro.hidden = true;
    confirmar.disabled = true; confirmar.textContent = "Remarcando…";
    const { data, error } = await sb.rpc("remarcar_agendamento", { p_token: token, p_dia: est.dia, p_hora: est.hora });
    if (error) {
      erro.textContent = msgErro(error); erro.hidden = false;
      if (/HORARIO_INDISPONIVEL/.test(error.message || "")) { est.hora = null; carregarHoras(); } else atualizarBotao();
      return;
    }
    const antigo = { inicio: a.inicio };
    const { data: novo } = await sb.rpc("ver_agendamento", { p_token: token });
    const n = novo || { ...a, inicio: data.inicio, fim: data.fim };
    preencher(app,
      el("p", { class: "titulo-ok", text: "Horário remarcado" }),
      cartaoHorario(n),
      !CFG.WHATSAPP_AUTOMATICO ? el("div", { class: "destaque" },
        el("b", { text: "Avise a barbearia" }),
        el("a", { class: "btn wpp", target: "_blank", rel: "noopener", href: waLink(zapBarbearia(),
          `Olá! Remarquei meu horário de ${a.servico.toLowerCase()}${a.mostrar_profissional ? ` com ${a.profissional}` : ""}: era ${dataDe(antigo.inicio)} às ${fmtHora(antigo.inicio)}, agora é ${dataDe(n.inicio)} às ${fmtHora(n.inicio)}.`) }, "Avisar pelo WhatsApp"))
        : el("p", { class: "nota", text: "Você vai receber a nova confirmação no WhatsApp." }),
      el("button", { class: "btn secundario", type: "button", onclick: () => desenhar(n) }, "Ver meu horário"));
  }

  preencher(app,
    el("p", { class: "titulo-ok", text: "Remarcar" }),
    el("p", { class: "nota", text: `Hoje: ${a.servico}${a.mostrar_profissional ? ` com ${a.profissional}` : ""}, ${dataDe(a.inicio).toLowerCase()} às ${fmtHora(a.inicio)}. Escolha o novo dia e horário.` }),
    secDias, secHoras, erro, confirmar,
    el("button", { class: "btn secundario", type: "button", onclick: () => desenhar(a) }, "Voltar"));
  desenharDias();
  carregarHoras();
}

async function cancelar(a) {
  const { error } = await sb.rpc("cancelar_agendamento", { p_token: token });
  if (error) { aviso(msgErro(error)); return; }
  const novo = { ...a, status: "cancelado", pode_cancelar: false, pode_remarcar: false };
  desenhar(novo);
  if (!CFG.WHATSAPP_AUTOMATICO) {
    app.append(el("div", { class: "destaque" },
      el("span", { text: "Avise a barbearia para liberar o horário:" }),
      el("a", { class: "btn wpp", target: "_blank", rel: "noopener",
        href: waLink(zapBarbearia(), `Olá! Cancelei meu horário de ${a.servico.toLowerCase()} em ${dataDe(a.inicio)} às ${fmtHora(a.inicio)}.`) }, "Avisar pelo WhatsApp")));
  }
}

// ---------- Parar convites de retorno ----------
function telaSair(a) {
  preencher(app,
    el("p", { class: "titulo-ok", text: "Lembretes de retorno" }),
    el("p", { text: "Quer parar de receber o lembrete de que está na hora de voltar? Os avisos sobre horários marcados continuam." }),
    el("button", { class: "btn", type: "button", onclick: async (e) => {
      e.currentTarget.disabled = true;
      const { error } = await sb.rpc("sair_dos_convites", { p_token: token });
      if (error) { aviso(msgErro(error)); return; }
      preencher(app, el("p", { class: "titulo-ok", text: "Pronto" }),
        el("p", { text: "Você não vai mais receber lembretes de retorno. Quando quiser, é só agendar pelo site." }),
        el("a", { class: "btn secundario", href: "index.html" }, "Agendar um horário"));
    } }, "Parar os lembretes de retorno"),
    el("button", { class: "btn secundario", type: "button", onclick: () => desenhar(a) }, "Ver meu horário"));
}

carregar();
