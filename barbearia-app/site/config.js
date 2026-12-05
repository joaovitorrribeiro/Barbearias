// =============================================================
// CONFIGURAÇÃO DO SITE — preencha com os dados do seu projeto Supabase
// (Project Settings > API). A chave "anon" é pública por natureza:
// a segurança está nas regras do banco, não em esconder esta chave.
// NUNCA coloque aqui a chave "service_role".
// =============================================================
window.APP_CONFIG = {
  SUPABASE_URL: "https://eutsmurjhqsftkaqliih.supabase.co",
  SUPABASE_ANON_KEY: "sb_publishable_nxAKQIFRQJM3D6cA7bLlsA_AoLyljRA",

  // false = WhatsApp ainda manual: o site mostra botões que abrem o WhatsApp
  //         com a mensagem pronta.
  // true  = a API oficial já envia sozinha: os botões manuais somem.
  WHATSAPP_AUTOMATICO: false,

  // Anti-robô (Cloudflare Turnstile). Chave do SITE (pública), do painel da Cloudflare.
  // Vazio = desligado (agenda direto no banco, como antes).
  // Preenchida = agendar passa pela função /api/agendar (README, Etapa 4).
  TURNSTILE_SITE_KEY: "0x4AAAAAAGgk9vDO03s5pwjm",

  // Identidade do cliente (logo, ícones e cores ficam na pasta marca/)
  MARCA: {
    nome: "Rollian Denis",
    complemento: "Barbearia"
  },

  // Assinatura discreta no rodapé das telas do cliente (deixe "" para esconder)
  ASSINATURA: { texto: "Feito por V5 Tecnologia", link: "https://instagram.com/v5tecnologia" },

  // Número da barbearia com 55 + DDD (só números)
  WHATSAPP_BARBEARIA: "5537991626434",

  // Fuso de Minas Gerais (sem horário de verão)
  FUSO: "America/Sao_Paulo",
  FUSO_OFFSET: "-03:00"
};
