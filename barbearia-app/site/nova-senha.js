// Página aberta pelo link do e-mail de recuperação. O Supabase lê o código do link
// e abre uma sessão temporária, que só serve para trocar a senha.
"use strict";

const form = document.getElementById("form");
const erro = document.getElementById("erro");
const falha = (t) => { erro.textContent = t; erro.hidden = false; };

form.addEventListener("submit", async (e) => {
  e.preventDefault(); erro.hidden = true;
  const s1 = document.getElementById("s1").value, s2 = document.getElementById("s2").value;
  if (s1.length < 10) return falha("Use pelo menos 10 caracteres.");
  if (s1 !== s2) return falha("As duas senhas não são iguais.");
  const { data } = await sb.auth.getSession();
  if (!data.session) return falha("Este link expirou ou já foi usado. Peça um novo em Esqueci minha senha.");
  const { error } = await sb.auth.updateUser({ password: s1 });
  if (error) return falha(msgErro(error));
  preencher(document.getElementById("app"),
    el("p", { class: "titulo-ok", text: "Senha alterada" }),
    el("a", { class: "btn", href: "barbeiro.html" }, "Ir para a agenda"));
});
