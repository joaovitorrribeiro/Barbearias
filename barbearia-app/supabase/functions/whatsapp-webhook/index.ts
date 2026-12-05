// =====================================================================
// Recebe as respostas do WhatsApp (botões do lembrete) e os avisos de
// entrega. Toda requisição tem a assinatura da Meta conferida; só o
// próprio cliente (mesmo número) consegue mexer no próprio horário.
// =====================================================================
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const WA_TOKEN = Deno.env.get("WA_TOKEN");
const PHONE_ID = Deno.env.get("WA_PHONE_NUMBER_ID");
const API_VERSION = Deno.env.get("WA_API_VERSION") ?? "v21.0";
const VERIFY_TOKEN = Deno.env.get("WA_VERIFY_TOKEN");
const APP_SECRET = Deno.env.get("WA_APP_SECRET");
const SITE_URL = (Deno.env.get("SITE_URL") ?? "").replace(/\/$/, "");
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

async function assinaturaValida(corpo: string, cabecalho: string | null): Promise<boolean> {
  if (!APP_SECRET || !cabecalho?.startsWith("sha256=")) return false;
  const chave = await crypto.subtle.importKey("raw", new TextEncoder().encode(APP_SECRET),
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", chave, new TextEncoder().encode(corpo)));
  const esperado = Array.from(sig, (b) => b.toString(16).padStart(2, "0")).join("");
  const recebido = cabecalho.slice(7);
  if (recebido.length !== esperado.length) return false;
  let dif = 0; // comparação em tempo constante
  for (let i = 0; i < esperado.length; i++) dif |= esperado.charCodeAt(i) ^ recebido.charCodeAt(i);
  return dif === 0;
}

// Resposta de texto livre: permitida porque o cliente acabou de escrever (janela de 24h)
async function responder(para: string, texto: string) {
  if (!WA_TOKEN || !PHONE_ID) return;
  await fetch(`https://graph.facebook.com/${API_VERSION}/${PHONE_ID}/messages`, {
    method: "POST",
    headers: { Authorization: `Bearer ${WA_TOKEN}`, "Content-Type": "application/json" },
    body: JSON.stringify({ messaging_product: "whatsapp", to: para, type: "text", text: { body: texto } }),
  }).catch(() => {});
}

// No Brasil, o WhatsApp às vezes informa celulares antigos sem o 9 da frente
// (55 37 9162-6434 em vez de 55 37 9 9162-6434). Compara os dois jeitos.
const semNono = (t: string) => (/^55\d{2}9\d{8}$/.test(t) ? t.slice(0, 4) + t.slice(5) : t);
const mesmoNumero = (a: string | null, b: string) => !!a && semNono(a.replace(/\D/g, "")) === semNono(b.replace(/\D/g, ""));

async function tratarBotao(de: string, payload: string) {
  const [acao, token] = payload.split(":");
  if (!UUID.test(token ?? "")) return;
  const { data: a } = await sb.from("agendamentos")
    .select("id,status,inicio,cliente_tel").eq("token", token).maybeSingle();
  if (!a || !mesmoNumero(a.cliente_tel, de)) return; // só o dono do horário
  const ativo = a.status === "marcado" || a.status === "confirmado";
  const futuro = new Date(a.inicio) > new Date();
  const link = `${SITE_URL}/meu-horario.html?t=${token}`;

  if (acao === "CONFIRMAR") {
    if (a.status === "marcado") await sb.from("agendamentos").update({ status: "confirmado" }).eq("id", a.id);
    await responder(de, ativo ? "Presença confirmada. Até logo! ✂️" : "Este horário não está mais ativo. Para marcar outro: " + SITE_URL);
  } else if (acao === "CANCELAR") {
    // Mesma regra do site: respeita o prazo mínimo para cancelar definido em Ajustes
    const { error } = ativo && futuro ? await sb.rpc("cancelar_agendamento", { p_token: token }) : { error: true };
    if (!error) {
      await responder(de, `Horário cancelado. Quando quiser marcar de novo: ${SITE_URL}`);
    } else {
      await responder(de, "Este horário já não pode ser cancelado por aqui. Por favor, fale com a barbearia.");
    }
  } else if (acao === "REMARCAR") {
    await responder(de, ativo && futuro
      ? `Para remarcar, toque no link e escolha o novo dia e horário: ${link}`
      : "Este horário já não pode ser remarcado por aqui. Por favor, fale com a barbearia.");
  } else if (acao === "SAIR") {
    await sb.rpc("sair_dos_convites", { p_token: token });
    await responder(de, "Pronto, você não vai mais receber lembretes de retorno. Os avisos de horários marcados continuam.");
  }
}

Deno.serve(async (req) => {
  const url = new URL(req.url);

  // Verificação inicial pedida pela Meta ao cadastrar o webhook
  if (req.method === "GET") {
    if (VERIFY_TOKEN && url.searchParams.get("hub.mode") === "subscribe" &&
        url.searchParams.get("hub.verify_token") === VERIFY_TOKEN) {
      return new Response(url.searchParams.get("hub.challenge") ?? "", { status: 200 });
    }
    return new Response("forbidden", { status: 403 });
  }
  if (req.method !== "POST") return new Response("method not allowed", { status: 405 });

  const corpo = await req.text();
  if (!(await assinaturaValida(corpo, req.headers.get("x-hub-signature-256")))) {
    return new Response("assinatura invalida", { status: 401 });
  }

  try {
    const json = JSON.parse(corpo);
    for (const entrada of json.entry ?? []) {
      for (const mudanca of entrada.changes ?? []) {
        const v = mudanca.value ?? {};
        for (const msg of v.messages ?? []) {
          const payload = msg.type === "button" ? msg.button?.payload
            : msg.type === "interactive" ? msg.interactive?.button_reply?.id : null;
          if (payload) await tratarBotao(msg.from, String(payload));
        }
        for (const s of v.statuses ?? []) {
          if (s.status === "failed") {
            await sb.from("mensagens")
              .update({ status: "erro", erro: String(s.errors?.[0]?.title ?? "falha na entrega").slice(0, 500) })
              .eq("wa_message_id", s.id);
          }
        }
      }
    }
  } catch (_) {
    // Sempre responde 200 para a Meta não ficar reenviando o mesmo evento
  }
  return new Response("ok", { status: 200 });
});
