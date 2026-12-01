// Testes da função /api/agendar (Cloudflare Pages), com Turnstile e banco simulados.
// Uso: node testes/api/agendar.test.mjs
import { onRequestPost } from "../../functions/api/agendar.js";

const res = [];
const ok = (nome, cond, det = "") => { res.push(!!cond); console.log((cond ? "PASSOU " : "FALHOU ") + nome + (det ? ` → ${det}` : "")); };
const ENV = { SUPABASE_URL: "https://proj.supabase.co", SUPABASE_SECRET_KEY: "sb_secret_teste", TURNSTILE_SECRET_KEY: "segredo-real" };

let chamadas = [];
let respostaBanco = { status: 200, corpo: { token: "x", servico: "Corte" } };
globalThis.fetch = async (url, init) => {
  chamadas.push({ url: String(url), init });
  if (String(url).includes("siteverify")) {
    const token = init.body.get("response");
    return new Response(JSON.stringify(token === "bom" ? { success: true, hostname: "agendar.exemplo.com.br" }
      : token === "outro-site" ? { success: true, hostname: "golpe.com" } : { success: false }), { status: 200 });
  }
  return new Response(JSON.stringify(respostaBanco.corpo), { status: respostaBanco.status });
};

const pedidoValido = { acao: "agendar", p_servico: 1, p_dia: "2026-12-08", p_hora: "09:00", p_nome: "Zé", p_tel: "37988887777",
  p_profissional: null, p_aceita_retorno: false, p_chave: null, turnstile: "bom" };
async function chamar(corpo, { ip = "177.1.2.3", origem = "https://agendar.exemplo.com.br", env = ENV, extra = {} } = {}) {
  chamadas = [];
  const headers = { "Content-Type": "application/json", ...extra };
  if (ip) headers["CF-Connecting-IP"] = ip;
  if (origem) headers.Origin = origem;
  const req = new Request("https://agendar.exemplo.com.br/api/agendar", { method: "POST", headers, body: typeof corpo === "string" ? corpo : JSON.stringify(corpo) });
  const r = await onRequestPost({ request: req, env });
  return { status: r.status, corpo: await r.json() };
}
const banco = () => chamadas.find((c) => c.url.includes("/rest/v1/"));

let r = await chamar(pedidoValido);
ok("pedido válido com Turnstile ok agenda", r.status === 200 && r.corpo.servico === "Corte");
const b = banco(); const enviado = JSON.parse(b.init.body);
ok("chama agendar_verificado no Supabase", b.url === "https://proj.supabase.co/rest/v1/rpc/agendar_verificado");
ok("IP enviado ao banco é o do Cloudflare", enviado.p_ip === "177.1.2.3");
ok("chave secreta vai só no apikey (formato novo)", b.init.headers.apikey === "sb_secret_teste" && !b.init.headers.Authorization);
ok("Turnstile recebe o IP do visitante", chamadas[0].init.body.get("remoteip") === "177.1.2.3");

r = await chamar({ ...pedidoValido, p_ip: "1.1.1.1", extra_campo: "x" });
ok("IP enviado pelo navegador é ignorado", JSON.parse(banco().init.body).p_ip === "177.1.2.3");
ok("campos extras não chegam ao banco", !("extra_campo" in JSON.parse(banco().init.body)));
r = await chamar(pedidoValido, { extra: { "X-Forwarded-For": "9.9.9.9" } });
ok("X-Forwarded-For forjado é ignorado", JSON.parse(banco().init.body).p_ip === "177.1.2.3");

r = await chamar({ ...pedidoValido, turnstile: "ruim" });
ok("Turnstile reprovado: recusa e não toca no banco", r.status === 403 && r.corpo.message === "VERIFICACAO_FALHOU" && !banco());
r = await chamar({ ...pedidoValido, turnstile: undefined });
ok("sem token do Turnstile: recusa", r.status === 403 && !banco());
r = await chamar({ ...pedidoValido, turnstile: "outro-site" });
ok("token gerado em outro site: recusa", r.status === 403 && !banco());
r = await chamar(pedidoValido, { origem: "https://golpe.com" });
ok("pedido vindo de outro site (Origin): recusa", r.status === 403 && chamadas.length === 0);
r = await chamar(pedidoValido, { ip: null });
ok("sem IP do Cloudflare: recusa", r.status === 400 && !banco());

for (const [nome, mud] of [["serviço texto", { p_servico: "1; drop" }], ["dia malformado", { p_dia: "amanhã" }], ["hora malformada", { p_hora: "9h" }],
  ["nome gigante", { p_nome: "x".repeat(300) }], ["chave não-UUID", { p_chave: "abc" }], ["ação desconhecida", { acao: "apagar" }], ["profissional negativo", { p_profissional: -1 }]]) {
  r = await chamar({ ...pedidoValido, ...mud });
  ok(`entrada inválida (${nome}) é recusada antes do Turnstile`, r.status === 400 && chamadas.length === 0);
}
r = await chamar("isto não é json");
ok("corpo que não é JSON é recusado", r.status === 400 && chamadas.length === 0);

r = await chamar({ ...pedidoValido, acao: "fila", p_hora: undefined });
ok("fila de espera chama entrar_lista_espera_verificado", r.status === 200 && banco().url.endsWith("/entrar_lista_espera_verificado") && !("p_hora" in JSON.parse(banco().init.body)));

respostaBanco = { status: 400, corpo: { message: "HORARIO_INDISPONIVEL", code: "P0001", details: "interno" } };
r = await chamar(pedidoValido);
ok("erro do banco repassa só o código conhecido", r.status === 400 && r.corpo.message === "HORARIO_INDISPONIVEL" && !r.corpo.details);
respostaBanco = { status: 403, corpo: { message: "permission denied for function agendar_verificado" } };
r = await chamar(pedidoValido);
ok("erro interno do banco não vaza detalhes", r.corpo.message === "FALHA");
respostaBanco = { status: 200, corpo: { token: "x" } };

r = await chamar(pedidoValido, { env: { ...ENV, SUPABASE_SECRET_KEY: "eyJhbGciOi.service.role" } });
ok("chave service_role antiga (JWT) também vai no Authorization", banco().init.headers.Authorization === "Bearer eyJhbGciOi.service.role");
r = await chamar(pedidoValido, { env: { ...ENV, TURNSTILE_SECRET_KEY: "" } });
ok("sem chaves configuradas: 503 e nada é feito", r.status === 503 && chamadas.length === 0);

const f = res.filter((x) => !x).length;
console.log(`\nTOTAL: ${res.length - f} passaram, ${f} falharam`);
process.exit(f ? 1 : 0);
