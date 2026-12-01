// Meus horários: próximos horários, últimos atendimentos e cartão fidelidade.
// Com a confirmação por código ligada, vem do banco (pelo número confirmado neste celular).
// Desligada, mostra os horários marcados neste celular.
"use strict";

const app = document.getElementById("app");
let info = null;

function cartaoFidelidade(f) {
  if (!f || !f.meta) return null;
  const selos = Math.min(f.selos, f.meta), falta = f.meta - selos;
  return el("section", { class: "cartao fidelidade", "aria-label": `Cartão fidelidade: ${selos} de ${f.meta}` },
    el("h3", { class: "sub", text: "Cartão fidelidade" }),
    el("div", { class: "selos", "aria-hidden": "true" }, Array.from({ length: f.meta }, (_, i) => el("span", { class: "selo-fid" + (i < selos ? " cheio" : "") }))),
    el("p", { class: "nota", text: falta ? `${selos} de ${f.meta}. Faltam ${falta} para ganhar ${f.premio}.` : `Completo! Você ganhou ${f.premio}. Avise no próximo atendimento.` }));
}

function linhaHorario(h, mostrarProf, comLink) {
  const texto = `${h.servico}${mostrarProf && h.profissional ? ` com ${h.profissional}` : ""}`;
  const filhos = [
    el("div", { class: "hora" }, el("small", { class: "data", text: dataDe(h.inicio) }), fmtHora(h.inicio)),
    el("div", {}, el("div", { class: "quem", text: texto }),
      comLink ? el("div", { class: "acoes" }, el("a", { class: "larga", href: linkGerenciar(h.token) }, "Ver, remarcar ou cancelar")) : null)
  ];
  return el("div", { class: "item" }, filhos);
}

async function carregar() {
  const { data } = await sb.rpc("info_publica");
  info = data || {};
  const acesso = acessoSalvo();
  if (acesso) return doBanco(acesso);
  if (info.confirmar_por_codigo) return pedirNumero();
  return desteCelular();
}

// Número confirmado: tudo vem do banco
async function doBanco(acesso) {
  preencher(app, el("p", { class: "carregando", text: "Carregando…" }));
  const { data: d, error } = await sb.rpc("meus_horarios", { p_chave: acesso.chave });
  if (error) {
    if (/CODIGO_NECESSARIO/.test(error.message || "")) { esquecerAcesso(); return info.confirmar_por_codigo ? pedirNumero() : desteCelular(); }
    preencher(app, el("p", { class: "vazio", text: msgErro(error) }));
    return;
  }
  preencher(app,
    el("p", { class: "titulo-ok", text: d.nome ? `Olá, ${d.nome}` : "Meus horários" }),
    el("p", { class: "nota", text: `WhatsApp confirmado: ${telBonito(d.tel)}` }),
    el("section", {}, el("h2", { text: "Próximos" }),
      d.proximos.length ? el("div", { class: "agenda" }, d.proximos.map((h) => linhaHorario(h, d.mostrar_profissional, true)))
        : el("p", { class: "vazio", text: "Nenhum horário marcado." })),
    el("a", { class: "btn", href: "index.html" }, "Agendar horário"),
    cartaoFidelidade(d.fidelidade),
    d.ultimos.length ? el("section", {}, el("h2", { text: "Últimos atendimentos" }),
      el("div", { class: "agenda" }, d.ultimos.map((h) => linhaHorario(h, d.mostrar_profissional, false)))) : null,
    el("button", { type: "button", class: "link-simples", onclick: async () => {
      await sb.rpc("sair_do_aparelho", { p_chave: acesso.chave });
      esquecerAcesso();
      toastSimples("Este celular não está mais conectado ao seu número.");
      carregar();
    } }, "Sair deste celular"));
}

// Confirmação ligada, celular ainda não conectado: pede o número e o código
function pedirNumero() {
  const salvo = ler("cliente", null);
  const tel = el("input", { id: "tel", type: "tel", inputmode: "numeric", autocomplete: "tel-national", placeholder: "(37) 9 9999-9999",
    value: salvo?.tel ? mascaraTel(salvo.tel) : "", oninput: (e) => { e.target.value = mascaraTel(e.target.value); } });
  const erro = el("div", { class: "erro", role: "alert", hidden: true });
  preencher(app,
    el("p", { class: "titulo-ok", text: "Meus horários" }),
    el("p", { text: "Confirme seu WhatsApp para ver seus horários e o cartão fidelidade. É só na primeira vez neste celular." }),
    el("div", { class: "form" },
      el("div", { class: "campo" }, el("label", { for: "tel", text: "WhatsApp com DDD" }), tel),
      erro,
      el("button", { type: "button", class: "btn", onclick: async () => {
        erro.hidden = true;
        if (!telValido(tel.value)) { erro.textContent = ERROS.TELEFONE_INVALIDO; erro.hidden = false; return; }
        const chave = await confirmarNumero(tel.value);
        if (chave) carregar();
      } }, "Receber código no WhatsApp")));
}

// Confirmação desligada: horários marcados neste celular (guardados ao agendar)
async function desteCelular() {
  const lista = ler("meus-horarios", []);
  if (!lista.length) {
    preencher(app, el("p", { class: "titulo-ok", text: "Meus horários" }),
      el("p", { class: "vazio", text: "Nenhum horário marcado neste celular. O link de cada horário também chega no seu WhatsApp." }),
      el("a", { class: "btn", href: "index.html" }, "Agendar horário"));
    return;
  }
  const res = await Promise.all(lista.map((m) => sb.rpc("ver_agendamento", { p_token: m.token }).then((r) => r.data && { ...r.data, token: m.token })));
  const proximos = res.filter((a) => a && ["marcado", "confirmado"].includes(a.status) && new Date(a.inicio) > new Date())
    .sort((x, y) => new Date(x.inicio) - new Date(y.inicio));
  const fid = res.find((a) => a?.fidelidade)?.fidelidade;
  preencher(app,
    el("p", { class: "titulo-ok", text: "Meus horários" }),
    el("section", {}, el("h2", { text: "Próximos" }),
      proximos.length ? el("div", { class: "agenda" }, proximos.map((h) => linhaHorario(h, h.mostrar_profissional, true)))
        : el("p", { class: "vazio", text: "Nenhum horário marcado neste celular." })),
    el("a", { class: "btn", href: "index.html" }, "Agendar horário"),
    cartaoFidelidade(fid),
    el("p", { class: "nota", text: "Mostramos os horários marcados neste celular. O link de cada horário também chega no seu WhatsApp." }));
}

function toastSimples(texto) {
  const t = el("div", { class: "toast", role: "status", text: texto });
  document.body.append(t); setTimeout(() => t.remove(), 2600);
}

carregar();
