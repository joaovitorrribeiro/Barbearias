// =====================================================================
// /api/agendar · roda no Cloudflare Pages (Pages Functions)
// Confere o anti-robô (Cloudflare Turnstile) e só então pede ao banco para
// agendar ou colocar na fila de espera, informando o IP real do visitante.
// Também reconhece o cliente pelo celular ("É você, João S.?"): para o navegador
// vai só o nome mascarado; o nome completo só é usado aqui para gravar o horário.
//
// Variáveis no painel do Cloudflare Pages (Settings → Variables and Secrets):
//   SUPABASE_URL          https://SEU-PROJETO.supabase.co
//   SUPABASE_SECRET_KEY   chave secreta do Supabase (sb_secret_... ou a service_role antiga)  [Secret]
//   TURNSTILE_SECRET_KEY  chave secreta do Turnstile                                         [Secret]
// =====================================================================

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DIA = /^\d{4}-\d{2}-\d{2}$/;
const HORA = /^\d{2}:\d{2}$/;

const resposta = (corpo, status = 200) =>
  new Response(JSON.stringify(corpo), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });
const falha = (codigo, status = 400) => resposta({ message: codigo }, status);

const texto = (v, max) => (typeof v === "string" && v.length <= max ? v : null);
const inteiro = (v) => (Number.isInteger(v) && v > 0 && v < 1e6 ? v : null);

// Só os campos esperados seguem para o banco, com tipo e tamanho conferidos.
// O IP nunca vem do navegador: é o que o Cloudflare informa.
function montarPedido(c, ip) {
  if (c.acao === "consultar") {
    const tel = texto(c.p_tel, 30);
    return tel ? { funcao: "cliente_pelo_tel_verificado", args: { p_tel: tel, p_ip: ip, p_contar: true } } : null;
  }
  // nome_salvo: o cliente confirmou "sou eu" e o servidor usa o nome que o banco já conhece
  const nomeSalvo = c.p_nome_salvo === true;
  const comum = {
    p_servico: inteiro(c.p_servico), p_dia: DIA.test(c.p_dia ?? "") ? c.p_dia : null,
    p_nome: nomeSalvo ? null : texto(c.p_nome, 200), p_tel: texto(c.p_tel, 30),
    p_profissional: c.p_profissional == null ? null : inteiro(c.p_profissional),
    p_chave: c.p_chave == null ? null : UUID.test(c.p_chave) ? c.p_chave : undefined,
    p_ip: ip,
  };
  if (!comum.p_servico || !comum.p_dia || (comum.p_nome == null && !nomeSalvo) || comum.p_tel == null || comum.p_chave === undefined
      || (c.p_profissional != null && !comum.p_profissional)) return null;
  if (c.acao === "fila") return { funcao: "entrar_lista_espera_verificado", args: comum, nomeSalvo };
  if (c.acao !== "agendar" || !HORA.test(c.p_hora ?? "")) return null;
  return { funcao: "agendar_verificado", args: { ...comum, p_hora: c.p_hora, p_aceita_retorno: c.p_aceita_retorno === true }, nomeSalvo };
}

async function turnstileValido(env, token, ip, host) {
  if (typeof token !== "string" || !token || token.length > 2048) return false;
  const form = new FormData();
  form.append("secret", env.TURNSTILE_SECRET_KEY);
  form.append("response", token);
  form.append("remoteip", ip);
  const r = await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify", { method: "POST", body: form });
  if (!r.ok) return false;
  const j = await r.json().catch(() => ({}));
  // O token precisa ter sido gerado nesta mesma página (mesmo endereço)
  // (as chaves de teste da Cloudflare respondem sempre "example.com")
  const chaveDeTeste = /^1x0+AA$/.test(env.TURNSTILE_SECRET_KEY);
  return j.success === true && (j.hostname === host || (chaveDeTeste && j.hostname === "example.com"));
}

export async function onRequestPost({ request, env }) {
  if (!env.SUPABASE_URL || !env.SUPABASE_SECRET_KEY || !env.TURNSTILE_SECRET_KEY) return falha("SERVIDOR_NAO_CONFIGURADO", 503);
  const url = new URL(request.url);
  const origem = request.headers.get("Origin");
  if (origem && origem !== url.origin) return falha("ORIGEM", 403);
  if (Number(request.headers.get("Content-Length") || 0) > 4096) return falha("PEDIDO_GRANDE", 413);

  let corpo;
  try { corpo = await request.json(); } catch (_) { return falha("PEDIDO_INVALIDO"); }
  if (!corpo || typeof corpo !== "object") return falha("PEDIDO_INVALIDO");

  const ip = request.headers.get("CF-Connecting-IP");
  if (!ip) return falha("IP_INVALIDO");
  const pedido = montarPedido(corpo, ip);
  if (!pedido) return falha("PEDIDO_INVALIDO");

  if (!(await turnstileValido(env, corpo.turnstile, ip, url.hostname))) return falha("VERIFICACAO_FALHOU", 403);

  const chave = env.SUPABASE_SECRET_KEY;
  const cabecalhos = { apikey: chave, "Content-Type": "application/json" };
  if (chave.startsWith("eyJ")) cabecalhos.Authorization = `Bearer ${chave}`; // service_role antiga (JWT)
  const rpc = async (funcao, args) => {
    const r = await fetch(`${env.SUPABASE_URL.replace(/\/$/, "")}/rest/v1/rpc/${funcao}`, {
      method: "POST", headers: cabecalhos, body: JSON.stringify(args),
    });
    return { r, j: await r.json().catch(() => null) };
  };
  // Repassa só o código de erro do banco (HORARIO_INDISPONIVEL etc.), nunca detalhes internos
  const erroBanco = ({ r, j }) => falha(String(j?.message ?? "").match(/^[A-Z_]{3,40}$/)?.[0] ?? "FALHA", r.status >= 500 ? 502 : 400);

  if (pedido.nomeSalvo) {
    const c = await rpc("cliente_pelo_tel_verificado", { p_tel: pedido.args.p_tel, p_ip: ip, p_contar: false });
    if (!c.r.ok) return erroBanco(c);
    if (!c.j?.conhecido || !c.j.nome) return falha("NOME_INVALIDO");
    pedido.args.p_nome = c.j.nome;
  }

  const resp = await rpc(pedido.funcao, pedido.args);
  if (!resp.r.ok) return erroBanco(resp);
  // Consulta do cliente: o nome completo nunca sai do servidor
  if (corpo.acao === "consultar") return resposta({ conhecido: resp.j?.conhecido === true, apelido: resp.j?.conhecido ? resp.j.apelido : null });
  return resposta(resp.j);
}
