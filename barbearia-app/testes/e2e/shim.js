// Mini "Supabase" + Cloudflare Pages local para testes E2E: serve o site (com os cabeçalhos do _headers e a função /api/agendar)
// e traduz as chamadas do supabase-js (RPC, tabelas, login) para o Postgres local,
// executando com o MESMO papel (anon/authenticated) e as mesmas regras de RLS.
"use strict";
const http = require("http"), fs = require("fs"), path = require("path"), { spawnSync } = require("child_process");

const SITE = process.argv[2];
const PORT = Number(process.argv[3] || 8790);
const ADMIN = "11111111-1111-1111-1111-111111111111";
const USERS = { "barbeiro@teste.com": { id: ADMIN, senha: "senha-forte-123" },
                "intruso@teste.com": { id: "22222222-2222-2222-2222-222222222222", senha: "senha-forte-123" } };
// Cabeçalhos do Cloudflare Pages (site/_headers): "/caminho" seguido de linhas "  Nome: valor"
const regrasHeaders = [];
for (const linha of fs.readFileSync(path.join(SITE, "_headers"), "utf8").split("\n")) {
  if (!linha.trim() || linha.trim().startsWith("#")) continue;
  if (!/^\s/.test(linha)) regrasHeaders.push({ re: new RegExp("^" + linha.trim().replace(/[.]/g, "\\.").replace(/\*/g, ".*") + "$"), h: {} });
  else { const i = linha.indexOf(":"); regrasHeaders[regrasHeaders.length - 1].h[linha.slice(0, i).trim()] = linha.slice(i + 1).trim(); }
}
const SECRET = "sb_secret_teste";
const TURNSTILE_SITE = process.env.SHIM_TURNSTILE_SITE || "";
// Turnstile simulado (sem internet): aprova tokens "falso-..." como as chaves de teste da Cloudflare
if (process.env.SHIM_TURNSTILE_FALSO) {
  const fetchReal = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    if (!String(url).includes("challenges.cloudflare.com/turnstile/v0/siteverify")) return fetchReal(url, init);
    const token = init.body.get("response");
    return new Response(JSON.stringify({ success: String(token).startsWith("falso-"), hostname: "example.com" }), { status: 200 });
  };
}
const log = [];

const lit = (s) => { const tag = "q" + Math.random().toString(36).slice(2, 8); return `$${tag}$${s}$${tag}$`; };
const ident = (s) => { if (!/^[a-z_][a-z0-9_]*$/.test(s)) throw new Error("ident " + s); return `"${s}"`; };

function runSQL(role, sub, ip, sql) {
  const hdr = JSON.stringify({ "x-forwarded-for": ip || "127.0.0.1" });
  const script = `begin;\nselect set_config('request.headers', ${lit(hdr)}, true), set_config('request.jwt.claim.sub', ${lit(sub || "")}, true) \\g /dev/null\n` +
    `set local role ${role};\n${sql};\ncommit;\n`;
  const r = spawnSync("psql", ["-h", "/var/tmp/pgtest", "-p", "5499", "-U", "postgres", "-X", "-q", "-At", "-v", "ON_ERROR_STOP=1"], { input: script, encoding: "utf8" });
  const err = (r.stderr || "").split("\n").find((l) => /ERROR:/.test(l));
  log.push({ role, sql: sql.slice(0, 160), err: err || null });
  if (err) return { erro: err.replace(/^.*ERROR:\s*/, "") };
  return { out: r.stdout.trim() };
}

const b64u = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
function jwt(sub, role) { const exp = Math.floor(Date.now() / 1000) + 3600; return `${b64u({ alg: "HS256", typ: "JWT" })}.${b64u({ sub, role, exp, aud: "authenticated", email: "x" })}.assinatura`; }
function quem(req) {
  if (req.headers.apikey === SECRET) return { role: "service_role", sub: "" };
  const a = (req.headers.authorization || "").replace(/^Bearer /, "");
  try { const p = JSON.parse(Buffer.from(a.split(".")[1], "base64url").toString()); if (p.role === "authenticated" && p.sub) return { role: "authenticated", sub: p.sub }; } catch (_) {}
  return { role: "anon", sub: "" };
}

const proretset = {};
function retornaConjunto(fn) {
  if (!(fn in proretset)) { const r = runSQL("postgres", "", "", `select bool_or(proretset) from pg_proc where proname = ${lit(fn)} and pronamespace = 'public'::regnamespace`); proretset[fn] = r.out === "t"; }
  return proretset[fn];
}

function enviar(res, status, corpo, extra = {}) {
  res.writeHead(status, { "Content-Type": "application/json", "Access-Control-Allow-Origin": "*", ...extra });
  res.end(corpo == null ? "" : typeof corpo === "string" ? corpo : JSON.stringify(corpo));
}
function erroPg(res, msg) {
  const perm = /permission denied|row-level security/.test(msg);
  enviar(res, perm ? 403 : 400, { message: msg, code: perm ? "42501" : "P0001", details: null, hint: null });
}

// ---------- tradução simplificada do PostgREST ----------
const FK = { servicos: "servico_id", profissionais: "profissional_id" };
function colunas(sel) {
  if (!sel || sel === "*") return "t.*";
  const partes = []; let prof = 0, cur = "";
  for (const ch of sel) { if (ch === "(") prof++; if (ch === ")") prof--; if (ch === "," && !prof) { partes.push(cur); cur = ""; } else cur += ch; }
  partes.push(cur);
  return partes.map((p) => {
    const m = p.match(/^(\w+)\(([\w,]+)\)$/);
    if (m) { const campos = m[2].split(",").map((c) => `${lit(c)}, e.${ident(c)}`).join(", ");
      return `(select json_build_object(${campos}) from public.${ident(m[1])} e where e.id = t.${ident(FK[m[1]])}) as ${ident(m[1])}`; }
    return `t.${ident(p)}`;
  }).join(", ");
}
function valor(v) { return v === "null" ? "null" : lit(decodeURIComponent(v)); }
function filtro(col, expr) {
  const [op, ...resto] = expr.split("."); const v = resto.join(".");
  const c = `t.${ident(col)}`;
  const ops = { eq: "=", neq: "<>", gt: ">", gte: ">=", lt: "<", lte: "<=" };
  if (ops[op]) return `${c} ${ops[op]} ${valor(v)}`;
  if (op === "is") return `${c} is ${v === "null" ? "null" : v === "true" ? "true" : "false"}`;
  if (op === "in") return `${c} in (${v.replace(/^\(|\)$/g, "").split(",").map((x) => lit(x.replace(/^"|"$/g, ""))).join(",")})`;
  throw new Error("op " + op);
}
function onde(q) {
  const w = [];
  for (const [k, v] of q) {
    if (["select", "order", "limit", "offset", "columns"].includes(k)) continue;
    if (k === "or") { const itens = v.replace(/^\(|\)$/g, "").split(","); w.push("(" + itens.map((i) => { const [c, ...r] = i.split("."); return filtro(c, r.join(".")); }).join(" or ") + ")"); continue; }
    w.push(filtro(k, v));
  }
  return w.length ? " where " + w.join(" and ") : "";
}
function ordem(q) {
  const o = q.get("order"); if (!o) return "";
  return " order by " + o.split(",").map((x) => { const [c, d, n] = x.split("."); return `t.${ident(c)} ${d === "desc" ? "desc" : "asc"}${n === "nullslast" ? " nulls last" : ""}`; }).join(", ");
}

function tabela(req, res, tbl, q, corpo) {
  const { role, sub } = quem(req);
  const T = `public.${ident(tbl)}`;
  const umObjeto = /vnd\.pgrst\.object/.test(req.headers.accept || "");
  const prefer = req.headers.prefer || "";
  let sql;
  if (req.method === "GET" || req.method === "HEAD") {
    if (/count=exact/.test(prefer) && req.method === "HEAD") {
      const r = runSQL(role, sub, "", `select count(*) from ${T} t${onde(q)}`);
      if (r.erro) return erroPg(res, r.erro);
      return enviar(res, 200, null, { "Content-Range": `0-0/${r.out}` });
    }
    const lim = q.get("limit") ? ` limit ${Number(q.get("limit"))}` : "", off = q.get("offset") ? ` offset ${Number(q.get("offset"))}` : "";
    sql = `select coalesce(json_agg(x), '[]') from (select ${colunas(q.get("select"))} from ${T} t${onde(q)}${ordem(q)}${lim}${off}) x`;
  } else if (req.method === "POST") {
    const linhas = Array.isArray(corpo) ? corpo : [corpo];
    const cols = Object.keys(linhas[0]);
    sql = `with ins as (insert into ${T} (${cols.map(ident).join(",")}) select ${cols.map((c) => `r.${ident(c)}`).join(",")} from json_populate_recordset(null::${T}, ${lit(JSON.stringify(linhas))}) r returning *) select coalesce(json_agg(t), '[]') from ins t`;
  } else if (req.method === "PATCH") {
    const sets = Object.keys(corpo).map((c) => `${ident(c)} = r.${ident(c)}`).join(", ");
    sql = `with up as (update ${T} t set ${sets} from json_populate_record(null::${T}, ${lit(JSON.stringify(corpo))}) r${onde(q)} returning t.*) select coalesce(json_agg(t), '[]') from up t`;
  } else if (req.method === "DELETE") {
    sql = `with d as (delete from ${T} t${onde(q)} returning t.*) select coalesce(json_agg(t), '[]') from d t`;
  }
  const r = runSQL(role, sub, "", sql);
  if (r.erro) return erroPg(res, r.erro);
  let dados = JSON.parse(r.out || "[]");
  if (umObjeto) { if (dados.length !== 1) return enviar(res, 406, { message: "JSON object requested, multiple (or no) rows returned", code: "PGRST116" }); dados = dados[0]; }
  if (req.method !== "GET" && !/return=representation/.test(prefer)) return enviar(res, 204, null);
  enviar(res, req.method === "POST" ? 201 : 200, dados);
}

function rpc(req, res, fn, corpo) {
  const { role, sub } = quem(req);
  const ip = req.headers["x-teste-ip"] || "127.0.0.1";
  const args = Object.entries(corpo || {}).map(([k, v]) => `${ident(k)} => ${v === null ? "null" : lit(Array.isArray(v) ? `{${v.join(",")}}` : String(v))}`).join(", ");
  const sql = retornaConjunto(fn) ? `select coalesce(json_agg(t), '[]') from (select * from public.${ident(fn)}(${args})) t` : `select to_json(public.${ident(fn)}(${args}))`;
  const r = runSQL(role, sub, ip, sql);
  if (r.erro) return erroPg(res, r.erro);
  enviar(res, 200, r.out === "" ? "null" : r.out);
}

function auth(req, res, rota, q, corpo) {
  if (rota === "token") {
    const u = USERS[(corpo.email || "").toLowerCase()];
    if (!u || u.senha !== corpo.password) return enviar(res, 400, { error: "invalid_grant", error_description: "Invalid login credentials" });
    const user = { id: u.id, aud: "authenticated", role: "authenticated", email: corpo.email, app_metadata: {}, user_metadata: {}, created_at: new Date().toISOString() };
    return enviar(res, 200, { access_token: jwt(u.id, "authenticated"), token_type: "bearer", expires_in: 3600, expires_at: Math.floor(Date.now() / 1000) + 3600, refresh_token: "r", user });
  }
  if (rota === "user") { const { sub } = quem(req); return enviar(res, 200, { id: sub, aud: "authenticated", role: "authenticated", email: "x" }); }
  if (rota === "logout") return enviar(res, 204, null);
  if (rota === "recover") return enviar(res, 200, {});
  enviar(res, 404, { message: "nao implementado" });
}

function estatico(req, res, url) {
  let p = decodeURIComponent(url.pathname);
  // Como o Cloudflare Pages: /pagina.html → 308 para /pagina (mantendo ?query); /pagina serve pagina.html
  if (p.endsWith(".html")) { const destino = p === "/index.html" ? "/" : p.slice(0, -5); res.writeHead(308, { Location: destino + url.search }); return res.end(); }
  if (p === "/") p = "/index.html";
  else if (!path.extname(p) && fs.existsSync(path.join(SITE, p + ".html"))) p += ".html";
  const arq = path.join(SITE, path.normalize(p));
  if (!arq.startsWith(SITE)) return enviar(res, 403, "");
  let corpo;
  if (p === "/config.js") corpo = fs.readFileSync(path.join(SITE, "config.js"), "utf8").replace(/SUPABASE_URL: "[^"]*"/, `SUPABASE_URL: "http://127.0.0.1:${PORT}"`).replace(/SUPABASE_ANON_KEY: "[^"]*"/, `SUPABASE_ANON_KEY: "${jwt("", "anon")}"`).replace(/TURNSTILE_SITE_KEY: "[^"]*"/, `TURNSTILE_SITE_KEY: "${TURNSTILE_SITE}"`);
  else { try { corpo = fs.readFileSync(arq); } catch (_) { res.writeHead(404); return res.end("404"); } }
  const tipos = { ".html": "text/html; charset=utf-8", ".js": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".png": "image/png", ".webmanifest": "application/manifest+json", ".json": "application/json" };
  const h = { "Content-Type": tipos[path.extname(arq)] || "application/octet-stream" };
  const caminho = decodeURIComponent(url.pathname);
  for (const r of regrasHeaders) if (r.re.test(caminho)) Object.assign(h, r.h);
  delete h["Strict-Transport-Security"];
  res.writeHead(200, h); res.end(corpo);
}

// Roda a função do Cloudflare Pages (functions/api/agendar.js) como o Pages faria
let modFuncao = null;
async function paginaFuncao(req, res, url, dados) {
  if (req.method !== "POST") { res.writeHead(404); return res.end(); }
  modFuncao = modFuncao || await import(path.join(SITE, "..", "functions", "api", "agendar.js"));
  const headers = { ...req.headers, "cf-connecting-ip": req.headers["x-teste-ip"] || "127.0.0.1" };
  delete headers["content-length"];
  const request = new Request(url.href, { method: "POST", headers, body: dados });
  const env = { SUPABASE_URL: `http://127.0.0.1:${PORT}`, SUPABASE_SECRET_KEY: SECRET, TURNSTILE_SECRET_KEY: process.env.SHIM_TURNSTILE_SECRET || "" };
  const r = await modFuncao.onRequestPost({ request, env });
  res.writeHead(r.status, { "Content-Type": "application/json" }); res.end(await r.text());
}

http.createServer((req, res) => {
  const url = new URL(req.url, `http://127.0.0.1:${PORT}`);
  if (req.method === "OPTIONS") return enviar(res, 204, null, { "Access-Control-Allow-Headers": "*", "Access-Control-Allow-Methods": "*" });
  if (url.pathname === "/__log") return enviar(res, 200, log.splice(0));
  let dados = ""; req.on("data", (c) => (dados += c));
  req.on("end", () => {
    let corpo = {}; try { corpo = dados ? JSON.parse(dados) : {}; } catch (_) {}
    try {
      let m;
      if ((m = url.pathname.match(/^\/rest\/v1\/rpc\/(\w+)$/))) return rpc(req, res, m[1], corpo);
      if ((m = url.pathname.match(/^\/rest\/v1\/(\w+)$/))) return tabela(req, res, m[1], url.searchParams, corpo);
      if ((m = url.pathname.match(/^\/auth\/v1\/(\w+)$/))) return auth(req, res, m[1], url.searchParams, corpo);
      if (url.pathname === "/api/agendar") return paginaFuncao(req, res, url, dados).catch((e) => enviar(res, 500, { message: String(e.message) }));
      if (url.pathname.startsWith("/functions/v1/")) return enviar(res, 503, { erro: "WHATSAPP_NAO_CONFIGURADO" });
      if (url.pathname.startsWith("/realtime/")) { res.writeHead(404); return res.end(); }
      return estatico(req, res, url);
    } catch (e) { enviar(res, 500, { message: String(e.message) }); }
  });
}).listen(PORT, "127.0.0.1", () => console.log("shim ouvindo em " + PORT));
