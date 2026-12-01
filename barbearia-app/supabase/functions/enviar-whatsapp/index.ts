// =====================================================================
// Robô de envio: chamado a cada minuto pelo agendador do Supabase.
// Pega as mensagens pendentes da fila e envia pela API oficial do WhatsApp.
// Enquanto WA_TOKEN e WA_PHONE_NUMBER_ID não forem configurados, não faz nada.
// =====================================================================
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const WA_TOKEN = Deno.env.get("WA_TOKEN");
const PHONE_ID = Deno.env.get("WA_PHONE_NUMBER_ID");
const API_VERSION = Deno.env.get("WA_API_VERSION") ?? "v21.0"; // confira a versão atual no painel da Meta
const CRON_SECRET = Deno.env.get("CRON_SECRET");
const SITE_URL = (Deno.env.get("SITE_URL") ?? "").replace(/\/$/, "");

// Nomes dos modelos aprovados na Meta (veja README, seção WhatsApp)
const MODELOS = {
  confirmacao: "confirmacao_agendamento",
  lembrete: "lembrete_agendamento",
  aviso_barbeiro: "novo_agendamento",
  cancelamento: "agendamento_cancelado",
  remarcado: "agendamento_remarcado",
  retorno: "lembrete_retorno",
  avaliacao: "pedido_avaliacao",
  vaga_aberta: "vaga_aberta",
} as const;

type Dados = {
  cliente_nome: string; cliente_tel: string | null; servico: string; preco_centavos: number;
  inicio: string | null; token: string | null; dia: string | null; profissional: string | null;
  mostrar_profissional: boolean; barbearia: string; endereco: string; fuso: string;
  link_avaliacao: string; retorno_dias: number;
};
type Msg = { id: number; tipo: keyof typeof MODELOS; destino: string; tentativas: number; dados: Dados };

const brl = (c: number) => (c / 100).toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
const primeiro = (n: string) => n.trim().split(/\s+/)[0];
const telBonito = (t: string) => {
  const d = t.replace(/^55/, "");
  return d.length === 11 ? `(${d.slice(0, 2)}) ${d[2]} ${d.slice(3, 7)}-${d.slice(7)}` : `(${d.slice(0, 2)}) ${d.slice(2, 6)}-${d.slice(6)}`;
};
function quando(iso: string, fuso: string) {
  const d = new Date(iso);
  return {
    data: new Intl.DateTimeFormat("pt-BR", { timeZone: fuso, weekday: "long", day: "numeric", month: "long" }).format(d),
    hora: new Intl.DateTimeFormat("pt-BR", { timeZone: fuso, hour: "2-digit", minute: "2-digit" }).format(d),
  };
}

function dataDoDia(ymd: string, fuso: string) {
  return new Intl.DateTimeFormat("pt-BR", { timeZone: fuso, weekday: "long", day: "numeric", month: "long" })
    .format(new Date(`${ymd}T12:00:00Z`));
}

// Monta os parâmetros na mesma ordem das variáveis {{1}}, {{2}}... de cada modelo
function parametros(m: Msg): { corpo: string[]; botoes?: string[] } {
  const d = m.dados;
  const { data, hora } = d.inicio ? quando(d.inicio, d.fuso) : { data: "", hora: "" };
  const link = `${SITE_URL}/meu-horario.html?t=${d.token}`;
  // Com equipe, o nome do profissional vai junto do serviço (os modelos aprovados não mudam)
  const servico = d.mostrar_profissional && d.profissional ? `${d.servico} com ${d.profissional}` : d.servico;
  switch (m.tipo) {
    case "confirmacao":
      return { corpo: [primeiro(d.cliente_nome), servico, data, hora, brl(d.preco_centavos), link] };
    case "lembrete":
      return {
        corpo: [primeiro(d.cliente_nome), servico.toLowerCase(), hora],
        botoes: [`CONFIRMAR:${d.token}`, `REMARCAR:${d.token}`, `CANCELAR:${d.token}`],
      };
    case "aviso_barbeiro":
      return { corpo: [d.cliente_nome, d.cliente_tel ? telBonito(d.cliente_tel) : "-", servico, data, hora, brl(d.preco_centavos)] };
    case "cancelamento":
      return { corpo: [d.cliente_nome, servico, data, hora] };
    case "remarcado":
      return { corpo: [d.cliente_nome, servico, data, hora] };
    case "retorno":
      return {
        corpo: [primeiro(d.cliente_nome), String(d.retorno_dias), d.servico.toLowerCase(), d.barbearia, SITE_URL],
        botoes: [`SAIR:${d.token}`],
      };
    case "avaliacao":
      return { corpo: [primeiro(d.cliente_nome), d.barbearia, d.link_avaliacao] };
    case "vaga_aberta":
      return { corpo: [primeiro(d.cliente_nome), d.dia ? dataDoDia(d.dia, d.fuso) : "", d.barbearia, SITE_URL] };
  }
}

async function enviar(m: Msg): Promise<string> {
  const { corpo, botoes } = parametros(m);
  const components: unknown[] = [{ type: "body", parameters: corpo.map((text) => ({ type: "text", text })) }];
  botoes?.forEach((payload, i) =>
    components.push({ type: "button", sub_type: "quick_reply", index: String(i), parameters: [{ type: "payload", payload }] }));

  const r = await fetch(`https://graph.facebook.com/${API_VERSION}/${PHONE_ID}/messages`, {
    method: "POST",
    headers: { Authorization: `Bearer ${WA_TOKEN}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      messaging_product: "whatsapp", to: m.destino, type: "template",
      template: { name: MODELOS[m.tipo], language: { code: "pt_BR" }, components },
    }),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(j?.error?.message ?? `HTTP ${r.status}`);
  return j?.messages?.[0]?.id ?? "";
}

Deno.serve(async (req) => {
  if (!CRON_SECRET || req.headers.get("x-cron-secret") !== CRON_SECRET) {
    return new Response("forbidden", { status: 403 });
  }
  if (!WA_TOKEN || !PHONE_ID) {
    return Response.json({ ok: false, motivo: "WhatsApp ainda não configurado" });
  }

  const { data, error } = await sb.rpc("pegar_mensagens", { p_limite: 20 });
  if (error) return Response.json({ ok: false, erro: error.message }, { status: 500 });

  let enviadas = 0, falhas = 0;
  for (const m of (data ?? []) as Msg[]) {
    try {
      const waId = await enviar(m);
      await sb.from("mensagens")
        .update({ status: "enviada", enviada_em: new Date().toISOString(), wa_message_id: waId, erro: null })
        .eq("id", m.id);
      enviadas++;
    } catch (e) {
      // Tenta de novo depois (1, 2, 3... minutos); após 5 tentativas fica como erro
      await sb.from("mensagens").update({
        status: m.tentativas >= 5 ? "erro" : "pendente",
        erro: String((e as Error).message ?? e).slice(0, 500),
        enviar_em: new Date(Date.now() + m.tentativas * 60_000).toISOString(),
      }).eq("id", m.id);
      falhas++;
    }
  }
  return Response.json({ ok: true, enviadas, falhas });
});
