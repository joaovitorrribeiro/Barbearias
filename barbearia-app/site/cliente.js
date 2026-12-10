// Tela do cliente: serviço, profissional, dia e horário, WhatsApp e nome.
// Com o anti-robô ligado, quem já agendou é reconhecido pelo WhatsApp ("Olá de novo, João S.!")
// e não precisa digitar o nome (o servidor usa o nome que já conhece).
// Também é a página da barbearia: contato, Instagram, mapa, horário e pagamento.
"use strict";

const app = document.getElementById("app");
const barra = document.getElementById("barra");
const resumo = document.getElementById("resumo");
const botao = document.getElementById("agendar");
const caixaErro = document.getElementById("erro");

const st = { info: null, grupo: null, servico: null, prof: null, dia: null, hora: null, enviando: false,
  pedidoHorarios: 0, pedidoProximos: 0, diaAutomatico: true, filaFeita: {},
  reconhecido: null, consultado: null, pedidoConsulta: 0, timerConsulta: null };
const semAnimacao = () => matchMedia("(prefers-reduced-motion: reduce)").matches;
const levarAte = (no) => { if (no) no.scrollIntoView({ behavior: semAnimacao() ? "auto" : "smooth", block: "start" }); };
let secaoDias, secaoDados, secaoProf;
let secServicos, secProf, secDias, secHorarios, campoNome, campoTel, armadilha, campoRetorno, caixaRobo;
let blocoNome, caixaOla, textoOla, notaConsulta, limparSalvo;

function mostrarErro(texto) { caixaErro.textContent = texto || ""; caixaErro.hidden = !texto; }
const servicoAtual = () => st.info.servicos.find((s) => s.id === st.servico);
const equipe = () => st.info.profissionais || [];
const temEquipe = () => equipe().length > 1;
const profAtual = () => equipe().find((p) => p.id === st.prof);

async function iniciar() {
  const { data, error } = await sb.rpc("info_publica");
  if (error || !data) {
    limpar(app).append(el("p", { class: "vazio", text: "Não foi possível carregar a agenda agora. Verifique a internet e atualize a página." }));
    return;
  }
  st.info = data;
  document.title = `Agendar horário · ${nomeCompleto() || data.nome}`;
  const dias = [];
  for (let i = 0; i <= data.dias_a_frente; i++) dias.push(addDias(data.hoje, i));
  st.dias = dias;
  st.dia = dias.find(diaAberto) || null;
  montar();
}
// Dia aberto: do profissional escolhido, ou de qualquer um da equipe
function diaAberto(ymd) {
  const dias = profAtual()?.dias_semana || st.info.dias_semana;
  return dias.includes(diaSemana(ymd)) || !!dataEspecial(st.info, ymd);
}

// ---------- Atalhos da barbearia (substituem o Linktree da bio) ----------
function atalhos() {
  const i = st.info;
  const zap = i.whatsapp || CFG.WHATSAPP_BARBEARIA;
  const itens = [
    zap ? el("a", { class: "atalho", href: waLink(zap, "Olá! Vim pelo site da barbearia."), target: "_blank", rel: "noopener" }, "WhatsApp") : null,
    i.instagram ? el("a", { class: "atalho", href: linkInstagram(i.instagram), target: "_blank", rel: "noopener" }, "Instagram") : null,
    linkMapa(i) ? el("a", { class: "atalho", href: linkMapa(i), target: "_blank", rel: "noopener" }, "Como chegar") : null,
    acessoSalvo() || ler("meus-horarios", []).length ? el("a", { class: "atalho", href: "meus-horarios.html" }, "Meus horários") : null,
    el("a", { class: "atalho", href: "#sobre" }, "Sobre")
  ].filter(Boolean);
  return el("nav", { class: "atalhos", "aria-label": "Contato da barbearia" }, itens);
}

function sobre() {
  const i = st.info;
  const NOMES_DIAS = ["domingo", "segunda", "terça", "quarta", "quinta", "sexta", "sábado"];
  const abertos = (i.dias_semana || []).slice().sort();
  // "terça a sábado" quando os dias são seguidos; senão, a lista
  const seguidos = abertos.length > 2 && abertos.every((d, k) => k === 0 || d === abertos[k - 1] + 1);
  const diasTxt = seguidos ? `${NOMES_DIAS[abertos[0]]} a ${NOMES_DIAS[abertos[abertos.length - 1]]}` : abertos.map((d) => NOMES_DIAS[d]).join(", ");
  const horaTxt = `${i.abre} às ${i.fecha}` + (i.almoco_ini ? ` (pausa das ${i.almoco_ini} às ${i.almoco_fim})` : "");
  const pagamentos = (i.formas_pagamento || []).map((f) => FORMAS[f] || f).join(", ");
  return el("section", { id: "sobre", class: "cartao sobre" },
    el("h3", { class: "sub", text: i.nome }),
    i.sobre ? el("p", { class: "texto-sobre", text: i.sobre }) : null,
    i.endereco ? el("div", { class: "linha" }, el("span", { text: "Endereço" }), el("span", { text: i.endereco })) : null,
    el("div", { class: "linha" }, el("span", { text: "Atendimento" }), el("span", { text: `${diasTxt[0].toUpperCase() + diasTxt.slice(1)}, ${horaTxt}` })),
    pagamentos ? el("div", { class: "linha" }, el("span", { text: "Pagamento" }), el("span", { text: pagamentos })) : null,
    temEquipe() ? el("div", { class: "linha" }, el("span", { text: "Equipe" }), el("span", { text: equipe().map((p) => p.nome).join(", ") })) : null,
    ...(i.datas_especiais || []).map((e) => el("div", { class: "linha" }, el("span", { text: "Horário especial" }),
      el("span", { text: `${dataCurta(e.dia)}, ${textoDataEspecial(e)}` }))),
    i.fidelidade ? el("div", { class: "linha" }, el("span", { text: "Fidelidade" }), el("span", { text: `A cada ${i.fidelidade.meta} atendimentos, ${i.fidelidade.premio}` })) : null,
    i.link_avaliacao ? el("a", { class: "link-simples", href: i.link_avaliacao, target: "_blank", rel: "noopener" }, "Ver e deixar avaliação no Google") : null);
}

// ---------- Montagem ----------
function montar() {
  secServicos = el("div", { class: "servicos" });
  secProf = el("div");
  secDias = el("div");
  secHorarios = el("div", { "aria-live": "polite" });
  campoNome = el("input", { id: "nome", name: "nome", autocomplete: "name", maxlength: "60", placeholder: "Como podemos te chamar?", oninput: atualizarBarra });
  campoTel = el("input", { id: "tel", name: "tel", type: "tel", inputmode: "numeric", autocomplete: "tel-national", placeholder: "(37) 9 9999-9999",
    oninput: (e) => { e.target.value = mascaraTel(e.target.value); telMudou(); } });
  caixaRobo = el("div", { class: "anti-robo" });
  armadilha = el("input", { class: "armadilha", name: "empresa", tabindex: "-1", autocomplete: "off", "aria-hidden": "true" });
  // Convite de retorno só com consentimento explícito (LGPD): começa desmarcado
  campoRetorno = el("input", { id: "retorno", type: "checkbox", class: "check" });

  const salvo = ler("cliente", null);
  limparSalvo = el("button", { type: "button", class: "link-simples", hidden: !salvo, onclick: () => {
    try { localStorage.removeItem("cliente"); } catch (_) {}
    campoNome.value = ""; campoTel.value = ""; limparSalvo.hidden = true;
    st.reconhecido = null; st.consultado = null; telMudou(); campoTel.focus();
  } }, "Não é você? Limpar dados");
  // Reconhecido pelo WhatsApp: mostra só o nome mascarado e esconde o campo do nome
  textoOla = el("b");
  caixaOla = el("div", { class: "aviso-ok reconhecido", role: "status", hidden: true }, textoOla,
    el("span", { text: "Não precisa digitar o nome de novo." }),
    el("button", { type: "button", class: "link-simples", onclick: naoSouEu }, "Não é você? Digitar seu nome"));
  notaConsulta = el("p", { class: "nota", hidden: true, text: "Procurando seu cadastro…" });
  blocoNome = el("div", { class: "campo" }, el("label", { for: "nome", text: "Nome" }), campoNome);
  if (salvo) {
    campoTel.value = mascaraTel(salvo.tel || ""); campoRetorno.checked = !!salvo.retorno;
    if (salvo.apelido) st.reconhecido = { tel: digitosTel(salvo.tel), apelido: salvo.apelido };
    else campoNome.value = salvo.nome || "";
    st.consultado = digitosTel(salvo.tel);
  }

  let n = 1;
  const titulo = (t) => el("h2", { text: `${n++}. ${t}` });
  const secoes = [atalhos(), el("section", {}, titulo("Serviço"), secServicos)];
  if (temEquipe()) secoes.push(secaoProf = el("section", {}, titulo("Profissional"), secProf));
  secoes.push(
    secaoDias = el("section", {}, titulo("Dia e horário"), secDias, secHorarios),
    secaoDados = el("section", {}, titulo("Seus dados"),
      el("div", { class: "form" },
        el("div", { class: "campo" }, el("label", { for: "tel", text: "WhatsApp com DDD" }), campoTel),
        notaConsulta,
        caixaOla,
        blocoNome,
        limparSalvo,
        armadilha,
        caixaRobo,
        st.info.retorno ? el("label", { class: "opcao" }, campoRetorno, "Quero um lembrete no WhatsApp quando estiver na hora de voltar") : null,
        el("p", { class: "nota" }, "Ao agendar, você concorda em receber mensagens sobre este horário no WhatsApp informado. ",
          el("a", { href: "privacidade.html", text: "Como usamos seus dados" }), "."))),
    sobre());
  preencher(app, secoes);
  if (antiRobo) antiRobo.montar(caixaRobo);

  desenharServicos();
  desenharProf();
  desenharDias();
  desenharHorarios();
  barra.hidden = false;
  mostrarNome();
}

// ---------- Reconhecer o cliente pelo WhatsApp ----------
const consultaLigada = () => !!antiRobo;
const ehReconhecido = () => !!st.reconhecido && st.reconhecido.tel === digitosTel(campoTel.value);
const nomeDoCliente = () => (ehReconhecido() ? st.reconhecido.apelido : campoNome.value.trim());
const nomeOk = () => ehReconhecido() || campoNome.value.trim().length >= 2;

// O campo do nome aparece depois do WhatsApp; some quando o cliente foi reconhecido
function mostrarNome() {
  const tel = digitosTel(campoTel.value);
  const reconhecido = ehReconhecido();
  const esperando = consultaLigada() && telValido(campoTel.value) && st.consultado !== tel;
  caixaOla.hidden = !reconhecido;
  if (reconhecido) textoOla.textContent = `Olá de novo, ${st.reconhecido.apelido}!`;
  notaConsulta.hidden = !esperando;
  // Sem o anti-robô não há consulta: o nome fica sempre à mostra, como antes
  blocoNome.hidden = consultaLigada() && (reconhecido || esperando || (!telValido(campoTel.value) && !campoNome.value));
  atualizarBarra();
}

function telMudou() {
  clearTimeout(st.timerConsulta);
  const tel = digitosTel(campoTel.value);
  if (st.reconhecido && st.reconhecido.tel !== tel) st.reconhecido = null;
  if (consultaLigada() && telValido(campoTel.value) && st.consultado !== tel) {
    st.timerConsulta = setTimeout(() => consultarCliente(tel), 400);
  }
  mostrarNome();
}

async function consultarCliente(tel) {
  const pedido = ++st.pedidoConsulta;
  const r = await pedidoProtegido("consultar", null, { p_tel: tel });
  if (pedido !== st.pedidoConsulta || digitosTel(campoTel.value) !== tel) return;
  st.consultado = tel;
  // Qualquer falha (internet, limite de consultas): segue pedindo o nome, sem alarde
  st.reconhecido = !r.error && r.data && r.data.conhecido && r.data.apelido ? { tel, apelido: r.data.apelido } : null;
  mostrarNome();
  if (!st.reconhecido && !campoNome.value) campoNome.focus({ preventScroll: true });
}

function naoSouEu() {
  st.reconhecido = null; campoNome.value = "";
  mostrarNome(); campoNome.focus();
}

// Serviço principal e suas opções (ex.: Barba → "Só o pezinho"), cada uma com preço próprio
const principais = () => st.info.servicos.filter((s) => !s.pai_id);
const opcoesDe = (s) => { const f = st.info.servicos.filter((x) => x.pai_id === s.id); return f.length ? [s, ...f] : []; };
const grupoDe = (id) => { const s = st.info.servicos.find((x) => x.id === id); return s ? (s.pai_id || s.id) : null; };

function escolherServico(id) {
  st.servico = id; st.hora = null; desenharServicos(); carregarTudo();
  // Com equipe, mostra a escolha do profissional antes dos horários
  levarAte(temEquipe() ? secaoProf : secaoDias);
}

function desenharServicos() {
  limpar(secServicos);
  for (const s of principais()) {
    const opcoes = opcoesDe(s);
    const aberto = st.grupo === s.id;
    const menor = opcoes.length ? Math.min(...opcoes.map((o) => o.preco_centavos)) : s.preco_centavos;
    secServicos.append(el("button", { type: "button", class: "servico", "aria-pressed": String(aberto),
      "aria-expanded": opcoes.length ? String(aberto) : null,
      onclick: () => {
        st.grupo = s.id;
        if (!opcoes.length) return escolherServico(s.id);
        // Tem opções: o cliente escolhe qual antes de ver os horários
        if (grupoDe(st.servico) !== s.id) { st.servico = null; st.hora = null; carregarTudo(); }
        desenharServicos();
      } },
      el("span", {}, el("span", { class: "nome", text: s.nome }),
        el("span", { class: "dur", text: opcoes.length ? `${opcoes.length} opções` : durTxt(s.duracao_min) })),
      el("span", { class: "preco" }, opcoes.length ? el("small", { text: "a partir de " }) : null, brl(menor))));
    if (aberto && opcoes.length) {
      secServicos.append(el("div", { class: "variacoes", role: "group", "aria-label": `Opções de ${s.nome}` }, opcoes.map((o) =>
        el("button", { type: "button", class: "variacao", "aria-pressed": String(st.servico === o.id), onclick: () => escolherServico(o.id) },
          el("span", {}, el("span", { class: "nome", text: o.pai_id ? o.variacao : s.nome }), el("span", { class: "dur", text: durTxt(o.duracao_min) })),
          el("span", { class: "preco", text: brl(o.preco_centavos) })))));
    }
  }
}

function desenharProf() {
  if (!temEquipe()) return;
  const opcoes = [{ id: null, nome: "Qualquer um" }, ...equipe()];
  preencher(secProf,
    el("div", { class: "chips", role: "group", "aria-label": "Profissional" }, opcoes.map((p) =>
      el("button", { type: "button", class: "chip", "aria-pressed": String(st.prof === p.id),
        onclick: () => {
          st.prof = p.id; st.hora = null;
          if (st.dia && !diaAberto(st.dia)) { st.dia = st.dias.find(diaAberto) || null; st.diaAutomatico = true; }
          desenharProf(); desenharDias(); carregarTudo();
          if (st.servico) levarAte(secaoDias);
        } }, p.nome))),
    el("p", { class: "nota", text: "Com \"Qualquer um\", você vê mais horários: fica com quem estiver livre." }));
}

function desenharDias() {
  const faixa = faixaDias(st.dias, st.dia, diaAberto, (ymd) => { st.dia = ymd; st.hora = null; st.diaAutomatico = false; desenharDias(); carregarHorarios(); }, { calendario: true });
  limpar(secDias).append(faixa);
  requestAnimationFrame(() => rolarDiaSelecionado(faixa));
}

const carregarTudo = () => carregarHorarios();

// ---------- Dia lotado: sugere os próximos horários livres ----------
// Só aparece quando o dia escolhido não tem vaga; na tela normal, dia e horário bastam.
async function sugerirProximos(caixa) {
  const pedido = ++st.pedidoProximos;
  const { data, error } = await sb.rpc("proximos_horarios", { p_servico: st.servico, p_profissional: st.prof, p_limite: 6 });
  if (pedido !== st.pedidoProximos || error) return;
  const lista = (data || []).filter((p) => p.dia !== st.dia).slice(0, 4);
  if (!lista.length) return;
  preencher(caixa,
    el("span", { class: "rotulo", text: "Próximos horários livres" }),
    el("div", { class: "chips proximos" }, lista.map((p) =>
      el("button", { type: "button", class: "chip",
        onclick: () => {
          st.dia = p.dia; st.hora = p.hora; st.diaAutomatico = false;
          desenharDias(); carregarHorarios();
          if (!pronto()) levarAte(secaoDados);
        } }, `${p.dia === st.info.hoje ? "Hoje" : dataCurta(p.dia).split(",")[0]} ${partes(p.dia).d} · ${p.hora}`))));
}

function desenharHorarios(lista, carregando) {
  limpar(secHorarios);
  if (!st.servico) { secHorarios.append(el("p", { class: "vazio", text: st.grupo ? "Escolha uma das opções do serviço para ver os horários livres." : "Escolha um serviço para ver os horários livres." })); return; }
  if (!st.dia) { secHorarios.append(el("p", { class: "vazio", text: "Não há dias disponíveis no momento." })); return; }
  if (carregando) { secHorarios.append(el("p", { class: "carregando", text: "Buscando horários livres…" })); return; }
  if (!lista) return;
  const especial = dataEspecial(st.info, st.dia);
  if (especial) secHorarios.append(el("p", { class: "aviso-ok", text: `Horário especial neste dia: ${textoDataEspecial(especial)}` }));
  if (!lista.length) { secHorarios.append(...semVaga()); return; }
  secHorarios.append(gradeHorarios(lista, st.hora, (h) => { st.hora = h; atualizarBarra(); if (!pronto()) levarAte(secaoDados); }));
}

// ---------- Dia lotado: fila de espera ----------
function semVaga() {
  const chave = `${st.dia}|${st.servico}|${st.prof}`;
  const quem = profAtual() ? ` com ${profAtual().nome}` : "";
  if (st.filaFeita[chave]) {
    return [el("div", { class: "aviso-ok", role: "status", text: `Você está na fila de espera de ${dataCurta(st.dia).toLowerCase()}. Se abrir vaga, avisamos no seu WhatsApp.` })];
  }
  const erro = el("div", { class: "erro", role: "alert", hidden: true });
  const btn = el("button", { type: "button", class: "btn secundario", onclick: async () => {
    erro.hidden = true;
    if (!nomeOk() || !telValido(campoTel.value)) {
      erro.textContent = "Preencha seu WhatsApp e nome em \"Seus dados\" e toque de novo aqui.";
      erro.hidden = false; levarAte(secaoDados); (telValido(campoTel.value) ? campoNome : campoTel).focus({ preventScroll: true });
      return;
    }
    btn.disabled = true;
    const pedir = async (forcar) => {
      const chave = await chaveParaAgendar(forcar);
      if (chave === null) return { cancelou: true };
      return pedidoProtegido("fila", "entrar_lista_espera", { p_servico: st.servico, p_dia: st.dia, ...dadosNome(),
        p_tel: campoTel.value, p_profissional: st.prof, p_chave: chave ?? null });
    };
    let r = await pedir(false);
    if (r.error && /CODIGO_NECESSARIO/.test(r.error.message || "")) r = await pedir(true);
    btn.disabled = false;
    if (r.cancelou) return;
    const { error } = r;
    if (error) { erro.textContent = msgErro(error); erro.hidden = false; return; }
    guardarCliente();
    st.filaFeita[chave] = true;
    preencher(secHorarios, semVaga());
  } }, "Me avise se abrir vaga neste dia");
  const sugestoes = el("div", { class: "sugestoes", "aria-live": "polite" });
  sugerirProximos(sugestoes);
  return [
    el("p", { class: "vazio", text: `Sem horários livres${quem} para ${dataCurta(st.dia).toLowerCase()}.` }),
    sugestoes,
    el("p", { class: "nota", text: "Prefere este dia? Entre na fila de espera e avisamos se abrir vaga." }),
    btn, erro];
}

async function carregarHorarios() {
  atualizarBarra();
  if (!st.servico || !st.dia) { desenharHorarios(); return; }
  const pedido = ++st.pedidoHorarios;
  desenharHorarios(null, true);
  const { data, error } = await sb.rpc("horarios_livres", { p_servico: st.servico, p_dia: st.dia, p_profissional: st.prof });
  if (pedido !== st.pedidoHorarios) return;
  if (error) { limpar(secHorarios).append(el("p", { class: "vazio", text: msgErro(error) })); return; }
  const lista = (data || []).map((r) => r.hora);
  // Dia escolhido pelo sistema sem vaga (ex.: fim do dia de hoje): pula para o próximo dia aberto
  if (!lista.length && st.diaAutomatico) {
    const proximo = st.dias.find((d) => d > st.dia && diaAberto(d));
    if (proximo) { st.dia = proximo; desenharDias(); return carregarHorarios(); }
  }
  if (st.hora && !lista.includes(st.hora)) st.hora = null;
  desenharHorarios(lista);
  atualizarBarra();
}

// Com a confirmação por código ligada: devolve a chave deste celular para o número
// digitado, pedindo o código no WhatsApp se ainda não tiver. null = a pessoa cancelou.
async function chaveParaAgendar(forcar) {
  if (!st.info.confirmar_por_codigo) return undefined;
  if (forcar) esquecerAcesso();
  return chaveDoTel(campoTel.value) || await confirmarNumero(campoTel.value);
}

// Reconhecido: o servidor usa o nome que já conhece (nunca vem do navegador)
const dadosNome = () => (ehReconhecido() ? { p_nome: null, p_nome_salvo: true } : { p_nome: campoNome.value });
function guardarCliente() {
  const base = { tel: soDigitos(campoTel.value), retorno: campoRetorno.checked };
  guardar("cliente", ehReconhecido() ? { ...base, apelido: st.reconhecido.apelido } : { ...base, nome: campoNome.value.trim() });
  st.consultado = digitosTel(campoTel.value);
  if (limparSalvo) limparSalvo.hidden = false;
}

function pronto() {
  return st.servico && st.dia && st.hora && campoNome && nomeOk() && telValido(campoTel.value);
}
function atualizarBarra() {
  if (!st.info) return;
  const s = st.servico && servicoAtual();
  const com = profAtual() ? ` · ${profAtual().nome}` : "";
  limpar(resumo);
  if (s && st.hora) resumo.append(el("span", { text: `${s.nome}${com} · ${dataCurta(st.dia)}, ${st.hora}` }), el("b", { text: brl(s.preco_centavos) }));
  else if (s) resumo.append(el("span", { text: `${s.nome}: escolha um horário` }), el("b", { text: brl(s.preco_centavos) }));
  else if (st.grupo) resumo.append(el("span", { text: `${st.info.servicos.find((x) => x.id === st.grupo)?.nome || "Serviço"}: escolha uma opção` }));
  else resumo.append(el("span", { text: "Escolha um serviço" }));
  botao.disabled = !pronto() || st.enviando;
  botao.textContent = st.enviando ? "Agendando…" : "Agendar";
}

botao.addEventListener("click", async () => {
  if (!pronto() || st.enviando) {
    if (!telValido(campoTel.value) && campoTel.value) mostrarErro(ERROS.TELEFONE_INVALIDO);
    return;
  }
  mostrarErro("");
  const s = servicoAtual();
  if (armadilha.value) { telaSucesso({ token: null, servico: s.nome, preco_centavos: s.preco_centavos }, true); return; } // robô
  st.enviando = true; atualizarBarra();
  const agendar = async (forcar) => {
    const chave = await chaveParaAgendar(forcar);
    if (chave === null) return { cancelou: true };
    return pedidoProtegido("agendar", "criar_agendamento", {
      p_servico: st.servico, p_dia: st.dia, p_hora: st.hora, ...dadosNome(), p_tel: campoTel.value,
      p_profissional: st.prof, p_aceita_retorno: !!(st.info.retorno && campoRetorno.checked), p_chave: chave ?? null
    });
  };
  let r = await agendar(false);
  // A chave guardada venceu ou foi apagada: pede o código de novo, uma vez
  if (r.error && /CODIGO_NECESSARIO/.test(r.error.message || "")) r = await agendar(true);
  st.enviando = false;
  if (r.cancelou) { atualizarBarra(); return; }
  const { data, error } = r;
  if (error) {
    mostrarErro(msgErro(error));
    if (/HORARIO_INDISPONIVEL|HORARIO_BLOQUEADO/.test(error.message || "")) carregarTudo();
    atualizarBarra();
    return;
  }
  const nome = nomeDoCliente();
  guardarCliente();
  const meus = ler("meus-horarios", []).filter((m) => new Date(m.inicio) > new Date());
  meus.push({ token: data.token, inicio: data.inicio, servico: data.servico });
  guardar("meus-horarios", meus.slice(-5));
  telaSucesso(data, false, nome);
});

function telaSucesso(d, falso, nome) {
  barra.hidden = true;
  window.scrollTo(0, 0);
  if (falso) { limpar(app).append(el("p", { class: "titulo-ok", text: "Horário marcado" })); return; }
  const prof = d.mostrar_profissional ? d.profissional : null;
  const a = { ...d, nome: nome || campoNome.value.trim(), tel: campoTel.value, profissional: prof };
  const filhos = [
    el("p", { class: "titulo-ok", text: "Horário marcado" }),
    el("div", { class: "cartao" },
      el("div", { class: "linha" }, el("span", { text: "Serviço" }), el("span", { text: d.servico })),
      prof ? el("div", { class: "linha" }, el("span", { text: "Com" }), el("span", { text: prof })) : null,
      el("div", { class: "linha" }, el("span", { text: "Dia" }), el("span", { text: dataDe(d.inicio) })),
      el("div", { class: "linha" }, el("span", { text: "Horário" }), el("span", { text: `${fmtHora(d.inicio)} às ${fmtHora(d.fim)}` })),
      el("div", { class: "linha" }, el("span", { text: "Valor" }), el("span", { text: brl(d.preco_centavos) })),
      st.info.endereco ? el("div", { class: "linha" }, el("span", { text: "Endereço" }), el("span", { text: st.info.endereco })) : null)
  ];
  if (!CFG.WHATSAPP_AUTOMATICO) {
    filhos.push(el("div", { class: "destaque" },
      el("b", { text: "Último passo: avise a barbearia" }),
      el("span", { text: "Toque no botão e envie a mensagem que vai abrir no seu WhatsApp." }),
      el("a", { class: "btn wpp", href: waLink(st.info.whatsapp || CFG.WHATSAPP_BARBEARIA, msgAvisoBarbeiro(a)), target: "_blank", rel: "noopener" }, "Enviar pelo WhatsApp")));
  } else {
    filhos.push(el("p", { class: "nota", text: "Você vai receber a confirmação no WhatsApp e um lembrete antes do horário." }));
  }
  if (linkMapa(st.info)) filhos.push(el("a", { class: "btn secundario", href: linkMapa(st.info), target: "_blank", rel: "noopener" }, "Como chegar"));
  filhos.push(
    el("a", { class: "btn secundario", href: linkGerenciar(d.token) }, "Remarcar ou cancelar"),
    el("button", { class: "btn secundario", type: "button", onclick: () => { st.hora = null; montar(); carregarTudo(); } }, "Fazer outro agendamento"));
  limpar(app).append(...filhos.filter(Boolean));
}

iniciar();
