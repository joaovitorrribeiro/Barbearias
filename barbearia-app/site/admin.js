// Login e menu compartilhados pelas telas do barbeiro (Agenda e Gestão).
"use strict";

function toast(texto) {
  const t = el("div", { class: "toast", role: "status", text: texto });
  document.body.append(t);
  setTimeout(() => t.remove(), 2600);
}

// Garante que quem está na página é o barbeiro; senão mostra o login.
// aoEntrar() roda quando o acesso está confirmado.
async function exigirBarbeiro(aoEntrar) {
  const app = document.getElementById("app");
  const nav = document.getElementById("nav");
  const { data } = await sb.auth.getSession();
  if (!data.session) return telaLogin(app, nav, null, aoEntrar);
  const { data: admin } = await sb.rpc("is_admin");
  if (!admin) {
    await sb.auth.signOut();
    return telaLogin(app, nav, "Esta conta não tem acesso à agenda.", aoEntrar);
  }
  nav.hidden = false;
  aoEntrar();
}

function telaLogin(app, nav, mensagem, aoEntrar) {
  nav.hidden = true;
  const email = el("input", { id: "email", type: "email", autocomplete: "username", inputmode: "email", required: true });
  const senha = el("input", { id: "senha", type: "password", autocomplete: "current-password", required: true });
  const erro = el("div", { class: "erro", role: "alert", hidden: !mensagem, text: mensagem || "" });
  const aviso = el("div", { class: "aviso-ok", role: "status", hidden: true });
  const btn = el("button", { class: "btn", type: "submit" }, "Entrar");
  const form = el("form", { class: "form", onsubmit: async (e) => {
    e.preventDefault();
    btn.disabled = true; btn.textContent = "Entrando…"; erro.hidden = true;
    const { error } = await sb.auth.signInWithPassword({ email: email.value.trim(), password: senha.value });
    btn.disabled = false; btn.textContent = "Entrar";
    if (error) { erro.textContent = msgErro(error); erro.hidden = false; return; }
    exigirBarbeiro(aoEntrar);
  } },
    el("div", { class: "campo" }, el("label", { for: "email", text: "E-mail" }), email),
    el("div", { class: "campo" }, el("label", { for: "senha", text: "Senha" }), senha),
    erro, aviso, btn,
    el("button", { type: "button", class: "link-simples", onclick: async () => {
      erro.hidden = true; aviso.hidden = true;
      if (!/^\S+@\S+\.\S+$/.test(email.value.trim())) { erro.textContent = "Digite seu e-mail no campo acima e toque de novo em Esqueci minha senha."; erro.hidden = false; return; }
      await sb.auth.resetPasswordForEmail(email.value.trim(), { redirectTo: new URL("nova-senha.html", location.href).href });
      // Mesma mensagem exista ou não a conta, para ninguém descobrir e-mails cadastrados
      aviso.textContent = "Se este e-mail tiver acesso, chegará um link para criar uma nova senha. Confira também o spam.";
      aviso.hidden = false;
    } }, "Esqueci minha senha"));
  limpar(app).append(el("section", {}, el("h2", { text: "Entrar" }), form));
}

document.getElementById("sair")?.addEventListener("click", async () => {
  await sb.auth.signOut();
  location.reload();
});
