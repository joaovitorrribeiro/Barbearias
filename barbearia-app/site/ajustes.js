// Ajustes: o próprio barbeiro muda serviços, preços, horários e regras, sem mexer em código.
"use strict";

const app = document.getElementById("app");
const DIAS_NOME = ["Dom", "Seg", "Ter", "Qua", "Qui", "Sex", "Sáb"];
const st = { config: null, servicos: [], profs: [], datas: [] };
const hhmm = (t) => (t ? String(t).slice(0, 5) : "");
const minutos = (t) => { const [h, m] = String(t).split(":").map(Number); return h * 60 + m; };
// Valor salvo que não está na lista (ajustado direto no banco) entra como opção, para não ser trocado sem querer
const opcoesCom = (valores, atual) => (atual == null || valores.includes(atual) ? valores : [...valores, atual].sort((a, b) => a - b));

async function entrar() {
  const [c, s, p, d] = await Promise.all([
    sb.from("config").select("*").eq("id", 1),
    sb.from("servicos").select("*").order("ordem"),
    sb.from("profissionais").select("*").order("ordem").order("id"),
    sb.from("datas_especiais").select("*").gte("dia", hojeLocal()).order("dia")
  ]);
  if (c.error || s.error || p.error || d.error || !c.data?.length) {
    preencher(app, el("p", { class: "vazio", text: msgErro(c.error || s.error || p.error || d.error) }));
    return;
  }
  st.datas = d.data || [];
  st.config = c.data[0];
  st.servicos = s.data || [];
  st.profs = p.data || [];
  desenhar();
}

function desenhar() {
  preencher(app,
    el("p", { class: "nota", text: "Mudanças valem na hora para novos agendamentos. Horários já marcados e preços de atendimentos anteriores não mudam." }),
    painelFuncionamento(),
    painelDatasEspeciais(),
    painelEquipe(),
    painelServicos(),
    painelPagina(),
    painelRelacionamento(),
    painelRegras(),
    el("section", { class: "cartao" },
      el("h3", { class: "sub", text: "Conta" }),
      el("p", { class: "nota", text: "Saia da conta quando usar um celular que não é seu." }),
      el("button", { type: "button", class: "btn secundario", onclick: async () => { await sb.auth.signOut(); location.href = "barbeiro.html"; } }, "Sair da conta")));
}

// ---------- Funcionamento ----------
function painelFuncionamento() {
  const c = st.config;
  let dias = [...(c.dias_semana || [])];
  const chips = el("div", { class: "chips", role: "group", "aria-label": "Dias de funcionamento" },
    DIAS_NOME.map((n, i) => el("button", { type: "button", class: "chip", "aria-pressed": String(dias.includes(i)), onclick: (e) => {
      dias = dias.includes(i) ? dias.filter((d) => d !== i) : [...dias, i].sort();
      e.currentTarget.setAttribute("aria-pressed", String(dias.includes(i)));
    } }, n)));
  const abre = el("input", { id: "f-abre", type: "time", step: "900", value: hhmm(c.abre) });
  const fecha = el("input", { id: "f-fecha", type: "time", step: "900", value: hhmm(c.fecha) });
  const temAlmoco = el("input", { id: "f-tem-almoco", type: "checkbox", class: "check", checked: !!c.almoco_ini,
    onchange: () => { blocoAlmoco.hidden = !temAlmoco.checked; } });
  const ai = el("input", { id: "f-ai", type: "time", step: "900", value: hhmm(c.almoco_ini) || "12:00" });
  const af = el("input", { id: "f-af", type: "time", step: "900", value: hhmm(c.almoco_fim) || "13:00" });
  const blocoAlmoco = el("div", { class: "dupla", hidden: !c.almoco_ini },
    el("div", { class: "campo" }, el("label", { for: "f-ai", text: "Almoço começa" }), ai),
    el("div", { class: "campo" }, el("label", { for: "f-af", text: "Almoço termina" }), af));
  const endereco = el("input", { id: "f-endereco", maxlength: "120", value: c.endereco || "", placeholder: "Rua, número, bairro" });
  const zap = el("input", { id: "f-zap", type: "tel", inputmode: "numeric", value: mascaraTel(c.whatsapp_barbeiro || ""),
    oninput: (e) => { e.target.value = mascaraTel(e.target.value); } });
  const erro = el("div", { class: "erro", role: "alert", hidden: true });

  const salvar = async (e) => {
    e.preventDefault(); erro.hidden = true;
    const falha = (t) => { erro.textContent = t; erro.hidden = false; };
    if (!dias.length) return falha("Marque pelo menos um dia de funcionamento.");
    if (!abre.value || !fecha.value || minutos(fecha.value) <= minutos(abre.value)) return falha("O horário de fechar precisa ser depois do de abrir.");
    if (temAlmoco.checked) {
      if (minutos(af.value) <= minutos(ai.value)) return falha("O fim do almoço precisa ser depois do início.");
      if (minutos(ai.value) < minutos(abre.value) || minutos(af.value) > minutos(fecha.value)) return falha("O almoço precisa ficar dentro do horário de funcionamento.");
    }
    if (!telValido(zap.value)) return falha(ERROS.TELEFONE_INVALIDO);
    const { error } = await sb.from("config").update({
      dias_semana: dias, abre: abre.value, fecha: fecha.value,
      almoco_ini: temAlmoco.checked ? ai.value : null, almoco_fim: temAlmoco.checked ? af.value : null,
      endereco: endereco.value.trim(), whatsapp_barbeiro: telParaWa(zap.value)
    }).eq("id", 1);
    if (error) return falha(msgErro(error));
    toast("Funcionamento salvo");
    entrar();
  };
  return el("details", { class: "painel", open: true }, el("summary", {}, "Funcionamento"),
    el("form", { class: "form", onsubmit: salvar },
      el("span", { class: "rotulo", text: "Dias em que atende" }), chips,
      el("div", { class: "dupla" },
        el("div", { class: "campo" }, el("label", { for: "f-abre", text: "Abre às" }), abre),
        el("div", { class: "campo" }, el("label", { for: "f-fecha", text: "Fecha às" }), fecha)),
      el("label", { class: "opcao" }, temAlmoco, "Tem intervalo de almoço"),
      blocoAlmoco,
      el("div", { class: "campo" }, el("label", { for: "f-endereco", text: "Endereço (aparece para o cliente)" }), endereco),
      el("div", { class: "campo" }, el("label", { for: "f-zap", text: "Seu WhatsApp (recebe os avisos)" }), zap),
      erro,
      el("button", { class: "btn", type: "submit" }, "Salvar funcionamento")));
}

// ---------- Datas especiais ----------
// Abre a agenda numa data em que normalmente não atende (um domingo, uma segunda
// antes do Natal) ou muda o horário só daquele dia. Vale para toda a equipe.
function painelDatasEspeciais() {
  const c = st.config;
  const hoje = hojeLocal();
  const dia = el("input", { id: "e-dia", type: "date", min: hoje });
  const abre = el("input", { id: "e-abre", type: "time", step: "900", value: hhmm(c.abre) });
  const fecha = el("input", { id: "e-fecha", type: "time", step: "900", value: hhmm(c.fecha) });
  const obs = el("input", { id: "e-obs", maxlength: "60", placeholder: "Ex.: Especial de Natal (opcional)" });
  const erro = el("div", { class: "erro", role: "alert", hidden: true });

  const linha = (e) => {
    const remover = el("button", { type: "button", class: "link-simples perigo-texto", onclick: async () => {
      if (remover.dataset.confirmar !== "1") { remover.dataset.confirmar = "1"; remover.textContent = "Toque de novo para remover"; return; }
      remover.disabled = true;
      const { error } = await sb.from("datas_especiais").delete().eq("dia", e.dia);
      if (error) { remover.disabled = false; erro.textContent = msgErro(error); erro.hidden = false; return; }
      // Horários já marcados nesse dia continuam na agenda: só avisa
      const { count } = await sb.from("agendamentos").select("id", { count: "exact", head: true })
        .neq("status", "cancelado").gte("inicio", `${e.dia}T00:00:00${CFG.FUSO_OFFSET}`).lt("inicio", `${addDias(e.dia, 1)}T00:00:00${CFG.FUSO_OFFSET}`);
      toast(count ? `Data removida. Os ${count} horário(s) já marcados nesse dia continuam na agenda.` : "Data removida");
      entrar();
    } }, "Remover");
    return el("div", { class: "linha" },
      el("span", {}, el("b", { text: dataCurta(e.dia) }), el("br"),
        el("small", { class: "nota", text: `${hhmm(e.abre)} às ${hhmm(e.fecha)}${e.observacao ? " · " + e.observacao : ""}` })),
      remover);
  };

  const salvar = async (ev) => {
    ev.preventDefault(); erro.hidden = true;
    const falha = (t) => { erro.textContent = t; erro.hidden = false; };
    if (!dia.value || dia.value < hoje) return falha("Escolha uma data de hoje em diante.");
    if (!abre.value || !fecha.value || minutos(fecha.value) <= minutos(abre.value)) return falha("O horário de fechar precisa ser depois do de abrir.");
    const { error } = await sb.from("datas_especiais").upsert({ dia: dia.value, abre: abre.value, fecha: fecha.value,
      observacao: obs.value.trim() || null }, { onConflict: "dia" });
    if (error) return falha(msgErro(error));
    const longe = dia.value > addDias(hoje, c.dias_a_frente);
    toast(longe ? `Data salva. Ela aparece para os clientes ${c.dias_a_frente} dias antes.` : "Data especial salva");
    entrar();
  };

  return el("details", { class: "painel" }, el("summary", {}, "Datas especiais"),
    el("form", { class: "form", onsubmit: salvar },
      el("p", { class: "nota", text: "Abra a agenda numa data em que você normalmente não atende, ou mude o horário só de um dia. Nesse dia não tem pausa de almoço automática: se precisar, bloqueie o horário na agenda." }),
      st.datas.length ? el("div", { class: "cartao" }, st.datas.map(linha)) : el("p", { class: "vazio", text: "Nenhuma data especial marcada." }),
      el("div", { class: "campo" }, el("label", { for: "e-dia", text: "Data" }), dia),
      el("div", { class: "dupla" },
        el("div", { class: "campo" }, el("label", { for: "e-abre", text: "Abre às" }), abre),
        el("div", { class: "campo" }, el("label", { for: "e-fecha", text: "Fecha às" }), fecha)),
      el("div", { class: "campo" }, el("label", { for: "e-obs", text: "Aviso para o cliente" }), obs),
      erro,
      el("button", { class: "btn", type: "submit" }, "Salvar data especial")));
}

// ---------- Serviços ----------
function painelServicos() {
  const principais = st.servicos.filter((s) => !s.pai_id);
  const lista = el("div", { class: "lista-servicos" }, principais.map((s) => grupoServico(s)));
  return el("details", { class: "painel" }, el("summary", {}, "Serviços e preços"),
    el("div", { class: "form" },
      el("p", { class: "nota", text: "Para tirar um serviço do agendamento sem perder o histórico, desmarque \"Aparece para o cliente\"." }),
      el("p", { class: "nota", text: "Opções com outro preço: em \"Barba\", por exemplo, adicione \"Só o pezinho\" por R$ 20. O cliente vê \"a partir de R$ 20\" e escolhe a opção na hora de agendar." }),
      lista,
      el("button", { type: "button", class: "btn secundario", onclick: () => {
        lista.append(linhaServico({ id: null, nome: "", duracao_min: 30, preco_centavos: 0, ativo: true, ordem: principais.length + 1 }));
      } }, "Adicionar serviço")));
}

// Um serviço com as opções dele logo abaixo
function grupoServico(s) {
  const filhos = st.servicos.filter((f) => f.pai_id === s.id).sort((x, y) => x.ordem - y.ordem || x.id - y.id);
  const caixa = el("div", { class: "grupo-servico" }, linhaServico(s), filhos.map((f) => linhaServico(f, s)));
  caixa.append(el("button", { type: "button", class: "link-simples", onclick: (e) => {
    e.currentTarget.before(linhaServico({ id: null, pai_id: s.id, variacao: "", duracao_min: s.duracao_min, preco_centavos: 0, ativo: true,
      ordem: filhos.length + 1 }, s));
  } }, `+ Adicionar opção com outro preço em "${s.nome}"`));
  return caixa;
}

function linhaServico(s, pai) {
  const id = s.id ?? "novo" + Math.random().toString(36).slice(2, 7);
  const opcao = !!pai;
  const nome = el("input", { id: `s-nome-${id}`, maxlength: "40", value: opcao ? (s.variacao || "") : s.nome,
    placeholder: opcao ? "Ex.: Só o pezinho" : "Ex.: Pigmentação" });
  const dur = el("select", { id: `s-dur-${id}` },
    opcoesCom([10, 15, 20, 30, 45, 60, 75, 90, 105, 120, 150, 180, 240], s.duracao_min).map((m) => el("option", { value: m, text: durTxt(m), selected: m === s.duracao_min })));
  const preco = el("input", { id: `s-preco-${id}`, inputmode: "decimal", value: valorCampo(s.preco_centavos || 0) });
  const ativo = el("input", { id: `s-ativo-${id}`, type: "checkbox", class: "check", checked: s.ativo !== false });
  const erro = el("div", { class: "erro", role: "alert", hidden: true });
  const salvar = async (e) => {
    e.preventDefault(); erro.hidden = true;
    const falha = (t) => { erro.textContent = t; erro.hidden = false; };
    const v = centavosDe(preco.value);
    if (nome.value.trim().length < 2) return falha(opcao ? "Dê um nome à opção. Ex.: Só o pezinho." : "Dê um nome ao serviço.");
    if (v == null) return falha("Confira o preço. Exemplos: 60 ou 59,90.");
    const dados = { nome: nome.value.trim(), duracao_min: Number(dur.value), preco_centavos: v, ativo: ativo.checked };
    if (opcao) Object.assign(dados, { pai_id: pai.id, variacao: nome.value.trim() });
    const r = s.id ? await sb.from("servicos").update(dados).eq("id", s.id)
                   : await sb.from("servicos").insert({ ...dados, ordem: s.ordem });
    if (r.error) return falha(msgErro(r.error));
    toast(opcao ? "Opção salva" : "Serviço salvo");
    entrar();
  };
  return el("form", { class: opcao ? "servico-edicao opcao-edicao" : "servico-edicao", onsubmit: salvar },
    opcao ? el("p", { class: "nota", text: `Opção de ${pai.nome}` }) : null,
    el("div", { class: "campo" }, el("label", { for: `s-nome-${id}`, text: opcao ? "Nome da opção" : "Nome" }), nome),
    el("div", { class: "dupla" },
      el("div", { class: "campo" }, el("label", { for: `s-dur-${id}`, text: "Duração" }), dur),
      el("div", { class: "campo" }, el("label", { for: `s-preco-${id}`, text: "Preço (R$)" }), preco)),
    el("label", { class: "opcao" }, ativo, "Aparece para o cliente"),
    erro,
    el("button", { class: "btn secundario", type: "submit" }, s.id ? (opcao ? "Salvar opção" : "Salvar serviço") : (opcao ? "Criar opção" : "Criar serviço")));
}

// ---------- Equipe ----------
function painelEquipe() {
  const lista = el("div", { class: "lista-servicos" }, st.profs.map((p) => linhaProf(p)));
  const ativos = st.profs.filter((p) => p.ativo).length;
  return el("details", { class: "painel" }, el("summary", {}, "Equipe"),
    el("div", { class: "form" },
      el("p", { class: "nota", text: ativos > 1
        ? "Cada profissional tem a própria agenda. O cliente escolhe com quem quer cortar, ou \"qualquer um\"."
        : "Com uma pessoa só, o cliente nem vê esta escolha. Ao adicionar mais alguém, aparece o passo \"Profissional\" no agendamento." }),
      lista,
      el("button", { type: "button", class: "btn secundario", onclick: () => {
        lista.append(linhaProf({ id: null, nome: "", whatsapp: null, dias_semana: null, ativo: true, ordem: st.profs.length + 1 }));
      } }, "Adicionar profissional")));
}

function linhaProf(p) {
  const id = p.id ?? "novo" + Math.random().toString(36).slice(2, 7);
  const nome = el("input", { id: `p-nome-${id}`, maxlength: "40", value: p.nome, placeholder: "Ex.: Lucas" });
  const zap = el("input", { id: `p-zap-${id}`, type: "tel", inputmode: "numeric", value: p.whatsapp ? mascaraTel(p.whatsapp) : "",
    placeholder: "Opcional", oninput: (e) => { e.target.value = mascaraTel(e.target.value); } });
  let dias = p.dias_semana?.length ? [...p.dias_semana] : null;
  const proprios = el("input", { id: `p-proprios-${id}`, type: "checkbox", class: "check", checked: !!dias,
    onchange: () => { chips.hidden = !proprios.checked; if (proprios.checked && !dias) { dias = [...st.config.dias_semana]; desenharChips(); } } });
  const chips = el("div", { class: "chips", role: "group", "aria-label": "Dias em que atende", hidden: !dias });
  const desenharChips = () => preencher(chips, DIAS_NOME.map((n, i) => el("button", { type: "button", class: "chip",
    "aria-pressed": String(!!dias?.includes(i)), onclick: (e) => {
      dias = dias.includes(i) ? dias.filter((d) => d !== i) : [...dias, i].sort();
      e.currentTarget.setAttribute("aria-pressed", String(dias.includes(i)));
    } }, n)));
  desenharChips();
  const ativo = el("input", { id: `p-ativo-${id}`, type: "checkbox", class: "check", checked: p.ativo !== false });
  const erro = el("div", { class: "erro", role: "alert", hidden: true });
  const salvar = async (e) => {
    e.preventDefault(); erro.hidden = true;
    const falha = (t) => { erro.textContent = t; erro.hidden = false; };
    if (nome.value.trim().length < 2) return falha("Informe o nome do profissional.");
    if (zap.value && !telValido(zap.value)) return falha(ERROS.TELEFONE_INVALIDO);
    if (proprios.checked && !dias?.length) return falha("Marque pelo menos um dia, ou desmarque \"Dias próprios\".");
    if (!ativo.checked && p.id && st.profs.filter((x) => x.ativo && x.id !== p.id).length === 0) return falha("A equipe precisa de pelo menos um profissional ativo.");
    const dados = { nome: nome.value.trim(), whatsapp: zap.value ? telParaWa(zap.value) : null,
      dias_semana: proprios.checked ? dias : null, ativo: ativo.checked };
    const r = p.id ? await sb.from("profissionais").update(dados).eq("id", p.id)
                   : await sb.from("profissionais").insert({ ...dados, ordem: p.ordem });
    if (r.error) return falha(msgErro(r.error));
    toast("Profissional salvo");
    entrar();
  };
  return el("form", { class: "servico-edicao", onsubmit: salvar },
    el("div", { class: "campo" }, el("label", { for: `p-nome-${id}`, text: "Nome" }), nome),
    el("div", { class: "campo" }, el("label", { for: `p-zap-${id}`, text: "WhatsApp (recebe os avisos dos clientes dele)" }), zap),
    el("label", { class: "opcao" }, proprios, "Dias próprios (folga diferente da barbearia)"),
    chips,
    el("label", { class: "opcao" }, ativo, "Atende pelo app"),
    el("p", { class: "nota", text: "Sem WhatsApp próprio, os avisos vão para o WhatsApp da barbearia. Para folgas e férias, use \"Bloquear horário\" na agenda." }),
    erro,
    el("button", { class: "btn secundario", type: "submit" }, p.id ? "Salvar profissional" : "Criar profissional"));
}

// ---------- Página da barbearia ----------
function painelPagina() {
  const c = st.config;
  const insta = el("input", { id: "g-insta", maxlength: "31", value: c.instagram ? "@" + c.instagram : "", placeholder: "@suabarbearia", autocomplete: "off" });
  const mapa = el("input", { id: "g-mapa", inputmode: "url", value: c.link_mapa || "", placeholder: "Opcional: link do Google Maps" });
  const aval = el("input", { id: "g-aval", inputmode: "url", value: c.link_avaliacao || "", placeholder: "https://g.page/r/.../review" });
  const sobreTxt = el("textarea", { id: "g-sobre", maxlength: "200", rows: "3", placeholder: "Ex.: Barbearia de bairro desde 2015. Corte, barba e uma boa conversa." });
  sobreTxt.value = c.sobre || "";
  let formas = [...(c.formas_pagamento || [])];
  const chips = el("div", { class: "chips", role: "group", "aria-label": "Formas de pagamento" },
    ["pix", "dinheiro", "cartao"].map((f) => el("button", { type: "button", class: "chip", "aria-pressed": String(formas.includes(f)), onclick: (e) => {
      formas = formas.includes(f) ? formas.filter((x) => x !== f) : [...formas, f];
      e.currentTarget.setAttribute("aria-pressed", String(formas.includes(f)));
    } }, FORMAS[f])));
  const erro = el("div", { class: "erro", role: "alert", hidden: true });
  const url = (v) => !v || /^https:\/\/\S+$/.test(v);
  return el("details", { class: "painel" }, el("summary", {}, "Página da barbearia"),
    el("form", { class: "form", onsubmit: async (e) => {
      e.preventDefault(); erro.hidden = true;
      const falha = (t) => { erro.textContent = t; erro.hidden = false; };
      const handle = insta.value.trim().replace(/^@/, "").replace(/^https?:\/\/(www\.)?instagram\.com\//, "").replace(/\/.*$/, "");
      if (!/^[A-Za-z0-9._]{0,30}$/.test(handle)) return falha("Confira o Instagram: só o @, sem espaços.");
      if (!url(mapa.value.trim()) || !url(aval.value.trim())) return falha("Os links precisam começar com https://");
      const { error } = await sb.from("config").update({ instagram: handle, link_mapa: mapa.value.trim(),
        link_avaliacao: aval.value.trim(), sobre: sobreTxt.value.trim(), formas_pagamento: formas }).eq("id", 1);
      if (error) return falha(msgErro(error));
      toast("Página salva"); entrar();
    } },
      el("p", { class: "nota", text: "Aparece na tela de agendamento. O link do site pode ser o único da bio do Instagram: agendar, WhatsApp, mapa e avaliação ficam todos ali." }),
      el("div", { class: "campo" }, el("label", { for: "g-insta", text: "Instagram" }), insta),
      el("div", { class: "campo" }, el("label", { for: "g-mapa", text: "Link do mapa (sem ele, usamos o endereço)" }), mapa),
      el("div", { class: "campo" }, el("label", { for: "g-aval", text: "Link para avaliar no Google" }), aval),
      el("p", { class: "nota", text: "No Perfil da Empresa no Google, toque em \"Pedir avaliações\" e copie o link." }),
      el("div", { class: "campo" }, el("label", { for: "g-sobre", text: "Sobre a barbearia (até 200 letras)" }), sobreTxt),
      el("span", { class: "rotulo", text: "Formas de pagamento" }), chips,
      erro,
      el("button", { class: "btn", type: "submit" }, "Salvar página")));
}

// ---------- Retorno, avaliação e fidelidade ----------
function painelRelacionamento() {
  const c = st.config;
  const opcoes = (id, valores, atual, fmt) => el("select", { id }, opcoesCom(valores, atual).map((v) => el("option", { value: v, text: fmt(v), selected: v === atual })));
  const retorno = opcoes("m-retorno", [0, 15, 21, 30, 45, 60], c.retorno_dias, (d) => (d === 0 ? "Desligado" : `${d} dias depois do atendimento`));
  const pedir = el("input", { id: "m-aval", type: "checkbox", class: "check", checked: c.pedir_avaliacao });
  const meta = opcoes("m-meta", [0, 5, 6, 8, 10, 12], c.fidelidade_meta, (n) => (n === 0 ? "Desligado" : `A cada ${n} atendimentos`));
  const premio = el("input", { id: "m-premio", maxlength: "60", value: c.fidelidade_premio || "", placeholder: "Ex.: um corte grátis" });
  const erro = el("div", { class: "erro", role: "alert", hidden: true });
  const campo = (id, rotulo, no) => el("div", { class: "campo" }, el("label", { for: id, text: rotulo }), no);
  return el("details", { class: "painel" }, el("summary", {}, "Retorno, avaliação e fidelidade"),
    el("form", { class: "form", onsubmit: async (e) => {
      e.preventDefault(); erro.hidden = true;
      if (Number(meta.value) > 0 && premio.value.trim().length < 2) { erro.textContent = "Diga qual é o prêmio do cartão fidelidade."; erro.hidden = false; return; }
      const { error } = await sb.from("config").update({ retorno_dias: Number(retorno.value), pedir_avaliacao: pedir.checked,
        fidelidade_meta: Number(meta.value), fidelidade_premio: premio.value.trim() || "um corte grátis" }).eq("id", 1);
      if (error) { erro.textContent = msgErro(error); erro.hidden = false; return; }
      toast("Salvo"); entrar();
    } },
      campo("m-retorno", "Lembrete de retorno no WhatsApp", retorno),
      el("p", { class: "nota", text: "Só recebe quem marcou \"quero um lembrete quando estiver na hora de voltar\" ao agendar. Se o cliente marcar outro horário antes, o lembrete não sai." }),
      el("label", { class: "opcao" }, pedir, "Pedir avaliação no Google depois do primeiro atendimento"),
      el("p", { class: "nota", text: c.link_avaliacao ? "Sai umas 2 horas depois do atendimento concluído, uma única vez por cliente." : "Precisa do link de avaliação em \"Página da barbearia\"." }),
      campo("m-meta", "Cartão fidelidade", meta),
      campo("m-premio", "Prêmio", premio),
      el("p", { class: "nota", text: "O cliente acompanha os selos pelo link do horário. Quando completar, a agenda avisa no fechamento e você aplica o prêmio com um toque." }),
      !CFG.WHATSAPP_AUTOMATICO ? el("p", { class: "nota", text: "Enquanto o WhatsApp automático não estiver ligado, os lembretes de retorno e os pedidos de avaliação aparecem no topo da agenda para você enviar com um toque." }) : null,
      erro,
      el("button", { class: "btn", type: "submit" }, "Salvar")));
}

// ---------- Regras ----------
function painelRegras() {
  const c = st.config;
  const opcoes = (id, valores, atual, fmt) => el("select", { id }, opcoesCom(valores, atual).map((v) => el("option", { value: v, text: fmt(v), selected: v === atual })));
  const antecedencia = opcoes("r-antes", [0, 30, 60, 120, 240, 720, 1440], c.antecedencia_min, (m) => (m === 0 ? "Sem mínimo" : m < 60 ? `${m} min` : m < 1440 ? `${m / 60} h` : "1 dia"));
  const frente = opcoes("r-frente", [7, 14, 21, 30, 45, 60, 90], c.dias_a_frente, (d) => `${d} dias`);
  const cancel = opcoes("r-cancel", [0, 1, 2, 3, 6, 12, 24], c.cancelamento_limite_horas, (h) => (h === 0 ? "Até a hora" : `${h} h antes`));
  const lembrete = opcoes("r-lembrete", [1, 2, 3, 4, 6, 12, 24], c.lembrete_horas, (h) => `${h} h antes`);
  // "Pela duração": Corte de 45 min aparece 09:00, 09:45...; o próximo horário começa quando o anterior acaba
  const passoAtual = c.horarios_pela_duracao === false ? String(c.passo_min) : "duracao";
  const passo = el("select", { id: "r-passo" }, [["duracao", "Pela duração de cada serviço"],
    ...opcoesCom([15, 30], c.passo_min).map((m) => [String(m), `Grade fixa de ${m} em ${m} min`])].map(([v, t]) =>
    el("option", { value: v, text: t, selected: v === passoAtual })));
  const limite = opcoes("r-limite", [1, 2, 3, 4], c.max_agendamentos_por_tel, (n) => `${n} por cliente`);
  // Confirmação por código só funciona com o WhatsApp automático (o código sai pela API oficial)
  const podeCodigo = CFG.WHATSAPP_AUTOMATICO || CFG.DEMO;
  const codigo = el("input", { id: "r-codigo", type: "checkbox", class: "check", checked: !!c.confirmar_por_codigo, disabled: !podeCodigo && !c.confirmar_por_codigo });
  const remarc = opcoes("r-remarc", [0, 1, 2, 3, 5], c.max_remarcacoes, (n) => (n === 0 ? "Não pode remarcar pelo link" : `Até ${n} vez${n > 1 ? "es" : ""} por horário`));
  const erro = el("div", { class: "erro", role: "alert", hidden: true });
  const campo = (id, rotulo, no) => el("div", { class: "campo" }, el("label", { for: id, text: rotulo }), no);
  return el("details", { class: "painel" }, el("summary", {}, "Regras do agendamento"),
    el("form", { class: "form", onsubmit: async (e) => {
      e.preventDefault(); erro.hidden = true;
      const { error } = await sb.from("config").update({
        antecedencia_min: Number(antecedencia.value), dias_a_frente: Number(frente.value),
        cancelamento_limite_horas: Number(cancel.value), lembrete_horas: Number(lembrete.value),
        horarios_pela_duracao: passo.value === "duracao",
        ...(passo.value === "duracao" ? {} : { passo_min: Number(passo.value) }), max_agendamentos_por_tel: Number(limite.value), max_remarcacoes: Number(remarc.value),
        confirmar_por_codigo: codigo.checked
      }).eq("id", 1);
      if (error) { erro.textContent = msgErro(error); erro.hidden = false; return; }
      toast("Regras salvas"); entrar();
    } },
      campo("r-antes", "Antecedência mínima para agendar", antecedencia),
      campo("r-frente", "Agenda aberta para os próximos", frente),
      campo("r-cancel", "Cliente pode cancelar ou remarcar pelo link até", cancel),
      campo("r-lembrete", "Lembrete no WhatsApp", lembrete),
      campo("r-passo", "Horários oferecidos", passo),
      campo("r-limite", "Horários futuros ao mesmo tempo", limite),
      campo("r-remarc", "Cliente pode remarcar pelo link", remarc),
      el("p", { class: "nota", text: "Lembretes nunca saem antes das 8h nem depois das 20h: um corte às 9h recebe o lembrete às 20h da véspera." }),
      el("label", { class: "opcao" }, codigo, "Confirmar o WhatsApp do cliente com código"),
      el("p", { class: "nota", text: podeCodigo
        ? "Na primeira vez em cada celular, o cliente recebe um código de 6 números no WhatsApp antes de agendar. O celular fica lembrado por 90 dias. Acaba com número errado e trote, e libera a página \"Meus horários\". Cada código é uma mensagem paga na API do WhatsApp."
        : "Precisa do WhatsApp automático ligado (README, etapa 6): o código é enviado pela API oficial." }),
      erro,
      el("button", { class: "btn", type: "submit" }, "Salvar regras")));
}

exigirBarbeiro(entrar);
