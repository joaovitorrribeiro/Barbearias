// Gestão: números do período, comparação, serviços, horários, clientes e exportação.
"use strict";

const app = document.getElementById("app");
const SEMANA_LONGA = ["Domingo", "Segunda", "Terça", "Quarta", "Quinta", "Sexta", "Sábado"];
const st = { periodo: "mes", ini: null, fim: null, dados: null, aba: "ranking", busca: "", ordem: "gasto", pedido: 0 };

function definirPeriodo(tipo) {
  const hoje = hojeLocal();
  const { y, m } = partes(hoje);
  const primeiroDoMes = `${y}-${String(m).padStart(2, "0")}-01`;
  st.periodo = tipo;
  if (tipo === "hoje") { st.ini = hoje; st.fim = hoje; }
  if (tipo === "7d") { st.ini = addDias(hoje, -6); st.fim = hoje; }
  if (tipo === "mes") { st.ini = primeiroDoMes; st.fim = hoje; }
  if (tipo === "mes_passado") { st.fim = addDias(primeiroDoMes, -1); st.ini = st.fim.slice(0, 8) + "01"; }
  if (tipo === "90d") { st.ini = addDias(hoje, -89); st.fim = hoje; }
}
const NOMES_PERIODO = { hoje: "Hoje", "7d": "7 dias", mes: "Este mês", mes_passado: "Mês passado", "90d": "90 dias", outro: "Outro" };

let secPeriodo, secResumo, secClientes;
function entrar() {
  definirPeriodo("mes");
  secPeriodo = el("section");
  secResumo = el("div", { class: "gestao", "aria-live": "polite" });
  secClientes = el("section");
  limpar(app).append(secPeriodo, secResumo, secClientes);
  desenharPeriodo();
  carregar();
}

// ---------- Período ----------
function desenharPeriodo() {
  const ini = el("input", { type: "date", id: "p-ini", value: st.ini, "aria-label": "Data inicial" });
  const fim = el("input", { type: "date", id: "p-fim", value: st.fim, "aria-label": "Data final" });
  const aplicar = () => { if (ini.value && fim.value) { st.ini = ini.value; st.fim = fim.value; carregar(); } };
  ini.addEventListener("change", aplicar); fim.addEventListener("change", aplicar);
  preencher(secPeriodo,
    el("div", { class: "chips rolagem", role: "group", "aria-label": "Período" },
      Object.entries(NOMES_PERIODO).map(([k, t]) => el("button", { type: "button", class: "chip", "aria-pressed": String(st.periodo === k),
        onclick: () => { if (k !== "outro") definirPeriodo(k); else st.periodo = "outro"; desenharPeriodo(); if (k !== "outro") carregar(); } }, t))),
    st.periodo === "outro" ? el("div", { class: "dupla periodo-livre" }, ini, fim) : null,
    el("p", { class: "nota", text: `${dataDe(st.ini + "T12:00:00" + CFG.FUSO_OFFSET)} até ${dataDe(st.fim + "T12:00:00" + CFG.FUSO_OFFSET)}` }));
}

async function carregar() {
  const pedido = ++st.pedido;
  limpar(secResumo).append(el("p", { class: "carregando", text: "Calculando…" }));
  const [r, x] = await Promise.all([
    sb.rpc("relatorio", { p_ini: st.ini, p_fim: st.fim }),
    sb.rpc("relatorio_extra", { p_ini: st.ini, p_fim: st.fim })
  ]);
  if (pedido !== st.pedido) return;
  const error = r.error || x.error;
  if (error) { limpar(secResumo).append(el("p", { class: "vazio", text: msgErro(error) })); return; }
  st.dados = r.data;
  st.extra = x.data;
  desenharResumo();
  desenharClientes();
}

// ---------- Resumo ----------
function variacao(atual, anterior) {
  if (!anterior) return atual ? el("span", { class: "var neutro", text: "sem base anterior" }) : null;
  const v = (atual - anterior) / anterior * 100;
  const txt = `${v >= 0 ? "▲" : "▼"} ${Math.abs(v).toLocaleString("pt-BR", { maximumFractionDigits: 0 })}% vs período anterior`;
  return el("span", { class: "var " + (v >= 0 ? "sobe" : "desce"), text: txt });
}
function bloco(titulo, valor, detalhe, extra, classe) {
  return el("div", { class: "kpi" + (classe ? " " + classe : "") },
    el("span", { class: "rotulo", text: titulo }), el("b", { text: valor }),
    detalhe ? el("span", { class: "det", text: detalhe }) : null, extra || null);
}
function barras(titulo, linhas, fmt) {
  if (!linhas.length) return null;
  const max = Math.max(...linhas.map((l) => l.v), 1);
  return el("section", { class: "cartao" },
    el("h3", { class: "sub", text: titulo }),
    el("div", { class: "barras" }, linhas.map((l) => {
      const barra = el("span", { class: "barra-cheia" });
      barra.style.width = Math.max(3, l.v / max * 100) + "%";
      return el("div", { class: "barra-linha" + (l.destaque ? " destaque" : "") },
        el("span", { class: "barra-rot", text: l.rot }),
        el("span", { class: "barra-trilho" }, barra),
        el("span", { class: "barra-val", text: fmt(l) }));
    })));
}

function insights(d) {
  const out = [];
  if (d.valor_faltas > 0) out.push(`As faltas deixaram de render ${brl(d.valor_faltas)}. Lembretes e confirmação de presença atacam esse número.`);
  if (d.descontos > 0 && d.valor_tabela) out.push(`Descontos somaram ${brl(d.descontos)}, ${pct(d.descontos, d.valor_tabela)} do valor de tabela.`);
  const ocup = d.minutos_disponiveis ? d.minutos_atendidos / d.minutos_disponiveis : 0;
  if (d.minutos_disponiveis && ocup < 0.5) out.push(`A agenda ficou ${pct(d.minutos_disponiveis - d.minutos_atendidos, d.minutos_disponiveis)} vazia. Os dias e horários mais fracos abaixo mostram onde vale fazer promoção.`);
  const dias = [...d.por_dia_semana].sort((a, b) => b.qtd - a.qtd);
  if (dias.length >= 2) out.push(`${SEMANA_LONGA[dias[0].dow]} foi o dia mais movimentado; ${SEMANA_LONGA[dias[dias.length - 1].dow].toLowerCase()}, o mais fraco.`);
  if (d.sem_fechamento) out.push(`${d.sem_fechamento} atendimento${d.sem_fechamento > 1 ? "s passados estão" : " passado está"} sem fechamento, então os números podem estar abaixo do real.`);
  return out.slice(0, 4);
}

function desenharResumo() {
  const d = st.dados;
  const ant = d.anterior;
  const ticket = d.atendimentos ? Math.round(d.receita / d.atendimentos) : 0;
  const ticketAnt = ant.atendimentos ? Math.round(ant.receita / ant.atendimentos) : 0;
  const totalComparecer = d.atendimentos + d.faltas;
  const ocupacao = d.minutos_disponiveis ? pct(d.minutos_atendidos, d.minutos_disponiveis) : "–";
  const dicas = insights(d);

  const filhos = [];
  if (d.sem_fechamento) {
    filhos.push(el("a", { class: "aviso-faixa", href: "barbeiro.html" },
      `${d.sem_fechamento} sem fechamento neste período. Toque para fechar na agenda.`));
  }
  filhos.push(el("div", { class: "kpi principal" },
    el("span", { class: "rotulo", text: "Faturamento recebido" }),
    el("b", { text: brl(d.receita) }),
    variacao(d.receita, ant.receita)));

  filhos.push(el("div", { class: "kpis" },
    bloco("Atendimentos", String(d.atendimentos), null, variacao(d.atendimentos, ant.atendimentos)),
    bloco("Ticket médio", brl(ticket), null, variacao(ticket, ticketAnt)),
    bloco("Descontos", brl(d.descontos), d.qtd_com_desconto ? `${d.qtd_com_desconto} atend. · ${pct(d.descontos, d.valor_tabela)} da tabela` : "nenhum desconto"),
    bloco("Faltas", String(d.faltas), totalComparecer ? `${pct(d.faltas, totalComparecer)} dos horários · ${brl(d.valor_faltas)} perdidos` : "–", null, d.faltas ? "ruim" : ""),
    bloco("Agenda ocupada", ocupacao, `${Math.round(d.minutos_atendidos / 60)}h atendidas de ${Math.round(d.minutos_disponiveis / 60)}h abertas`),
    bloco("Clientes", String(d.clientes_atendidos + d.avulsos), `${d.clientes_novos} novos${d.avulsos ? ` · ${d.avulsos} sem cadastro` : ""}`),
    d.agendados_futuros ? bloco("Já agendado", brl(d.previsto_futuro), `${d.agendados_futuros} horário${d.agendados_futuros === 1 ? "" : "s"} à frente`) : null,
    bloco("Cancelamentos", String(d.cancelados_cliente + d.cancelados_barbeiro), `${d.cancelados_cliente} pelo cliente`)));

  if (dicas.length) filhos.push(el("section", { class: "cartao dicas" }, el("h3", { class: "sub", text: "O que os números mostram" }),
    el("ul", {}, dicas.map((t) => el("li", { text: t })))));

  filhos.push(
    barras("Serviços", d.por_servico.map((s) => ({ rot: s.servico, v: s.receita, q: s.qtd })), (l) => `${brl(l.v).replace(",00", "")} · ${l.q}x`),
    barras("Dias da semana", d.por_dia_semana.map((s) => ({ rot: SEMANA[s.dow], v: s.qtd, r: s.receita })), (l) => `${l.v} · ${brl(l.r).replace(",00", "")}`),
    barras("Horários mais procurados", d.por_hora.map((h) => ({ rot: `${String(h.hora).padStart(2, "0")}h`, v: h.qtd })), (l) => `${l.v}`),
    barras("Formas de pagamento", d.por_pagamento.map((p) => ({ rot: FORMAS[p.forma] || p.forma, v: p.receita, q: p.qtd })), (l) => `${brl(l.v).replace(",00", "")} · ${l.q}x`));

  const profs = st.extra?.por_profissional || [];
  if (profs.length > 1) filhos.push(barras("Por profissional", profs.map((p) => ({ rot: p.nome, v: p.receita, q: p.atendimentos, f: p.faltas })),
    (l) => `${brl(l.v).replace(",00", "")} · ${l.q}x${l.f ? ` · ${l.f} falta${l.f > 1 ? "s" : ""}` : ""}`));

  filhos.push(resultadosApp(d, st.extra?.app));

  filhos.push(el("button", { type: "button", class: "btn secundario", onclick: exportar }, "Exportar atendimentos do período (planilha)"));
  limpar(secResumo).append(...filhos.filter(Boolean));
}

// O que o app fez pela barbearia no período: argumento para o dono (e para vender o app)
function resultadosApp(d, a) {
  if (!a) return null;
  const totalOrigem = d.origem_site + d.origem_manual;
  const linhas = [
    [`${a.agendados_pelo_link}`, "agendaram sozinhos pelo link", totalOrigem ? `${pct(d.origem_site, totalOrigem)} dos horários, sem você parar o corte para responder` : null],
    [`${a.remarcados_pelo_link}`, "remarcaram pelo link", "em vez de faltar ou de pedir no WhatsApp"],
    [`${a.vagas_preenchidas_fila}`, "vagas preenchidas pela fila de espera", a.na_fila_agora ? `${a.na_fila_agora} pessoa${a.na_fila_agora > 1 ? "s" : ""} na fila agora` : null],
    [`${a.convites_retorno}`, "convites de retorno enviados", a.convites_retorno ? `${a.voltaram_apos_convite} agendaram em até 21 dias` : null],
    [`${a.lembretes_enviados}`, "lembretes enviados", d.faltas + d.atendimentos ? `faltas no período: ${pct(d.faltas, d.faltas + d.atendimentos)}` : null],
    [`${a.avaliacoes_pedidas}`, "pedidos de avaliação no Google", null],
    [`${a.premios_usados}`, "prêmios de fidelidade usados", null]
  ].filter(([n]) => n !== "0");
  if (!linhas.length) return null;
  return el("section", { class: "cartao resultados" },
    el("h3", { class: "sub", text: "O que o app fez no período" }),
    linhas.map(([n, t, det]) => el("div", { class: "resultado" }, el("b", { text: n }),
      el("span", {}, t, det ? el("small", { text: det }) : null))));
}

// ---------- Clientes ----------
function desenharClientes() {
  const abas = [["ranking", "Mais gastaram"], ["busca", "Buscar"], ["sumidos", "Sumidos"]];
  const corpo = el("div", { class: "clientes-corpo" });
  limpar(secClientes).append(
    el("h2", { text: "Clientes" }),
    el("div", { class: "chips", role: "tablist" }, abas.map(([k, t]) => el("button", { type: "button", role: "tab", class: "chip",
      "aria-selected": String(st.aba === k), "aria-pressed": String(st.aba === k),
      onclick: () => { st.aba = k; desenharClientes(); } }, t))),
    corpo);
  if (st.aba === "ranking") listaClientes(corpo, st.dados.ranking, "Ninguém atendido com WhatsApp neste período.", "periodo");
  if (st.aba === "busca") abaBusca(corpo);
  if (st.aba === "sumidos") abaSumidos(corpo);
}

function linhaCliente(c, modo) {
  const det = modo === "sumido"
    ? `Vinha a cada ${c.intervalo} dias · sumido há ${c.dias_sem_vir} dias · ${brl(c.gasto)} no total`
    : `${c.visitas} visita${c.visitas === 1 ? "" : "s"} · ${brl(c.gasto)}${c.ultima ? " · última " + dataDe(c.ultima).toLowerCase() : ""}${c.faltas ? ` · ${c.faltas} falta${c.faltas > 1 ? "s" : ""}` : ""}`;
  return el("button", { type: "button", class: "cliente-linha", onclick: () => abrirCliente(c.tel) },
    el("span", { class: "quem", text: c.nome }), el("span", { class: "info", text: telBonito(c.tel) }), el("span", { class: "info", text: det }));
}
function listaClientes(raiz, lista, vazio, modo) {
  limpar(raiz).append(lista.length ? el("div", { class: "lista-clientes" }, lista.map((c) => linhaCliente(c, modo))) : el("p", { class: "vazio", text: vazio }));
}

function abaBusca(corpo) {
  const resultado = el("div");
  const campo = el("input", { id: "busca", type: "search", value: st.busca, placeholder: "Nome ou telefone", autocomplete: "off", "aria-label": "Buscar cliente" });
  const ordem = el("select", { id: "ordem", "aria-label": "Ordenar por" },
    [["gasto", "Mais gastaram"], ["visitas", "Mais visitas"], ["recente", "Mais recentes"]].map(([v, t]) => el("option", { value: v, text: t, selected: st.ordem === v })));
  let espera;
  const buscar = async () => {
    st.busca = campo.value; st.ordem = ordem.value;
    const { data, error } = await sb.rpc("buscar_clientes", { p_busca: st.busca, p_ordem: st.ordem });
    if (error) { limpar(resultado).append(el("p", { class: "vazio", text: msgErro(error) })); return; }
    listaClientes(resultado, data || [], "Nenhum cliente encontrado.", "geral");
  };
  campo.addEventListener("input", () => { clearTimeout(espera); espera = setTimeout(buscar, 300); });
  ordem.addEventListener("change", buscar);
  limpar(corpo).append(el("div", { class: "dupla busca" }, campo, ordem),
    el("p", { class: "nota", text: "Busca em todo o histórico. O telefone identifica o cliente, mesmo que o nome tenha sido digitado diferente." }),
    resultado);
  buscar();
}

async function abaSumidos(corpo) {
  limpar(corpo).append(el("p", { class: "carregando", text: "Procurando…" }));
  const { data, error } = await sb.rpc("clientes_sumidos");
  if (error) { limpar(corpo).append(el("p", { class: "vazio", text: msgErro(error) })); return; }
  limpar(corpo).append(el("p", { class: "nota", text: "Clientes que vinham com frequência, passaram bem do intervalo de costume e não têm horário marcado. Um convite costuma trazer parte deles de volta." }));
  const lista = el("div");
  corpo.append(lista);
  listaClientes(lista, data || [], "Nenhum cliente sumido. Ótimo sinal.", "sumido");
}

// ---------- Ficha do cliente ----------
async function abrirCliente(tel) {
  limpar(secClientes).append(el("p", { class: "carregando", text: "Abrindo ficha…" }));
  secClientes.scrollIntoView({ block: "start" });
  const { data: c, error } = await sb.rpc("cliente_detalhe", { p_tel: tel, p_ini: st.ini, p_fim: st.fim });
  if (error || !c) { limpar(secClientes).append(el("p", { class: "vazio", text: msgErro(error) })); return; }
  const g = c.geral, p = c.periodo;
  const ticket = g.visitas ? Math.round(g.gasto / g.visitas) : 0;
  const outrosNomes = (c.nomes || []).filter((n) => n !== c.nome);
  const convite = `Olá, ${primeiroNome(c.nome)}! Tudo bem? Faz um tempinho que você não aparece por aqui. Que tal deixar o visual em dia? Agende pelo link: ${new URL("index.html", location.href).href}`;
  const NOMES_ST = { marcado: "marcado", confirmado: "confirmado", concluido: "concluído", faltou: "faltou", cancelado: "cancelado" };

  limpar(secClientes).append(
    el("button", { type: "button", class: "voltar", onclick: desenharClientes }, "← Clientes"),
    el("h2", { text: c.nome }),
    el("p", { class: "info", text: telBonito(c.tel) + (outrosNomes.length ? ` · também registrado como ${outrosNomes.join(", ")}` : "") }),
    el("div", { class: "kpis" },
      bloco("No período", brl(p.gasto), `${p.visitas} visita${p.visitas === 1 ? "" : "s"}${p.descontos ? ` · ${brl(p.descontos)} de desconto` : ""}`),
      bloco("Desde o início", brl(g.gasto), `${g.visitas} visitas · ticket ${brl(ticket)}`),
      bloco("Frequência", g.intervalo_medio_dias ? `${g.intervalo_medio_dias} dias` : "–", g.ultima ? `última: ${dataDe(g.ultima).toLowerCase()}` : "ainda sem atendimento"),
      bloco("Faltas", String(c.faltas_total), p.cancelamentos ? `${p.cancelamentos} cancelamento(s) no período` : null, null, c.faltas_total ? "ruim" : "")),
    el("div", { class: "cartao" },
      c.servico_preferido ? el("div", { class: "linha" }, el("span", { text: "Serviço preferido" }), el("span", { text: c.servico_preferido })) : null,
      g.primeira ? el("div", { class: "linha" }, el("span", { text: "Cliente desde" }), el("span", { text: dataDe(g.primeira) })) : null,
      el("div", { class: "linha" }, el("span", { text: "Próximo horário" }), el("span", { text: c.proximo ? `${dataDe(c.proximo.inicio)}, ${fmtHora(c.proximo.inicio)}` : "nenhum" }))),
    el("a", { class: "btn wpp", href: waLink(c.tel, convite), target: "_blank", rel: "noopener" }, "Chamar no WhatsApp"),
    blocoExcluir(c),
    el("h3", { class: "sub", text: "Histórico" }),
    el("div", { class: "agenda" }, (c.historico || []).map((h) =>
      el("div", { class: "item" + (h.status === "concluido" ? "" : " apagado") },
        el("div", { class: "hora" }, el("small", { class: "data", text: dataDe(h.inicio) }), fmtHora(h.inicio)),
        el("div", {},
          el("div", { class: "quem", text: `${h.servico} · ${NOMES_ST[h.status] || h.status}` }),
          el("div", { class: "info", text: h.status === "concluido"
            ? `${brl(h.valor_cobrado_centavos)}${h.valor_cobrado_centavos !== h.preco_centavos ? " · " + descricaoDesconto(h.preco_centavos, h.valor_cobrado_centavos).toLowerCase() : ""}${h.forma_pagamento ? " · " + FORMAS[h.forma_pagamento] : ""}`
            : `tabela ${brl(h.preco_centavos)}` }))))));
}

// Exclusão a pedido do cliente (LGPD): duas etapas para não apagar por engano
function blocoExcluir(c) {
  const caixa = el("div", { class: "excluir" });
  const inicial = () => preencher(caixa, el("button", { type: "button", class: "link-simples perigo-texto",
    onclick: confirmar }, "Excluir dados deste cliente"));
  function confirmar() {
    preencher(caixa, el("div", { class: "destaque" },
      el("b", { text: `Apagar nome e telefone de ${c.nome}?` }),
      el("span", { text: "Use quando o cliente pedir. Os horários futuros dele serão cancelados e o histórico fica sem identificação, mas os valores continuam nos relatórios. Não dá para desfazer." }),
      el("button", { type: "button", class: "btn perigo", onclick: async (e) => {
        e.currentTarget.disabled = true;
        const { error } = await sb.rpc("excluir_dados_cliente", { p_tel: c.tel });
        if (error) { toast(msgErro(error)); inicial(); return; }
        toast("Dados do cliente excluídos");
        desenharClientes();
      } }, "Sim, excluir os dados"),
      el("button", { type: "button", class: "btn secundario", onclick: inicial }, "Voltar")));
  }
  inicial();
  return caixa;
}

// ---------- Exportar ----------
async function exportar() {
  const OFF = CFG.FUSO_OFFSET;
  // O Supabase entrega no máximo 1.000 linhas por vez: busca em páginas até acabar
  const data = [];
  for (let de = 0; ; de += 1000) {
    const { data: pagina, error } = await sb.from("agendamentos")
      .select("inicio,status,cliente_nome,cliente_tel,origem,preco_centavos,valor_cobrado_centavos,forma_pagamento,servicos(nome)")
      .gte("inicio", `${st.ini}T00:00:00${OFF}`).lt("inicio", `${addDias(st.fim, 1)}T00:00:00${OFF}`)
      .order("inicio").order("id").range(de, de + 999);
    if (error) { toast(msgErro(error)); return; }
    data.push(...(pagina || []));
    if (!pagina || pagina.length < 1000) break;
  }
  // Texto que começa com = + - @ vira fórmula no Excel: um "nome" malicioso poderia abrir links ou rodar comandos
  const esc = (v) => { let t = String(v ?? ""); if (/^[=+\-@\t\r]/.test(t)) t = "'" + t; return `"${t.replace(/"/g, '""')}"`; };
  const reais = (c) => (c == null ? "" : (c / 100).toFixed(2).replace(".", ","));
  const linhas = [["Data", "Hora", "Cliente", "WhatsApp", "Serviço", "Situação", "Preço tabela", "Valor recebido", "Desconto", "Pagamento", "Origem"]];
  (data || []).forEach((a) => linhas.push([ymdDe(a.inicio).split("-").reverse().join("/"), fmtHora(a.inicio), a.cliente_nome,
    a.cliente_tel ? telBonito(a.cliente_tel) : "", a.servicos?.nome, a.status, reais(a.preco_centavos), reais(a.valor_cobrado_centavos),
    a.valor_cobrado_centavos != null ? reais(Math.max(a.preco_centavos - a.valor_cobrado_centavos, 0)) : "",
    a.forma_pagamento ? FORMAS[a.forma_pagamento] : "", a.origem === "site" ? "App" : "Barbeiro"]));
  const csv = "﻿" + linhas.map((l) => l.map(esc).join(";")).join("\r\n");
  const link = el("a", { href: URL.createObjectURL(new Blob([csv], { type: "text/csv;charset=utf-8" })), download: `atendimentos_${st.ini}_a_${st.fim}.csv` });
  document.body.append(link); link.click(); link.remove();
  toast(`${linhas.length - 1} atendimentos exportados`);
}

exigirBarbeiro(entrar);
