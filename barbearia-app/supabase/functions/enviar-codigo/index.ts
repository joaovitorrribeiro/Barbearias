// =====================================================================
// Envia o código de confirmação do WhatsApp (só quando a barbearia liga
// "Confirmar o WhatsApp do cliente com código" em Ajustes).
// O site chama esta função; ela pede o código ao banco (que aplica os
// limites contra abuso) e manda na hora pelo modelo de Autenticação.
// O código em texto existe só aqui, durante o envio.
// =====================================================================
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const WA_TOKEN = Deno.env.get("WA_TOKEN");
const PHONE_ID = Deno.env.get("WA_PHONE_NUMBER_ID");
const API_VERSION = Deno.env.get("WA_API_VERSION") ?? "v21.0";
const MODELO = Deno.env.get("WA_MODELO_CODIGO") ?? "codigo_acesso";
// Só o próprio site pode chamar pelo navegador
const ORIGEM = (Deno.env.get("SITE_URL") ?? "").replace(/\/$/, "");

const cors = {
  "Access-Control-Allow-Origin": ORIGEM || "null",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const resposta = (corpo: unknown, status = 200) =>
  new Response(JSON.stringify(corpo), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "POST") return resposta({ erro: "METODO" }, 405);
  if (ORIGEM && req.headers.get("origin") && req.headers.get("origin") !== ORIGEM) return resposta({ erro: "ORIGEM" }, 403);
  if (!WA_TOKEN || !PHONE_ID) return resposta({ erro: "WHATSAPP_NAO_CONFIGURADO" }, 503);

  let tel = "";
  try { tel = String((await req.json())?.tel ?? "").slice(0, 30); } catch (_) { return resposta({ erro: "TELEFONE_INVALIDO" }, 400); }
  const ip = (req.headers.get("cf-connecting-ip") ?? req.headers.get("x-forwarded-for")?.split(",")[0] ?? "").trim();

  const { data, error } = await sb.rpc("gerar_codigo", { p_tel: tel, p_ip: ip || null });
  if (error) {
    const m = error.message ?? "";
    const conhecido = ["CODIGO_DESLIGADO", "TELEFONE_INVALIDO", "AGUARDE_PARA_REENVIAR", "MUITAS_TENTATIVAS"].find((k) => m.includes(k));
    return resposta({ erro: conhecido ?? "FALHA" }, conhecido ? 429 : 500);
  }

  // Modelo da categoria Autenticação: o código vai no corpo e no botão "Copiar código"
  const r = await fetch(`https://graph.facebook.com/${API_VERSION}/${PHONE_ID}/messages`, {
    method: "POST",
    headers: { Authorization: `Bearer ${WA_TOKEN}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      messaging_product: "whatsapp", to: data.tel, type: "template",
      template: {
        name: MODELO, language: { code: "pt_BR" },
        components: [
          { type: "body", parameters: [{ type: "text", text: data.codigo }] },
          { type: "button", sub_type: "url", index: "0", parameters: [{ type: "text", text: data.codigo }] },
        ],
      },
    }),
  });
  if (!r.ok) {
    // Não entregou: o código é inutilizado (o cliente pode pedir outro em 30 segundos)
    await sb.rpc("descartar_codigo", { p_id: data.id });
    const j = await r.json().catch(() => ({}));
    console.error("falha ao enviar código:", j?.error?.message ?? r.status);
    return resposta({ erro: "FALHA_ENVIO" }, 502);
  }
  return resposta({ ok: true, validade_min: 10 });
});
