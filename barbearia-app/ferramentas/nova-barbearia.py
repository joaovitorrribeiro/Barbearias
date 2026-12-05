#!/usr/bin/env python3
"""
Prepara o app para uma nova barbearia em poucos minutos.

Gera uma cópia da pasta site/ com nome, cores, logo provisória, ícones e
config.js da nova barbearia, mais um SQL inicial com nome, endereço,
WhatsApp, equipe e horários. Depois é só seguir o README (etapas 1 a 5).

Uso (exemplo):
  python3 ferramentas/nova-barbearia.py \\
      --nome "Ramos Barber Club" --curto "Ramos" --complemento "Barber Club" \\
      --whatsapp "37 99156-2769" --cor "#C9A227" \\
      --endereco "R. do Níquel, 831 - Niterói, Divinópolis" \\
      --instagram ramosbarberclub --equipe "Ramos,Lucas" \\
      --supabase-url https://xxxx.supabase.co --supabase-anon CHAVE-ANON

Saída: ../clientes/<nome-da-barbearia>/ (site/ + inicial.sql + LEIA-ME.txt)
Nada aqui mexe no projeto original.
"""
import argparse, colorsys, json, re, shutil, subprocess, sys, unicodedata
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
SITE = RAIZ / "site"


# ---------- cores com contraste garantido (WCAG AA, 4,5:1) ----------
def hex_rgb(h):
    h = h.strip().lstrip("#")
    if not re.fullmatch(r"[0-9a-fA-F]{6}", h):
        sys.exit(f"Cor inválida: {h}. Use o formato #RRGGBB, por exemplo #C9A227.")
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))

def rgb_hex(c):
    return "#" + "".join(f"{round(max(0, min(1, v)) * 255):02X}" for v in c)

def luminancia(c):
    f = lambda v: v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = (f(v) for v in c)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b

def contraste(a, b):
    la, lb = sorted((luminancia(a), luminancia(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)

def ajustar(cor, fundo, alvo=4.5):
    """Escurece ou clareia a cor (mantendo o tom) até ter contraste com o fundo."""
    h, l, s = colorsys.rgb_to_hls(*cor)
    clarear = luminancia(fundo) < 0.2
    for _ in range(100):
        c = colorsys.hls_to_rgb(h, l, s)
        if contraste(c, fundo) >= alvo:
            return c
        l = min(1, l + 0.01) if clarear else max(0, l - 0.01)
    return colorsys.hls_to_rgb(h, l, s)

def misturar(a, b, t):
    return tuple(x * (1 - t) + y * t for x, y in zip(a, b))

def tema(cor_hex, topo_hex):
    cor, topo = hex_rgb(cor_hex), hex_rgb(topo_hex)
    branco, claro, escuro_sup = (1, 1, 1), hex_rgb("#F4F4F2"), hex_rgb("#171717")
    tinta = hex_rgb("#141414")
    sobre_cor = branco if contraste(cor, branco) >= contraste(cor, tinta) else tinta
    destaque_claro = ajustar(cor, claro) if contraste(cor, claro) < 4.5 else cor
    destaque_claro = ajustar(destaque_claro, branco) if contraste(destaque_claro, branco) < 4.5 else destaque_claro
    no_topo = ajustar(cor, topo)
    destaque_escuro = ajustar(cor, escuro_sup)
    return {
        "brand": rgb_hex(topo), "brand_ink": "#F2F2F0" if luminancia(topo) < 0.4 else "#141414",
        "brass": rgb_hex(cor), "on_brass": rgb_hex(sobre_cor),
        "brass_soft": rgb_hex(misturar(cor, branco, 0.88)),
        "destaque_texto": rgb_hex(destaque_claro), "destaque_no_escuro": rgb_hex(no_topo),
        "brass_soft_escuro": rgb_hex(misturar(cor, escuro_sup, 0.78)),
        "destaque_escuro": rgb_hex(destaque_escuro),
    }


# ---------- utilidades ----------
def slug(t):
    t = unicodedata.normalize("NFKD", t).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", t.lower()).strip("-") or "barbearia"

def iniciais(nome):
    palavras = [p for p in re.split(r"\s+", nome) if p and p.lower() not in ("de", "da", "do", "dos", "das", "e", "barbearia")]
    return ("".join(p[0] for p in palavras[:2]) or nome[:2]).upper()

def tel_wa(t):
    d = re.sub(r"\D", "", t or "").lstrip("0")
    if len(d) in (10, 11):
        d = "55" + d
    if not re.fullmatch(r"55[1-9][0-9][0-9]{8,9}", d):
        sys.exit(f"WhatsApp inválido: {t}. Exemplo: 37 99156-2769")
    return d

def sql_txt(t):
    return "'" + str(t).replace("'", "''") + "'"

def esc_xml(t):
    return t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def gerar_icones(pasta, letras, cores):
    fundo, cor, sobre = cores["brand"], cores["brass"], cores["brand_ink"]
    icone = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512">
  <rect width="512" height="512" rx="112" fill="{fundo}"/>
  <rect x="96" y="96" width="320" height="320" rx="76" fill="none" stroke="{cor}" stroke-width="20"/>
  <text x="256" y="256" dy=".35em" text-anchor="middle" font-family="Saira Condensed, Arial Narrow, DejaVu Sans Condensed, sans-serif"
        font-weight="700" font-size="{190 if len(letras) > 1 else 230}" fill="{sobre}">{esc_xml(letras)}</text>
</svg>
"""
    logo = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
  <rect x="5" y="5" width="90" height="90" rx="22" fill="none" stroke="{cor}" stroke-width="7"/>
  <text x="50" y="50" dy=".35em" text-anchor="middle" font-family="Saira Condensed, Arial Narrow, sans-serif"
        font-weight="700" font-size="{44 if len(letras) > 1 else 54}" fill="#F2F2F0">{esc_xml(letras)}</text>
</svg>
"""
    (pasta / "icone.svg").write_text(icone, encoding="utf-8")
    (pasta / "logo.svg").write_text(logo, encoding="utf-8")
    for tam in (192, 512):
        destino = pasta / f"icone-{tam}.png"
        try:
            subprocess.run(["rsvg-convert", "-w", str(tam), "-h", str(tam), "-o", str(destino), str(pasta / "icone.svg")], check=True)
        except (FileNotFoundError, subprocess.CalledProcessError):
            print(f"  aviso: não consegui gerar {destino.name}; converta icone.svg para PNG {tam}x{tam} em qualquer site conversor.")


def main():
    ap = argparse.ArgumentParser(description="Prepara o app para uma nova barbearia.")
    ap.add_argument("--nome", required=True, help='Nome completo, usado nas mensagens. Ex.: "Ramos Barber Club"')
    ap.add_argument("--curto", help='Nome no topo do app. Ex.: "Ramos" (padrão: o nome completo)')
    ap.add_argument("--complemento", default="Barbearia", help='Linha menor embaixo do nome. Ex.: "Barber Club"')
    ap.add_argument("--whatsapp", required=True, help="WhatsApp da barbearia com DDD")
    ap.add_argument("--cor", default="#C41F25", help="Cor de destaque (#RRGGBB)")
    ap.add_argument("--topo", default="#0E0E0E", help="Cor do topo e dos botões principais (#RRGGBB)")
    ap.add_argument("--endereco", default="")
    ap.add_argument("--instagram", default="")
    ap.add_argument("--equipe", default="", help='Nomes separados por vírgula. Ex.: "Ramos,Lucas"')
    ap.add_argument("--dias", default="2,3,4,5,6", help="Dias de funcionamento: 0=dom 1=seg ... 6=sáb")
    ap.add_argument("--abre", default="09:00")
    ap.add_argument("--fecha", default="19:00")
    ap.add_argument("--supabase-url", default="https://SEU-PROJETO.supabase.co")
    ap.add_argument("--supabase-anon", default="COLE-AQUI-A-CHAVE-ANON")
    ap.add_argument("--turnstile-site", default="", help="Chave do SITE do Cloudflare Turnstile (anti-robô); vazio = desligado")
    ap.add_argument("--assinatura", default="", help='Rodapé discreto. Ex.: "Feito por JVR Soluções"')
    ap.add_argument("--saida", help="Pasta de saída (padrão: ../clientes/<nome>)")
    a = ap.parse_args()

    curto = a.curto or a.nome
    zap = tel_wa(a.whatsapp)
    insta = a.instagram.strip().lstrip("@")
    if not re.fullmatch(r"[A-Za-z0-9._]{0,30}", insta):
        sys.exit("Instagram inválido: use só o @, sem espaços.")
    dias = sorted({int(d) for d in a.dias.split(",") if d.strip()})
    if not dias or any(d < 0 or d > 6 for d in dias):
        sys.exit("Dias inválidos. Exemplo: 2,3,4,5,6 (terça a sábado).")
    for h in (a.abre, a.fecha):
        if not re.fullmatch(r"([01]\d|2[0-3]):[0-5]\d", h):
            sys.exit(f"Horário inválido: {h}. Use HH:MM.")
    equipe = [n.strip() for n in a.equipe.split(",") if n.strip()]
    if any(not (2 <= len(n) <= 40) for n in equipe):
        sys.exit("Cada nome da equipe precisa ter de 2 a 40 letras.")

    saida = Path(a.saida) if a.saida else RAIZ.parent / "clientes" / slug(a.nome)
    if saida.exists() and any(saida.iterdir()):
        sys.exit(f"A pasta {saida} já existe e não está vazia. Escolha outra com --saida.")
    site = saida / "site"
    shutil.copytree(SITE, site)
    # Função /api/agendar do Cloudflare Pages (anti-robô): fica ao lado da pasta site/
    shutil.copytree(RAIZ / "functions", saida / "functions")
    cores = tema(a.cor, a.topo)

    # Nome nas telas, títulos e manifestos
    for arq in list(site.glob("*.html")) + list(site.glob("*.webmanifest")):
        t = arq.read_text(encoding="utf-8")
        t = t.replace("Rollian Denis Barbearia", a.nome).replace("Rollian Denis", curto)
        t = t.replace("#0E0E0E", cores["brand"])
        arq.write_text(t, encoding="utf-8")

    # config.js
    cfg = site / "config.js"
    t = cfg.read_text(encoding="utf-8")
    t = re.sub(r'SUPABASE_URL: ".*?"', f'SUPABASE_URL: {json.dumps(a.supabase_url)}', t)
    t = re.sub(r'SUPABASE_ANON_KEY: ".*?"', f'SUPABASE_ANON_KEY: {json.dumps(a.supabase_anon)}', t)
    t = re.sub(r'nome: ".*?"', f'nome: {json.dumps(curto, ensure_ascii=False)}', t, count=1)
    t = re.sub(r'complemento: ".*?"', f'complemento: {json.dumps(a.complemento, ensure_ascii=False)}', t, count=1)
    t = re.sub(r'ASSINATURA: \{.*?\}', f'ASSINATURA: {{ texto: {json.dumps(a.assinatura, ensure_ascii=False)}, link: "" }}', t)
    t = re.sub(r'WHATSAPP_BARBEARIA: ".*?"', f'WHATSAPP_BARBEARIA: "{zap}"', t)
    t = re.sub(r'TURNSTILE_SITE_KEY: ".*?"', f'TURNSTILE_SITE_KEY: {json.dumps(a.turnstile_site.strip())}', t)
    t = t.replace("WHATSAPP_AUTOMATICO: true", "WHATSAPP_AUTOMATICO: false")
    cfg.write_text(t, encoding="utf-8")

    # Cores (tema.css) e logo/ícones provisórios
    marca = site / "marca"
    css = (marca / "tema.css").read_text(encoding="utf-8")
    css = re.sub(r"IDENTIDADE DO CLIENTE: .*", f"IDENTIDADE DO CLIENTE: {a.nome}", css)
    claro, escuro = css.split("@media (prefers-color-scheme: dark)", 1)
    def troca(bloco, mapa):
        for var, val in mapa.items():
            bloco = re.sub(rf"(--{var}:\s*)#[0-9A-Fa-f]{{6}}", rf"\g<1>{val}", bloco, count=1)
        return bloco
    claro = troca(claro, {"brand": cores["brand"], "brand-ink": cores["brand_ink"], "brass": cores["brass"],
                          "brass-soft": cores["brass_soft"], "on-brass": cores["on_brass"],
                          "destaque-texto": cores["destaque_texto"], "destaque-no-escuro": cores["destaque_no_escuro"]})
    escuro = troca(escuro, {"brass": cores["brass"], "brass-soft": cores["brass_soft_escuro"], "on-brass": cores["on_brass"],
                            "destaque-texto": cores["destaque_escuro"], "destaque-no-escuro": cores["destaque_escuro"]})
    novo = (claro + "@media (prefers-color-scheme: dark)" + escuro).replace("vermelho de destaque", "cor de destaque").replace("vermelho usado", "destaque usado")
    (marca / "tema.css").write_text(novo, encoding="utf-8")
    gerar_icones(marca, iniciais(curto), cores)

    # SQL inicial: rodar depois de schema.sql, gestao.sql e melhorias.sql
    linhas = [
        "-- Dados iniciais de " + a.nome + " (rodar DEPOIS de schema.sql, gestao.sql e melhorias.sql)",
        "update public.config set",
        f"  nome = {sql_txt(a.nome)}, complemento = {sql_txt(a.complemento)}, endereco = {sql_txt(a.endereco)},",
        f"  whatsapp_barbeiro = {sql_txt(zap)}, instagram = {sql_txt(insta)},",
        f"  dias_semana = '{{{','.join(map(str, dias))}}}', abre = {sql_txt(a.abre)}, fecha = {sql_txt(a.fecha)}",
        "where id = 1;",
    ]
    if equipe:
        linhas += [
            f"update public.profissionais set nome = {sql_txt(equipe[0])} where id = (select min(id) from public.profissionais);",
            *[f"insert into public.profissionais (nome, ordem) values ({sql_txt(n)}, {i + 2});" for i, n in enumerate(equipe[1:])],
        ]
    linhas += ["-- Serviços e preços: ajuste depois pela tela Ajustes do app."]
    (saida / "inicial.sql").write_text("\n".join(linhas) + "\n", encoding="utf-8")

    (saida / "LEIA-ME.txt").write_text(f"""{a.nome}
{'=' * len(a.nome)}
1. Supabase: crie um projeto e rode, nesta ordem, schema.sql, gestao.sql e melhorias.sql
   (pasta supabase/ do projeto original) e depois o inicial.sql desta pasta.
2. Crie o login do barbeiro (README, etapa 2).
3. Confira site/config.js: endereço e chave do Supabase.
4. Publique no Cloudflare Pages (README, etapa 4): Root directory = esta pasta,
   Build output directory = site. A pasta functions/ é o anti-robô (/api/agendar).
5. No app, em Ajustes: serviços e preços, Página da barbearia (mapa, avaliação, "sobre"),
   Retorno/avaliação/fidelidade.
6. Troque a logo provisória (site/marca/logo.svg, icone.svg e os PNG) quando tiver a definitiva.

Cores geradas (contraste conferido): destaque {cores['brass']}, topo {cores['brand']}.
""", encoding="utf-8")
    print(f"Pronto: {saida}")
    print(f"  site/        → publicar no Cloudflare Pages (com a pasta functions/)")
    print(f"  inicial.sql  → rodar no Supabase depois dos 3 arquivos do projeto")
    print(f"  LEIA-ME.txt  → passo a passo desta barbearia")


if __name__ == "__main__":
    main()
